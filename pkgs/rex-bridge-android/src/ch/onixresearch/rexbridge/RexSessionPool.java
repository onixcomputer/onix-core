package ch.onixresearch.rexbridge;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArraySet;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Process-wide persistent pool of live Rex terminal sessions + native libghostty-vt handles.
 *
 * Enables 0ms instant switching between Rex session windows without closing the underlying
 * wss:// control/data WebSockets or discarding the Ghostty terminal buffer, with automatic
 * exponential-backoff reconnection across Wi-Fi / 5G / Tailscale transitions, automatic
 * OSC 52 clipboard sync, mesh peek fallback, and 15-minute idle eviction.
 */
public final class RexSessionPool {
    private static final String TAG = "RexSessionPool";
    private static final long IDLE_EVICT_MS = 15L * 60L * 1000L;
    private static final long OBSERVE_IDLE_CLOSE_MS = 10L * 1000L;
    private static final long RECENT_ACTIVE_MS = 10L * 60L * 1000L;
    private static final long FALLBACK_POLL_MS = 1200L;
    private static final long NETWORK_DEBOUNCE_MS = 650L;
    private static final long BASE_BACKOFF_MS = 1500L;
    private static final long MAX_BACKOFF_MS = 30000L;
    private static final int MAX_AUTO_RECONNECT_ATTEMPTS = 6;

    private static final String VT_CACHE_DIR = "vt-cache";
    private static final int VT_CACHE_MAX_BYTES = 64 * 1024;
    private static final int VT_CACHE_MAX_FILES = 16;
    private static final long VT_CACHE_THROTTLE_MS = 20_000L;
    private static final Object VT_CACHE_IO_LOCK = new Object();

    private static final int DEFAULT_COLS = 60;
    private static final int DEFAULT_ROWS = 32;
    private static final int DEFAULT_FG_RGB = 0xE6EDF3;
    private static final int DEFAULT_BG_RGB = 0x000000;

    private static volatile RexSessionPool instance;

    public interface SessionUiListener {
        void onStateChanged(PooledSession session);
        void onFrameAvailable(PooledSession session);
        void onToast(String message, boolean error);
    }

    private final Context appCtx;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final ConcurrentHashMap<String, PooledSession> sessions = new ConcurrentHashMap<>();

    private final Runnable networkReconnectTask = new Runnable() {
        @Override
        public void run() {
            for (PooledSession s : sessions.values()) {
                if (s != null && !s.isDestroyed() && !s.liveDirect && !s.connecting) {
                    if (s.hasAttachedUi() || s.wasRecentlyActive(RECENT_ACTIVE_MS)) {
                        s.triggerNetworkReconnect();
                    } else if (s.hasPreviewListeners()) {
                        s.triggerPreviewReconnect();
                    }
                }
            }
        }
    };

    private RexSessionPool(Context ctx) {
        this.appCtx = ctx.getApplicationContext();
        registerNetworkCallback();
    }

    public static RexSessionPool getInstance(Context ctx) {
        RexSessionPool existing = instance;
        if (existing != null) return existing;
        synchronized (RexSessionPool.class) {
            if (instance == null) {
                instance = new RexSessionPool(ctx);
            }
            return instance;
        }
    }

