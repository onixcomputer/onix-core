package ch.onixresearch.rexbridge;

import android.util.Base64;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Locale;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.ThreadFactory;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

import javax.net.ssl.SNIHostName;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;

/**
 * Direct zero-dependency RFC 6455 TLS WebSocket client for Rex:
 * - Control channel: wss://<host>:7443/api/control (rex.control.v1)
 * - Data channel:    wss://<host>:7443/api/data    (rex.data.terminal.v1)
 *
 * Performs the complete binary HELLO/WELCOME handshake, buffers and delivers the
 * native GHOSTSNP\x01\x00 binary snapshot straight to libghostty-vt, parses rex1 APC
 * metadata envelopes and Rex control events (status, title, pwd, OSC 52 clipboard),
 * and streams live VT bytes with sub-10ms latency.
 */
public final class RexSocketClient {
    private static final String TAG = "RexSocketClient";
    private static final int REX_PORT = 7443;
    private static final int API_REVISION = 37;
    private static final int MAX_CLIPBOARD_BYTES = 256 * 1024;
    private static final byte[] GHOSTSNP_MAGIC = new byte[] {
            'G', 'H', 'O', 'S', 'T', 'S', 'N', 'P', 0x01, 0x00
    };
    private static final int TLV_TAG_FINISH = 6;
    private static final long PING_INTERVAL_MS = 15_000L;

    private static final ScheduledExecutorService PING_SCHEDULER =
            Executors.newSingleThreadScheduledExecutor(new ThreadFactory() {
                @Override
                public Thread newThread(Runnable r) {
                    Thread t = new Thread(r, "RexWsPing");
                    t.setDaemon(true);
                    return t;
                }
            });

    public interface Callback {
        void onConnected(String blockId);
        void onSnapshot(byte[] snapshotBytes, int len);
        void onVtBytes(byte[] vtBytes, int offset, int len);
        void onDisconnected(String reason);
        default void onMetadata(String status, String title, String pwd) {}
        default void onClipboardWritten(String text) {}
    }

    private final String fqdn;
    private final String sessionId;
    private volatile String blockId;
    private final Callback callback;

    private final Object upgradeLock = new Object();
    private final AtomicBoolean closed = new AtomicBoolean(false);
    private final AtomicBoolean disconnectNotified = new AtomicBoolean(false);
    private final AtomicInteger nextReqId = new AtomicInteger(0);
    private final ConcurrentHashMap<String, PendingCall> pending = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<String, String> programStatuses = new ConcurrentHashMap<>();

    private volatile boolean observeOnly = false;
    private volatile boolean connected = false;
    private volatile long lastRttMs = 0L;
    private volatile long lastPingSentNs = 0L;
    private volatile ScheduledFuture<?> pingFuture;

    private volatile long dataNonce = 0L;
    private volatile SimpleWebSocket controlWs;
    private volatile SimpleWebSocket dataWs;
    private volatile Thread controlReader;
    private volatile Thread dataReader;

    private static final class PendingCall {
        final CountDownLatch latch = new CountDownLatch(1);
        JSONObject payload;
        String error;
    }

    public RexSocketClient(String hostName, String activeBaseUrl, String sessionId, String blockId, Callback callback) {
        this.fqdn = resolveTailscaleFqdn(hostName, activeBaseUrl);
        this.sessionId = sessionId != null ? sessionId : "";
        this.blockId = blockId != null ? blockId : "";
        this.callback = callback;
    }

    public static String resolveTailscaleFqdn(String hostName, String activeBaseUrl) {
        String raw = hostName == null ? "" : hostName.trim().toLowerCase(Locale.US);
        if (raw.contains(".ts.net")) return raw;
        if (raw.endsWith(".local")) raw = raw.substring(0, raw.length() - ".local".length());
        if (raw.isEmpty() || "local".equals(raw)) {
            if (activeBaseUrl != null && !activeBaseUrl.isEmpty()) {
                try {
                    String h = java.net.URI.create(activeBaseUrl).getHost();
                    if (h != null && !h.isEmpty()) return h;
                } catch (Exception ignored) {}
            }
            return "britton-desktop.bison-tailor.ts.net";
        }
        switch (raw) {
            case "bd":
            case "britton-desktop":
                return "britton-desktop.bison-tailor.ts.net";
            case "a3":
            case "aspen3":
            case "aspen3-1":
                return "aspen3-1.bison-tailor.ts.net";
            case "a1":
            case "aspen1":
                return "aspen1.bison-tailor.ts.net";
            case "a2":
            case "aspen2":
                return "aspen2.bison-tailor.ts.net";
            case "air":
            case "britton-air":
            case "brittonrs-macbook-air":
                return "brittonrs-macbook-air.bison-tailor.ts.net";
            case "if":
            case "instantfill-vm":
                return "instantfill-vm.bison-tailor.ts.net";
            default:
                return raw + ".bison-tailor.ts.net";
        }
    }

    public boolean isObserveOnly() {
        return observeOnly;
    }

    public long getLastRttMs() {
        return lastRttMs;
    }

    public void connectAsync(final int initCols, final int initRows, final int cellW, final int cellH) {
        connectAsync(initCols, initRows, cellW, cellH, false);
    }

