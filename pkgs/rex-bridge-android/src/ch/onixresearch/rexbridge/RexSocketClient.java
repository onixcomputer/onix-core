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
 * native GHOSTSNP\x01\x00 binary snapshot straight to libghostty-vt, strips rex1 APC
 * envelopes, and streams live VT bytes with sub-10ms latency.
 */
public final class RexSocketClient {
    private static final String TAG = "RexSocketClient";
    private static final int REX_PORT = 7443;
    private static final int API_REVISION = 37;
    private static final byte[] GHOSTSNP_MAGIC = new byte[] {
            'G', 'H', 'O', 'S', 'T', 'S', 'N', 'P', 0x01, 0x00
    };
    private static final int TLV_TAG_FINISH = 6;

    public interface Callback {
        void onConnected(String blockId);
        void onSnapshot(byte[] snapshotBytes, int len);
        void onVtBytes(byte[] vtBytes, int offset, int len);
        void onDisconnected(String reason);
    }

    private final String fqdn;
    private final String sessionId;
    private volatile String blockId;
    private final Callback callback;

    private final AtomicBoolean closed = new AtomicBoolean(false);
    private final AtomicInteger nextReqId = new AtomicInteger(0);
    private final ConcurrentHashMap<String, PendingCall> pending = new ConcurrentHashMap<>();

    private SimpleWebSocket controlWs;
    private SimpleWebSocket dataWs;
    private Thread controlReader;
    private Thread dataReader;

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

