package ch.onixresearch.rexbridge;

import android.app.ActivityOptions;
import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArraySet;

/**
 * Tracks active non-ongoing app notifications (for launcher badges, peek previews, and inline
 * quick replies) as well as active Android media sessions (for At-a-Glance playback controls).
 */
public final class BadgeNotificationListener extends NotificationListenerService {

    public static final class NotifSummary {
        public final String key;
        public final String packageName;
        public final String title;
        public final String text;
        public final long postTimeMs;
        public final PendingIntent contentIntent;
        public final Notification.Action replyAction;
        public final RemoteInput replyRemoteInput;

        public NotifSummary(
                String key,
                String packageName,
                String title,
                String text,
                long postTimeMs,
                PendingIntent contentIntent,
                Notification.Action replyAction,
                RemoteInput replyRemoteInput) {
            this.key = key != null ? key : "";
            this.packageName = packageName != null ? packageName : "";
            this.title = title != null ? title : "";
            this.text = text != null ? text : "";
            this.postTimeMs = postTimeMs;
            this.contentIntent = contentIntent;
            this.replyAction = replyAction;
            this.replyRemoteInput = replyRemoteInput;
        }
    }

    public static final class MediaState {
        public final String packageName;
        public final String title;
        public final String artist;
        public final boolean playing;
        public final boolean canControl;

        public MediaState(
                String packageName,
                String title,
                String artist,
                boolean playing,
                boolean canControl) {
            this.packageName = packageName != null ? packageName : "";
            this.title = title != null ? title : "";
            this.artist = artist != null ? artist : "";
            this.playing = playing;
            this.canControl = canControl;
        }

        private boolean sameContent(MediaState other) {
            if (other == null) return false;
            return playing == other.playing
                    && canControl == other.canControl
                    && Objects.equals(packageName, other.packageName)
                    && Objects.equals(title, other.title)
                    && Objects.equals(artist, other.artist);
        }
    }

    private static final long NOTIFY_DEBOUNCE_MS = 80L;

    private static final ConcurrentHashMap<String, List<NotifSummary>> NOTIFS_BY_PKG =
            new ConcurrentHashMap<>();
    private static final CopyOnWriteArraySet<Runnable> LISTENERS = new CopyOnWriteArraySet<>();
    private static final Handler MAIN_HANDLER = new Handler(Looper.getMainLooper());
    private static final Runnable NOTIFY_DISPATCH = () -> {
        for (Runnable listener : LISTENERS) {
            try {
                listener.run();
            } catch (Throwable ignored) {}
        }
    };
    private static final Comparator<NotifSummary> NEWEST_FIRST =
            (a, b) -> Long.compare(b.postTimeMs, a.postTimeMs);

    private static volatile BadgeNotificationListener sInstance;
    private static volatile boolean sConnected;
    private static volatile MediaState sActiveMediaState;
    private static volatile MediaController sActiveMediaController;

    private final Object mediaLock = new Object();
    private final Map<MediaController, MediaController.Callback> trackedControllers =
            new LinkedHashMap<>();
    private MediaSessionManager mediaSessionManager;
    private MediaSessionManager.OnActiveSessionsChangedListener sessionsChangedListener;

    // -------------------------------------------------------------------------
    // Public Static API
    // -------------------------------------------------------------------------

    public static boolean isConnected() {
        return sConnected;
    }

    public static boolean isNotificationAccessGranted(Context ctx) {
        if (ctx == null) return false;
        ComponentName target = new ComponentName(ctx.getApplicationContext(), BadgeNotificationListener.class);
        try {
            NotificationManager nm = ctx.getSystemService(NotificationManager.class);
            if (nm != null) {
                return nm.isNotificationListenerAccessGranted(target);
            }
        } catch (Throwable ignored) {}

        try {
            String flat = Settings.Secure.getString(
                    ctx.getContentResolver(), "enabled_notification_listeners");
            if (flat == null || flat.isEmpty()) return false;
            String[] names = flat.split(":");
            for (String entry : names) {
                ComponentName cn = ComponentName.unflattenFromString(entry);
                if (target.equals(cn)) {
                    return true;
                }
            }
        } catch (Throwable ignored) {}
        return false;
    }

