package ch.onixresearch.rexbridge;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;

import org.json.JSONObject;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.nio.charset.StandardCharsets;

/**
 * Self-hosted tailnet Speaches / Whisper-Large-v3-Turbo voice client.
 *
 * Captures 16 kHz mono PCM16 audio via {@link AudioRecord}, streams live RMS dB updates
 * (-2..10 dB matching {@link VoiceWaveformView}) at ~30 Hz, wraps the capture in a standard
 * 44-byte RIFF WAV header, and POSTs multipart/form-data to
 * {@code <BridgePrefs.getSpeachesUrl(ctx)>/v1/audio/transcriptions}.
 */
public final class SpeachesVoiceClient {
    public interface Callback {
        void onAmplitude(float rmsDb);
        void onTranscribing();
        void onResult(String transcript);
        void onFallbackNeeded(String reason);
        void onError(String message);
    }

    private static final int SAMPLE_RATE_HZ = 16000;
    private static final int CHANNELS = 1;
    private static final int BITS_PER_SAMPLE = 16;
    private static final int MAX_PCM_BYTES = 1_440_000; // 45s @ 16kHz mono PCM16 (32,000 B/s)
    private static final int CHUNK_SAMPLES = 512;       // 32ms chunks (~31 Hz amplitude updates)
    private static final long AMPLITUDE_INTERVAL_MS = 33L;

    private static final int CONNECT_TIMEOUT_MS = 3500;
    private static final int READ_TIMEOUT_MS = 12000;
    private static final int MAX_RESPONSE_BYTES = 262_144;

    private static final String WHISPER_MODEL = "Whisper-Large-v3-Turbo";
    private static final String WHISPER_LANGUAGE = "en";
    private static final String WHISPER_PROMPT =
            "onix-core, libghostty, kiln, cairn, aspen1, aspen3, britton-desktop, britton-air, "
            + "nix-build, jj, OMP, Claude, Codex, Tailscale, Rust, NixOS";

    private final Context appCtx;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final Object stateLock = new Object();

    private long sessionSeq = 0L;
    private volatile boolean recording = false;
    private volatile boolean transcribeRequested = false;
    private volatile boolean cancelled = false;
    private volatile HttpURLConnection activeConnection = null;

    public SpeachesVoiceClient(Context ctx) {
        if (ctx == null) {
            throw new IllegalArgumentException("Context must not be null");
        }
        this.appCtx = ctx.getApplicationContext();
    }

    public boolean start(Callback callback) {
        if (!BridgePrefs.isSpeachesEnabled(appCtx)) {
            postFallbackDirect(callback, "Speaches voice engine disabled");
            return false;
        }
        if (appCtx.checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                != PackageManager.PERMISSION_GRANTED) {
            postFallbackDirect(callback, "Microphone permission not granted");
            return false;
        }

        int minBufBytes = AudioRecord.getMinBufferSize(
                SAMPLE_RATE_HZ,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT);
        if (minBufBytes <= 0) {
            postFallbackDirect(callback, "AudioRecord buffer unavailable");
            return false;
        }

        AudioRecord recorder = null;
        try {
            int bufferBytes = Math.max(minBufBytes * 2, CHUNK_SAMPLES * 2 * 4);
            recorder = new AudioRecord.Builder()
                    .setAudioSource(MediaRecorder.AudioSource.VOICE_RECOGNITION)
                    .setAudioFormat(new AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(SAMPLE_RATE_HZ)
                            .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                            .build())
                    .setBufferSizeInBytes(bufferBytes)
                    .build();

            if (recorder.getState() != AudioRecord.STATE_INITIALIZED) {
                safeRelease(recorder);
                postFallbackDirect(callback, "AudioRecord failed to initialize");
                return false;
            }
            recorder.startRecording();
            if (recorder.getRecordingState() != AudioRecord.RECORDSTATE_RECORDING) {
                safeRelease(recorder);
                postFallbackDirect(callback, "AudioRecord failed to start recording");
                return false;
            }
        } catch (Throwable t) {
            safeRelease(recorder);
            String msg = t.getMessage();
            postFallbackDirect(callback, (msg != null && !msg.isEmpty()) ? msg : "AudioRecord init failed");
            return false;
        }

        final long mySeq;
        final HttpURLConnection prevConn;
        synchronized (stateLock) {
            prevConn = activeConnection;
            activeConnection = null;
            mySeq = ++sessionSeq;
            cancelled = false;
            transcribeRequested = false;
            recording = true;
        }
        disconnectQuietly(prevConn);

        final AudioRecord activeRecorder = recorder;
        Thread worker = new Thread(() -> runCaptureAndTranscribe(mySeq, activeRecorder, callback),
                "speaches-voice-" + mySeq);
        worker.setDaemon(true);
        worker.start();
        return true;
    }

