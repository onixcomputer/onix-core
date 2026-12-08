package ch.onixresearch.rexbridge;

import android.content.Context;
import android.content.SharedPreferences;

import java.util.ArrayList;
import java.util.List;

public final class BridgePrefs {
    public static final String DEFAULT_PRIMARY_URL = "https://britton-desktop.bison-tailor.ts.net:7444";
    public static final String DEFAULT_FALLBACK_URL = "https://aspen3-1.bison-tailor.ts.net:7444";

    private static final String PREFS_NAME = "rex_bridge_prefs";
    private static final String KEY_PRIMARY_URL = "primary_url";
    private static final String KEY_FALLBACK_URL = "fallback_url";
    private static final String KEY_ACTIVE_URL = "active_url";
    private static final String KEY_MONITOR_ENABLED = "monitor_enabled";
    private static final String KEY_LAST_STATUS_JSON = "last_status_json";
    private static final String KEY_LAST_UPDATED_MS = "last_updated_ms";
    private static final String KEY_PINNED_HOME_PACKAGES = "pinned_home_packages";

    private BridgePrefs() {}

    private static SharedPreferences prefs(Context ctx) {
        return ctx.getApplicationContext().getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
    }

    public static String normalizeUrl(String raw, String fallback) {
        if (raw == null) return fallback;
        String s = raw.trim();
        while (s.endsWith("/")) {
            s = s.substring(0, s.length() - 1);
        }
        if (!s.startsWith("https://")) {
            return fallback;
        }
        return s;
    }

    public static String getPrimaryUrl(Context ctx) {
        return normalizeUrl(prefs(ctx).getString(KEY_PRIMARY_URL, DEFAULT_PRIMARY_URL), DEFAULT_PRIMARY_URL);
    }

    public static String getFallbackUrl(Context ctx) {
        return normalizeUrl(prefs(ctx).getString(KEY_FALLBACK_URL, DEFAULT_FALLBACK_URL), DEFAULT_FALLBACK_URL);
    }

    public static String getActiveUrl(Context ctx) {
        String active = prefs(ctx).getString(KEY_ACTIVE_URL, null);
        if (active != null && active.startsWith("https://")) {
            return active;
        }
        return getPrimaryUrl(ctx);
    }

    public static void setActiveUrl(Context ctx, String url) {
        if (url != null && url.startsWith("https://")) {
            prefs(ctx).edit().putString(KEY_ACTIVE_URL, url).apply();
        }
    }

    public static void setUrls(Context ctx, String primary, String fallback) {
        String p = normalizeUrl(primary, DEFAULT_PRIMARY_URL);
        String f = normalizeUrl(fallback, DEFAULT_FALLBACK_URL);
        prefs(ctx).edit()
                .putString(KEY_PRIMARY_URL, p)
                .putString(KEY_FALLBACK_URL, f)
                .putString(KEY_ACTIVE_URL, p)
                .apply();
    }

    public static boolean isMonitorEnabled(Context ctx) {
        return prefs(ctx).getBoolean(KEY_MONITOR_ENABLED, true);
    }

    public static void setMonitorEnabled(Context ctx, boolean enabled) {
        prefs(ctx).edit().putBoolean(KEY_MONITOR_ENABLED, enabled).apply();
    }

    public static void saveLastStatusJson(Context ctx, String json) {
        if (json == null || json.isEmpty()) return;
        prefs(ctx).edit()
                .putString(KEY_LAST_STATUS_JSON, json)
                .putLong(KEY_LAST_UPDATED_MS, System.currentTimeMillis())
                .apply();
    }

    public static String getLastStatusJson(Context ctx) {
        return prefs(ctx).getString(KEY_LAST_STATUS_JSON, null);
    }

    public static long getLastUpdatedMs(Context ctx) {
        return prefs(ctx).getLong(KEY_LAST_UPDATED_MS, 0L);
    }

    public static List<String> getPinnedHomePackages(Context ctx) {
        List<String> out = new ArrayList<>();
        String raw = prefs(ctx).getString(KEY_PINNED_HOME_PACKAGES, "");
        if (raw == null || raw.isEmpty()) return out;
        String[] parts = raw.split("\n");
        for (String p : parts) {
            String trimmed = p.trim();
            if (!trimmed.isEmpty() && !out.contains(trimmed)) {
                out.add(trimmed);
            }
        }
        return out;
    }

    public static boolean isPinnedHomePackage(Context ctx, String pkg) {
        if (pkg == null || pkg.trim().isEmpty()) return false;
        return getPinnedHomePackages(ctx).contains(pkg.trim());
    }

    public static boolean togglePinnedHomePackage(Context ctx, String pkg) {
        if (pkg == null) return false;
        String normalized = pkg.trim();
        if (normalized.isEmpty()) return false;
        List<String> current = getPinnedHomePackages(ctx);
        boolean nowPinned;
        if (current.contains(normalized)) {
            current.remove(normalized);
            nowPinned = false;
        } else {
            current.add(normalized);
            nowPinned = true;
        }
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < current.size(); i++) {
            if (i > 0) sb.append('\n');
            sb.append(current.get(i));
        }
        prefs(ctx).edit().putString(KEY_PINNED_HOME_PACKAGES, sb.toString()).apply();
        return nowPinned;
    }
}