    public static int getBadgeCount(String packageName) {
        if (packageName == null || packageName.isEmpty()) return 0;
        List<NotifSummary> list = NOTIFS_BY_PKG.get(packageName);
        return list != null ? list.size() : 0;
    }

    public static List<NotifSummary> getNotificationsForPackage(String packageName) {
        if (packageName == null || packageName.isEmpty()) return Collections.emptyList();
        List<NotifSummary> list = NOTIFS_BY_PKG.get(packageName);
        if (list == null || list.isEmpty()) return Collections.emptyList();
        return new ArrayList<>(list);
    }

    public static Bundle buildBalAllowedOptions() {
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                ActivityOptions opts = ActivityOptions.makeBasic();
                opts.setPendingIntentBackgroundActivityStartMode(
                        ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED);
                return opts.toBundle();
            } catch (Throwable ignored) {}
        }
        return null;
    }

    public static boolean sendQuickReply(Context ctx, NotifSummary summary, String replyText) {
        if (ctx == null || summary == null) return false;
        if (summary.replyAction == null || summary.replyAction.actionIntent == null
                || summary.replyRemoteInput == null) {
            return false;
        }
        if (replyText == null) return false;
        String trimmed = replyText.trim();
        if (trimmed.isEmpty()) return false;

        try {
            Intent fillIn = new Intent();
            fillIn.addFlags(Intent.FLAG_RECEIVER_FOREGROUND);
            Bundle results = new Bundle();
            results.putCharSequence(summary.replyRemoteInput.getResultKey(), trimmed);
            RemoteInput.addResultsToIntent(
                    new RemoteInput[] { summary.replyRemoteInput }, fillIn, results);
            RemoteInput.setResultsSource(fillIn, RemoteInput.SOURCE_FREE_FORM_INPUT);
            summary.replyAction.actionIntent.send(
                    ctx.getApplicationContext(), 0, fillIn, null, null, null, buildBalAllowedOptions());
            return true;
        } catch (PendingIntent.CanceledException ignored) {
            return false;
        } catch (Throwable ignored) {
            return false;
        }
    }

    public static void cancelNotificationKey(String key) {
        if (key == null || key.isEmpty()) return;
        BadgeNotificationListener inst = sInstance;
        if (inst == null || !sConnected) return;
        try {
            inst.cancelNotification(key);
        } catch (Throwable ignored) {}
    }

    public static MediaState getActiveMediaState() {
        return sActiveMediaState;
    }

    public static void mediaPlayPause() {
        MediaController controller = sActiveMediaController;
        if (controller == null) return;
        try {
            MediaController.TransportControls controls = controller.getTransportControls();
            if (controls == null) return;
            PlaybackState state = controller.getPlaybackState();
            if (state != null && isPlayingState(state.getState())) {
                controls.pause();
            } else {
                controls.play();
            }
        } catch (Throwable ignored) {}
    }

    public static void mediaNext() {
        MediaController controller = sActiveMediaController;
        if (controller == null) return;
        try {
            MediaController.TransportControls controls = controller.getTransportControls();
            if (controls != null) {
                controls.skipToNext();
            }
        } catch (Throwable ignored) {}
    }

    public static void mediaPrev() {
        MediaController controller = sActiveMediaController;
        if (controller == null) return;
        try {
            MediaController.TransportControls controls = controller.getTransportControls();
            if (controls != null) {
                controls.skipToPrevious();
            }
        } catch (Throwable ignored) {}
    }

    public static void addListener(Runnable onChange) {
        if (onChange != null) {
            LISTENERS.add(onChange);
        }
    }

    public static void removeListener(Runnable onChange) {
        if (onChange != null) {
            LISTENERS.remove(onChange);
        }
    }

    private static void scheduleNotifyListeners() {
        MAIN_HANDLER.removeCallbacks(NOTIFY_DISPATCH);
        MAIN_HANDLER.postDelayed(NOTIFY_DISPATCH, NOTIFY_DEBOUNCE_MS);
    }

    // -------------------------------------------------------------------------
    // NotificationListenerService Lifecycle
    // -------------------------------------------------------------------------

    @Override
    public void onListenerConnected() {
        super.onListenerConnected();
        sInstance = this;
        sConnected = true;
        rebuildActiveNotifications();
        startMediaTracking();
        scheduleNotifyListeners();
    }

    @Override
    public void onListenerDisconnected() {
        super.onListenerDisconnected();
        sConnected = false;
        stopMediaTracking();
        NOTIFS_BY_PKG.clear();
        sActiveMediaState = null;
        sActiveMediaController = null;
        if (sInstance == this) {
            sInstance = null;
        }
        scheduleNotifyListeners();
    }

    @Override
    public void onDestroy() {
        stopMediaTracking();
        if (sInstance == this) {
            sConnected = false;
            sInstance = null;
        }
        super.onDestroy();
    }

    @Override
    public void onNotificationPosted(StatusBarNotification sbn) {
        if (sbn == null) return;
        String pkg = sbn.getPackageName();
        String key = sbn.getKey();
        if (pkg == null || pkg.isEmpty() || key == null || key.isEmpty()) return;
        if (pkg.equals(getPackageName())) return;

        NotifSummary summary = toSummaryIfEligible(sbn);
        NOTIFS_BY_PKG.compute(pkg, (k, existing) -> {
            List<NotifSummary> updated = new ArrayList<>();
            if (existing != null) {
                for (NotifSummary item : existing) {
                    if (!key.equals(item.key)) {
                        updated.add(item);
                    }
                }
            }
            if (summary != null) {
                updated.add(summary);
            }
            if (updated.isEmpty()) {
                return null;
            }
            updated.sort(NEWEST_FIRST);
            return Collections.unmodifiableList(updated);
        });
        scheduleNotifyListeners();
    }

    @Override
    public void onNotificationRemoved(StatusBarNotification sbn) {
        if (sbn == null) return;
        String pkg = sbn.getPackageName();
        String key = sbn.getKey();
        if (pkg == null || pkg.isEmpty() || key == null || key.isEmpty()) return;

        NOTIFS_BY_PKG.computeIfPresent(pkg, (k, existing) -> {
            List<NotifSummary> updated = new ArrayList<>(existing.size());
            for (NotifSummary item : existing) {
                if (!key.equals(item.key)) {
                    updated.add(item);
                }
            }
            if (updated.isEmpty()) {
                return null;
            }
            return Collections.unmodifiableList(updated);
        });
        scheduleNotifyListeners();
    }

    private void rebuildActiveNotifications() {
        Map<String, List<NotifSummary>> rebuilt = new LinkedHashMap<>();
        try {
            StatusBarNotification[] active = getActiveNotifications();
            if (active != null) {
                for (StatusBarNotification sbn : active) {
                    NotifSummary summary = toSummaryIfEligible(sbn);
                    if (summary == null) continue;
                    rebuilt.computeIfAbsent(summary.packageName, p -> new ArrayList<>()).add(summary);
                }
            }
        } catch (Throwable ignored) {}

        NOTIFS_BY_PKG.clear();
        for (Map.Entry<String, List<NotifSummary>> entry : rebuilt.entrySet()) {
            List<NotifSummary> list = entry.getValue();
            list.sort(NEWEST_FIRST);
            NOTIFS_BY_PKG.put(entry.getKey(), Collections.unmodifiableList(list));
        }
    }

    private NotifSummary toSummaryIfEligible(StatusBarNotification sbn) {
        if (sbn == null) return null;
        String pkg = sbn.getPackageName();
        if (pkg == null || pkg.isEmpty() || pkg.equals(getPackageName())) return null;

        Notification notification = sbn.getNotification();
        if (notification == null) return null;

        int flags = notification.flags;
        if ((flags & Notification.FLAG_ONGOING_EVENT) != 0) return null;
        if ((flags & Notification.FLAG_GROUP_SUMMARY) != 0) return null;

        Bundle extras = notification.extras;
        String title = firstNonEmpty(
                getExtraText(extras, Notification.EXTRA_TITLE),
                getExtraText(extras, Notification.EXTRA_CONVERSATION_TITLE),
                getExtraText(extras, Notification.EXTRA_TITLE_BIG),
                getExtraText(extras, Notification.EXTRA_SUB_TEXT));
        String text = firstNonEmpty(
                getExtraText(extras, Notification.EXTRA_TEXT),
                getExtraText(extras, Notification.EXTRA_BIG_TEXT),
                getExtraText(extras, Notification.EXTRA_SUMMARY_TEXT),
                notification.tickerText != null ? notification.tickerText.toString().trim() : "");

        Notification.Action replyAction = null;
        RemoteInput replyInput = null;
        if (notification.actions != null) {
            for (Notification.Action action : notification.actions) {
                if (action == null || action.actionIntent == null) continue;
                RemoteInput[] inputs = action.getRemoteInputs();
                if (inputs == null || inputs.length == 0) continue;
                for (RemoteInput ri : inputs) {
                    if (ri == null || ri.getResultKey() == null || ri.getResultKey().isEmpty()) {
                        continue;
                    }
                    if (ri.getAllowFreeFormInput()) {
                        replyAction = action;
                        replyInput = ri;
                        break;
                    }
                    if (replyAction == null) {
                        replyAction = action;
                        replyInput = ri;
                    }
                }
                if (replyAction != null && replyInput != null && replyInput.getAllowFreeFormInput()) {
                    break;
                }
            }
        }

        return new NotifSummary(
                sbn.getKey(),
                pkg,
                title,
                text,
                sbn.getPostTime(),
                notification.contentIntent,
                replyAction,
                replyInput);
    }

    private static String getExtraText(Bundle extras, String key) {
        if (extras == null) return "";
        try {
            CharSequence cs = extras.getCharSequence(key);
            return cs != null ? cs.toString().trim() : "";
        } catch (Throwable ignored) {
            return "";
        }
    }

    private static String firstNonEmpty(String... values) {
        if (values == null) return "";
        for (String v : values) {
            if (v != null && !v.isEmpty()) {
                return v;
            }
        }
        return "";
    }

    // -------------------------------------------------------------------------
    // Active Media Session Tracking
    // -------------------------------------------------------------------------

    private void startMediaTracking() {
        stopMediaTracking();
        synchronized (mediaLock) {
            try {
                MediaSessionManager msm = getSystemService(MediaSessionManager.class);
                if (msm == null) return;
                ComponentName component = new ComponentName(this, BadgeNotificationListener.class);
                final MediaSessionManager.OnActiveSessionsChangedListener[] listenerRef =
                        new MediaSessionManager.OnActiveSessionsChangedListener[1];
                MediaSessionManager.OnActiveSessionsChangedListener listener =
                        controllers -> syncTrackedControllers(listenerRef[0], controllers);
                listenerRef[0] = listener;
                msm.addOnActiveSessionsChangedListener(listener, component, MAIN_HANDLER);
                mediaSessionManager = msm;
                sessionsChangedListener = listener;
                List<MediaController> active = msm.getActiveSessions(component);
                syncTrackedControllers(listener, active);
            } catch (Throwable ignored) {
                sActiveMediaController = null;
                sActiveMediaState = null;
            }
        }
    }

    private void stopMediaTracking() {
        synchronized (mediaLock) {
            if (mediaSessionManager != null && sessionsChangedListener != null) {
                try {
                    mediaSessionManager.removeOnActiveSessionsChangedListener(sessionsChangedListener);
                } catch (Throwable ignored) {}
            }
            sessionsChangedListener = null;
            mediaSessionManager = null;
            unregisterAllControllerCallbacksLocked();
            sActiveMediaController = null;
            sActiveMediaState = null;
        }
    }

    private void unregisterAllControllerCallbacksLocked() {
        for (Map.Entry<MediaController, MediaController.Callback> entry : trackedControllers.entrySet()) {
            try {
                entry.getKey().unregisterCallback(entry.getValue());
            } catch (Throwable ignored) {}
        }
        trackedControllers.clear();
    }

    private void syncTrackedControllers(
            MediaSessionManager.OnActiveSessionsChangedListener expectedListener,
            List<MediaController> controllers) {
        synchronized (mediaLock) {
            if (!sConnected || expectedListener == null || expectedListener != sessionsChangedListener) {
                return;
            }
            unregisterAllControllerCallbacksLocked();
            if (controllers != null) {
                for (final MediaController controller : controllers) {
                    if (controller == null) continue;
                    MediaController.Callback cb = new MediaController.Callback() {
                        @Override
                        public void onPlaybackStateChanged(PlaybackState state) {
                            synchronized (mediaLock) {
                                if (!sConnected || trackedControllers.get(controller) != this) return;
                                recomputeActiveMediaLocked();
                            }
                        }

                        @Override
                        public void onMetadataChanged(MediaMetadata metadata) {
                            synchronized (mediaLock) {
                                if (!sConnected || trackedControllers.get(controller) != this) return;
                                recomputeActiveMediaLocked();
                            }
                        }

                        @Override
                        public void onSessionDestroyed() {
                            synchronized (mediaLock) {
                                if (!sConnected || trackedControllers.get(controller) != this) return;
                                trackedControllers.remove(controller);
                                recomputeActiveMediaLocked();
                            }
                        }
                    };
                    try {
                        controller.registerCallback(cb, MAIN_HANDLER);
                        trackedControllers.put(controller, cb);
                    } catch (Throwable ignored) {}
                }
            }
            recomputeActiveMediaLocked();
        }
    }

    private void recomputeActiveMediaLocked() {
        MediaController best = null;
        int bestPriority = -1;

        for (MediaController controller : trackedControllers.keySet()) {
            int priority = scoreController(controller);
            if (priority > bestPriority) {
                bestPriority = priority;
                best = controller;
            }
        }

        MediaState nextState = null;
        if (best != null && bestPriority > 0) {
            nextState = extractMediaState(best);
            if (nextState != null && nextState.title.isEmpty() && !nextState.playing) {
                nextState = null;
                best = null;
            }
        } else {
            best = null;
        }

        MediaState prev = sActiveMediaState;
        sActiveMediaController = best;
        sActiveMediaState = nextState;

        boolean changed = (prev == null) != (nextState == null)
                || (prev != null && !prev.sameContent(nextState));
        if (changed) {
            scheduleNotifyListeners();
        }
    }

    private static int scoreController(MediaController controller) {
        if (controller == null) return 0;
        PlaybackState state = controller.getPlaybackState();
        int st = state != null ? state.getState() : PlaybackState.STATE_NONE;
        if (st == PlaybackState.STATE_PLAYING) return 4;
        if (st == PlaybackState.STATE_BUFFERING || st == PlaybackState.STATE_CONNECTING) return 3;
        MediaMetadata meta = controller.getMetadata();
        boolean hasTitle = meta != null && !extractTitle(meta).isEmpty();
        if (st == PlaybackState.STATE_PAUSED && hasTitle) return 2;
        if (st == PlaybackState.STATE_PAUSED) return 1;
        return 0;
    }

    private static MediaState extractMediaState(MediaController controller) {
        if (controller == null) return null;
        String pkg = controller.getPackageName();
        MediaMetadata meta = controller.getMetadata();
        String title = meta != null ? extractTitle(meta) : "";
        String artist = meta != null ? extractArtist(meta) : "";
        PlaybackState state = controller.getPlaybackState();
        boolean playing = state != null && isPlayingState(state.getState());
        long actions = state != null ? state.getActions() : 0L;
        long controlMask = PlaybackState.ACTION_PLAY
                | PlaybackState.ACTION_PAUSE
                | PlaybackState.ACTION_PLAY_PAUSE
                | PlaybackState.ACTION_SKIP_TO_NEXT
                | PlaybackState.ACTION_SKIP_TO_PREVIOUS;
        boolean canControl = (actions & controlMask) != 0L;
        return new MediaState(pkg, title, artist, playing, canControl);
    }

    private static boolean isPlayingState(int playbackState) {
        return playbackState == PlaybackState.STATE_PLAYING
                || playbackState == PlaybackState.STATE_BUFFERING;
    }

    private static String extractTitle(MediaMetadata meta) {
        return firstNonEmpty(
                safeMetadataString(meta, MediaMetadata.METADATA_KEY_DISPLAY_TITLE),
                safeMetadataString(meta, MediaMetadata.METADATA_KEY_TITLE));
    }

    private static String extractArtist(MediaMetadata meta) {
        return firstNonEmpty(
                safeMetadataString(meta, MediaMetadata.METADATA_KEY_ARTIST),
                safeMetadataString(meta, MediaMetadata.METADATA_KEY_ALBUM_ARTIST),
                safeMetadataString(meta, MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE));
    }

    private static String safeMetadataString(MediaMetadata meta, String key) {
        try {
            String value = meta.getString(key);
            return value != null ? value.trim() : "";
        } catch (Throwable ignored) {
            return "";
        }
    }
}