    public void stopAndTranscribe() {
        synchronized (stateLock) {
            if (!recording) return;
            transcribeRequested = true;
            recording = false;
        }
    }

    public void cancel() {
        final HttpURLConnection conn;
        synchronized (stateLock) {
            sessionSeq++;
            cancelled = true;
            transcribeRequested = false;
            recording = false;
            conn = activeConnection;
            activeConnection = null;
        }
        disconnectQuietly(conn);
    }

    public boolean isRecording() {
        return recording;
    }

    private void runCaptureAndTranscribe(long mySeq, AudioRecord recorder, Callback callback) {
        ByteArrayOutputStream pcmOut = new ByteArrayOutputStream(32768);
        short[] sampleBuf = new short[CHUNK_SAMPLES];
        byte[] byteBuf = new byte[CHUNK_SAMPLES * 2];
        long lastAmpMs = 0L;
        boolean hitMaxCap = false;
        boolean readFailed = false;
        String readFailureReason = null;

        try {
            while (recording && isCurrentSession(mySeq)) {
                int readSamples = recorder.read(sampleBuf, 0, sampleBuf.length);
                if (readSamples > 0) {
                    int remainingBytes = MAX_PCM_BYTES - pcmOut.size();
                    if (remainingBytes <= 0) {
                        hitMaxCap = true;
                        break;
                    }
                    int samplesToCopy = Math.min(readSamples, remainingBytes / 2);
                    double sumSq = 0.0;
                    for (int i = 0; i < samplesToCopy; i++) {
                        short s = sampleBuf[i];
                        sumSq += (double) s * (double) s;
                        int bi = i * 2;
                        byteBuf[bi] = (byte) (s & 0xFF);
                        byteBuf[bi + 1] = (byte) ((s >>> 8) & 0xFF);
                    }
                    pcmOut.write(byteBuf, 0, samplesToCopy * 2);

                    long nowMs = SystemClock.uptimeMillis();
                    if (nowMs - lastAmpMs >= AMPLITUDE_INTERVAL_MS) {
                        lastAmpMs = nowMs;
                        float rmsDb = computeNormalizedRmsDb(sumSq, samplesToCopy);
                        postAmplitude(mySeq, callback, rmsDb);
                    }

                    if (pcmOut.size() >= MAX_PCM_BYTES) {
                        hitMaxCap = true;
                        break;
                    }
                } else if (readSamples < 0) {
                    readFailed = true;
                    readFailureReason = "AudioRecord read error (" + readSamples + ")";
                    break;
                }
            }
        } catch (Throwable t) {
            readFailed = true;
            String msg = t.getMessage();
            readFailureReason = (msg != null && !msg.isEmpty()) ? msg : "Audio capture failed";
        } finally {
            synchronized (stateLock) {
                if (sessionSeq == mySeq) {
                    recording = false;
                }
            }
            safeRelease(recorder);
        }

        if (!isCurrentSession(mySeq) || cancelled) {
            return;
        }
        if (readFailed) {
            postFallback(mySeq, callback, readFailureReason != null ? readFailureReason : "Audio capture failed");
            return;
        }
        if (!transcribeRequested && !hitMaxCap) {
            return;
        }

        byte[] pcmBytes = pcmOut.toByteArray();
        if (pcmBytes.length == 0) {
            postError(mySeq, callback, "No audio captured");
            return;
        }

        postTranscribing(mySeq, callback);
        uploadAndTranscribe(mySeq, pcmBytes, callback);
    }

