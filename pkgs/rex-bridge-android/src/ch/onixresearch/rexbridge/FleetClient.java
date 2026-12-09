package ch.onixresearch.rexbridge;

import android.content.Context;
import android.util.Base64;
import android.util.Log;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

public final class FleetClient {
    private static final String TAG = "RexBridgeNet";
    private static final int CONNECT_TIMEOUT_MS = 3500;
    private static final int READ_TIMEOUT_MS = 6500;
    private static final int TRANSCRIBE_READ_TIMEOUT_MS = 25000;
    private static final int UPLOAD_READ_TIMEOUT_MS = 30000;
    private static final int SSE_READ_TIMEOUT_MS = 45000;
    private static final int MAX_BODY_BYTES = 1024 * 1024;

    private static final ExecutorService EXECUTOR = Executors.newCachedThreadPool();

    public interface SseListener {
        void onSnapshot(FleetModels.FleetSnapshot snapshot);
    }

    private FleetClient() {}

    public static void runAsync(Runnable task) {
        EXECUTOR.execute(task);
    }

    public static List<String> candidateUrls(Context ctx) {
        String active = BridgePrefs.getActiveUrl(ctx);
        String primary = BridgePrefs.getPrimaryUrl(ctx);
        String fallback = BridgePrefs.getFallbackUrl(ctx);
        List<String> urls = new ArrayList<>(3);
        if (active != null && !active.isEmpty()) {
            urls.add(active);
        }
        if (!urls.contains(primary)) {
            urls.add(primary);
        }
        if (!urls.contains(fallback)) {
            urls.add(fallback);
        }
        return urls;
    }

    private static String readStream(InputStream is) throws Exception {
        if (is == null) return "";
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int total = 0;
        int n;
        while ((n = is.read(buf)) != -1) {
            total += n;
            if (total > MAX_BODY_BYTES) break;
            out.write(buf, 0, n);
        }
        return out.toString(StandardCharsets.UTF_8.name());
    }

