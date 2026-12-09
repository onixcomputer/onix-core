package ch.onixresearch.rexbridge;

import android.Manifest;
import android.app.AlarmManager;
import android.content.ContentUris;
import android.content.Context;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.CalendarContract;

import org.json.JSONObject;

import java.util.Locale;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Pure offline-first + throttled fleet-continuity engine powering Launcher's At-a-Glance surface.
 * Aggregates active media playback, upcoming calendar events (with meeting link extraction),
 * next system alarm within 12 hours, and desktop/fleet clipboard URL handoff.
 */
public final class AtAGlanceEngine {

    public enum Type {
        MEDIA,
        CALENDAR,
        CLIPBOARD_URL,
        ALARM,
        NONE
    }

    public static final class GlanceSnapshot {
        public final BadgeNotificationListener.MediaState media; // nullable
        public final String calendarTitle;                       // nullable
        public final long calendarStartMs;
        public final long calendarEventId;
        public final String calendarMeetingUrl;                  // nullable
        public final long nextAlarmMs;                           // 0 if none within 12h
        public final String clipboardUrl;                        // nullable (from desktop/air fleet clipboard)
        public final String clipboardSource;                     // nullable

        public GlanceSnapshot(
                BadgeNotificationListener.MediaState media,
                String calendarTitle,
                long calendarStartMs,
                long calendarEventId,
                String calendarMeetingUrl,
                long nextAlarmMs,
                String clipboardUrl,
                String clipboardSource
        ) {
            this.media = media;
            this.calendarTitle = calendarTitle;
            this.calendarStartMs = calendarStartMs;
            this.calendarEventId = calendarEventId;
            this.calendarMeetingUrl = calendarMeetingUrl;
            this.nextAlarmMs = nextAlarmMs;
            this.clipboardUrl = clipboardUrl;
            this.clipboardSource = clipboardSource;
        }

        public Type primaryType() {
            if (media != null) return Type.MEDIA;
            if (calendarTitle != null && !calendarTitle.isEmpty()) return Type.CALENDAR;
            if (clipboardUrl != null && !clipboardUrl.isEmpty()) return Type.CLIPBOARD_URL;
            if (nextAlarmMs > 0L) return Type.ALARM;
            return Type.NONE;
        }
    }

    public interface Callback {
        void onGlanceUpdated(GlanceSnapshot snapshot);
    }

    private static final long CALENDAR_LOOKBACK_MS = 10L * 60L * 1000L;
    private static final long TWELVE_HOURS_MS = 12L * 60L * 60L * 1000L;
    private static final long CLIPBOARD_POLL_INTERVAL_MS = 30_000L;
    private static final int MAX_CLIPBOARD_URL_LEN = 512;

    private static final Pattern HTTPS_URL_PATTERN = Pattern.compile(
            "https://[^\\s<>\"'()\\[\\]{}]+",
            Pattern.CASE_INSENSITIVE
    );

    private static final String[] MEETING_HOSTS = new String[] {
            "meet.google.com",
            "zoom.us",
            "teams.microsoft.com",
            "teams.live.com",
            "webex.com",
            "meet.jit.si",
            "whereby.com",
            "app.gather.town",
            "cal.com",
            "gotomeeting.com",
            "bluejeans.com",
            "discord.gg",
            "facetime.apple.com",
            "hangouts.google.com"
    };

    private static final Handler MAIN_HANDLER = new Handler(Looper.getMainLooper());
    private static final Object CLIP_LOCK = new Object();
    private static final AtomicBoolean CLIP_POLL_IN_FLIGHT = new AtomicBoolean(false);

    private static long sLastClipboardPollElapsedMs = 0L;
    private static String sCachedRemoteUrl = null;
    private static String sCachedRemoteSource = null;
    private static String sDismissedClipboardUrl = null;

    private AtAGlanceEngine() {}

    /**
     * Dismisses a surfaced remote clipboard URL for this process until a new URL arrives.
     */
    public static void dismissClipboardUrl(String url) {
        if (url == null) return;
        String trimmed = url.trim();
        if (trimmed.isEmpty()) return;
        synchronized (CLIP_LOCK) {
            sDismissedClipboardUrl = trimmed;
            if (trimmed.equals(sCachedRemoteUrl)) {
                sCachedRemoteUrl = null;
                sCachedRemoteSource = null;
            }
        }
    }