    private void uploadAndTranscribe(long mySeq, byte[] pcmBytes, Callback callback) {
        if (!BridgePrefs.isSpeachesEnabled(appCtx)) {
            postFallback(mySeq, callback, "Speaches voice engine disabled");
            return;
        }

        String baseUrl = BridgePrefs.getSpeachesUrl(appCtx);
        String endpoint = baseUrl + "/v1/audio/transcriptions";
        String boundary = "----RexSpeachesBoundary" + System.nanoTime();

        HttpURLConnection conn = null;
        try {
            byte[] wavBytes = wrapPcmAsWav(pcmBytes);
            byte[] body = buildMultipartBody(boundary, wavBytes);

            conn = (HttpURLConnection) URI.create(endpoint).toURL().openConnection();
            synchronized (stateLock) {
                if (sessionSeq != mySeq || cancelled) {
                    disconnectQuietly(conn);
                    return;
                }
                activeConnection = conn;
            }

            conn.setConnectTimeout(CONNECT_TIMEOUT_MS);
            conn.setReadTimeout(READ_TIMEOUT_MS);
            conn.setRequestMethod("POST");
            conn.setDoOutput(true);
            conn.setUseCaches(false);
            conn.setFixedLengthStreamingMode(body.length);
            conn.setRequestProperty("Content-Type", "multipart/form-data; boundary=" + boundary);
            conn.setRequestProperty("Accept", "application/json");

            try (OutputStream out = conn.getOutputStream()) {
                out.write(body);
                out.flush();
            }

            if (!isCurrentSession(mySeq) || cancelled) {
                return;
            }

            int code = conn.getResponseCode();
            if (code < 200 || code >= 300) {
                postFallback(mySeq, callback, "Speaches HTTP " + code);
                return;
            }

            String responseText = readBoundedUtf8(conn.getInputStream());
            if (!isCurrentSession(mySeq) || cancelled) {
                return;
            }

            String transcript = parseTranscript(responseText);
            postResult(mySeq, callback, transcript);
        } catch (Throwable t) {
            if (!isCurrentSession(mySeq) || cancelled) {
                return;
            }
            String msg = t.getMessage();
            String reason = (msg != null && !msg.isEmpty())
                    ? msg
                    : t.getClass().getSimpleName();
            postFallback(mySeq, callback, "Speaches unreachable: " + reason);
        } finally {
            synchronized (stateLock) {
                if (activeConnection == conn) {
                    activeConnection = null;
                }
            }
            disconnectQuietly(conn);
        }
    }

    private static float computeNormalizedRmsDb(double sumSq, int sampleCount) {
        if (sampleCount <= 0 || sumSq <= 0.0) {
            return -2.0f;
        }
        double rms = Math.sqrt(sumSq / sampleCount);
        double dbfs = rms > 1.0 ? (20.0 * Math.log10(rms / 32768.0)) : -96.0;
        // Map typical microphone dBFS (-55..-10 dBFS) onto VoiceWaveformView's -2..10 dB scale.
        double norm = (dbfs + 55.0) / 45.0;
        if (norm < 0.0) norm = 0.0;
        else if (norm > 1.0) norm = 1.0;
        return -2.0f + (float) (norm * 12.0);
    }

    private static byte[] wrapPcmAsWav(byte[] pcmBytes) {
        int dataLen = pcmBytes.length;
        int byteRate = SAMPLE_RATE_HZ * CHANNELS * (BITS_PER_SAMPLE / 8);
        int blockAlign = CHANNELS * (BITS_PER_SAMPLE / 8);
        int riffChunkSize = 36 + dataLen;

        byte[] wav = new byte[44 + dataLen];
        // "RIFF"
        wav[0] = 'R';
        wav[1] = 'I';
        wav[2] = 'F';
        wav[3] = 'F';
        writeIntLE(wav, 4, riffChunkSize);
        // "WAVE"
        wav[8] = 'W';
        wav[9] = 'A';
        wav[10] = 'V';
        wav[11] = 'E';
        // "fmt "
        wav[12] = 'f';
        wav[13] = 'm';
        wav[14] = 't';
        wav[15] = ' ';
        writeIntLE(wav, 16, 16); // Subchunk1Size for PCM
        writeShortLE(wav, 20, 1); // AudioFormat = 1 (PCM)
        writeShortLE(wav, 22, CHANNELS);
        writeIntLE(wav, 24, SAMPLE_RATE_HZ);
        writeIntLE(wav, 28, byteRate);
        writeShortLE(wav, 32, blockAlign);
        writeShortLE(wav, 34, BITS_PER_SAMPLE);
        // "data"
        wav[36] = 'd';
        wav[37] = 'a';
        wav[38] = 't';
        wav[39] = 'a';
        writeIntLE(wav, 40, dataLen);

        System.arraycopy(pcmBytes, 0, wav, 44, dataLen);
        return wav;
    }

    private static void writeIntLE(byte[] buf, int offset, int value) {
        buf[offset] = (byte) (value & 0xFF);
        buf[offset + 1] = (byte) ((value >>> 8) & 0xFF);
        buf[offset + 2] = (byte) ((value >>> 16) & 0xFF);
        buf[offset + 3] = (byte) ((value >>> 24) & 0xFF);
    }