    public void connectAsync(final int initCols, final int initRows, final int cellW, final int cellH) {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                try {
                    connectBlocking(initCols, initRows, cellW, cellH);
                } catch (Exception e) {
                    Log.w(TAG, "Direct Rex WS connect failed (" + fqdn + "): " + e.getMessage());
                    if (!closed.get()) {
                        callback.onDisconnected(e.getMessage() != null ? e.getMessage() : "connect failed");
                    }
                    close();
                }
            }
        });
    }

    private void connectBlocking(int initCols, int initRows, int cellW, int cellH) throws Exception {
        controlWs = SimpleWebSocket.connect(fqdn, REX_PORT, "/api/control", "rex.control.v1", 5000);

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
        controlWs.sendText(hello.toString());

        // 2. Read WELCOME
        SimpleWebSocket.Frame welcomeFrame = controlWs.readFrame();
        if (welcomeFrame == null || welcomeFrame.opcode != 1) {
            throw new IOException("expected text welcome on /api/control");
        }
        JSONObject welcome = new JSONObject(new String(welcomeFrame.data, StandardCharsets.UTF_8));
        if (!"welcome".equals(welcome.optString("type"))) {
            throw new IOException("unexpected control hello reply: " + welcome.optString("type"));
        }

        // Start background control reader
        controlReader = new Thread(new Runnable() {
            @Override
            public void run() {
                readControlLoop();
            }
        }, "RexControlReader");
        controlReader.setDaemon(true);
        controlReader.start();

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

        // 4. session.own_block (take ownership so mobile resize applies immediately)
        try {
            JSONObject ownPayload = new JSONObject();
            ownPayload.put("session_id", sessionId);
            JSONArray bids = new JSONArray();
            bids.put(blockId);
            ownPayload.put("block_ids", bids);
            ownPayload.put("mode", "take");
            callControl("session.own_block", ownPayload, 3000);
        } catch (Exception ignored) {}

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
        dataWs = SimpleWebSocket.connect(fqdn, REX_PORT, "/api/data", "rex.data.terminal.v1", 5000);
        byte[] rawTicket = Base64.decode(ticket, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP);
        if (rawTicket.length != 16) {
            throw new IOException("unexpected data ticket len: " + rawTicket.length);
        }
        byte[] dataHello = new byte[17];
        dataHello[0] = 0x01;
        System.arraycopy(rawTicket, 0, dataHello, 1, 16);
        dataWs.sendBinary(dataHello);

        SimpleWebSocket.Frame dw = dataWs.readFrame();
        if (dw == null || dw.opcode != 2 || dw.data.length != 32 || (dw.data[0] & 0xFF) != 0x81) {
            throw new IOException("invalid /api/data WELCOME frame");
        }

        callback.onConnected(blockId);

        // Start live data reader thread (GHOSTSNP snapshot + live VT bytes)
        dataReader = new Thread(new Runnable() {
            @Override
            public void run() {
                readDataLoop();
            }
        }, "RexDataReader");
        dataReader.setDaemon(true);
        dataReader.start();

        // Send initial terminal resize so desktop PTY matches Pixel Fold geometry
        if (initCols >= 20 && initRows >= 6) {
            sendResize(initCols, initRows, cellW, cellH);
        }
    }

    private void readControlLoop() {
        try {
            while (!closed.get()) {
                SimpleWebSocket.Frame f = controlWs.readFrame();
                if (f == null || f.opcode == 8) break;
                if (f.opcode == 9) {
                    controlWs.sendPong(f.data);
                    continue;
                }
                if (f.opcode != 1) continue;
                JSONObject obj = new JSONObject(new String(f.data, StandardCharsets.UTF_8));
                if ("response".equals(obj.optString("type"))) {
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
                }
            }
        } catch (Exception e) {
            Log.d(TAG, "Control loop ended: " + e.getMessage());
        } finally {
            for (PendingCall pc : pending.values()) {
                pc.error = "closed";
                pc.latch.countDown();
            }
            pending.clear();
        }
    }

    private void readDataLoop() {
        ByteArrayOutputStream snapBuf = new ByteArrayOutputStream(65536);
        boolean snapshotDone = false;
        int scanPos = 0;
        ApcStripper apcStripper = new ApcStripper();

        try {
            while (!closed.get()) {
                SimpleWebSocket.Frame f = dataWs.readFrame();
                if (f == null || f.opcode == 8) break;
                if (f.opcode == 9) {
                    dataWs.sendPong(f.data);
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
                callback.onDisconnected("stream closed");
            }
        }
    }

    private JSONObject callControl(String method, JSONObject payload, long timeoutMs) throws Exception {
        if (closed.get() || controlWs == null) throw new IOException("control socket closed");
        String id = String.valueOf(nextReqId.incrementAndGet());
        PendingCall pc = new PendingCall();
        pending.put(id, pc);

        JSONObject req = new JSONObject();
        req.put("type", "request");
        req.put("id", id);
        req.put("method", method);
        req.put("payload", payload);
        controlWs.sendText(req.toString());

        if (!pc.latch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
            pending.remove(id);
            throw new IOException("timeout waiting for " + method);
        }
        if (pc.error != null) {
            throw new IOException(method + ": " + pc.error);
        }
        return pc.payload;
    }

    public void sendInput(final String utf8Text) {
        if (closed.get() || controlWs == null || blockId == null || blockId.isEmpty()
                || utf8Text == null || utf8Text.isEmpty()) return;
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                try {
                    JSONObject args = new JSONObject();
                    args.put("data", utf8Text);
                    JSONObject payload = new JSONObject();
                    payload.put("session_id", sessionId);
                    payload.put("block_id", blockId);
                    payload.put("args", args);
                    callControl("com.superlogical.terminal.write", payload, 3000);
                } catch (Exception e) {
                    Log.w(TAG, "terminal.write failed: " + e.getMessage());
                }
            }
        });
    }

    public void sendResize(final int cols, final int rows, final int cellW, final int cellH) {
        if (closed.get() || controlWs == null || blockId == null || blockId.isEmpty()) return;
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
                    payload.put("block_id", blockId);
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
        if (dataWs != null) dataWs.closeQuietly();
        if (controlWs != null) controlWs.closeQuietly();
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
     * Strips Rex's in-band APC metadata frames (`ESC _ rex1 ... ESC \`) while passing all
     * genuine terminal VT bytes untouched to libghostty-vt.
     */
    private static final class ApcStripper {
        private int state = 0; // 0=normal, 1=saw ESC, 2=in APC body, 3=in APC saw ESC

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
                            state = 0;
                        }
                        break;
                    case 3:
                        if (b == '\\') {
                            state = 0; // Exit APC (ST)
                        } else if (b != 0x1B) {
                            state = 2;
                        }
                        break;
                }
            }
            return out.toByteArray();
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
                if (b == -1) return buf.size() == 0 ? null : buf.toString("US-ASCII");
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
