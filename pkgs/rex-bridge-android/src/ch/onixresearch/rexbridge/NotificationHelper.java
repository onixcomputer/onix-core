package ch.onixresearch.rexbridge;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;

import java.lang.reflect.Method;

public final class NotificationHelper {
    public static final String CHANNEL_MONITOR = "rex_monitor";
    public static final String CHANNEL_ATTENTION = "rex_attention";
    public static final String CHANNEL_KILN = "rex_kiln";

    public static final int NOTIF_ID_SERVICE = 1001;
    public static final String KEY_REMOTE_REPLY = "key_rex_reply";

    private NotificationHelper() {}

    public static void ensureChannels(Context ctx) {
        NotificationManager nm = ctx.getSystemService(NotificationManager.class);
        if (nm == null) return;

        NotificationChannel monitor = new NotificationChannel(
                CHANNEL_MONITOR, "Rex Fleet Monitor", NotificationManager.IMPORTANCE_LOW);
        monitor.setDescription("Persistent background connection to Rex Port Mesh");
        monitor.setShowBadge(false);
        monitor.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
        nm.createNotificationChannel(monitor);

        NotificationChannel attn = new NotificationChannel(
                CHANNEL_ATTENTION, "Blocked & Error Sessions", NotificationManager.IMPORTANCE_HIGH);
        attn.setDescription("Actionable alerts when a Rex agent needs input or hits an error");
        attn.enableVibration(true);
        nm.createNotificationChannel(attn);

        NotificationChannel kiln = new NotificationChannel(
                CHANNEL_KILN, "Kiln Decisions", NotificationManager.IMPORTANCE_HIGH);
        kiln.setDescription("Interactive decision requests from Kiln");
        kiln.enableVibration(true);
        nm.createNotificationChannel(kiln);
    }

