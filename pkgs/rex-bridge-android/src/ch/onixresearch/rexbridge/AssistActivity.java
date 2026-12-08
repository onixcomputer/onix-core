package ch.onixresearch.rexbridge;

import android.Manifest;
import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.media.MediaRecorder;
import android.os.Bundle;
import android.speech.RecognitionListener;
import android.speech.RecognizerIntent;
import android.speech.SpeechRecognizer;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.TextView;
import android.widget.Toast;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.util.ArrayList;
import java.util.Locale;

public final class AssistActivity extends Activity {
    private static final int REQ_RECORD_AUDIO = 201;

    private TextView tvBadge;
    private TextView tvStatus;
    private Button btnMic;
    private EditText etCommand;

    private MediaRecorder mediaRecorder;
    private File audioFile;
    private boolean isRecording = false;
    private long pressStartMs = 0L;

    private SpeechRecognizer speechRecognizer;
    private boolean isLocalSttListening = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_assist);

        tvBadge = findViewById(R.id.tv_assist_badge);
        tvStatus = findViewById(R.id.tv_assist_status);
        btnMic = findViewById(R.id.btn_mic);
        etCommand = findViewById(R.id.et_command);

        btnMic.setOnTouchListener(new View.OnTouchListener() {
            @Override
            public boolean onTouch(View v, MotionEvent event) {
                int action = event.getActionMasked();
                if (action == MotionEvent.ACTION_DOWN) {
                    pressStartMs = System.currentTimeMillis();
                    if (!isRecording && !isLocalSttListening) {
                        startVoiceCapture();
                    } else if (isRecording) {
                        stopAndTranscribe();
                    } else if (isLocalSttListening) {
                        stopLocalStt();
                    }
                    return true;
                } else if (action == MotionEvent.ACTION_UP) {
                    long heldMs = System.currentTimeMillis() - pressStartMs;
                    if (isRecording && heldMs >= 450L) {
                        stopAndTranscribe();
                    }
                    return true;
                }
                return false;
            }
        });

        etCommand.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_SEND
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    dispatchTextFromInput();
                    return true;
                }
                return false;
            }
        });

        findViewById(R.id.btn_send_cmd).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                dispatchTextFromInput();
            }
        });

        findViewById(R.id.chip_approve_top).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                approveTopBlocked();
            }
        });

        findViewById(R.id.chip_next_blocked).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                openNextBlocked();
            }
        });

        findViewById(R.id.chip_beam_desk).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                beamTopAttention();
            }
        });

        findViewById(R.id.chip_pull_clip).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                pullClipboard();
            }
        });

        findViewById(R.id.chip_push_clip).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                pushClipboard();
            }
        });

        findViewById(R.id.chip_disown_desk).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                setStatus("DISOWN", "Disowning desktop tiles…");
                FleetClient.runAsync(new Runnable() {
                    @Override
                    public void run() {
                        final FleetModels.ActionResult res = FleetClient.disownAll(AssistActivity.this);
                        runOnUiThread(new Runnable() {
                            @Override
                            public void run() {
                                setStatus(res.ok ? "DONE" : "ERR",
                                        res.ok ? "Desktop tiles disowned" : ("Disown failed: " + res.message));
                            }
                        });
                    }
                });
            }
        });

        // Pre-warm live fleet status in background
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(AssistActivity.this);
                if (snap != null) {
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            if (!isRecording && !isLocalSttListening) {
                                int blocked = snap.blockedCount();
                                tvBadge.setText(blocked > 0 ? (blocked + " BLOCKED") : "ONLINE");
                                tvBadge.setTextColor(blocked > 0 ? 0xFFD29922 : 0xFF3FB950);
                            }
                        }
                    });
                }
            }
        });
    }

    private void startVoiceCapture() {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[] { Manifest.permission.RECORD_AUDIO }, REQ_RECORD_AUDIO);
            setStatus("PERM", "Grant microphone permission, then tap mic again.");
            return;
        }
        try {
            audioFile = new File(getCacheDir(), "rex_voice_" + System.currentTimeMillis() + ".m4a");
            mediaRecorder = new MediaRecorder(this);
            mediaRecorder.setAudioSource(MediaRecorder.AudioSource.MIC);
            mediaRecorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4);
            mediaRecorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC);
            mediaRecorder.setAudioSamplingRate(16000);
            mediaRecorder.setAudioChannels(1);
            mediaRecorder.setAudioEncodingBitRate(32000);
            mediaRecorder.setOutputFile(audioFile.getAbsolutePath());
            mediaRecorder.prepare();
            mediaRecorder.start();

            isRecording = true;
            btnMic.setText("⏹  LISTENING… TAP OR RELEASE TO SEND");
            btnMic.setTextColor(0xFFF85149);
            setStatus("REC", "Recording voice command (M4A → Fleet STT)…");
        } catch (Exception e) {
            releaseRecorder();
            if (SpeechRecognizer.isRecognitionAvailable(this)) {
                startLocalSttFallback();
            } else {
                setStatus("ERR", "Mic error: " + e.getMessage());
            }
        }
    }

    private void stopAndTranscribe() {
        isRecording = false;
        btnMic.setText("⏳  TRANSCRIBING…");
        btnMic.setTextColor(0xFFD29922);
        try {
            if (mediaRecorder != null) {
                mediaRecorder.stop();
            }
        } catch (Exception ignored) {
            // Very short press
        } finally {
            releaseRecorder();
        }

        final File recorded = audioFile;
        if (recorded == null || !recorded.exists() || recorded.length() < 256) {
            resetMicButton();
            setStatus("SHORT", "Recording too short — hold or tap, speak, then tap again.");
            if (recorded != null) recorded.delete();
            return;
        }

        setStatus("STT", "Transcribing via fleet Whisper…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                byte[] bytes = readFileBytes(recorded);
                recorded.delete();
                if (bytes == null || bytes.length == 0) {
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            resetMicButton();
                            setStatus("ERR", "Failed to read recorded audio.");
                        }
                    });
                    return;
                }

                final FleetModels.ActionResult sttRes = FleetClient.transcribeAudio(AssistActivity.this, bytes);
                final String transcript = (sttRes.ok && sttRes.json != null)
                        ? sttRes.json.optString("text", "").trim()
                        : "";

                if (!transcript.isEmpty()) {
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            etCommand.setText(transcript);
                            setStatus("DISPATCH", "Heard: \"" + transcript + "\"");
                        }
                    });
                    final FleetModels.ActionResult disp = FleetClient.voiceDispatch(AssistActivity.this, transcript);
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            resetMicButton();
                            if (disp.ok) {
                                setStatus("OK", "Dispatched: " + disp.message);
                            } else {
                                setStatus("ERR", "Dispatch failed: " + disp.message);
                            }
                        }
                    });
                } else {
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            resetMicButton();
                            if (SpeechRecognizer.isRecognitionAvailable(AssistActivity.this)) {
                                setStatus("LOCAL STT", "Fleet STT unavailable (" + sttRes.message + "); switching to on-device STT…");
                                startLocalSttFallback();
                            } else {
                                setStatus("ERR", "Transcribe failed: " + sttRes.message);
                            }
                        }
                    });
                }
            }
        });
    }

    private void startLocalSttFallback() {
        try {
            if (speechRecognizer == null) {
                speechRecognizer = SpeechRecognizer.createSpeechRecognizer(this);
                speechRecognizer.setRecognitionListener(new RecognitionListener() {
                    @Override public void onReadyForSpeech(Bundle params) {
                        setStatus("LOCAL", "On-device mic listening…");
                    }
                    @Override public void onBeginningOfSpeech() {}
                    @Override public void onRmsChanged(float rmsdB) {}
                    @Override public void onBufferReceived(byte[] buffer) {}
                    @Override public void onEndOfSpeech() {
                        isLocalSttListening = false;
                        resetMicButton();
                    }
                    @Override public void onError(int error) {
                        isLocalSttListening = false;
                        resetMicButton();
                        setStatus("ERR", "Local STT error (" + error + ")");
                    }
                    @Override public void onResults(Bundle results) {
                        isLocalSttListening = false;
                        resetMicButton();
                        ArrayList<String> matches = results != null
                                ? results.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION) : null;
                        if (matches != null && !matches.isEmpty()) {
                            String text = matches.get(0).trim();
                            etCommand.setText(text);
                            dispatchText(text);
                        } else {
                            setStatus("IDLE", "No speech recognized.");
                        }
                    }
                    @Override public void onPartialResults(Bundle partialResults) {}
                    @Override public void onEvent(int eventType, Bundle params) {}
                });
            }
            Intent intent = new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
            intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
            intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault());
            isLocalSttListening = true;
            btnMic.setText("⏹  LISTENING (ON-DEVICE)…");
            btnMic.setTextColor(0xFFF85149);
            speechRecognizer.startListening(intent);
        } catch (Exception e) {
            isLocalSttListening = false;
            resetMicButton();
            setStatus("ERR", "Local STT unavailable: " + e.getMessage());
        }
    }

    private void stopLocalStt() {
        isLocalSttListening = false;
        resetMicButton();
        if (speechRecognizer != null) {
            try {
                speechRecognizer.stopListening();
            } catch (Exception ignored) {}
        }
    }

    private void dispatchTextFromInput() {
        String text = etCommand.getText().toString().trim();
        if (text.isEmpty()) {
            setStatus("IDLE", "Enter a command first.");
            return;
        }
        dispatchText(text);
    }

    private void dispatchText(final String text) {
        setStatus("SEND", "Dispatching: \"" + text + "\"…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.voiceDispatch(AssistActivity.this, text);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (res.ok) {
                            etCommand.setText("");
                            setStatus("OK", res.message);
                        } else {
                            setStatus("ERR", res.message);
                        }
                    }
                });
            }
        });
    }

    private void approveTopBlocked() {
        setStatus("APPROVE", "Approving top blocked session…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(AssistActivity.this);
                if (snap == null) snap = FleetClient.getCachedSnapshot(AssistActivity.this);
                final FleetModels.SessionInfo top = snap != null ? snap.topBlockedOnly() : null;
                if (top == null) {
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            setStatus("IDLE", "No blocked sessions to approve.");
                        }
                    });
                    return;
                }
                final FleetModels.ActionResult res = FleetClient.sendApprove(AssistActivity.this, top.host, top.id);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        setStatus(res.ok ? "APPROVED" : "ERR",
                                res.ok ? ("Sent y to " + top.displayTitle() + " (" + top.host + ")")
                                       : ("Approve failed: " + res.message));
                    }
                });
            }
        });
    }

    private void openNextBlocked() {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(AssistActivity.this);
                if (snap == null) snap = FleetClient.getCachedSnapshot(AssistActivity.this);
                final FleetModels.SessionInfo top = snap != null ? snap.topAttentionSession() : null;
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        ChompyLauncher.openSession(AssistActivity.this, top);
                        finish();
                    }
                });
            }
        });
    }

    private void beamTopAttention() {
        setStatus("BEAM", "Beaming top session to desktop…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(AssistActivity.this);
                if (snap == null) snap = FleetClient.getCachedSnapshot(AssistActivity.this);
                final FleetModels.SessionInfo top = snap != null ? snap.topAttentionSession() : null;
                if (top == null) {
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            setStatus("IDLE", "No active sessions to beam.");
                        }
                    });
                    return;
                }
                final FleetModels.ActionResult res = FleetClient.beamSession(AssistActivity.this, top.host, top.id);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        setStatus(res.ok ? "BEAMED" : "ERR",
                                res.ok ? ("Beamed " + top.displayTitle() + " → Desk")
                                       : ("Beam failed: " + res.message));
                    }
                });
            }
        });
    }

    private void pullClipboard() {
        setStatus("CLIP", "Pulling fleet clipboard…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.pullClipboard(AssistActivity.this);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (res.ok && res.json != null) {
                            String text = res.json.optString("text", "");
                            if (!text.isEmpty()) {
                                ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                                if (cm != null) {
                                    cm.setPrimaryClip(ClipData.newPlainText("Rex Fleet", text));
                                }
                                setStatus("CLIP", "Pulled " + text.length() + " chars into Pixel clipboard.");
                            } else {
                                setStatus("CLIP", "Fleet clipboard is empty.");
                            }
                        } else {
                            setStatus("ERR", "Pull clip failed: " + res.message);
                        }
                    }
                });
            }
        });
    }

    private void pushClipboard() {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm == null || !cm.hasPrimaryClip() || cm.getPrimaryClip() == null || cm.getPrimaryClip().getItemCount() == 0) {
            setStatus("CLIP", "Pixel clipboard is empty.");
            return;
        }
        CharSequence seq = cm.getPrimaryClip().getItemAt(0).coerceToText(this);
        final String text = seq != null ? seq.toString() : "";
        if (text.isEmpty()) {
            setStatus("CLIP", "Pixel clipboard is empty.");
            return;
        }
        setStatus("CLIP", "Pushing clipboard to fleet…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.pushClipboard(AssistActivity.this, text);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        setStatus(res.ok ? "CLIP" : "ERR",
                                res.ok ? ("Pushed " + text.length() + " chars to fleet.")
                                       : ("Push clip failed: " + res.message));
                    }
                });
            }
        });
    }

    private void resetMicButton() {
        btnMic.setText("🎤  TAP TO SPEAK (FLEET STT)");
        btnMic.setTextColor(0xFF58A6FF);
    }

    private void setStatus(String badge, String msg) {
        tvBadge.setText(badge);
        tvStatus.setText(msg);
    }

    private void releaseRecorder() {
        if (mediaRecorder != null) {
            try {
                mediaRecorder.release();
            } catch (Exception ignored) {}
            mediaRecorder = null;
        }
    }

    private static byte[] readFileBytes(File file) {
        try (FileInputStream fis = new FileInputStream(file);
             ByteArrayOutputStream bos = new ByteArrayOutputStream()) {
            byte[] buf = new byte[4096];
            int n;
            while ((n = fis.read(buf)) != -1) {
                bos.write(buf, 0, n);
            }
            return bos.toByteArray();
        } catch (Exception e) {
            return null;
        }
    }

    @Override
    protected void onDestroy() {
        releaseRecorder();
        if (speechRecognizer != null) {
            try {
                speechRecognizer.destroy();
            } catch (Exception ignored) {}
            speechRecognizer = null;
        }
        super.onDestroy();
    }
}