    private static void writeShortLE(byte[] buf, int offset, int value) {
        buf[offset] = (byte) (value & 0xFF);
        buf[offset + 1] = (byte) ((value >>> 8) & 0xFF);
    }

    private static byte[] buildMultipartBody(String boundary, byte[] wavBytes) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream(wavBytes.length + 1024);
        writeFormField(out, boundary, "model", WHISPER_MODEL);
        writeFormField(out, boundary, "language", WHISPER_LANGUAGE);
        writeFormField(out, boundary, "prompt", WHISPER_PROMPT);

        String fileHeader = "--" + boundary + "\r\n"
                + "Content-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\n"
                + "Content-Type: audio/wav\r\n\r\n";
        out.write(fileHeader.getBytes(StandardCharsets.UTF_8));
        out.write(wavBytes);
        out.write("\r\n".getBytes(StandardCharsets.UTF_8));

        String endMarker = "--" + boundary + "--\r\n";
        out.write(endMarker.getBytes(StandardCharsets.UTF_8));
        return out.toByteArray();
    }

    private static void writeFormField(
            ByteArrayOutputStream out,
            String boundary,
            String name,
            String value) throws IOException {
        String part = "--" + boundary + "\r\n"
                + "Content-Disposition: form-data; name=\"" + name + "\"\r\n\r\n"
                + value + "\r\n";
        out.write(part.getBytes(StandardCharsets.UTF_8));
    }

    private static String readBoundedUtf8(InputStream raw) throws IOException {
        if (raw == null) return "";
        try (InputStream in = new BufferedInputStream(raw);
             ByteArrayOutputStream out = new ByteArrayOutputStream(1024)) {
            byte[] buf = new byte[4096];
            int total = 0;
            int n;
            while ((n = in.read(buf)) > 0) {
                int toWrite = Math.min(n, MAX_RESPONSE_BYTES - total);
                if (toWrite > 0) {
                    out.write(buf, 0, toWrite);
                    total += toWrite;
                }
                if (total >= MAX_RESPONSE_BYTES) break;
            }
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private static String parseTranscript(String rawResponse) {
        if (rawResponse == null) return "";
        String trimmed = rawResponse.trim();
        if (trimmed.isEmpty()) return "";
        if (trimmed.startsWith("{")) {
            try {
                JSONObject obj = new JSONObject(trimmed);
                if (obj.has("text") && !obj.isNull("text")) {
                    return obj.optString("text", "").trim();
                }
            } catch (Exception ignored) {
                // Fall back to plain text below
            }
        }
        return trimmed;
    }

    private boolean isCurrentSession(long seq) {
        synchronized (stateLock) {
            return sessionSeq == seq && !cancelled;
        }
    }

    private void postAmplitude(long seq, Callback callback, float rmsDb) {
        if (callback == null) return;
        mainHandler.post(() -> {
            if (isCurrentSession(seq)) {
                callback.onAmplitude(rmsDb);
            }
        });
    }

    private void postTranscribing(long seq, Callback callback) {
        if (callback == null) return;
        mainHandler.post(() -> {
            if (isCurrentSession(seq)) {
                callback.onTranscribing();
            }
        });
    }

    private void postResult(long seq, Callback callback, String transcript) {
        if (callback == null) return;
        mainHandler.post(() -> {
            if (isCurrentSession(seq)) {
                callback.onResult(transcript != null ? transcript : "");
            }
        });
    }

    private void postFallback(long seq, Callback callback, String reason) {
        if (callback == null) return;
        mainHandler.post(() -> {
            if (isCurrentSession(seq)) {
                callback.onFallbackNeeded(reason != null ? reason : "Speaches unavailable");
            }
        });
    }

    private void postError(long seq, Callback callback, String message) {
        if (callback == null) return;
        mainHandler.post(() -> {
            if (isCurrentSession(seq)) {
                callback.onError(message != null ? message : "Voice capture error");
            }
        });
    }

    private void postFallbackDirect(Callback callback, String reason) {
        if (callback == null) return;
        mainHandler.post(() -> callback.onFallbackNeeded(reason));
    }

    private static void safeRelease(AudioRecord recorder) {
        if (recorder == null) return;
        try {
            if (recorder.getRecordingState() == AudioRecord.RECORDSTATE_RECORDING) {
                recorder.stop();
            }
        } catch (Throwable ignored) {
        }
        try {
            recorder.release();
        } catch (Throwable ignored) {
        }
    }

    private static void disconnectQuietly(HttpURLConnection conn) {
        if (conn == null) return;
        try {
            conn.disconnect();
        } catch (Throwable ignored) {
        }
    }
}
