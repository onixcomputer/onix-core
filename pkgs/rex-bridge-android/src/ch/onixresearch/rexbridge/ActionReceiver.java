package ch.onixresearch.rexbridge;

import android.app.NotificationManager;
import android.app.RemoteInput;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.List;

public final class ActionReceiver extends BroadcastReceiver {
    public static final String ACTION_APPROVE = "ch.onixresearch.rexbridge.ACTION_APPROVE";
    public static final String ACTION_DENY = "ch.onixresearch.rexbridge.ACTION_DENY";
    public static final String ACTION_BEAM = "ch.onixresearch.rexbridge.ACTION_BEAM";
    public static final String ACTION_INLINE_REPLY = "ch.onixresearch.rexbridge.ACTION_INLINE_REPLY";
    public static final String ACTION_KILN_ANSWER = "ch.onixresearch.rexbridge.ACTION_KILN_ANSWER";
    public static final String ACTION_KILN_REPLY = "ch.onixresearch.rexbridge.ACTION_KILN_REPLY";
    public static final String ACTION_WIDGET_CLIP = "ch.onixresearch.rexbridge.ACTION_WIDGET_CLIP";
    public static final String ACTION_WIDGET_REFRESH = "ch.onixresearch.rexbridge.ACTION_WIDGET_REFRESH";

    public static final String EXTRA_HOST = "extra_host";
    public static final String EXTRA_SESSION_ID = "extra_session_id";
    public static final String EXTRA_NOTIF_ID = "extra_notif_id";
    public static final String EXTRA_DECISION_ID = "extra_decision_id";
    public static final String EXTRA_ANSWER = "extra_answer";

    @Override
    public void onReceive(final Context context, final Intent intent) {
        if (intent == null || intent.getAction() == null) return;
        final String action = intent.getAction();

        if (Intent.ACTION_BOOT_COMPLETED.equals(action)
                || Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)) {
            FleetMonitorService.startIfEnabled(context);
            FleetWidgetProvider.updateAllWidgets(context, FleetClient.getCachedSnapshot(context));
            return;
        }

