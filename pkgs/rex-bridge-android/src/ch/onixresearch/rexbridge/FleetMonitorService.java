package ch.onixresearch.rexbridge;

import android.app.Notification;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.util.Log;

import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;

public final class FleetMonitorService extends Service {
    private static final String TAG = "RexFleetMonitor";
    public static final String ACTION_START = "ch.onixresearch.rexbridge.START_MONITOR";
    public static final String ACTION_STOP = "ch.onixresearch.rexbridge.STOP_MONITOR";
    public static final String ACTION_BROADCAST_UPDATE = "ch.onixresearch.rexbridge.FLEET_UPDATED";

    private static volatile boolean sRunning = false;

    private final AtomicBoolean running = new AtomicBoolean(false);
    private Thread workerThread;
    private final Map<String, String> lastSessionStates = new HashMap<>();
    private final Set<String> notifiedKilnIds = new HashSet<>();

    public static boolean isRunning() {
        return sRunning;
    }

    public static void startIfEnabled(Context ctx) {
        if (!BridgePrefs.isMonitorEnabled(ctx)) return;
        start(ctx);
    }

    public static void start(Context ctx) {
        Intent intent = new Intent(ctx, FleetMonitorService.class);
        intent.setAction(ACTION_START);
        try {
            ctx.startForegroundService(intent);
        } catch (Exception e) {
            Log.w(TAG, "Unable to start foreground service: " + e.getMessage());
        }
    }

    public static void stop(Context ctx) {
        Intent intent = new Intent(ctx, FleetMonitorService.class);
        intent.setAction(ACTION_STOP);
        try {
            ctx.stopService(intent);
        } catch (Exception ignored) {}
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && ACTION_STOP.equals(intent.getAction())) {
            stopSelf();
            return START_NOT_STICKY;
        }

        Notification notif = NotificationHelper.buildServiceNotification(this, "Connecting to fleet…");
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NotificationHelper.NOTIF_ID_SERVICE, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
        } else {
            startForeground(NotificationHelper.NOTIF_ID_SERVICE, notif);
        }

        if (running.compareAndSet(false, true)) {
            sRunning = true;
            workerThread = new Thread(new Runnable() {
                @Override
                public void run() {
                    monitorLoop();
                }
            }, "rex-fleet-monitor");
            workerThread.start();
        }
        return START_STICKY;
    }

    private void monitorLoop() {
        int backoffMs = 2000;
        while (running.get()) {
            boolean streamed = FleetClient.streamEventsOnce(this, new FleetClient.SseListener() {
                @Override
                public void onSnapshot(FleetModels.FleetSnapshot snapshot) {
                    handleSnapshot(snapshot);
                }
            }, running);

            if (!running.get()) break;

            if (streamed) {
                backoffMs = 2000;
            } else {
                // Fallback poll on /api/status + /api/kiln
                FleetModels.FleetSnapshot pollSnap = FleetClient.fetchStatus(this);
                if (pollSnap != null) {
                    handleSnapshot(pollSnap);
                    backoffMs = 15000;
                } else {
                    updateOngoing("Fleet offline — retrying…");
                    backoffMs = Math.min(30000, Math.max(5000, backoffMs * 2));
                }
            }

            try {
                Thread.sleep(backoffMs);
            } catch (InterruptedException ignored) {
                break;
            }
        }
    }

    private void handleSnapshot(FleetModels.FleetSnapshot snap) {
        if (snap == null) return;

        updateOngoingLive(snap);

        Set<String> seenSessions = new HashSet<>();
        for (FleetModels.SessionInfo s : snap.sessions) {
            String key = s.uniqueKey();
            seenSessions.add(key);
            String prevState = lastSessionStates.get(key);
            lastSessionStates.put(key, s.status);

            if (s.needsAttention()) {
                boolean newlyAttention = prevState == null
                        || (!"blocked".equalsIgnoreCase(prevState) && !"error".equalsIgnoreCase(prevState));
                if (newlyAttention) {
                    NotificationHelper.postSessionAttention(this, s);
                }
            } else if ("blocked".equalsIgnoreCase(prevState) || "error".equalsIgnoreCase(prevState)) {
                NotificationHelper.cancel(this, NotificationHelper.sessionNotificationId(key));
            }
        }

        // Clear notifications for sessions that disappeared
        Set<String> removed = new HashSet<>();
        for (String oldKey : lastSessionStates.keySet()) {
            if (!seenSessions.contains(oldKey)) {
                removed.add(oldKey);
            }
        }
        for (String key : removed) {
            lastSessionStates.remove(key);
            NotificationHelper.cancel(this, NotificationHelper.sessionNotificationId(key));
        }

        // Kiln decisions
        Set<String> activeKilnIds = new HashSet<>();
        for (FleetModels.KilnDecision d : snap.kilnDecisions) {
            activeKilnIds.add(d.id);
            if (!notifiedKilnIds.contains(d.id)) {
                notifiedKilnIds.add(d.id);
                NotificationHelper.postKilnDecision(this, d);
            }
        }
        Set<String> resolvedKiln = new HashSet<>();
        for (String id : notifiedKilnIds) {
            if (!activeKilnIds.contains(id)) {
                resolvedKiln.add(id);
            }
        }
        for (String id : resolvedKiln) {
            notifiedKilnIds.remove(id);
            NotificationHelper.cancel(this, NotificationHelper.kilnNotificationId(id));
        }

        FleetWidgetProvider.updateAllWidgets(this, snap);
        FleetTileService.requestRefresh(this);

        Intent broadcast = new Intent(ACTION_BROADCAST_UPDATE);
        broadcast.setPackage(getPackageName());
        sendBroadcast(broadcast);
    }

    private void updateOngoingLive(FleetModels.FleetSnapshot snap) {
        NotificationManager nm = getSystemService(NotificationManager.class);
        if (nm != null) {
            try {
                nm.notify(NotificationHelper.NOTIF_ID_SERVICE,
                        NotificationHelper.buildLiveUpdateNotification(this, snap));
            } catch (SecurityException ignored) {}
        }
    }

    private void updateOngoing(String subtitle) {
        NotificationManager nm = getSystemService(NotificationManager.class);
        if (nm != null) {
            try {
                nm.notify(NotificationHelper.NOTIF_ID_SERVICE,
                        NotificationHelper.buildServiceNotification(this, subtitle));
            } catch (SecurityException ignored) {}
        }
    }

    @Override
    public void onDestroy() {
        running.set(false);
        sRunning = false;
        if (workerThread != null) {
            workerThread.interrupt();
        }
        super.onDestroy();
    }
}