    private void registerNetworkCallback() {
        try {
            ConnectivityManager cm = (ConnectivityManager) appCtx.getSystemService(Context.CONNECTIVITY_SERVICE);
            if (cm == null) return;
            cm.registerDefaultNetworkCallback(new ConnectivityManager.NetworkCallback() {
                @Override
                public void onAvailable(Network network) {
                    scheduleNetworkReconnect();
                }

                @Override
                public void onCapabilitiesChanged(Network network, NetworkCapabilities caps) {
                    if (caps != null && (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                            || caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN))) {
                        scheduleNetworkReconnect();
                    }
                }
            });
        } catch (Throwable t) {
            Log.w(TAG, "Failed to register ConnectivityManager.NetworkCallback: " + t.getMessage());
        }
    }

    private void scheduleNetworkReconnect() {
        mainHandler.removeCallbacks(networkReconnectTask);
        mainHandler.postDelayed(networkReconnectTask, NETWORK_DEBOUNCE_MS);
    }

    public PooledSession getOrCreate(
            String host,
            String hostId,
            String sessionId,
            String blockId,
            String title,
            String hostSlug,
            String resolvedHost,
            String status,
            String activeBaseUrl
    ) {
        String safeHost = host != null ? host.trim() : "local";
        if (safeHost.isEmpty()) safeHost = "local";
        String safeSid = sessionId != null ? sessionId.trim() : "";
        String key = safeHost + "/" + safeSid;

        PooledSession existing = sessions.get(key);
        if (existing != null && !existing.isDestroyed()) {
            existing.updateMetadata(hostId, blockId, title, hostSlug, resolvedHost, status, activeBaseUrl);
            return existing;
        }

        PooledSession created = new PooledSession(
                this,
                key,
                safeHost,
                hostId,
                safeSid,
                blockId,
                title,
                hostSlug,
                resolvedHost,
                status,
                activeBaseUrl
        );
        PooledSession raced = sessions.putIfAbsent(key, created);
        if (raced != null && !raced.isDestroyed()) {
            raced.updateMetadata(hostId, blockId, title, hostSlug, resolvedHost, status, activeBaseUrl);
            return raced;
        }
        if (raced != null) {
            sessions.put(key, created);
        }
        return created;
    }

    public boolean isWarmLive(String sessionKey) {
        if (sessionKey == null || sessionKey.isEmpty()) return false;
        PooledSession s = sessions.get(sessionKey);
        return s != null && !s.isDestroyed() && s.liveDirect;
    }

    public List<String> getWarmSessionKeys() {
        List<String> keys = new ArrayList<>();
        for (PooledSession s : sessions.values()) {
            if (s != null && !s.isDestroyed()) {
                keys.add(s.key);
            }
        }
        return keys;
    }

    public void closeSession(String sessionKey) {
        if (sessionKey == null || sessionKey.isEmpty()) return;
        PooledSession s = sessions.get(sessionKey);
        if (s != null) {
            s.closeAndDestroy();
        }
    }

    void removeSession(String key, PooledSession expected) {
        sessions.remove(key, expected);
    }

    public static final class PooledSession {
        public final String key;
        public final String host;
        public final String sessionId;

        public volatile String hostId;
        public volatile String blockId;
        public volatile String title;
        public volatile String hostSlug;
        public volatile String resolvedHost;
        public volatile String status;
        public volatile String pwd;
        public volatile String activeBaseUrl;

        public volatile boolean liveDirect;
        public volatile boolean fallbackPeek;
        public volatile boolean connecting;

        private final RexSessionPool pool;
        private final Object nativeLock = new Object();
        private final Object connectionLock = new Object();
        private final AtomicBoolean destroyed = new AtomicBoolean(false);
        private final AtomicBoolean frameNotifyPending = new AtomicBoolean(false);
        private final AtomicBoolean diskHydrateStarted = new AtomicBoolean(false);
        private final AtomicBoolean vtCacheWriteInFlight = new AtomicBoolean(false);

        private long nativeHandle = 0L;
        private volatile SessionUiListener uiListener;
        private final CopyOnWriteArraySet<SessionUiListener> previewListeners = new CopyOnWriteArraySet<>();
        private volatile RexSocketClient rexClient;
        private volatile boolean hasRenderedOutput = false;
        private volatile long lastPreviewPeekMs = 0L;
        private volatile long lastVtCacheWriteMs = 0L;

        private volatile int lastCols = DEFAULT_COLS;
        private volatile int lastRows = DEFAULT_ROWS;
        private volatile int lastCellW = 18;
        private volatile int lastCellH = 38;

        private volatile long lastActiveMs;
        private volatile long lastDetachedMs = 0L;
        private volatile int reconnectAttempt = 0;
        private volatile String lastFallbackText = "";

        private final Runnable frameNotifyTask = new Runnable() {
            @Override
            public void run() {
                frameNotifyPending.set(false);
                if (destroyed.get()) return;
                SessionUiListener l = uiListener;
                if (l != null) {
                    l.onFrameAvailable(PooledSession.this);
                }
                for (SessionUiListener p : previewListeners) {
                    if (p != null && p != l) {
                        p.onFrameAvailable(PooledSession.this);
                    }
                }
            }
        };

        private final Runnable stateNotifyTask = new Runnable() {
            @Override
            public void run() {
                if (destroyed.get()) return;
                SessionUiListener l = uiListener;
                if (l != null) {
                    l.onStateChanged(PooledSession.this);
                }
                for (SessionUiListener p : previewListeners) {
                    if (p != null && p != l) {
                        p.onStateChanged(PooledSession.this);
                    }
                }
            }
        };

        private final Runnable idleEvictTask = new Runnable() {
            @Override
            public void run() {
                if (destroyed.get() || uiListener != null || !previewListeners.isEmpty()) return;
                long detachedAt = lastDetachedMs;
                if (detachedAt > 0L && (System.currentTimeMillis() - detachedAt) >= (IDLE_EVICT_MS - 1000L)) {
                    Log.d(TAG, "Evicting idle session after 15m: " + key);
                    closeAndDestroy();
                }
            }
        };

        private final Runnable observeIdleCloseTask = new Runnable() {
            @Override
            public void run() {
                if (destroyed.get() || uiListener != null || !previewListeners.isEmpty()) return;
                RexSocketClient toClose = null;
                synchronized (connectionLock) {
                    if (rexClient != null && rexClient.isObserveOnly()) {
                        toClose = rexClient;
                        rexClient = null;
                        liveDirect = false;
                        connecting = false;
                    }
                }
                if (toClose != null) {
                    Log.d(TAG, "Closing idle observe-only socket after 10s: " + key);
                    persistVtCacheAsync(true);
                    toClose.close();
                }
            }
        };

        private final Runnable reconnectTask = new Runnable() {
            @Override
            public void run() {
                if (destroyed.get() || liveDirect || connecting) return;
                if (!hasAttachedUi() && !hasPreviewListeners() && !wasRecentlyActive(RECENT_ACTIVE_MS)) return;
                startConnect(!hasAttachedUi());
            }
        };

        private final Runnable fallbackPollTask = new Runnable() {
            @Override
            public void run() {
                if (destroyed.get() || !fallbackPeek || liveDirect || uiListener == null) return;
                pollFallbackOnce();
                pool.mainHandler.postDelayed(this, FALLBACK_POLL_MS);
            }
        };

        PooledSession(
                RexSessionPool pool,
                String key,
                String host,
                String hostId,
                String sessionId,
                String blockId,
                String title,
                String hostSlug,
                String resolvedHost,
                String status,
                String activeBaseUrl
        ) {
            this.pool = pool;
            this.key = key;
            this.host = host;
            this.sessionId = sessionId;
            this.hostId = safeOr(hostId, "");
            this.blockId = safeOr(blockId, "");
            this.title = safeOr(title, "Rex Session");
            this.hostSlug = safeOr(hostSlug, "bd");
            this.resolvedHost = safeOr(resolvedHost, host);
            this.status = safeOr(status, "idle");
            this.pwd = "";
            this.activeBaseUrl = safeOr(activeBaseUrl, BridgePrefs.getPrimaryUrl(pool.appCtx));
            this.lastActiveMs = 0L;
        }

        void updateMetadata(
                String nextHostId,
                String nextBlockId,
                String nextTitle,
                String nextHostSlug,
                String nextResolvedHost,
                String nextStatus,
                String nextBaseUrl
        ) {
            if (nonEmpty(nextHostId)) this.hostId = nextHostId.trim();
            if (nonEmpty(nextBlockId) && !nonEmpty(this.blockId)) this.blockId = nextBlockId.trim();
            if (nonEmpty(nextHostSlug)) this.hostSlug = nextHostSlug.trim();
            if (nonEmpty(nextResolvedHost)) this.resolvedHost = nextResolvedHost.trim();
            if (nonEmpty(nextBaseUrl)) this.activeBaseUrl = nextBaseUrl.trim();
            if (!liveDirect) {
                if (nonEmpty(nextTitle)) this.title = nextTitle.trim();
                if (nonEmpty(nextStatus)) this.status = nextStatus.trim();
            } else {
                if (nonEmpty(nextTitle) && (!nonEmpty(this.title) || "Rex Session".equals(this.title))) {
                    this.title = nextTitle.trim();
                }
            }
        }

        boolean isDestroyed() {
            return destroyed.get();
        }

        boolean hasAttachedUi() {
            return uiListener != null;
        }

        boolean hasPreviewListeners() {
            return !previewListeners.isEmpty();
        }

        boolean wasRecentlyActive(long windowMs) {
            long activeAt = lastActiveMs;
            return activeAt > 0L && (System.currentTimeMillis() - activeAt) <= windowMs;
        }

        public long getLastRttMs() {
            RexSocketClient c = rexClient;
            return c != null ? c.getLastRttMs() : 0L;
        }

        public long getNativeHandle() {
            if (destroyed.get() || !GhosttyNative.isAvailable()) return 0L;
            long h;
            boolean shouldHydrate = false;
            synchronized (nativeLock) {
                if (destroyed.get()) return 0L;
                if (nativeHandle == 0L) {
                    nativeHandle = GhosttyNative.nativeCreate(
                            DEFAULT_COLS, DEFAULT_ROWS, DEFAULT_FG_RGB, DEFAULT_BG_RGB);
                    if (nativeHandle != 0L && (lastCols != DEFAULT_COLS || lastRows != DEFAULT_ROWS)) {
                        GhosttyNative.nativeResize(nativeHandle, lastCols, lastRows, lastCellW, lastCellH);
                    }
                    if (nativeHandle != 0L && !hasRenderedOutput && !liveDirect) {
                        shouldHydrate = true;
                    }
                }
                h = nativeHandle;
            }
            if (shouldHydrate) {
                hydrateFromDiskCacheAsync();
            }
            return h;
        }

        public void attachUi(SessionUiListener listener, int cols, int rows, int cellW, int cellH) {
            if (destroyed.get()) return;
            pool.mainHandler.removeCallbacks(idleEvictTask);
            pool.mainHandler.removeCallbacks(observeIdleCloseTask);
            uiListener = listener;
            lastActiveMs = System.currentTimeMillis();
            lastDetachedMs = 0L;

            boolean validGeom = cols >= 20 && rows >= 6;
            if (validGeom) {
                lastCols = cols;
                lastRows = rows;
                if (cellW > 0) lastCellW = cellW;
                if (cellH > 0) lastCellH = cellH;
            }

            long h = getNativeHandle();
            if (h != 0L && validGeom) {
                synchronized (nativeLock) {
                    if (nativeHandle != 0L) {
                        GhosttyNative.nativeResize(nativeHandle, lastCols, lastRows, lastCellW, lastCellH);
                    }
                }
            }

            RexSocketClient current = rexClient;
            if (liveDirect && current != null) {
                // Already warm & live -> 0ms instant resume (seamlessly upgrading observe-only in place)
                if (current.isObserveOnly()) {
                    upgradeObserveClientAsync(current, lastCols, lastRows, lastCellW, lastCellH);
                } else if (validGeom) {
                    current.sendResize(lastCols, lastRows, lastCellW, lastCellH);
                }
                notifyStateChanged();
                notifyFrameAvailable();
                return;
            }

            if (!connecting) {
                reconnectAttempt = 0;
                pool.mainHandler.removeCallbacks(reconnectTask);
                startConnect(false);
            } else {
                notifyStateChanged();
                notifyFrameAvailable();
            }
        }

        public void detachUi(SessionUiListener listener) {
            if (listener != null && uiListener != listener) return;
            uiListener = null;
            lastDetachedMs = System.currentTimeMillis();

            persistVtCacheAsync(true);

            // Stop HTTP fallback polling while off-screen; live WS + Ghostty buffer remain warm
            if (fallbackPeek) {
                fallbackPeek = false;
                pool.mainHandler.removeCallbacks(fallbackPollTask);
            }

            if (!destroyed.get() && previewListeners.isEmpty()) {
                pool.mainHandler.removeCallbacks(idleEvictTask);
                pool.mainHandler.postDelayed(idleEvictTask, IDLE_EVICT_MS);
                RexSocketClient current = rexClient;
                if (current != null && current.isObserveOnly()) {
                    pool.mainHandler.removeCallbacks(observeIdleCloseTask);
                    pool.mainHandler.postDelayed(observeIdleCloseTask, OBSERVE_IDLE_CLOSE_MS);
                }
            }
        }

        /**
         * Passively streams live frames for Home-screen mini-terminal cards using an observe-only
         * WebSocket connection (never calls session.own_block, never calls sendResize, never
         * resizes desktop PTYs, and never displaces an active interactive SessionWindowActivity).
         */
        public void attachPreview(SessionUiListener listener) {
            if (destroyed.get() || listener == null) return;
            pool.mainHandler.removeCallbacks(idleEvictTask);
            pool.mainHandler.removeCallbacks(observeIdleCloseTask);
            previewListeners.add(listener);
            getNativeHandle();
            if (liveDirect) {
                notifyStateChanged();
                notifyFrameAvailable();
                return;
            }
            if (hasRenderedOutput) {
                notifyFrameAvailable();
            }
            if (!connecting) {
                startConnect(true);
            }
        }

        public void detachPreview(SessionUiListener listener) {
            if (listener != null) {
                previewListeners.remove(listener);
            }
            if (!destroyed.get() && uiListener == null && previewListeners.isEmpty()) {
                if (lastDetachedMs == 0L) {
                    lastDetachedMs = System.currentTimeMillis();
                }
                pool.mainHandler.removeCallbacks(idleEvictTask);
                pool.mainHandler.postDelayed(idleEvictTask, IDLE_EVICT_MS);
                RexSocketClient current = rexClient;
                if (current != null && current.isObserveOnly()) {
                    pool.mainHandler.removeCallbacks(observeIdleCloseTask);
                    pool.mainHandler.postDelayed(observeIdleCloseTask, OBSERVE_IDLE_CLOSE_MS);
                }
            }
        }

        private void upgradeObserveClientAsync(
                final RexSocketClient target,
                final int cols,
                final int rows,
                final int cellW,
                final int cellH) {
            if (target == null || destroyed.get()) return;
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    if (destroyed.get() || rexClient != target) return;
                    boolean ok = target.upgradeToInteractive(cols, rows, cellW, cellH);
                    if (ok && !destroyed.get() && rexClient == target && !target.isObserveOnly()) {
                        // Re-send latest volatile geometry in case layout/onSizeChanged updated
                        // lastCols/lastRows while session.own_block was in flight.
                        int curCols = lastCols;
                        int curRows = lastRows;
                        int curCellW = lastCellW;
                        int curCellH = lastCellH;
                        if (curCols >= 20 && curRows >= 6
                                && (curCols != cols || curRows != rows
                                        || curCellW != cellW || curCellH != cellH)) {
                            target.sendResize(curCols, curRows, curCellW, curCellH);
                        }
                    } else if (!ok && !destroyed.get() && rexClient == target && hasAttachedUi()) {
                        pool.mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                if (!destroyed.get() && rexClient == target && hasAttachedUi()) {
                                    forceReconnect();
                                }
                            }
                        });
                    }
                }
            });
        }

        private void fetchPreviewPeekOnce() {
            if (destroyed.get() || liveDirect || previewListeners.isEmpty()) return;
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    if (destroyed.get() || liveDirect || previewListeners.isEmpty()) return;
                    final FleetModels.ActionResult res = FleetClient.fetchPeek(
                            pool.appCtx, host, sessionId, 80);
                    if (destroyed.get() || liveDirect || previewListeners.isEmpty()) return;
                    if (res.ok && res.json != null) {
                        String nextPwd = res.json.optString("pwd", "").trim();
                        if (!nextPwd.isEmpty() && !nextPwd.equals(pwd)) {
                            pwd = nextPwd;
                            notifyStateChanged();
                        }
                        String content = FleetClient.extractPeekText(res.json);
                        if (!content.equals(lastFallbackText) || !hasRenderedOutput) {
                            lastFallbackText = content;
                            String vt = content.replace("\n", "\r\n");
                            byte[] bytes = vt.getBytes(StandardCharsets.UTF_8);
                            synchronized (nativeLock) {
                                if (!destroyed.get() && !liveDirect && nativeHandle != 0L) {
                                    GhosttyNative.nativeReset(nativeHandle);
                                    GhosttyNative.nativeWriteVt(nativeHandle, bytes, 0, bytes.length);
                                    hasRenderedOutput = true;
                                }
                            }
                            notifyFrameAvailable();
                        }
                    }
                }
            });
        }

        public void forceReconnect() {
            if (destroyed.get()) return;
            lastActiveMs = System.currentTimeMillis();
            pool.mainHandler.removeCallbacks(reconnectTask);
            pool.mainHandler.removeCallbacks(fallbackPollTask);
            pool.mainHandler.removeCallbacks(observeIdleCloseTask);
            reconnectAttempt = 0;
            synchronized (connectionLock) {
                RexSocketClient old = rexClient;
                rexClient = null;
                liveDirect = false;
                fallbackPeek = false;
                connecting = false;
                if (old != null) {
                    old.close();
                }
            }
            startConnect(false);
        }

        public void sendInput(final String utf8) {
            if (destroyed.get() || utf8 == null || utf8.isEmpty()) return;
            lastActiveMs = System.currentTimeMillis();
            RexSocketClient c = rexClient;
            if (liveDirect && c != null) {
                c.sendInput(utf8);
                return;
            }
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    if (destroyed.get()) return;
                    FleetClient.sendRawKeys(pool.appCtx, host, sessionId, utf8);
                    if (!destroyed.get() && (fallbackPeek || uiListener != null) && !liveDirect) {
                        pool.mainHandler.postDelayed(new Runnable() {
                            @Override
                            public void run() {
                                if (!destroyed.get() && !liveDirect && uiListener != null) {
                                    pollFallbackOnce();
                                }
                            }
                        }, 220L);
                    }
                }
            });
        }

        public void sendPaste(String text) {
            if (destroyed.get() || text == null || text.isEmpty()) return;
            lastActiveMs = System.currentTimeMillis();
            RexSocketClient c = rexClient;
            if (liveDirect && c != null) {
                c.sendBracketedPaste(text);
                return;
            }
            sendInput(text);
        }

        public void sendResize(int cols, int rows, int cellW, int cellH) {
            if (destroyed.get()) return;
            if (cols < 20 || rows < 6) return;
            lastCols = cols;
            lastRows = rows;
            if (cellW > 0) lastCellW = cellW;
            if (cellH > 0) lastCellH = cellH;

            synchronized (nativeLock) {
                if (nativeHandle != 0L) {
                    GhosttyNative.nativeResize(nativeHandle, lastCols, lastRows, lastCellW, lastCellH);
                }
            }

            RexSocketClient c = rexClient;
            if (liveDirect && c != null && !c.isObserveOnly()) {
                c.sendResize(lastCols, lastRows, lastCellW, lastCellH);
            }
        }

        public void closeAndDestroy() {
            if (!destroyed.compareAndSet(false, true)) return;
            uiListener = null;
            previewListeners.clear();
            pool.mainHandler.removeCallbacks(idleEvictTask);
            pool.mainHandler.removeCallbacks(observeIdleCloseTask);
            pool.mainHandler.removeCallbacks(reconnectTask);
            pool.mainHandler.removeCallbacks(fallbackPollTask);
            pool.mainHandler.removeCallbacks(frameNotifyTask);
            pool.mainHandler.removeCallbacks(stateNotifyTask);

            RexSocketClient old;
            synchronized (connectionLock) {
                old = rexClient;
                rexClient = null;
                liveDirect = false;
                fallbackPeek = false;
                connecting = false;
            }
            if (old != null) {
                old.close();
            }

            synchronized (nativeLock) {
                long h = nativeHandle;
                nativeHandle = 0L;
                if (h != 0L) {
                    GhosttyNative.nativeRelease(h);
                }
            }

            pool.removeSession(key, this);
        }

        void triggerNetworkReconnect() {
            if (destroyed.get() || liveDirect || connecting) return;
            reconnectAttempt = 0;
            pool.mainHandler.removeCallbacks(reconnectTask);
            startConnect(!hasAttachedUi());
        }

        void triggerPreviewReconnect() {
            if (destroyed.get() || liveDirect || connecting || uiListener != null || previewListeners.isEmpty()) return;
            pool.mainHandler.removeCallbacks(observeIdleCloseTask);
            startConnect(true);
        }

        private void startConnect(final boolean observeOnly) {
            if (destroyed.get() || sessionId.isEmpty()) return;
            if (getNativeHandle() == 0L) {
                notifyStateChanged();
                return;
            }

            final RexSocketClient[] holder = new RexSocketClient[1];
            final RexSocketClient client = new RexSocketClient(
                    host,
                    activeBaseUrl,
                    sessionId,
                    blockId,
                    new RexSocketClient.Callback() {
                        @Override
                        public void onConnected(String liveBlockId) {
                            if (destroyed.get() || rexClient != holder[0]) return;
                            reconnectAttempt = 0;
                            if (nonEmpty(liveBlockId)) {
                                blockId = liveBlockId.trim();
                            }
                            liveDirect = true;
                            connecting = false;
                            fallbackPeek = false;
                            lastFallbackText = "";
                            pool.mainHandler.removeCallbacks(fallbackPollTask);
                            pool.mainHandler.removeCallbacks(reconnectTask);
                            if (holder[0].isObserveOnly()) {
                                if (hasAttachedUi()) {
                                    upgradeObserveClientAsync(
                                            holder[0], lastCols, lastRows, lastCellW, lastCellH);
                                } else if (previewListeners.isEmpty()) {
                                    pool.mainHandler.removeCallbacks(observeIdleCloseTask);
                                    pool.mainHandler.postDelayed(observeIdleCloseTask, OBSERVE_IDLE_CLOSE_MS);
                                }
                            }
                            notifyStateChanged();
                        }

                        @Override
                        public void onSnapshot(byte[] snapshotBytes, int len) {
                            if (destroyed.get() || rexClient != holder[0]) return;
                            if (snapshotBytes == null || len <= 0) return;
                            boolean ok = false;
                            boolean interactive = !holder[0].isObserveOnly() || hasAttachedUi();
                            synchronized (nativeLock) {
                                if (!destroyed.get() && nativeHandle != 0L) {
                                    ok = GhosttyNative.nativeRestoreSnapshot(nativeHandle, snapshotBytes, len);
                                    if (ok) {
                                        if (interactive) {
                                            GhosttyNative.nativeResize(
                                                    nativeHandle, lastCols, lastRows, lastCellW, lastCellH);
                                        }
                                        hasRenderedOutput = true;
                                    }
                                }
                            }
                            if (ok) {
                                notifyFrameAvailable();
                                persistVtCacheAsync(false);
                            } else {
                                // Rex 1.0.1 GHOSTSNP schema differs from libghostty-vt; seamlessly fetch
                                // full TrueColor VT restore via com.superlogical.terminal.format (same as rex-attach).
                                final RexSocketClient activeClient = holder[0];
                                FleetClient.runAsync(new Runnable() {
                                    @Override
                                    public void run() {
                                        if (destroyed.get() || rexClient != activeClient) return;
                                        String vt = activeClient.fetchVtRestore();
                                        if (vt == null || vt.isEmpty() || destroyed.get() || rexClient != activeClient) {
                                            return;
                                        }
                                        byte[] vtBytes = vt.getBytes(StandardCharsets.UTF_8);
                                        boolean activeInteractive = !activeClient.isObserveOnly() || hasAttachedUi();
                                        synchronized (nativeLock) {
                                            if (!destroyed.get() && nativeHandle != 0L) {
                                                GhosttyNative.nativeReset(nativeHandle);
                                                if (activeInteractive) {
                                                    GhosttyNative.nativeResize(
                                                            nativeHandle, lastCols, lastRows, lastCellW, lastCellH);
                                                }
                                                GhosttyNative.nativeWriteVt(nativeHandle, vtBytes, 0, vtBytes.length);
                                                hasRenderedOutput = true;
                                            }
                                        }
                                        notifyFrameAvailable();
                                        persistVtCacheAsync(false);
                                    }
                                });
                            }
                        }

                        @Override
                        public void onVtBytes(byte[] vtBytes, int offset, int len) {
                            if (destroyed.get() || rexClient != holder[0]) return;
                            if (vtBytes == null || len <= 0) return;
                            synchronized (nativeLock) {
                                if (!destroyed.get() && nativeHandle != 0L) {
                                    GhosttyNative.nativeWriteVt(nativeHandle, vtBytes, offset, len);
                                    hasRenderedOutput = true;
                                }
                            }
                            notifyFrameAvailable();
                            persistVtCacheAsync(false);
                        }

                        @Override
                        public void onDisconnected(String reason) {
                            if (destroyed.get() || rexClient != holder[0]) return;
                            synchronized (connectionLock) {
                                if (rexClient != holder[0]) return;
                                rexClient = null;
                                liveDirect = false;
                                connecting = false;
                            }
                            notifyStateChanged();
                            if (hasAttachedUi()) {
                                startFallbackPeek();
                                scheduleBackoffReconnect();
                            } else if (!previewListeners.isEmpty()) {
                                long now = System.currentTimeMillis();
                                if (!hasRenderedOutput || (now - lastPreviewPeekMs) >= 4000L) {
                                    lastPreviewPeekMs = now;
                                    fetchPreviewPeekOnce();
                                }
                            } else if (wasRecentlyActive(RECENT_ACTIVE_MS)) {
                                scheduleBackoffReconnect();
                            }
                        }

                        @Override
                        public void onMetadata(String nextStatus, String nextTitle, String nextPwd) {
                            if (destroyed.get() || rexClient != holder[0]) return;
                            boolean changed = false;
                            if (nonEmpty(nextStatus) && !nextStatus.equals(status)) {
                                status = nextStatus.trim();
                                changed = true;
                            }
                            if (nonEmpty(nextTitle) && !nextTitle.equals(title)) {
                                title = nextTitle.trim();
                                changed = true;
                            }
                            if (nonEmpty(nextPwd) && !nextPwd.equals(pwd)) {
                                pwd = nextPwd.trim();
                                changed = true;
                            }
                            if (changed) {
                                notifyStateChanged();
                            }
                        }

                        @Override
                        public void onClipboardWritten(final String text) {
                            if (destroyed.get() || rexClient != holder[0]) return;
                            if (text == null || text.isEmpty()) return;
                            pool.mainHandler.post(new Runnable() {
                                @Override
                                public void run() {
                                    if (destroyed.get()) return;
                                    try {
                                        ClipboardManager cm = (ClipboardManager) pool.appCtx
                                                .getSystemService(Context.CLIPBOARD_SERVICE);
                                        if (cm != null) {
                                            cm.setPrimaryClip(ClipData.newPlainText("rex-terminal", text));
                                        }
                                    } catch (Exception e) {
                                        Log.w(TAG, "ClipboardManager write failed: " + e.getMessage());
                                    }
                                    SessionUiListener l = uiListener;
                                    if (l != null) {
                                        l.onToast("Copied from terminal (" + text.length() + " chars)", false);
                                    }
                                }
                            });
                        }
                    }
            );
            holder[0] = client;

            RexSocketClient previous;
            synchronized (connectionLock) {
                if (destroyed.get()) return;
                previous = rexClient;
                rexClient = client;
                liveDirect = false;
                connecting = true;
            }
            if (previous != null) {
                previous.close();
            }

            notifyStateChanged();
            client.connectAsync(lastCols, lastRows, lastCellW, lastCellH, observeOnly);
        }

        private File getVtCacheFile() {
            File dir = new File(pool.appCtx.getFilesDir(), VT_CACHE_DIR);
            String safeName = key.replaceAll("[^A-Za-z0-9._-]", "_") + ".vt";
            return new File(dir, safeName);
        }

        private void hydrateFromDiskCacheAsync() {
            if (destroyed.get() || liveDirect || hasRenderedOutput) return;
            if (!diskHydrateStarted.compareAndSet(false, true)) return;
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    if (destroyed.get() || liveDirect || hasRenderedOutput) return;
                    try {
                        File cacheFile = getVtCacheFile();
                        byte[] data = null;
                        synchronized (VT_CACHE_IO_LOCK) {
                            if (!cacheFile.isFile()) return;
                            long fileLen = cacheFile.length();
                            if (fileLen <= 0L || fileLen > VT_CACHE_MAX_BYTES) return;
                            ByteArrayOutputStream baos = new ByteArrayOutputStream((int) fileLen);
                            byte[] buf = new byte[4096];
                            try (FileInputStream fis = new FileInputStream(cacheFile)) {
                                int n;
                                while ((n = fis.read(buf)) != -1) {
                                    if (baos.size() + n > VT_CACHE_MAX_BYTES) {
                                        return;
                                    }
                                    baos.write(buf, 0, n);
                                }
                            }
                            data = baos.toByteArray();
                        }
                        if (data == null || data.length == 0) return;
                        boolean hydrated = false;
                        synchronized (nativeLock) {
                            if (!destroyed.get() && !liveDirect && !hasRenderedOutput && nativeHandle != 0L) {
                                GhosttyNative.nativeWriteVt(nativeHandle, data, 0, data.length);
                                hasRenderedOutput = true;
                                hydrated = true;
                            }
                        }
                        if (hydrated) {
                            notifyFrameAvailable();
                        }
                    } catch (Throwable t) {
                        Log.d(TAG, "VT disk cache hydrate skipped (" + key + "): " + t.getMessage());
                    }
                }
            });
        }

        private void persistVtCacheAsync(boolean force) {
            if (destroyed.get() || !hasRenderedOutput) return;
            long now = System.currentTimeMillis();
            if (!force && (now - lastVtCacheWriteMs) < VT_CACHE_THROTTLE_MS) return;
            if (!vtCacheWriteInFlight.compareAndSet(false, true)) return;
            lastVtCacheWriteMs = now;

            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    try {
                        byte[] vtBytes = null;
                        synchronized (nativeLock) {
                            if (!destroyed.get() && nativeHandle != 0L) {
                                vtBytes = GhosttyNative.nativeFormatViewportVt(nativeHandle);
                            }
                        }
                        if (vtBytes == null || vtBytes.length == 0) return;

                        int offset = 0;
                        int writeLen = vtBytes.length;
                        if (writeLen > VT_CACHE_MAX_BYTES) {
                            int minStart = vtBytes.length - VT_CACHE_MAX_BYTES;
                            int nl = -1;
                            for (int i = minStart; i < vtBytes.length; i++) {
                                if (vtBytes[i] == '\n') {
                                    nl = i + 1;
                                    break;
                                }
                            }
                            if (nl < 0 || nl >= vtBytes.length) return;
                            offset = nl;
                            writeLen = vtBytes.length - nl;
                            if (writeLen <= 0 || writeLen > VT_CACHE_MAX_BYTES) return;
                        }

                        synchronized (VT_CACHE_IO_LOCK) {
                            File dir = new File(pool.appCtx.getFilesDir(), VT_CACHE_DIR);
                            if (!dir.exists() && !dir.mkdirs() && !dir.isDirectory()) return;
                            File target = getVtCacheFile();
                            File tmp = new File(dir, target.getName() + ".tmp");
                            try (FileOutputStream fos = new FileOutputStream(tmp)) {
                                fos.write(vtBytes, offset, writeLen);
                                fos.flush();
                            }
                            if (!tmp.renameTo(target)) {
                                if (target.exists()) {
                                    //noinspection ResultOfMethodCallIgnored
                                    target.delete();
                                }
                                if (!tmp.renameTo(target)) {
                                    //noinspection ResultOfMethodCallIgnored
                                    tmp.delete();
                                    return;
                                }
                            }
                            pruneVtCacheDir(dir);
                        }
                    } catch (Throwable t) {
                        Log.d(TAG, "VT disk cache write skipped (" + key + "): " + t.getMessage());
                    } finally {
                        vtCacheWriteInFlight.set(false);
                    }
                }
            });
        }

        private static void pruneVtCacheDir(File dir) {
            File[] files = dir.listFiles();
            if (files == null || files.length <= VT_CACHE_MAX_FILES) return;
            List<File> vtFiles = new ArrayList<>(files.length);
            for (File f : files) {
                if (f != null && f.isFile() && f.getName().endsWith(".vt")) {
                    vtFiles.add(f);
                }
            }
            if (vtFiles.size() <= VT_CACHE_MAX_FILES) return;
            File[] sorted = vtFiles.toArray(new File[0]);
            Arrays.sort(sorted, new Comparator<File>() {
                @Override
                public int compare(File a, File b) {
                    return Long.compare(a.lastModified(), b.lastModified());
                }
            });
            int toDelete = sorted.length - VT_CACHE_MAX_FILES;
            for (int i = 0; i < toDelete; i++) {
                //noinspection ResultOfMethodCallIgnored
                sorted[i].delete();
            }
        }

        private void scheduleBackoffReconnect() {
            if (destroyed.get() || liveDirect || connecting) return;
            if (!hasAttachedUi() && !wasRecentlyActive(RECENT_ACTIVE_MS)) return;
            int attempt = reconnectAttempt;
            if (attempt >= MAX_AUTO_RECONNECT_ATTEMPTS) return;
            reconnectAttempt = attempt + 1;
            long delay = Math.min(MAX_BACKOFF_MS, BASE_BACKOFF_MS << Math.min(attempt, 5));
            pool.mainHandler.removeCallbacks(reconnectTask);
            pool.mainHandler.postDelayed(reconnectTask, delay);
        }

        private void startFallbackPeek() {
            if (destroyed.get() || fallbackPeek || liveDirect || uiListener == null) return;
            fallbackPeek = true;
            notifyStateChanged();
            pool.mainHandler.removeCallbacks(fallbackPollTask);
            pollFallbackOnce();
            pool.mainHandler.postDelayed(fallbackPollTask, FALLBACK_POLL_MS);
        }

        private void pollFallbackOnce() {
            if (destroyed.get() || liveDirect || uiListener == null) return;
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    if (destroyed.get() || liveDirect || uiListener == null) return;
                    final FleetModels.ActionResult res = FleetClient.fetchPeek(
                            pool.appCtx, host, sessionId, 160);
                    if (destroyed.get() || liveDirect || (!fallbackPeek && uiListener == null)) return;
                    if (res.ok && res.json != null) {
                        String nextPwd = res.json.optString("pwd", "").trim();
                        if (!nextPwd.isEmpty() && !nextPwd.equals(pwd)) {
                            pwd = nextPwd;
                            notifyStateChanged();
                        }
                        String content = FleetClient.extractPeekText(res.json);
                        if (!content.equals(lastFallbackText)) {
                            lastFallbackText = content;
                            String vt = content.replace("\n", "\r\n");
                            byte[] bytes = vt.getBytes(StandardCharsets.UTF_8);
                            synchronized (nativeLock) {
                                if (!destroyed.get() && nativeHandle != 0L) {
                                    GhosttyNative.nativeReset(nativeHandle);
                                    GhosttyNative.nativeWriteVt(nativeHandle, bytes, 0, bytes.length);
                                    hasRenderedOutput = true;
                                }
                            }
                            notifyFrameAvailable();
                        }
                    }
                }
            });
        }

        private void notifyFrameAvailable() {
            if (destroyed.get() || (uiListener == null && previewListeners.isEmpty())) return;
            if (frameNotifyPending.compareAndSet(false, true)) {
                pool.mainHandler.post(frameNotifyTask);
            }
        }

        private void notifyStateChanged() {
            if (destroyed.get() || (uiListener == null && previewListeners.isEmpty())) return;
            pool.mainHandler.post(stateNotifyTask);
        }

        private void notifyToast(final String message, final boolean error) {
            if (destroyed.get() || uiListener == null) return;
            pool.mainHandler.post(new Runnable() {
                @Override
                public void run() {
                    SessionUiListener l = uiListener;
                    if (l != null && !destroyed.get()) {
                        l.onToast(message, error);
                    }
                }
            });
        }

        private static boolean nonEmpty(String s) {
            return s != null && !s.trim().isEmpty();
        }

        private static String safeOr(String s, String fallback) {
            return nonEmpty(s) ? s.trim() : fallback;
        }
    }
}