        final PendingResult pendingResult = goAsync();
        final Context appCtx = context.getApplicationContext();

        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                try {
                    handleAction(appCtx, action, intent);
                } finally {
                    pendingResult.finish();
                }
            }
        });
    }

    private static void handleAction(Context ctx, String action, Intent intent) {
        int notifId = intent.getIntExtra(EXTRA_NOTIF_ID, 0);

        if (ACTION_APPROVE.equals(action)) {
            String host = intent.getStringExtra(EXTRA_HOST);
            String sess = intent.getStringExtra(EXTRA_SESSION_ID);
            FleetModels.ActionResult res = FleetClient.sendApprove(ctx, host, sess);
            if (res.ok) {
                cancelSessionNotification(ctx, notifId, host, sess);
                toast(ctx, "Approved (y)");
                refreshLiveUpdateAfterAction(ctx, host, sess);
            } else {
                toast(ctx, "Approve failed: " + res.message);
            }
            return;
        }

        if (ACTION_DENY.equals(action)) {
            String host = intent.getStringExtra(EXTRA_HOST);
            String sess = intent.getStringExtra(EXTRA_SESSION_ID);
            FleetModels.ActionResult res = FleetClient.sendDeny(ctx, host, sess);
            if (res.ok) {
                cancelSessionNotification(ctx, notifId, host, sess);
                toast(ctx, "Denied (n)");
                refreshLiveUpdateAfterAction(ctx, host, sess);
            } else {
                toast(ctx, "Deny failed: " + res.message);
            }
            return;
        }

        if (ACTION_BEAM.equals(action)) {
            String host = intent.getStringExtra(EXTRA_HOST);
            String sess = intent.getStringExtra(EXTRA_SESSION_ID);
            FleetModels.ActionResult res = FleetClient.beamSession(ctx, host, sess);
            if (res.ok && notifId > 0) NotificationHelper.cancel(ctx, notifId);
            toast(ctx, res.ok ? "Beamed to desktop" : ("Beam failed: " + res.message));
            return;
        }

        if (ACTION_INLINE_REPLY.equals(action)) {
            String host = intent.getStringExtra(EXTRA_HOST);
            String sess = intent.getStringExtra(EXTRA_SESSION_ID);
            Bundle remoteInput = RemoteInput.getResultsFromIntent(intent);
            CharSequence seq = remoteInput != null ? remoteInput.getCharSequence(NotificationHelper.KEY_REMOTE_REPLY) : null;
            String reply = seq != null ? seq.toString().trim() : "";
            if (reply.isEmpty()) return;
            FleetModels.ActionResult res = FleetClient.sendTextInput(ctx, host, sess, reply);
            if (res.ok && notifId > 0) NotificationHelper.cancel(ctx, notifId);
            toast(ctx, res.ok ? ("Sent: " + reply) : ("Reply failed: " + res.message));
            return;
        }

        if (ACTION_KILN_ANSWER.equals(action)) {
            String decisionId = intent.getStringExtra(EXTRA_DECISION_ID);
            String answer = intent.getStringExtra(EXTRA_ANSWER);
            if (decisionId == null || answer == null) return;
            FleetModels.ActionResult res = FleetClient.answerKiln(ctx, decisionId, answer);
            if (res.ok && notifId > 0) NotificationHelper.cancel(ctx, notifId);
            toast(ctx, res.ok ? ("Kiln answered: " + answer) : ("Kiln error: " + res.message));
            return;
        }

        if (ACTION_KILN_REPLY.equals(action)) {
            String decisionId = intent.getStringExtra(EXTRA_DECISION_ID);
            Bundle remoteInput = RemoteInput.getResultsFromIntent(intent);
            CharSequence seq = remoteInput != null ? remoteInput.getCharSequence(NotificationHelper.KEY_REMOTE_REPLY) : null;
            String answer = seq != null ? seq.toString().trim() : "";
            if (decisionId == null || answer.isEmpty()) return;
            FleetModels.ActionResult res = FleetClient.answerKiln(ctx, decisionId, answer);
            if (res.ok && notifId > 0) NotificationHelper.cancel(ctx, notifId);
            toast(ctx, res.ok ? ("Kiln answered: " + answer) : ("Kiln error: " + res.message));
            return;
        }

        if (ACTION_WIDGET_CLIP.equals(action)) {
            FleetModels.ActionResult res = FleetClient.pullClipboard(ctx);
            if (res.ok && res.json != null) {
                final String text = res.json.optString("text", "");
                if (!text.isEmpty()) {
                    new Handler(Looper.getMainLooper()).post(new Runnable() {
                        @Override
                        public void run() {
                            ClipboardManager cm = (ClipboardManager) ctx.getSystemService(Context.CLIPBOARD_SERVICE);
                            if (cm != null) {
                                cm.setPrimaryClip(ClipData.newPlainText("Rex Fleet", text));
                            }
                            String preview = text.length() > 48 ? text.substring(0, 48) + "…" : text;
                            Toast.makeText(ctx, "Pulled clip: " + preview, Toast.LENGTH_SHORT).show();
                        }
                    });
                } else {
                    toast(ctx, "Fleet clipboard is empty");
                }
            } else {
                toast(ctx, "Clip pull failed: " + res.message);
            }
            return;
        }

        if (ACTION_WIDGET_REFRESH.equals(action)) {
            FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(ctx);
            FleetWidgetProvider.updateAllWidgets(ctx, snap != null ? snap : FleetClient.getCachedSnapshot(ctx));
            FleetTileService.requestRefresh(ctx);
            toast(ctx, snap != null ? "Rex fleet refreshed" : "Rex fleet offline");
        }
    }

    private static void cancelSessionNotification(Context ctx, int notifId, String host, String sess) {
        if (notifId > 0 && notifId != NotificationHelper.NOTIF_ID_SERVICE) {
            NotificationHelper.cancel(ctx, notifId);
        } else if (host != null && sess != null) {
            NotificationHelper.cancel(ctx, NotificationHelper.sessionNotificationId(host + "/" + sess));
        }
    }

    private static void refreshLiveUpdateAfterAction(Context ctx, String host, String sessionId) {
        FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(ctx);
        if (snap == null) {
            snap = FleetClient.getCachedSnapshot(ctx);
        }
        if (snap != null) {
            snap = clearActedBlockedSession(snap, host, sessionId);
            NotificationManager nm = ctx.getSystemService(NotificationManager.class);
            if (nm != null && (FleetMonitorService.isRunning() || BridgePrefs.isMonitorEnabled(ctx))) {
                try {
                    nm.notify(NotificationHelper.NOTIF_ID_SERVICE,
                            NotificationHelper.buildLiveUpdateNotification(ctx, snap));
                } catch (SecurityException ignored) {}
            }
            FleetWidgetProvider.updateAllWidgets(ctx, snap);
            FleetTileService.requestRefresh(ctx);
        }
        Intent broadcast = new Intent(FleetMonitorService.ACTION_BROADCAST_UPDATE);
        broadcast.setPackage(ctx.getPackageName());
        ctx.sendBroadcast(broadcast);
    }

    private static FleetModels.FleetSnapshot clearActedBlockedSession(
            FleetModels.FleetSnapshot snap, String host, String sessionId) {
        if (snap == null || snap.sessions == null || host == null || sessionId == null) {
            return snap;
        }
        boolean modified = false;
        List<FleetModels.SessionInfo> updated = new ArrayList<>(snap.sessions.size());
        for (FleetModels.SessionInfo s : snap.sessions) {
            if (s != null && s.needsAttention()
                    && host.equals(s.host) && sessionId.equals(s.id)) {
                updated.add(new FleetModels.SessionInfo(
                        s.host, s.hostId, s.id, s.blockId,
                        s.label, "working", "", s.local, s.openInNiri));
                modified = true;
            } else {
                updated.add(s);
            }
        }
        if (!modified) return snap;
        int nextAttn = Math.max(0, snap.attentionCount - 1);
        return new FleetModels.FleetSnapshot(
                snap.activeBaseUrl, snap.tailnetUrl, nextAttn,
                snap.hosts, updated, snap.ports,
                snap.kilnReachable, snap.kilnDecisions, snap.kilnClaimsCount, snap.rawJson);
    }

    private static void toast(final Context ctx, final String msg) {
        new Handler(Looper.getMainLooper()).post(new Runnable() {
            @Override
            public void run() {
                Toast.makeText(ctx, msg, Toast.LENGTH_SHORT).show();
            }
        });
    }
}