    public void connectAsync(final int initCols, final int initRows, final int cellW, final int cellH,
                             final boolean observeOnly) {
        this.observeOnly = observeOnly;
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                try {
                    connectBlocking(initCols, initRows, cellW, cellH, observeOnly);
                } catch (Exception e) {
                    Log.w(TAG, "Direct Rex WS connect failed (" + fqdn + "): " + e.getMessage());
                    if (!closed.get()) {
                        notifyDisconnectedOnce(e.getMessage() != null ? e.getMessage() : "connect failed");
                    }
                    close();
                }
            }
        });
    }

    public boolean upgradeToInteractive(int cols, int rows, int cellW, int cellH) {
        synchronized (upgradeLock) {
            if (closed.get() || !connected || controlWs == null || blockId == null || blockId.isEmpty()) {
                return false;
            }
            if (!observeOnly) {
                if (cols >= 20 && rows >= 6) {
                    sendResize(cols, rows, cellW, cellH);
                }
                return true;
            }
            if (!sendOwnBlockTake()) {
                return false;
            }
            observeOnly = false;
            if (cols >= 20 && rows >= 6) {
                sendResize(cols, rows, cellW, cellH);
            }
            return true;
        }
    }

    private boolean sendOwnBlockTake() {
        String curBlock = blockId;
        if (closed.get() || controlWs == null || curBlock == null || curBlock.isEmpty()) {
            return false;
        }
        try {
            JSONObject ownPayload = new JSONObject();
            ownPayload.put("session_id", sessionId);
            JSONArray bids = new JSONArray();
            bids.put(curBlock);
            ownPayload.put("block_ids", bids);
            ownPayload.put("mode", "take");
            callControl("session.own_block", ownPayload, 3000);
            return true;
        } catch (Exception e) {
            String msg = e.getMessage() != null ? e.getMessage().toLowerCase(Locale.US) : "";
            Log.d(TAG, "session.own_block ignored: " + e.getMessage());
            if (closed.get() || controlWs == null || msg.contains("timeout") || msg.contains("closed")) {
                return false;
            }
            return true;
        }
    }

    private void connectBlocking(int initCols, int initRows, int cellW, int cellH, boolean observe) throws Exception {
        if (closed.get()) return;

        SimpleWebSocket cws = SimpleWebSocket.connect(fqdn, REX_PORT, "/api/control", "rex.control.v1", 5000);
        controlWs = cws;
        if (closed.get()) {
            cws.closeQuietly();
            return;
        }

        // 1. Send control HELLO
        JSONObject clientInfo = new JSONObject();
        clientInfo.put("kind", "app");
        clientInfo.put("platform", "other");
        clientInfo.put("name", "rex-bridge-android");
        clientInfo.put("version", "1.0.0");

        JSONObject hello = new JSONObject();
        hello.put("type", "hello");
        hello.put("api_revision", API_REVISION);
        hello.put("api_min_revision", 1);
        hello.put("client", clientInfo);
        cws.sendText(hello.toString());

        // 2. Read WELCOME
        SimpleWebSocket.Frame welcomeFrame = cws.readFrame();
        if (welcomeFrame == null || welcomeFrame.opcode != 1) {
            throw new IOException("expected text welcome on /api/control");
        }
        JSONObject welcome = new JSONObject(new String(welcomeFrame.data, StandardCharsets.UTF_8));
        if (!"welcome".equals(welcome.optString("type"))) {
            throw new IOException("unexpected control hello reply: " + welcome.optString("type"));
        }

        // Start background control reader
        Thread cr = new Thread(new Runnable() {
            @Override
            public void run() {
                readControlLoop();
            }
        }, "RexControlReader");
        cr.setDaemon(true);
        controlReader = cr;
        cr.start();

        // 3. session.attach
        JSONObject attachPayload = new JSONObject();
        attachPayload.put("session_id", sessionId);
        JSONObject attachRes = callControl("session.attach", attachPayload, 5000);

        // Resolve live block_id if missing
        if (blockId == null || blockId.isEmpty()) {
            blockId = findFirstBlockId(attachRes);
        }
        if (blockId == null || blockId.isEmpty()) {
            throw new IOException("session has no terminal block");
        }

        // 4. session.own_block (take ownership so mobile resize applies immediately; skipped in observe-only mode)
        if (!observe) {
            sendOwnBlockTake();
        }

        // 5. data.connect -> ticket
        JSONObject dcPayload = new JSONObject();
        dcPayload.put("session_id", sessionId);
        dcPayload.put("block_id", blockId);
        dcPayload.put("data_ref_id", "terminal");
        dcPayload.put("subprotocol", "rex.data.terminal.v1");
        JSONObject dcRes = callControl("data.connect", dcPayload, 5000);
        String ticket = dcRes.optString("ticket", "");
        if (ticket.isEmpty()) {
            throw new IOException("data.connect returned empty ticket");
        }

        // 6. Open /api/data WebSocket and perform binary HELLO/WELCOME handshake
        SimpleWebSocket dws = SimpleWebSocket.connect(fqdn, REX_PORT, "/api/data", "rex.data.terminal.v1", 5000);
        dataWs = dws;
        if (closed.get()) {
            dws.closeQuietly();
            return;
        }

        byte[] rawTicket = Base64.decode(ticket, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP);
        if (rawTicket.length != 16) {
            throw new IOException("unexpected data ticket len: " + rawTicket.length);
        }
        byte[] dataHello = new byte[17];
        dataHello[0] = 0x01;
        System.arraycopy(rawTicket, 0, dataHello, 1, 16);
        dws.sendBinary(dataHello);

        SimpleWebSocket.Frame dw = dws.readFrame();
        if (dw == null || dw.opcode != 2 || dw.data.length != 32 || (dw.data[0] & 0xFF) != 0x81) {
            throw new IOException("invalid /api/data WELCOME frame");
        }

        // Bytes 24..32 carry the little-endian 64-bit nonce authenticating rex1 APC metadata envelopes
        long nonce = 0L;
        for (int i = 0; i < 8; i++) {
            nonce |= ((long) (dw.data[24 + i] & 0xFF)) << (i * 8);
        }
        dataNonce = nonce;

        if (closed.get()) {
            dws.closeQuietly();
            return;
        }

        connected = true;
        startPingTask();
        callback.onConnected(blockId);

        // Start live data reader thread (GHOSTSNP snapshot + live VT bytes + rex1 APC metadata)
        Thread dr = new Thread(new Runnable() {
            @Override
            public void run() {
                readDataLoop();
            }
        }, "RexDataReader");
        dr.setDaemon(true);
        dataReader = dr;
        dr.start();

        // Send initial terminal resize so desktop PTY matches mobile geometry (skipped in observe-only mode)
        if (!observe && !observeOnly && initCols >= 20 && initRows >= 6) {
            sendResize(initCols, initRows, cellW, cellH);
        }
    }

    private void startPingTask() {
        stopPingTask();
        if (closed.get()) return;
        pingFuture = PING_SCHEDULER.scheduleWithFixedDelay(new Runnable() {
            @Override
            public void run() {
                SimpleWebSocket ws = controlWs;
                if (closed.get() || ws == null) {
                    stopPingTask();
                    return;
                }
                try {
                    long nowNs = System.nanoTime();
                    lastPingSentNs = nowNs;
                    byte[] payload = new byte[8];
                    for (int i = 0; i < 8; i++) {
                        payload[i] = (byte) ((nowNs >>> ((7 - i) * 8)) & 0xFF);
                    }
                    ws.sendPing(payload);
                } catch (Exception e) {
                    Log.d(TAG, "Control ping failed: " + e.getMessage());
                }
            }
        }, PING_INTERVAL_MS, PING_INTERVAL_MS, TimeUnit.MILLISECONDS);
    }

    private void stopPingTask() {
        ScheduledFuture<?> f = pingFuture;
        pingFuture = null;
        if (f != null) {
            f.cancel(false);
        }
    }

    private void handlePong(byte[] data) {
        if (data == null || data.length != 8) return;
        long sentNs = 0L;
        for (int i = 0; i < 8; i++) {
            sentNs = (sentNs << 8) | (data[i] & 0xFFL);
        }
        if (sentNs != 0L && sentNs == lastPingSentNs) {
            recordRttNs(System.nanoTime() - sentNs);
        }
    }

    private void recordRttNs(long elapsedNs) {
        if (elapsedNs < 0L) return;
        long ms = elapsedNs / 1_000_000L;
        if (ms < 60_000L) {
            lastRttMs = ms;
        }
    }

    private void readControlLoop() {
        try {
            SimpleWebSocket ws = controlWs;
            while (!closed.get() && ws != null) {
                SimpleWebSocket.Frame f = ws.readFrame();
                if (f == null || f.opcode == 8) break;
                if (f.opcode == 9) {
                    ws.sendPong(f.data);
                    continue;
                }
                if (f.opcode == 10) {
                    handlePong(f.data);
                    continue;
                }
                if (f.opcode != 1) continue;
                JSONObject obj = new JSONObject(new String(f.data, StandardCharsets.UTF_8));
                String type = obj.optString("type", "");
                if ("response".equals(type)) {
                    String id = obj.optString("id", "");
                    PendingCall pc = pending.remove(id);
                    if (pc != null) {
                        JSONObject err = obj.optJSONObject("error");
                        if (err != null) {
                            pc.error = err.optString("message", err.optString("code", "rpc error"));
                        } else {
                            pc.payload = obj.optJSONObject("payload");
                            if (pc.payload == null) pc.payload = new JSONObject();
                        }
                        pc.latch.countDown();
                    }
                } else if ("event".equals(type)) {
                    handleControlEvent(obj);
                }
            }
        } catch (Exception e) {
            Log.d(TAG, "Control loop ended: " + e.getMessage());
        } finally {
            connected = false;
            stopPingTask();
            for (PendingCall pc : pending.values()) {
                pc.error = "closed";
                pc.latch.countDown();
            }
            pending.clear();
            if (!closed.get()) {
                SimpleWebSocket dws = dataWs;
                if (dws != null) dws.closeQuietly();
                notifyDisconnectedOnce("control closed");
            }
        }
    }

    private void handleControlEvent(JSONObject obj) {
        try {
            JSONObject payload = obj.optJSONObject("payload");
            String evSessionId = obj.optString("session_id", "");
            if (evSessionId.isEmpty() && payload != null) {
                evSessionId = payload.optString("session_id", "");
            }
            if (!evSessionId.isEmpty() && !sessionId.isEmpty() && !sessionId.equals(evSessionId)) {
                return;
            }

            String evName = optFirstNonEmpty(obj, "name", "event");
            JSONObject body = payload != null ? payload : obj;

            if ("block_event".equals(evName) && payload != null) {
                String evBlockId = payload.optString("block_id", "");
                String curBlock = blockId;
                if (!evBlockId.isEmpty() && curBlock != null && !curBlock.isEmpty() && !curBlock.equals(evBlockId)) {
                    return;
                }
                evName = optFirstNonEmpty(payload, "name", "event");
                JSONObject inner = payload.optJSONObject("payload");
                body = inner != null ? inner : payload;
            }

            dispatchEventPayload(evName, body);
        } catch (Exception e) {
            Log.d(TAG, "Ignored control event parse error: " + e.getMessage());
        }
    }

    private void handleApcMetadata(JSONObject obj) {
        if (obj == null) return;
        try {
            String evName = optFirstNonEmpty(obj, "type", "event", "name", "kind");
            JSONObject inner = obj.optJSONObject("payload");
            JSONObject body = inner != null ? inner : obj;
            dispatchEventPayload(evName, body);
        } catch (Exception e) {
            Log.d(TAG, "Ignored APC metadata parse error: " + e.getMessage());
        }
    }

    private void dispatchEventPayload(String evName, JSONObject body) {
        if (body == null) return;
        String name = evName != null ? evName.trim().toLowerCase(Locale.US) : "";

        switch (name) {
            case "clipboard_written":
                handleClipboardEvent(body);
                return;
            case "title_changed": {
                String title = optFirstNonEmpty(body, "title");
                if (title != null) {
                    callback.onMetadata(null, title, null);
                }
                return;
            }
            case "program_status_changed":
            case "program_status":
                handleProgramStatusEvent(body);
                return;
            case "program_status_removed":
                handleProgramStatusRemoved(body);
                return;
            case "pwd_changed":
            case "cwd_changed":
            case "pwd":
            case "cwd": {
                String pwd = optFirstNonEmpty(body, "pwd", "cwd", "working_directory", "directory", "path");
                if (pwd != null) {
                    callback.onMetadata(null, null, pwd);
                }
                return;
            }
            default:
                break;
        }

        // Generic metadata / clipboard envelope fallback (e.g. direct rex1 APC JSON objects)
        if (body.has("clipboard_written")) {
            Object cw = body.opt("clipboard_written");
            if (cw instanceof JSONObject) {
                handleClipboardEvent((JSONObject) cw);
            } else if (cw instanceof String && !((String) cw).isEmpty()) {
                callback.onClipboardWritten((String) cw);
            }
        }

        String rawStatus = extractStatusString(body);
        String normStatus = normalizeStatus(rawStatus);
        String title = optFirstNonEmpty(body, "title");
        String pwd = optFirstNonEmpty(body, "pwd", "cwd", "working_directory", "directory");
        if (normStatus != null || title != null || pwd != null) {
            callback.onMetadata(normStatus, title, pwd);
        }
    }

    private void handleClipboardEvent(JSONObject body) {
        if (body == null) return;
        String inlineText = "";
        if (body.has("text") && !body.isNull("text")) {
            inlineText = body.optString("text", "");
        }
        if (inlineText.isEmpty() && body.has("data") && !body.isNull("data")) {
            inlineText = body.optString("data", "");
        }

        long copyId = body.optLong("id", 0L);
        long declaredBytes = (body.has("bytes") && !body.isNull("bytes")) ? body.optLong("bytes", -1L) : -1L;
        if (declaredBytes == 0L) return;

        boolean inlineComplete = !inlineText.isEmpty()
                && (declaredBytes < 0L || declaredBytes == inlineText.getBytes(StandardCharsets.UTF_8).length);
        if (inlineComplete) {
            callback.onClipboardWritten(inlineText);
            return;
        }

        final String fallbackInline = inlineText;
        if (copyId > 0L || declaredBytes > 0L) {
            fetchFullClipboardAsync(copyId, fallbackInline);
        } else if (!fallbackInline.isEmpty()) {
            callback.onClipboardWritten(fallbackInline);
        }
    }

    private void fetchFullClipboardAsync(final long copyId, final String fallbackInline) {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                String curBlock = blockId;
                if (closed.get() || controlWs == null || curBlock == null || curBlock.isEmpty()) {
                    if (fallbackInline != null && !fallbackInline.isEmpty()) {
                        callback.onClipboardWritten(fallbackInline);
                    }
                    return;
                }
                try {
                    long offset = 0L;
                    long activeId = copyId;
                    StringBuilder sb = new StringBuilder();
                    while (!closed.get() && sb.length() < MAX_CLIPBOARD_BYTES) {
                        JSONObject args = new JSONObject();
                        if (activeId > 0L) args.put("id", activeId);
                        args.put("offset", offset);
                        args.put("max_bytes", 49152);

                        JSONObject payload = new JSONObject();
                        payload.put("session_id", sessionId);
                        payload.put("block_id", curBlock);
                        payload.put("args", args);

                        JSONObject resp = callControl("com.superlogical.terminal.clipboard_read", payload, 4000);
                        if (resp == null) break;
                        long respId = resp.optLong("id", activeId);
                        if (respId > 0L) activeId = respId;
                        String chunk = resp.optString("data", "");
                        if (chunk.isEmpty()) break;
                        sb.append(chunk);
                        offset += chunk.getBytes(StandardCharsets.UTF_8).length;
                        if (resp.optBoolean("eof", true)) break;
                    }
                    String result = sb.toString();
                    if (!result.isEmpty()) {
                        callback.onClipboardWritten(result);
                    } else if (fallbackInline != null && !fallbackInline.isEmpty()) {
                        callback.onClipboardWritten(fallbackInline);
                    }
                } catch (Exception e) {
                    Log.d(TAG, "clipboard_read fallback: " + e.getMessage());
                    if (fallbackInline != null && !fallbackInline.isEmpty()) {
                        callback.onClipboardWritten(fallbackInline);
                    }
                }
            }
        });
    }

    private void handleProgramStatusEvent(JSONObject body) {
        String recId = body.optString("id", "default");
        JSONObject rec = body.optJSONObject("record");
        String rawState = rec != null
                ? optFirstNonEmpty(rec, "state", "status")
                : extractStatusString(body);
        String norm = normalizeStatus(rawState);
        String pwd = optFirstNonEmpty(body, "pwd", "cwd", "working_directory", "directory");
        if (pwd == null && rec != null) {
            pwd = optFirstNonEmpty(rec, "pwd", "cwd", "working_directory", "directory");
        }
        String title = (rec == null) ? optFirstNonEmpty(body, "title") : null;

        if (norm != null) {
            programStatuses.put(recId, norm);
            callback.onMetadata(highestProgramStatus(), title, pwd);
        } else if (title != null || pwd != null) {
            callback.onMetadata(null, title, pwd);
        }
    }

    private void handleProgramStatusRemoved(JSONObject body) {
        JSONArray ids = body.optJSONArray("ids");
        if (ids != null) {
            for (int i = 0; i < ids.length(); i++) {
                String id = ids.optString(i, "");
                if (!id.isEmpty()) {
                    programStatuses.remove(id);
                }
            }
        } else {
            programStatuses.clear();
        }
        callback.onMetadata(highestProgramStatus(), null, null);
    }

    private String highestProgramStatus() {
        String best = "idle";
        int bestRank = 0;
        for (String st : programStatuses.values()) {
            int r = statusPriority(st);
            if (r > bestRank) {
                bestRank = r;
                best = st;
            }
        }
        return best;
    }

    private static int statusPriority(String st) {
        if (st == null) return 0;
        switch (st) {
            case "blocked": return 4;
            case "error": return 3;
            case "working": return 2;
            case "done": return 1;
            default: return 0;
        }
    }

    private static String extractStatusString(JSONObject body) {
        if (body == null) return null;
        String direct = optFirstNonEmpty(body, "status", "state");
        if (direct != null) return direct;
        Object ps = body.opt("program_status");
        if (ps instanceof String) {
            String s = ((String) ps).trim();
            return s.isEmpty() ? null : s;
        }
        if (ps instanceof JSONObject) {
            return optFirstNonEmpty((JSONObject) ps, "state", "status");
        }
        JSONObject rec = body.optJSONObject("record");
        if (rec != null) {
            return optFirstNonEmpty(rec, "state", "status");
        }
        return null;
    }

    private static String normalizeStatus(String raw) {
        if (raw == null) return null;
        String s = raw.trim().toLowerCase(Locale.US);
        if (s.isEmpty()) return null;
        switch (s) {
            case "working":
            case "running":
            case "busy":
                return "working";
            case "blocked":
            case "waiting":
            case "attention":
            case "needs_input":
                return "blocked";
            case "done":
            case "completed":
            case "success":
                return "done";
            case "error":
            case "failed":
                return "error";
            case "idle":
            case "ready":
                return "idle";
            default:
                return null;
        }
    }

    private static String optFirstNonEmpty(JSONObject obj, String... keys) {
        if (obj == null) return null;
        for (String k : keys) {
            if (obj.has(k) && !obj.isNull(k)) {
                String v = obj.optString(k, "").trim();
                if (!v.isEmpty()) return v;
            }
        }
        return null;
    }

    private void readDataLoop() {
        ByteArrayOutputStream snapBuf = new ByteArrayOutputStream(65536);
        boolean snapshotDone = false;
        int scanPos = 0;
        ApcStripper apcStripper = new ApcStripper(dataNonce, new ApcStripper.MetadataListener() {
            @Override
            public void onApcJson(JSONObject obj) {
                handleApcMetadata(obj);
            }
        });

        try {
            SimpleWebSocket ws = dataWs;
            while (!closed.get() && ws != null) {
                SimpleWebSocket.Frame f = ws.readFrame();
                if (f == null || f.opcode == 8) break;
                if (f.opcode == 9) {
                    ws.sendPong(f.data);
                    continue;
                }
                if (f.opcode != 2 || f.data.length == 0) continue;

                if (!snapshotDone) {
                    snapBuf.write(f.data);
                    byte[] cur = snapBuf.toByteArray();
                    if (scanPos == 0) {
                        if (cur.length < GHOSTSNP_MAGIC.length) continue;
                        boolean magicOk = true;
                        for (int i = 0; i < GHOSTSNP_MAGIC.length; i++) {
                            if (cur[i] != GHOSTSNP_MAGIC[i]) {
                                magicOk = false;
                                break;
                            }
                        }
                        if (!magicOk) {
                            // Stream started directly with raw VT bytes
                            snapshotDone = true;
                            byte[] clean = apcStripper.filter(cur, 0, cur.length);
                            if (clean.length > 0) callback.onVtBytes(clean, 0, clean.length);
                            snapBuf.reset();
                            continue;
                        }
                        scanPos = GHOSTSNP_MAGIC.length;
                    }

                    while (cur.length >= scanPos + 10) {
                        int tag = (cur[scanPos] & 0xFF) | ((cur[scanPos + 1] & 0xFF) << 8);
                        long len = (cur[scanPos + 2] & 0xFFL)
                                | ((cur[scanPos + 3] & 0xFFL) << 8)
                                | ((cur[scanPos + 4] & 0xFFL) << 16)
                                | ((cur[scanPos + 5] & 0xFFL) << 24);
                        long nextPos = scanPos + 10L + len;
                        if (cur.length < nextPos) break;
                        scanPos = (int) nextPos;
                        if (tag == TLV_TAG_FINISH) {
                            snapshotDone = true;
                            callback.onSnapshot(cur, scanPos);
                            if (cur.length > scanPos) {
                                byte[] tail = apcStripper.filter(cur, scanPos, cur.length - scanPos);
                                if (tail.length > 0) callback.onVtBytes(tail, 0, tail.length);
                            }
                            snapBuf.reset();
                            break;
                        }
                    }
                } else {
                    byte[] clean = apcStripper.filter(f.data, 0, f.data.length);
                    if (clean.length > 0) {
                        callback.onVtBytes(clean, 0, clean.length);
                    }
                }
            }
        } catch (Exception e) {
            Log.d(TAG, "Data loop ended: " + e.getMessage());
        } finally {
            if (!closed.get()) {
                notifyDisconnectedOnce("stream closed");
            }
        }
    }

    private void notifyDisconnectedOnce(String reason) {
        if (disconnectNotified.compareAndSet(false, true)) {
            callback.onDisconnected(reason);
        }
    }

    private JSONObject callControl(String method, JSONObject payload, long timeoutMs) throws Exception {
        SimpleWebSocket ws = controlWs;
        if (closed.get() || ws == null) throw new IOException("control socket closed");
        String id = String.valueOf(nextReqId.incrementAndGet());
        PendingCall pc = new PendingCall();
        pending.put(id, pc);

        JSONObject req = new JSONObject();
        req.put("type", "request");
        req.put("id", id);
        req.put("method", method);
        req.put("payload", payload);
        long startNs = System.nanoTime();
        ws.sendText(req.toString());

        if (!pc.latch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
            pending.remove(id);
            throw new IOException("timeout waiting for " + method);
        }
        recordRttNs(System.nanoTime() - startNs);
        if (pc.error != null) {
            throw new IOException(method + ": " + pc.error);
        }
        return pc.payload;
    }

    public String fetchVtRestore() {
        if (closed.get() || controlWs == null || blockId == null || blockId.isEmpty()) return "";
        try {
            JSONObject args = new JSONObject();
            args.put("format", "vt");
            args.put("extra_cursor", true);
            args.put("extra_modes", true);
            args.put("extra_kitty_keyboard", true);
            args.put("extra_keyboard", true);
            args.put("extra_style", true);
            args.put("extra_scrolling_region", true);
            args.put("extra_hyperlink", true);
            args.put("extra_pwd", true);
            args.put("max_bytes", 524288);

            JSONObject payload = new JSONObject();
            payload.put("session_id", sessionId);
            payload.put("block_id", blockId);
            payload.put("args", args);

            JSONObject resp = callControl("com.superlogical.terminal.format", payload, 5000);
            StringBuilder out = new StringBuilder();
            String content = resp.optString("content", "");
            out.append(content);

            if (resp.has("id") && !resp.isNull("id")) {
                long blobId = resp.optLong("id", 0L);
                if (blobId > 0L) {
                    long offset = content.getBytes(StandardCharsets.UTF_8).length;
                    for (int iter = 0; iter < 64 && !closed.get(); iter++) {
                        JSONObject rArgs = new JSONObject();
                        rArgs.put("id", blobId);
                        rArgs.put("offset", offset);
                        JSONObject rPayload = new JSONObject();
                        rPayload.put("session_id", sessionId);
                        rPayload.put("block_id", blockId);
                        rPayload.put("args", rArgs);
                        JSONObject chunk = callControl("com.superlogical.terminal.blob_read", rPayload, 4000);
                        String data = chunk.optString("data", "");
                        if (!data.isEmpty()) {
                            out.append(data);
                            offset += data.getBytes(StandardCharsets.UTF_8).length;
                        }
                        if (chunk.optBoolean("eof", true) || data.isEmpty()) {
                            break;
                        }
                    }
                }
            }
            return out.toString();
        } catch (Exception e) {
            Log.d(TAG, "fetchVtRestore failed: " + e.getMessage());
            return "";
        }
    }

    public void sendInput(final String utf8Text) {
        final String curBlock = blockId;
        if (closed.get() || controlWs == null || curBlock == null || curBlock.isEmpty()
                || utf8Text == null || utf8Text.isEmpty()) return;
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                try {
                    JSONObject args = new JSONObject();
                    args.put("data", utf8Text);
                    JSONObject payload = new JSONObject();
                    payload.put("session_id", sessionId);
                    payload.put("block_id", curBlock);
                    payload.put("args", args);
                    callControl("com.superlogical.terminal.write", payload, 3000);
                } catch (Exception e) {
                    Log.w(TAG, "terminal.write failed: " + e.getMessage());
                }
            }
        });
    }

    /**
     * Sends text wrapped in xterm bracketed-paste escapes (`ESC[200~ ... ESC[201~`),
     * stripping any raw closing `ESC[201~` sequence from the clipboard content first.
     */
    public void sendBracketedPaste(String text) {
        if (text == null || text.isEmpty()) return;
        String safe = text.replace("\u001b[201~", "");
        sendInput("\u001b[200~" + safe + "\u001b[201~");
    }

    public void sendResize(final int cols, final int rows, final int cellW, final int cellH) {
        final String curBlock = blockId;
        if (observeOnly || closed.get() || controlWs == null || curBlock == null || curBlock.isEmpty()) return;
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                try {
                    JSONObject args = new JSONObject();
                    args.put("columns", Math.max(20, cols));
                    args.put("rows", Math.max(6, rows));
                    if (cellW > 0 && cellH > 0) {
                        args.put("cell_width_px", cellW);
                        args.put("cell_height_px", cellH);
                    }
                    JSONObject payload = new JSONObject();
                    payload.put("session_id", sessionId);
                    payload.put("block_id", curBlock);
                    payload.put("args", args);
                    callControl("com.superlogical.terminal.resize", payload, 3000);
                } catch (Exception e) {
                    Log.d(TAG, "terminal.resize ignored: " + e.getMessage());
                }
            }
        });
    }

    public void close() {
        if (!closed.compareAndSet(false, true)) return;
        connected = false;
        stopPingTask();
        SimpleWebSocket dws = dataWs;
        SimpleWebSocket cws = controlWs;
        if (dws != null) dws.closeQuietly();
        if (cws != null) cws.closeQuietly();
    }

    private static String findFirstBlockId(JSONObject obj) {
        if (obj == null) return "";
        String direct = obj.optString("block_id", "");
        if (direct.startsWith("block:")) return direct;
        String id = obj.optString("id", "");
        if (id.startsWith("block:")) return id;
        String focused = obj.optString("focused_block_id", "");
        if (focused.startsWith("block:")) return focused;

        java.util.Iterator<String> keys = obj.keys();
        while (keys.hasNext()) {
            String k = keys.next();
            Object v = obj.opt(k);
            if (v instanceof JSONObject) {
                String found = findFirstBlockId((JSONObject) v);
                if (!found.isEmpty()) return found;
            } else if (v instanceof JSONArray) {
                JSONArray arr = (JSONArray) v;
                for (int i = 0; i < arr.length(); i++) {
                    Object el = arr.opt(i);
                    if (el instanceof JSONObject) {
                        String found = findFirstBlockId((JSONObject) el);
                        if (!found.isEmpty()) return found;
                    } else if (el instanceof String && ((String) el).startsWith("block:")) {
                        return (String) el;
                    }
                }
            }
        }
        return "";
    }

    /**
     * Parses and strips Rex's in-band APC metadata envelopes
     * (`ESC _ rex1;<nonce>;<json> ESC \` and `ESC _ rex1 <json> ESC \`)
     * while passing all genuine terminal VT bytes untouched to libghostty-vt.
     */
    private static final class ApcStripper {
        private static final int MAX_APC_BYTES = 256 * 1024;

        interface MetadataListener {
            void onApcJson(JSONObject obj);
        }

        private final long expectedNonce;
        private final String expectedNonceStr;
        private final MetadataListener listener;
        private final ByteArrayOutputStream apcBuf = new ByteArrayOutputStream(256);
        private int state = 0; // 0=normal, 1=saw ESC, 2=in APC body, 3=in APC saw ESC

        ApcStripper(long expectedNonce, MetadataListener listener) {
            this.expectedNonce = expectedNonce;
            this.expectedNonceStr = Long.toUnsignedString(expectedNonce);
            this.listener = listener;
        }

        byte[] filter(byte[] src, int off, int len) {
            ByteArrayOutputStream out = new ByteArrayOutputStream(len);
            for (int i = off; i < off + len; i++) {
                int b = src[i] & 0xFF;
                switch (state) {
                    case 0:
                        if (b == 0x1B) {
                            state = 1;
                        } else {
                            out.write(b);
                        }
                        break;
                    case 1:
                        if (b == '_') {
                            apcBuf.reset();
                            state = 2; // Enter APC
                        } else if (b == 0x1B) {
                            out.write(0x1B);
                        } else {
                            out.write(0x1B);
                            out.write(b);
                            state = 0;
                        }
                        break;
                    case 2:
                        if (b == 0x1B) {
                            state = 3;
                        } else if (b == 0x07) {
                            finishApc();
                            state = 0;
                        } else if (apcBuf.size() < MAX_APC_BYTES) {
                            apcBuf.write(b);
                        }
                        break;
                    case 3:
                        if (b == '\\') {
                            finishApc();
                            state = 0; // Exit APC (ST)
                        } else if (b == 0x1B) {
                            if (apcBuf.size() < MAX_APC_BYTES) apcBuf.write(0x1B);
                        } else if (b == 0x07) {
                            if (apcBuf.size() < MAX_APC_BYTES) apcBuf.write(0x1B);
                            finishApc();
                            state = 0;
                        } else {
                            if (apcBuf.size() + 2 <= MAX_APC_BYTES) {
                                apcBuf.write(0x1B);
                                apcBuf.write(b);
                            }
                            state = 2;
                        }
                        break;
                }
            }
            return out.toByteArray();
        }

        private void finishApc() {
            if (apcBuf.size() < 6 || listener == null) {
                apcBuf.reset();
                return;
            }
            String raw = new String(apcBuf.toByteArray(), StandardCharsets.UTF_8);
            apcBuf.reset();

            String jsonStr = null;
            if (raw.startsWith("rex1;")) {
                int secondSemi = raw.indexOf(';', 5);
                if (secondSemi > 5) {
                    String nonceStr = raw.substring(5, secondSemi).trim();
                    if (expectedNonce == 0L || expectedNonceStr.equals(nonceStr)) {
                        jsonStr = raw.substring(secondSemi + 1).trim();
                    }
                }
            } else if (raw.startsWith("rex1 ") || raw.startsWith("rex1\t") || raw.startsWith("rex1{")) {
                int brace = raw.indexOf('{', 4);
                if (brace >= 0) {
                    jsonStr = raw.substring(brace).trim();
                }
            }

            if (jsonStr == null || !jsonStr.startsWith("{")) {
                return;
            }
            try {
                listener.onApcJson(new JSONObject(jsonStr));
            } catch (Exception ignored) {}
        }
    }

    /**
     * Minimal RFC 6455 TLS WebSocket transport over Java's native SSLSocketFactory.
     */
    private static final class SimpleWebSocket {
        static final class Frame {
            final int opcode;
            final byte[] data;
            Frame(int opcode, byte[] data) {
                this.opcode = opcode;
                this.data = data;
            }
        }

        private final SSLSocket socket;
        private final DataInputStream in;
        private final OutputStream out;
        private final Object writeLock = new Object();
        private final SecureRandom rng = new SecureRandom();

        private SimpleWebSocket(SSLSocket socket, DataInputStream in, OutputStream out) {
            this.socket = socket;
            this.in = in;
            this.out = out;
        }

        static SimpleWebSocket connect(String host, int port, String path, String subprotocol, int timeoutMs)
                throws Exception {
            SSLSocketFactory factory = (SSLSocketFactory) SSLSocketFactory.getDefault();
            SSLSocket sock = (SSLSocket) factory.createSocket();
            sock.connect(new InetSocketAddress(host, port), timeoutMs);
            sock.setSoTimeout(timeoutMs);

            SSLParameters params = sock.getSSLParameters();
            params.setServerNames(java.util.Collections.singletonList(new SNIHostName(host)));
            params.setEndpointIdentificationAlgorithm("HTTPS");
            sock.setSSLParameters(params);
            sock.startHandshake();

            byte[] nonce = new byte[16];
            new SecureRandom().nextBytes(nonce);
            String key = Base64.encodeToString(nonce, Base64.NO_WRAP);

            String req = "GET " + path + " HTTP/1.1\r\n"
                    + "Host: " + host + ":" + port + "\r\n"
                    + "Upgrade: websocket\r\n"
                    + "Connection: Upgrade\r\n"
                    + "Sec-WebSocket-Key: " + key + "\r\n"
                    + "Sec-WebSocket-Version: 13\r\n"
                    + "Sec-WebSocket-Protocol: " + subprotocol + "\r\n"
                    + "\r\n";

            OutputStream os = sock.getOutputStream();
            os.write(req.getBytes(StandardCharsets.US_ASCII));
            os.flush();

            BufferedInputStream bis = new BufferedInputStream(sock.getInputStream(), 65536);
            String statusLine = readHttpLine(bis);
            if (statusLine == null || !statusLine.contains(" 101 ")) {
                sock.close();
                throw new IOException("WS upgrade failed: " + statusLine);
            }
            while (true) {
                String hdr = readHttpLine(bis);
                if (hdr == null || hdr.isEmpty()) break;
            }
            sock.setSoTimeout(0); // Blocking reads once upgraded
            return new SimpleWebSocket(sock, new DataInputStream(bis), os);
        }

        private static String readHttpLine(InputStream is) throws IOException {
            ByteArrayOutputStream buf = new ByteArrayOutputStream(128);
            int prev = -1;
            while (true) {
                int b = is.read();
                if (b == -1) {
                    return buf.size() == 0 ? null : new String(buf.toByteArray(), StandardCharsets.US_ASCII);
                }
                if (b == '\n' && prev == '\r') {
                    byte[] arr = buf.toByteArray();
                    return new String(arr, 0, Math.max(0, arr.length - 1), StandardCharsets.US_ASCII);
                }
                buf.write(b);
                prev = b;
            }
        }

        void sendText(String text) throws IOException {
            sendFrame(1, text.getBytes(StandardCharsets.UTF_8));
        }

        void sendBinary(byte[] data) throws IOException {
            sendFrame(2, data);
        }

        void sendPing(byte[] data) throws IOException {
            sendFrame(9, data != null ? data : new byte[0]);
        }

        void sendPong(byte[] data) throws IOException {
            sendFrame(10, data != null ? data : new byte[0]);
        }

        private void sendFrame(int opcode, byte[] payload) throws IOException {
            synchronized (writeLock) {
                int len = payload.length;
                ByteArrayOutputStream hdr = new ByteArrayOutputStream(14);
                hdr.write(0x80 | (opcode & 0x0F));
                if (len < 126) {
                    hdr.write(0x80 | len);
                } else if (len <= 65535) {
                    hdr.write(0x80 | 126);
                    hdr.write((len >> 8) & 0xFF);
                    hdr.write(len & 0xFF);
                } else {
                    hdr.write(0x80 | 127);
                    long l = len;
                    for (int i = 7; i >= 0; i--) {
                        hdr.write((int) ((l >> (i * 8)) & 0xFF));
                    }
                }
                byte[] mask = new byte[4];
                rng.nextBytes(mask);
                hdr.write(mask);
                out.write(hdr.toByteArray());

                byte[] masked = new byte[len];
                for (int i = 0; i < len; i++) {
                    masked[i] = (byte) (payload[i] ^ mask[i & 3]);
                }
                out.write(masked);
                out.flush();
            }
        }

        Frame readFrame() throws IOException {
            ByteArrayOutputStream assembled = null;
            int assembledOpcode = 0;
            while (true) {
                int b0;
                try {
                    b0 = in.readUnsignedByte();
                } catch (EOFException eof) {
                    return null;
                }
                int b1 = in.readUnsignedByte();
                boolean fin = (b0 & 0x80) != 0;
                int opcode = b0 & 0x0F;
                boolean masked = (b1 & 0x80) != 0;
                long len = b1 & 0x7F;
                if (len == 126) {
                    len = in.readUnsignedShort();
                } else if (len == 127) {
                    len = in.readLong();
                }
                if (len < 0 || len > 32 * 1024 * 1024) {
                    throw new IOException("WS frame too large: " + len);
                }
                byte[] mask = null;
                if (masked) {
                    mask = new byte[4];
                    in.readFully(mask);
                }
                byte[] payload = new byte[(int) len];
                in.readFully(payload);
                if (masked) {
                    for (int i = 0; i < payload.length; i++) {
                        payload[i] = (byte) (payload[i] ^ mask[i & 3]);
                    }
                }

                // Control frames (close/ping/pong) may interleave fragmented data frames
                if (opcode >= 8) {
                    return new Frame(opcode, payload);
                }

                if (fin && assembled == null) {
                    return new Frame(opcode, payload);
                }
                if (assembled == null) {
                    assembled = new ByteArrayOutputStream(payload.length * 2);
                    assembledOpcode = opcode;
                }
                assembled.write(payload);
                if (fin) {
                    return new Frame(assembledOpcode, assembled.toByteArray());
                }
            }
        }

        void closeQuietly() {
            try {
                socket.close();
            } catch (Exception ignored) {}
        }
    }
}
