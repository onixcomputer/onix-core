package ch.onixresearch.rexbridge;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.content.Context;
import android.content.Intent;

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
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(pi)
                .addAction(new Notification.Action.Builder(null, "🎤 Voice", voicePi).build())
                .build();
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
                : ("Session is " + session.status + " — tap to open in Chompy");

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