    private static FleetModels.ActionResult httpOnce(
            String baseUrl,
            String method,
            String path,
            String contentType,
            byte[] bodyBytes,
            int readTimeoutMs
    ) {
        HttpURLConnection conn = null;
        try {
            URL url = new URL(baseUrl + path);
            conn = (HttpURLConnection) url.openConnection();
            conn.setRequestMethod(method);
            conn.setConnectTimeout(CONNECT_TIMEOUT_MS);
            conn.setReadTimeout(readTimeoutMs);
            conn.setUseCaches(false);
            conn.setRequestProperty("Accept", "application/json");
            conn.setRequestProperty("X-Rex-Client", "rex-bridge");
            if ("POST".equals(method)) {
                conn.setRequestProperty("X-Rex-Cockpit", "1");
                conn.setRequestProperty("Origin", baseUrl);
                if (contentType != null) {
                    conn.setRequestProperty("Content-Type", contentType);
                }
                conn.setDoOutput(true);
                byte[] payload = bodyBytes != null ? bodyBytes : "{}".getBytes(StandardCharsets.UTF_8);
                conn.setFixedLengthStreamingMode(payload.length);
                try (OutputStream os = conn.getOutputStream()) {
                    os.write(payload);
                    os.flush();
                }
            }
            int code = conn.getResponseCode();
            InputStream stream = (code >= 200 && code < 400) ? conn.getInputStream() : conn.getErrorStream();
            String resp = readStream(stream);
            JSONObject parsed = null;
            try {
                if (!resp.trim().isEmpty()) {
                    parsed = new JSONObject(resp);
                }
            } catch (Exception ignored) {}
            boolean ok = code >= 200 && code < 300;
            if (ok && parsed != null && parsed.has("ok")) {
                ok = parsed.optBoolean("ok", true);
            }
            String msg = "";
            if (parsed != null) {
                msg = parsed.optString("error", parsed.optString("message", parsed.optString("text", "")));
            }
            if (msg.isEmpty()) {
                msg = ok ? "OK" : ("HTTP " + code);
            }
            return new FleetModels.ActionResult(ok, code, msg, parsed);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage() != null ? e.getMessage() : "network error", null);
        } finally {
            if (conn != null) conn.disconnect();
        }
    }

    private static FleetModels.ActionResult requestWithFailover(
            Context ctx,
            String method,
            String path,
            String contentType,
            byte[] bodyBytes,
            int readTimeoutMs
    ) {
        FleetModels.ActionResult last = new FleetModels.ActionResult(false, 0, "offline", null);
        for (String base : candidateUrls(ctx)) {
            FleetModels.ActionResult res = httpOnce(base, method, path, contentType, bodyBytes, readTimeoutMs);
            if (res.httpCode > 0 && res.httpCode < 500) {
                BridgePrefs.setActiveUrl(ctx, base);
                return res;
            }
            last = res;
        }
        return last;
    }

    public static FleetModels.ActionResult postJson(Context ctx, String path, JSONObject body) {
        byte[] bytes = (body != null ? body.toString() : "{}").getBytes(StandardCharsets.UTF_8);
        return requestWithFailover(ctx, "POST", path, "application/json; charset=utf-8", bytes, READ_TIMEOUT_MS);
    }

    public static FleetModels.FleetSnapshot fetchStatus(Context ctx) {
        for (String base : candidateUrls(ctx)) {
            FleetModels.ActionResult res = httpOnce(base, "GET", "/api/status", null, null, READ_TIMEOUT_MS);
            if (res.httpCode >= 200 && res.httpCode < 300 && res.json != null) {
                JSONObject merged = res.json;
                if (!merged.has("kiln")) {
                    FleetModels.ActionResult kRes = httpOnce(base, "GET", "/api/kiln", null, null, 3000);
                    if (kRes.httpCode >= 200 && kRes.httpCode < 300 && kRes.json != null) {
                        try {
                            merged.put("kiln", kRes.json);
                        } catch (Exception ignored) {}
                    }
                }
                String raw = merged.toString();
                FleetModels.FleetSnapshot snap = FleetModels.parseStatusJson(raw, base);
                if (snap != null) {
                    BridgePrefs.setActiveUrl(ctx, base);
                    BridgePrefs.saveLastStatusJson(ctx, raw);
                    return snap;
                }
            }
        }
        return null;
    }

    public static FleetModels.FleetSnapshot getCachedSnapshot(Context ctx) {
        String raw = BridgePrefs.getLastStatusJson(ctx);
        if (raw == null) return null;
        return FleetModels.parseStatusJson(raw, BridgePrefs.getActiveUrl(ctx));
    }

    public static boolean streamEventsOnce(Context ctx, SseListener listener, AtomicBoolean running) {
        for (String base : candidateUrls(ctx)) {
            if (!running.get()) return false;
            HttpURLConnection conn = null;
            try {
                URL url = new URL(base + "/api/events");
                conn = (HttpURLConnection) url.openConnection();
                conn.setRequestMethod("GET");
                conn.setConnectTimeout(CONNECT_TIMEOUT_MS);
                conn.setReadTimeout(SSE_READ_TIMEOUT_MS);
                conn.setRequestProperty("Accept", "text/event-stream");
                conn.setRequestProperty("Cache-Control", "no-cache");
                conn.setRequestProperty("X-Rex-Client", "rex-bridge");
                int code = conn.getResponseCode();
                if (code < 200 || code >= 300) {
                    continue;
                }
                BridgePrefs.setActiveUrl(ctx, base);
                try (BufferedReader reader = new BufferedReader(
                        new InputStreamReader(conn.getInputStream(), StandardCharsets.UTF_8))) {
                    String line;
                    StringBuilder dataBuf = new StringBuilder();
                    while (running.get() && (line = reader.readLine()) != null) {
                        if (line.startsWith("data:")) {
                            if (dataBuf.length() > 0) dataBuf.append('\n');
                            dataBuf.append(line.substring(5).trim());
                        } else if (line.isEmpty()) {
                            if (dataBuf.length() > 0) {
                                String payload = dataBuf.toString();
                                dataBuf.setLength(0);
                                FleetModels.FleetSnapshot snap = FleetModels.parseStatusJson(payload, base);
                                if (snap != null) {
                                    BridgePrefs.saveLastStatusJson(ctx, payload);
                                    listener.onSnapshot(snap);
                                }
                            }
                        }
                    }
                }
                return true;
            } catch (Exception e) {
                Log.d(TAG, "SSE disconnected on " + base + ": " + e.getMessage());
            } finally {
                if (conn != null) conn.disconnect();
            }
        }
        return false;
    }

    public static FleetModels.ActionResult sendApprove(Context ctx, String host, String sessionId) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("host", host);
            obj.put("session", sessionId);
            obj.put("action", "approve");
            obj.put("text", "y\r");
            return postJson(ctx, "/api/action/input", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult sendDeny(Context ctx, String host, String sessionId) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("host", host);
            obj.put("session", sessionId);
            obj.put("action", "deny");
            obj.put("text", "n\r");
            return postJson(ctx, "/api/action/input", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult sendInterrupt(Context ctx, String host, String sessionId) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("host", host);
            obj.put("session", sessionId);
            obj.put("action", "interrupt");
            obj.put("text", "\u0003");
            return postJson(ctx, "/api/action/input", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult fetchPeek(Context ctx, String host, String sessionId, int lines) {
        try {
            String q = "/api/peek?host=" + java.net.URLEncoder.encode(host, "UTF-8")
                    + "&session=" + java.net.URLEncoder.encode(sessionId, "UTF-8")
                    + "&lines=" + Math.max(10, Math.min(lines, 200));
            return requestWithFailover(ctx, "GET", q, null, null, READ_TIMEOUT_MS);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static String extractPeekText(JSONObject json) {
        if (json == null) return "";
        org.json.JSONArray lines = json.optJSONArray("lines");
        if (lines != null && lines.length() > 0) {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < lines.length(); i++) {
                if (i > 0) sb.append('\n');
                sb.append(lines.optString(i, ""));
            }
            return sb.toString();
        }
        String text = json.optString("text", "");
        if (!text.isEmpty()) return text;
        return json.optString("output", "");
    }

    public static FleetModels.ActionResult sendTextInput(Context ctx, String host, String sessionId, String text) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("host", host);
            obj.put("session", sessionId);
            obj.put("action", "text");
            obj.put("text", text);
            obj.put("enter", true);
            return postJson(ctx, "/api/action/input", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult sendRawKeys(Context ctx, String host, String sessionId, String raw) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("host", host);
            obj.put("session", sessionId);
            obj.put("action", "text");
            obj.put("text", raw);
            obj.put("enter", false);
            return postJson(ctx, "/api/action/input", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult sendEnter(Context ctx, String host, String sessionId) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("host", host);
            obj.put("session", sessionId);
            obj.put("action", "enter");
            return postJson(ctx, "/api/action/input", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult beamSession(Context ctx, String host, String sessionId) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("host", host);
            obj.put("session", sessionId);
            return postJson(ctx, "/api/action/beam", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult spawnSession(
            Context ctx, String host, String agent, String cwd, String label, String prompt) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("agent", agent);
            if (host != null && !host.isEmpty()) obj.put("host", host);
            if (cwd != null && !cwd.isEmpty()) obj.put("cwd", cwd);
            if (label != null && !label.isEmpty()) obj.put("label", label);
            if (prompt != null && !prompt.isEmpty()) obj.put("prompt", prompt);
            return postJson(ctx, "/api/action/spawn", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult answerKiln(Context ctx, String decisionId, String answer) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("decision_id", decisionId);
            obj.put("text", answer);
            obj.put("answer", answer);
            return postJson(ctx, "/api/action/kiln-answer", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult transcribeAudio(Context ctx, byte[] audioBytes) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("audio_base64", Base64.encodeToString(audioBytes, Base64.NO_WRAP));
            obj.put("filename", "voice.m4a");
            obj.put("content_type", "audio/mp4");
            byte[] jsonBytes = obj.toString().getBytes(StandardCharsets.UTF_8);
            FleetModels.ActionResult res = requestWithFailover(
                    ctx, "POST", "/api/action/transcribe",
                    "application/json; charset=utf-8", jsonBytes, TRANSCRIBE_READ_TIMEOUT_MS);
            if (!res.ok && (res.httpCode == 400 || res.httpCode == 415)) {
                return requestWithFailover(
                        ctx, "POST", "/api/action/transcribe",
                        "audio/mp4", audioBytes, TRANSCRIBE_READ_TIMEOUT_MS);
            }
            return res;
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult voiceDispatch(Context ctx, String text) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("text", text);
            return postJson(ctx, "/api/action/voice-dispatch", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult disownAll(Context ctx) {
        return postJson(ctx, "/api/action/disown-all", new JSONObject());
    }

    public static void disownAllAsync(Context ctx) {
        final Context appCtx = ctx.getApplicationContext();
        runAsync(new Runnable() {
            @Override
            public void run() {
                disownAll(appCtx);
            }
        });
    }

    public static FleetModels.ActionResult pullClipboard(Context ctx) {
        return requestWithFailover(ctx, "GET", "/api/clipboard", null, null, READ_TIMEOUT_MS);
    }

    public static FleetModels.ActionResult pushClipboard(Context ctx, String text) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("text", text);
            return postJson(ctx, "/api/clipboard", obj);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0, e.getMessage(), null);
        }
    }

    public static FleetModels.ActionResult uploadFile(
            Context ctx, String host, String sessionId, String filename, byte[] data) {
        if (data == null || data.length == 0) {
            return new FleetModels.ActionResult(false, 0, "Empty file", null);
        }
        try {
            JSONObject obj = new JSONObject();
            obj.put("host", host != null ? host : "local");
            obj.put("session", sessionId != null ? sessionId : "");
            obj.put("filename", (filename != null && !filename.trim().isEmpty())
                    ? filename.trim() : "upload.png");
            obj.put("data_base64", Base64.encodeToString(data, Base64.NO_WRAP));
            byte[] jsonBytes = obj.toString().getBytes(StandardCharsets.UTF_8);
            return requestWithFailover(
                    ctx,
                    "POST",
                    "/api/action/upload",
                    "application/json; charset=utf-8",
                    jsonBytes,
                    UPLOAD_READ_TIMEOUT_MS);
        } catch (Exception e) {
            return new FleetModels.ActionResult(false, 0,
                    e.getMessage() != null ? e.getMessage() : "upload failed", null);
        }
    }
}