    /**
     * Asynchronously collects At-a-Glance state off the main thread and posts the snapshot
     * back on the main looper.
     */
    public static void fetchAsync(Context ctx, final Callback cb) {
        if (ctx == null || cb == null) return;
        final Context appCtx = ctx.getApplicationContext();

        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                long nowMs = System.currentTimeMillis();

                BadgeNotificationListener.MediaState media = null;
                try {
                    media = BadgeNotificationListener.getActiveMediaState();
                } catch (Throwable ignored) {
                }

                CalendarEventInfo event = queryNextCalendarEvent(appCtx, nowMs);
                long nextAlarmMs = queryNextAlarmMs(appCtx, nowMs);

                maybePollFleetClipboard(appCtx);
                String clipUrl = null;
                String clipSource = null;
                synchronized (CLIP_LOCK) {
                    if (sCachedRemoteUrl != null
                            && !sCachedRemoteUrl.equals(sDismissedClipboardUrl)) {
                        clipUrl = sCachedRemoteUrl;
                        clipSource = sCachedRemoteSource;
                    }
                }

                final GlanceSnapshot snapshot = new GlanceSnapshot(
                        media,
                        event != null ? event.title : null,
                        event != null ? event.startMs : 0L,
                        event != null ? event.eventId : 0L,
                        event != null ? event.meetingUrl : null,
                        nextAlarmMs,
                        clipUrl,
                        clipSource
                );

                MAIN_HANDLER.post(new Runnable() {
                    @Override
                    public void run() {
                        cb.onGlanceUpdated(snapshot);
                    }
                });
            }
        });
    }

    private static final class CalendarEventInfo {
        final String title;
        final long startMs;
        final long eventId;
        final String meetingUrl;

        CalendarEventInfo(String title, long startMs, long eventId, String meetingUrl) {
            this.title = title;
            this.startMs = startMs;
            this.eventId = eventId;
            this.meetingUrl = meetingUrl;
        }
    }

    private static CalendarEventInfo queryNextCalendarEvent(Context ctx, long nowMs) {
        try {
            if (ctx.checkSelfPermission(Manifest.permission.READ_CALENDAR)
                    != PackageManager.PERMISSION_GRANTED) {
                return null;
            }
            long windowStart = nowMs - CALENDAR_LOOKBACK_MS;
            long windowEnd = nowMs + TWELVE_HOURS_MS;

            Uri.Builder uriBuilder = CalendarContract.Instances.CONTENT_URI.buildUpon();
            ContentUris.appendId(uriBuilder, windowStart);
            ContentUris.appendId(uriBuilder, windowEnd);

            String[] projection = new String[] {
                    CalendarContract.Instances.TITLE,
                    CalendarContract.Instances.BEGIN,
                    CalendarContract.Instances.END,
                    CalendarContract.Instances.EVENT_ID,
                    CalendarContract.Instances.ALL_DAY,
                    CalendarContract.Instances.SELF_ATTENDEE_STATUS,
                    CalendarContract.Instances.EVENT_LOCATION,
                    CalendarContract.Instances.DESCRIPTION
            };
            String selection = CalendarContract.Instances.ALL_DAY + " = 0 AND "
                    + CalendarContract.Instances.END + " > ?";
            String[] selectionArgs = new String[] { String.valueOf(nowMs) };
            String sortOrder = CalendarContract.Instances.BEGIN + " ASC";

            try (Cursor c = ctx.getContentResolver().query(
                    uriBuilder.build(), projection, selection, selectionArgs, sortOrder)) {
                if (c == null) return null;
                while (c.moveToNext()) {
                    int allDay = c.getInt(4);
                    if (allDay != 0) continue;

                    int selfStatus = c.isNull(5)
                            ? CalendarContract.Attendees.ATTENDEE_STATUS_NONE
                            : c.getInt(5);
                    if (selfStatus == CalendarContract.Attendees.ATTENDEE_STATUS_DECLINED) {
                        continue;
                    }

                    long begin = c.getLong(1);
                    long end = c.getLong(2);
                    if (end <= nowMs) continue;

                    String rawTitle = c.getString(0);
                    if (rawTitle == null) continue;
                    String title = rawTitle.trim();
                    if (title.isEmpty()) continue;

                    long eventId = c.getLong(3);
                    String location = c.getString(6);
                    String description = c.getString(7);
                    String meetingUrl = extractMeetingUrl(location, description);
                    return new CalendarEventInfo(title, begin, eventId, meetingUrl);
                }
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    private static String extractMeetingUrl(String location, String description) {
        String fromLocMeeting = findUrl(location, true);
        if (fromLocMeeting != null) return fromLocMeeting;

        String fromDescMeeting = findUrl(description, true);
        if (fromDescMeeting != null) return fromDescMeeting;

        String fromLocAny = findUrl(location, false);
        if (fromLocAny != null) return fromLocAny;

        return findUrl(description, false);
    }

    private static String findUrl(String text, boolean knownMeetingOnly) {
        if (text == null || text.isEmpty()) return null;
        Matcher m = HTTPS_URL_PATTERN.matcher(text);
        while (m.find()) {
            String candidate = trimTrailingUrlPunctuation(m.group());
            if (candidate.length() > MAX_CLIPBOARD_URL_LEN) continue;
            if (!knownMeetingOnly) {
                return candidate;
            }
            String lower = candidate.toLowerCase(Locale.US);
            for (String host : MEETING_HOSTS) {
                if (lower.contains(host)) {
                    return candidate;
                }
            }
        }
        return null;
    }

    private static String trimTrailingUrlPunctuation(String url) {
        int end = url.length();
        while (end > 0) {
            char ch = url.charAt(end - 1);
            if (ch == '.' || ch == ',' || ch == ';' || ch == ':' || ch == '!' || ch == '?') {
                end--;
            } else {
                break;
            }
        }
        return url.substring(0, end);
    }

    private static long queryNextAlarmMs(Context ctx, long nowMs) {
        try {
            AlarmManager am = ctx.getSystemService(AlarmManager.class);
            if (am == null) return 0L;
            AlarmManager.AlarmClockInfo info = am.getNextAlarmClock();
            if (info == null) return 0L;
            long trigger = info.getTriggerTime();
            if (trigger > nowMs && trigger <= nowMs + TWELVE_HOURS_MS) {
                return trigger;
            }
        } catch (Throwable ignored) {
        }
        return 0L;
    }

    private static void maybePollFleetClipboard(Context ctx) {
        long nowElapsed = SystemClock.elapsedRealtime();
        synchronized (CLIP_LOCK) {
            if (sLastClipboardPollElapsedMs != 0L
                    && (nowElapsed - sLastClipboardPollElapsedMs) < CLIPBOARD_POLL_INTERVAL_MS) {
                return;
            }
        }
        if (!CLIP_POLL_IN_FLIGHT.compareAndSet(false, true)) {
            return;
        }
        try {
            FleetModels.ActionResult res = FleetClient.pullClipboard(ctx);
            long doneElapsed = SystemClock.elapsedRealtime();
            synchronized (CLIP_LOCK) {
                sLastClipboardPollElapsedMs = doneElapsed;
                if (res != null && res.ok && res.json != null) {
                    String text = res.json.optString("text", "").trim();
                    if (isValidSingleLineHttpUrl(text)) {
                        if (sDismissedClipboardUrl != null && !text.equals(sDismissedClipboardUrl)) {
                            sDismissedClipboardUrl = null;
                        }
                        sCachedRemoteUrl = text;
                        sCachedRemoteSource = extractClipboardSource(res.json);
                    } else {
                        sCachedRemoteUrl = null;
                        sCachedRemoteSource = null;
                    }
                }
            }
        } catch (Throwable ignored) {
            synchronized (CLIP_LOCK) {
                sLastClipboardPollElapsedMs = SystemClock.elapsedRealtime();
            }
        } finally {
            CLIP_POLL_IN_FLIGHT.set(false);
        }
    }

    private static String extractClipboardSource(JSONObject json) {
        String[] keys = new String[] { "source", "host", "from", "device" };
        for (String key : keys) {
            if (json.has(key) && !json.isNull(key)) {
                String v = json.optString(key, "").trim();
                if (!v.isEmpty()) return v;
            }
        }
        return "desktop";
    }

    private static boolean isValidSingleLineHttpUrl(String text) {
        if (text == null || text.isEmpty() || text.length() > MAX_CLIPBOARD_URL_LEN) {
            return false;
        }
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c <= 0x20 || c == 0x7F) {
                return false;
            }
        }
        String lower = text.toLowerCase(Locale.US);
        if (!lower.startsWith("http://") && !lower.startsWith("https://")) {
            return false;
        }
        try {
            Uri uri = Uri.parse(text);
            String host = uri.getHost();
            return host != null && !host.trim().isEmpty();
        } catch (Throwable ignored) {
            return false;
        }
    }
}