    public static Notification buildServiceNotification(Context ctx, String subtitle) {
        ensureChannels(ctx);
        Intent mainIntent = new Intent(ctx, MainActivity.class);
        mainIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent pi = PendingIntent.getActivity(
                ctx, 1, mainIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Intent voiceIntent = new Intent(ctx, AssistActivity.class);
        voiceIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent voicePi = PendingIntent.getActivity(
                ctx, 2, voiceIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        return new Notification.Builder(ctx, CHANNEL_MONITOR)
                .setSmallIcon(R.drawable.ic_rex_tile)
                .setContentTitle("Rex Bridge")
                .setContentText(subtitle != null ? subtitle : "Monitoring fleet")
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(pi)
                .addAction(new Notification.Action.Builder(null, "🎤 Voice", voicePi).build())
                .build();
    }

    /**
     * Builds an Android 16 (API 36) lockscreen & status-bar Live Update notification
     * reflecting real-time fleet progress and surfacing 1-tap Approve / Deny actions
     * directly on the lockscreen whenever any Rex session is blocked.
     */
    public static Notification buildLiveUpdateNotification(Context ctx, FleetModels.FleetSnapshot snap) {
        ensureChannels(ctx);

        Intent voiceIntent = new Intent(ctx, AssistActivity.class);
        voiceIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent voicePi = PendingIntent.getActivity(
                ctx, 2, voiceIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        int total = 0;
        int working = 0;
        int blocked = 0;
        int done = 0;
        FleetModels.SessionInfo topBlocked = null;

        if (snap != null && snap.sessions != null) {
            total = snap.sessions.size();
            for (FleetModels.SessionInfo s : snap.sessions) {
                if (s == null) continue;
                if (s.needsAttention()) {
                    blocked++;
                    if (topBlocked == null) {
                        topBlocked = s;
                    }
                } else if ("working".equalsIgnoreCase(s.status)) {
                    working++;
                } else if ("done".equalsIgnoreCase(s.status)) {
                    done++;
                }
            }
        }

        String chipText;
        if (blocked > 0) {
            chipText = "⚠ " + blocked + " blocked";
        } else if (working > 0) {
            chipText = working + "/" + total + " live";
        } else if (done > 0) {
            chipText = done + "/" + total + " done";
        } else if (total > 0) {
            chipText = total + " live";
        } else {
            chipText = "Rex";
        }

        Notification.Builder builder = new Notification.Builder(ctx, CHANNEL_MONITOR)
                .setSmallIcon(R.drawable.ic_rex_tile)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .setProgress(total, done, working > 0 && done == 0);

        Bundle extras = new Bundle();
        extras.putBoolean("android.requestPromotedOngoing", true);
        builder.addExtras(extras);
        applyShortCriticalText(builder, chipText);

        if (topBlocked != null) {
            int sessionNotifId = sessionNotificationId(topBlocked.uniqueKey());

            Intent openIntent = new Intent(ctx, OpenPaneActivity.class);
            openIntent.putExtra(OpenPaneActivity.EXTRA_HOST, topBlocked.host);
            openIntent.putExtra(OpenPaneActivity.EXTRA_HOST_ID, topBlocked.hostId);
            openIntent.putExtra(OpenPaneActivity.EXTRA_SESSION_ID, topBlocked.id);
            openIntent.putExtra(OpenPaneActivity.EXTRA_BLOCK_ID, topBlocked.blockId);
            openIntent.putExtra(OpenPaneActivity.EXTRA_TITLE, topBlocked.cleanTitle());
            openIntent.putExtra(OpenPaneActivity.EXTRA_STATUS, topBlocked.status);
            openIntent.putExtra(OpenPaneActivity.EXTRA_NOTIF_ID, sessionNotifId);
            openIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            PendingIntent contentPi = PendingIntent.getActivity(
                    ctx, 10, openIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

            Intent approveIntent = new Intent(ctx, ActionReceiver.class);
            approveIntent.setAction(ActionReceiver.ACTION_APPROVE);
            approveIntent.setData(android.net.Uri.parse("rex://live-approve/"
                    + android.net.Uri.encode(topBlocked.host) + "/" + android.net.Uri.encode(topBlocked.id)));
            approveIntent.putExtra(ActionReceiver.EXTRA_HOST, topBlocked.host);
            approveIntent.putExtra(ActionReceiver.EXTRA_SESSION_ID, topBlocked.id);
            approveIntent.putExtra(ActionReceiver.EXTRA_NOTIF_ID, sessionNotifId);
            PendingIntent approvePi = PendingIntent.getBroadcast(
                    ctx, 101, approveIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

            Intent denyIntent = new Intent(ctx, ActionReceiver.class);
            denyIntent.setAction(ActionReceiver.ACTION_DENY);
            denyIntent.setData(android.net.Uri.parse("rex://live-deny/"
                    + android.net.Uri.encode(topBlocked.host) + "/" + android.net.Uri.encode(topBlocked.id)));
            denyIntent.putExtra(ActionReceiver.EXTRA_HOST, topBlocked.host);
            denyIntent.putExtra(ActionReceiver.EXTRA_SESSION_ID, topBlocked.id);
            denyIntent.putExtra(ActionReceiver.EXTRA_NOTIF_ID, sessionNotifId);
            PendingIntent denyPi = PendingIntent.getBroadcast(
                    ctx, 102, denyIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

            String slug = topBlocked.hostSlug(snap.activeBaseUrl);
            String title = FleetModels.statusGlyph(topBlocked.status) + " " + topBlocked.cleanTitle()
                    + " · " + slug + (blocked > 1 ? " (+" + (blocked - 1) + ")" : "");
            String prompt = (topBlocked.attentionMessage != null && !topBlocked.attentionMessage.isEmpty())
                    ? topBlocked.attentionMessage
                    : ("Needs approval · " + working + " working · " + total + " sessions");

            builder.setContentTitle(title)
                    .setContentText(prompt)
                    .setContentIntent(contentPi)
                    .addAction(new Notification.Action.Builder(null, "✓ Approve", approvePi).build())
                    .addAction(new Notification.Action.Builder(null, "✕ Deny", denyPi).build())
                    .addAction(new Notification.Action.Builder(null, "🎤 Voice", voicePi).build());
        } else {
            Intent mainIntent = new Intent(ctx, MainActivity.class);
            mainIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
            PendingIntent contentPi = PendingIntent.getActivity(
                    ctx, 1, mainIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

            String title = total > 0 ? ("Rex Fleet · " + total + " sessions") : "Rex Bridge";
            StringBuilder summary = new StringBuilder();
            if (snap == null) {
                summary.append("Monitoring fleet");
            } else {
                if (working > 0) {
                    summary.append(working).append(" working");
                }
                if (done > 0) {
                    if (summary.length() > 0) summary.append(" · ");
                    summary.append(done).append(" done");
                }
                int idle = Math.max(0, total - working - done - blocked);
                if (idle > 0) {
                    if (summary.length() > 0) summary.append(" · ");
                    summary.append(idle).append(" idle");
                }
                int kilnOpen = snap.kilnDecisions != null ? snap.kilnDecisions.size() : 0;
                if (kilnOpen > 0) {
                    if (summary.length() > 0) summary.append(" · ");
                    summary.append(kilnOpen).append(" kiln");
                }
                if (summary.length() == 0) {
                    summary.append("All hosts quiet");
                }
                String dots = snap.formatHostDots();
                if (dots != null && !dots.isEmpty()) {
                    summary.append("  ").append(dots);
                }
            }

            builder.setContentTitle(title)
                    .setContentText(summary.toString())
                    .setContentIntent(contentPi)
                    .addAction(new Notification.Action.Builder(null, "🎤 Voice", voicePi).build());
        }

        return builder.build();
    }

    private static void applyShortCriticalText(Notification.Builder builder, String chipText) {
        if (builder == null || chipText == null || chipText.isEmpty()) return;
        try {
            Method m = Notification.Builder.class.getMethod("setShortCriticalText", String.class);
            m.invoke(builder, chipText);
            return;
        } catch (NoSuchMethodException ignored) {
        } catch (Throwable ignored) {
            return;
        }
        try {
            Method m = Notification.Builder.class.getMethod("setShortCriticalText", CharSequence.class);
            m.invoke(builder, chipText);
        } catch (Throwable ignored) {}
    }

    public static int sessionNotificationId(String uniqueKey) {
        return 2000 + Math.abs(uniqueKey.hashCode() % 10000);
    }

    public static int kilnNotificationId(String decisionId) {
        return 20000 + Math.abs(decisionId.hashCode() % 10000);
    }

    public static void postSessionAttention(Context ctx, FleetModels.SessionInfo session) {
        ensureChannels(ctx);
        NotificationManager nm = ctx.getSystemService(NotificationManager.class);
        if (nm == null) return;

        int notifId = sessionNotificationId(session.uniqueKey());

        Intent openIntent = new Intent(ctx, OpenPaneActivity.class);
        openIntent.putExtra(OpenPaneActivity.EXTRA_HOST, session.host);
        openIntent.putExtra(OpenPaneActivity.EXTRA_HOST_ID, session.hostId);
        openIntent.putExtra(OpenPaneActivity.EXTRA_SESSION_ID, session.id);
        openIntent.putExtra(OpenPaneActivity.EXTRA_BLOCK_ID, session.blockId);
        openIntent.putExtra(OpenPaneActivity.EXTRA_TITLE, session.cleanTitle());
        openIntent.putExtra(OpenPaneActivity.EXTRA_STATUS, session.status);
        openIntent.putExtra(OpenPaneActivity.EXTRA_NOTIF_ID, notifId);
        openIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent contentPi = PendingIntent.getActivity(
                ctx, notifId, openIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Intent approveIntent = new Intent(ctx, ActionReceiver.class);
        approveIntent.setAction(ActionReceiver.ACTION_APPROVE);
        approveIntent.putExtra(ActionReceiver.EXTRA_HOST, session.host);
        approveIntent.putExtra(ActionReceiver.EXTRA_SESSION_ID, session.id);
        approveIntent.putExtra(ActionReceiver.EXTRA_NOTIF_ID, notifId);
        PendingIntent approvePi = PendingIntent.getBroadcast(
                ctx, notifId + 1, approveIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Intent replyIntent = new Intent(ctx, ActionReceiver.class);
        replyIntent.setAction(ActionReceiver.ACTION_INLINE_REPLY);
        replyIntent.putExtra(ActionReceiver.EXTRA_HOST, session.host);
        replyIntent.putExtra(ActionReceiver.EXTRA_SESSION_ID, session.id);
        replyIntent.putExtra(ActionReceiver.EXTRA_NOTIF_ID, notifId);
        PendingIntent replyPi = PendingIntent.getBroadcast(
                ctx, notifId + 2, replyIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_MUTABLE);
        RemoteInput remoteInput = new RemoteInput.Builder(KEY_REMOTE_REPLY)
                .setLabel("Reply to " + session.displayTitle())
                .build();
        Notification.Action replyAction = new Notification.Action.Builder(null, "Reply", replyPi)
                .addRemoteInput(remoteInput)
                .build();

        Intent beamIntent = new Intent(ctx, ActionReceiver.class);
        beamIntent.setAction(ActionReceiver.ACTION_BEAM);
        beamIntent.putExtra(ActionReceiver.EXTRA_HOST, session.host);
        beamIntent.putExtra(ActionReceiver.EXTRA_SESSION_ID, session.id);
        beamIntent.putExtra(ActionReceiver.EXTRA_NOTIF_ID, notifId);
        PendingIntent beamPi = PendingIntent.getBroadcast(
                ctx, notifId + 3, beamIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        String title = FleetModels.statusGlyph(session.status) + " " + session.displayTitle() + " (" + session.host + ")";
        String body = (session.attentionMessage != null && !session.attentionMessage.isEmpty())
                ? session.attentionMessage
                : ("Session is " + session.status + " — tap to open in Rex Bridge");

        Notification notif = new Notification.Builder(ctx, CHANNEL_ATTENTION)
                .setSmallIcon(R.drawable.ic_rex_tile)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(new Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_MESSAGE)
                .setContentIntent(contentPi)
                .addAction(new Notification.Action.Builder(null, "Approve (y)", approvePi).build())
                .addAction(replyAction)
                .addAction(new Notification.Action.Builder(null, "Beam → Desk", beamPi).build())
                .build();

        try {
            nm.notify(notifId, notif);
        } catch (SecurityException ignored) {}
    }

    public static void postKilnDecision(Context ctx, FleetModels.KilnDecision decision) {
        ensureChannels(ctx);
        NotificationManager nm = ctx.getSystemService(NotificationManager.class);
        if (nm == null) return;

        int notifId = kilnNotificationId(decision.id);

        Intent mainIntent = new Intent(ctx, MainActivity.class);
        mainIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent contentPi = PendingIntent.getActivity(
                ctx, notifId, mainIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        String title = "Kiln Decision" + (decision.context.isEmpty() ? "" : " · " + decision.context);
        Notification.Builder builder = new Notification.Builder(ctx, CHANNEL_KILN)
                .setSmallIcon(R.drawable.ic_rex_tile)
                .setContentTitle(title)
                .setContentText(decision.question)
                .setStyle(new Notification.BigTextStyle().bigText(decision.question))
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_MESSAGE)
                .setContentIntent(contentPi);

        int maxQuick = Math.min(3, decision.options.size());
        for (int i = 0; i < maxQuick; i++) {
            FleetModels.KilnOption opt = decision.options.get(i);
            Intent optIntent = new Intent(ctx, ActionReceiver.class);
            optIntent.setAction(ActionReceiver.ACTION_KILN_ANSWER);
            optIntent.putExtra(ActionReceiver.EXTRA_DECISION_ID, decision.id);
            optIntent.putExtra(ActionReceiver.EXTRA_ANSWER, opt.value);
            optIntent.putExtra(ActionReceiver.EXTRA_NOTIF_ID, notifId);
            PendingIntent optPi = PendingIntent.getBroadcast(
                    ctx, notifId + 10 + i, optIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            builder.addAction(new Notification.Action.Builder(null, opt.label, optPi).build());
        }

        Intent replyIntent = new Intent(ctx, ActionReceiver.class);
        replyIntent.setAction(ActionReceiver.ACTION_KILN_REPLY);
        replyIntent.putExtra(ActionReceiver.EXTRA_DECISION_ID, decision.id);
        replyIntent.putExtra(ActionReceiver.EXTRA_NOTIF_ID, notifId);
        PendingIntent replyPi = PendingIntent.getBroadcast(
                ctx, notifId + 20, replyIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_MUTABLE);
        RemoteInput ri = new RemoteInput.Builder(KEY_REMOTE_REPLY)
                .setLabel("Custom answer...")
                .build();
        builder.addAction(new Notification.Action.Builder(null, "Answer", replyPi)
                .addRemoteInput(ri)
                .build());

        try {
            nm.notify(notifId, builder.build());
        } catch (SecurityException ignored) {}
    }

    public static void cancel(Context ctx, int notifId) {
        if (notifId <= 0) return;
        NotificationManager nm = ctx.getSystemService(NotificationManager.class);
        if (nm != null) nm.cancel(notifId);
    }
}
