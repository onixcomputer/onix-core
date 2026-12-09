package ch.onixresearch.rexbridge;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Calendar;
import java.util.Collections;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

public final class BridgePrefs {
    public static final String DEFAULT_PRIMARY_URL = "https://britton-desktop.bison-tailor.ts.net:7444";
    public static final String DEFAULT_FALLBACK_URL = "https://aspen3-1.bison-tailor.ts.net:7444";
    public static final String DEFAULT_SPEACHES_URL = "http://aspen3-1.bison-tailor.ts.net:13305";
    public static final int MAX_EXPANDED_SESSIONS = 2;

    private static final String PREFS_NAME = "rex_bridge_prefs";
    private static final String KEY_PRIMARY_URL = "primary_url";
    private static final String KEY_FALLBACK_URL = "fallback_url";
    private static final String KEY_ACTIVE_URL = "active_url";
    private static final String KEY_SPEACHES_URL = "speaches_url";
    private static final String KEY_SPEACHES_ENABLED = "speaches_enabled";
    private static final String KEY_SPLIT_SECONDARY_SESSION_KEY = "split_secondary_session_key";
    private static final String KEY_MONITOR_ENABLED = "monitor_enabled";
    private static final String KEY_LAST_STATUS_JSON = "last_status_json";
    private static final String KEY_LAST_UPDATED_MS = "last_updated_ms";
    private static final String KEY_PINNED_HOME_PACKAGES = "pinned_home_packages";
    private static final String KEY_EXPANDED_SESSIONS = "expanded_session_keys";
    private static final String KEY_SESSION_ORDER = "session_order_json";
    private static final String KEY_FOLDERS_JSON = "home_folders_json";
    private static final String KEY_THEMED_ICONS_ENABLED = "themed_icons_enabled";
    private static final String KEY_HIDDEN_PACKAGES = "hidden_packages_json";
    private static final String KEY_APP_LAUNCH_STATS = "app_launch_stats_json";
    private static final String KEY_PINNED_WIDGETS = "pinned_widgets_json";
    private static final String KEY_WEB_APPS = "web_apps_json";
    private static final String KEY_APP_PAIRS = "app_pairs_json";

    private static final int MAX_LAUNCH_STAT_ENTRIES = 120;
    private static final int MIN_WIDGET_HEIGHT_DP = 80;
    private static final int MAX_WIDGET_HEIGHT_DP = 640;

    public static final class PinnedWidget {
        public final int appWidgetId;
        public final int heightDp;

        public PinnedWidget(int appWidgetId, int heightDp) {
            this.appWidgetId = appWidgetId;
            this.heightDp = heightDp;
        }
    }

    public static final class WebAppItem {
        public final String id;
        public final String title;
        public final String url;

        public WebAppItem(String id, String title, String url) {
            this.id = id != null ? id : "";
            this.title = title != null ? title : "";
            this.url = url != null ? url : "";
        }
    }

    public static final class AppPairItem {
        public final String id;
        public final String title;
        public final String leftPkg;
        public final String rightPkg;

        public AppPairItem(String id, String title, String leftPkg, String rightPkg) {
            this.id = id != null ? id : "";
            this.title = title != null ? title : "";
            this.leftPkg = leftPkg != null ? leftPkg : "";
            this.rightPkg = rightPkg != null ? rightPkg : "";
        }
    }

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

    // -------------------------------------------------------------------------
    // Tailnet Speaches / Whisper Voice Transcription & Split-Pane Persistence
    // -------------------------------------------------------------------------

    private static String normalizeSpeachesUrl(String raw, String fallback) {
        if (raw == null) return fallback;
        String s = raw.trim();
        while (s.endsWith("/")) {
            s = s.substring(0, s.length() - 1);
        }
        if (!s.startsWith("http://") && !s.startsWith("https://")) {
            return fallback;
        }
        return s;
    }

    public static String getSpeachesUrl(Context ctx) {
        if (ctx == null) return DEFAULT_SPEACHES_URL;
        return normalizeSpeachesUrl(
                prefs(ctx).getString(KEY_SPEACHES_URL, DEFAULT_SPEACHES_URL),
                DEFAULT_SPEACHES_URL);
    }

    public static void setSpeachesUrl(Context ctx, String url) {
        if (ctx == null) return;
        String normalized = normalizeSpeachesUrl(url, DEFAULT_SPEACHES_URL);
        prefs(ctx).edit().putString(KEY_SPEACHES_URL, normalized).apply();
    }

    public static boolean isSpeachesEnabled(Context ctx) {
        if (ctx == null) return true;
        return prefs(ctx).getBoolean(KEY_SPEACHES_ENABLED, true);
    }

    public static void setSpeachesEnabled(Context ctx, boolean enabled) {
        if (ctx == null) return;
        prefs(ctx).edit().putBoolean(KEY_SPEACHES_ENABLED, enabled).apply();
    }

    public static String getSplitSecondarySessionKey(Context ctx) {
        if (ctx == null) return null;
        String key = prefs(ctx).getString(KEY_SPLIT_SECONDARY_SESSION_KEY, null);
        if (key == null) return null;
        String trimmed = key.trim();
        return trimmed.isEmpty() ? null : trimmed;
    }

    public static void setSplitSecondarySessionKey(Context ctx, String key) {
        if (ctx == null) return;
        if (key == null || key.trim().isEmpty()) {
            prefs(ctx).edit().remove(KEY_SPLIT_SECONDARY_SESSION_KEY).apply();
        } else {
            prefs(ctx).edit().putString(KEY_SPLIT_SECONDARY_SESSION_KEY, key.trim()).apply();
        }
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

    public static void savePinnedHomePackages(Context ctx, List<String> packages) {
        StringBuilder sb = new StringBuilder();
        Set<String> seen = new LinkedHashSet<>();
        if (packages != null) {
            for (String p : packages) {
                if (p == null) continue;
                String trimmed = p.trim();
                if (!trimmed.isEmpty() && seen.add(trimmed)) {
                    if (sb.length() > 0) sb.append('\n');
                    sb.append(trimmed);
                }
            }
        }
        prefs(ctx).edit().putString(KEY_PINNED_HOME_PACKAGES, sb.toString()).apply();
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
        savePinnedHomePackages(ctx, current);
        return nowPinned;
    }

    // -------------------------------------------------------------------------
    // Expanded Live 2x2 Terminal Cards (capped at MAX_EXPANDED_SESSIONS = 2)
    // -------------------------------------------------------------------------

    public static Set<String> getExpandedSessionKeys(Context ctx) {
        Set<String> out = new LinkedHashSet<>();
        String raw = prefs(ctx).getString(KEY_EXPANDED_SESSIONS, "");
        if (raw == null || raw.isEmpty()) return out;
        try {
            JSONArray arr = new JSONArray(raw);
            for (int i = 0; i < arr.length() && out.size() < MAX_EXPANDED_SESSIONS; i++) {
                String k = arr.optString(i, "").trim();
                if (!k.isEmpty()) out.add(k);
            }
            return out;
        } catch (Exception ignored) {
            // Fallback for newline-delimited data
            String[] parts = raw.split("\n");
            for (String p : parts) {
                String trimmed = p.trim();
                if (!trimmed.isEmpty() && out.size() < MAX_EXPANDED_SESSIONS) {
                    out.add(trimmed);
                }
            }
            return out;
        }
    }

    public static boolean isSessionExpanded(Context ctx, String sessionKey) {
        if (sessionKey == null || sessionKey.trim().isEmpty()) return false;
        return getExpandedSessionKeys(ctx).contains(sessionKey.trim());
    }

    public static boolean toggleExpandedSession(Context ctx, String sessionKey) {
        if (sessionKey == null) return false;
        String key = sessionKey.trim();
        if (key.isEmpty()) return false;
        List<String> ordered = new ArrayList<>(getExpandedSessionKeys(ctx));
        boolean nowExpanded;
        if (ordered.contains(key)) {
            ordered.remove(key);
            nowExpanded = false;
        } else {
            while (ordered.size() >= MAX_EXPANDED_SESSIONS) {
                ordered.remove(0);
            }
            ordered.add(key);
            nowExpanded = true;
        }
        saveStringListJson(ctx, KEY_EXPANDED_SESSIONS, ordered);
        return nowExpanded;
    }

    public static boolean removeExpandedSession(Context ctx, String sessionKey) {
        if (sessionKey == null || sessionKey.trim().isEmpty()) return false;
        String key = sessionKey.trim();
        List<String> ordered = new ArrayList<>(getExpandedSessionKeys(ctx));
        if (!ordered.remove(key)) return false;
        saveStringListJson(ctx, KEY_EXPANDED_SESSIONS, ordered);
        return true;
    }

    // -------------------------------------------------------------------------
    // Custom Home Icon Order
    // -------------------------------------------------------------------------

    public static List<String> getSessionOrder(Context ctx) {
        List<String> out = new ArrayList<>();
        String raw = prefs(ctx).getString(KEY_SESSION_ORDER, "");
        if (raw == null || raw.isEmpty()) return out;
        try {
            JSONArray arr = new JSONArray(raw);
            Set<String> seen = new LinkedHashSet<>();
            for (int i = 0; i < arr.length(); i++) {
                String k = arr.optString(i, "").trim();
                if (!k.isEmpty() && seen.add(k)) {
                    out.add(k);
                }
            }
        } catch (Exception ignored) {
            String[] parts = raw.split("\n");
            Set<String> seen = new LinkedHashSet<>();
            for (String p : parts) {
                String k = p.trim();
                if (!k.isEmpty() && seen.add(k)) {
                    out.add(k);
                }
            }
        }
        return out;
    }

    public static void saveSessionOrder(Context ctx, List<String> order) {
        List<String> cleaned = new ArrayList<>();
        Set<String> seen = new LinkedHashSet<>();
        if (order != null) {
            for (String k : order) {
                if (k == null) continue;
                String trimmed = k.trim();
                if (!trimmed.isEmpty() && seen.add(trimmed)) {
                    cleaned.add(trimmed);
                }
            }
        }
        saveStringListJson(ctx, KEY_SESSION_ORDER, cleaned);
    }

    // -------------------------------------------------------------------------
    // Frosted Material You Folders: { "Folder Name": ["pkg_or_sessionKey", ...] }
    // -------------------------------------------------------------------------

    public static String getFoldersJson(Context ctx) {
        String raw = prefs(ctx).getString(KEY_FOLDERS_JSON, "{}");
        if (raw == null || raw.trim().isEmpty()) return "{}";
        return raw;
    }

    public static void saveFoldersJson(Context ctx, String json) {
        String safe = (json == null || json.trim().isEmpty()) ? "{}" : json.trim();
        prefs(ctx).edit().putString(KEY_FOLDERS_JSON, safe).apply();
    }

    public static Map<String, List<String>> getFoldersMap(Context ctx) {
        Map<String, List<String>> map = new LinkedHashMap<>();
        String raw = getFoldersJson(ctx);
        try {
            JSONObject obj = new JSONObject(raw);
            Iterator<String> keys = obj.keys();
            while (keys.hasNext()) {
                String name = keys.next();
                if (name == null || name.trim().isEmpty()) continue;
                JSONArray arr = obj.optJSONArray(name);
                if (arr == null) continue;
                List<String> items = new ArrayList<>();
                Set<String> seen = new LinkedHashSet<>();
                for (int i = 0; i < arr.length(); i++) {
                    String item = arr.optString(i, "").trim();
                    if (!item.isEmpty() && seen.add(item)) {
                        items.add(item);
                    }
                }
                if (!items.isEmpty()) {
                    map.put(name.trim(), items);
                }
            }
        } catch (Exception ignored) {}
        return map;
    }

    public static List<String> getFolderNames(Context ctx) {
        return new ArrayList<>(getFoldersMap(ctx).keySet());
    }

    public static List<String> getFolderItems(Context ctx, String folderName) {
        if (folderName == null) return new ArrayList<>();
        List<String> items = getFoldersMap(ctx).get(folderName.trim());
        return items != null ? new ArrayList<>(items) : new ArrayList<>();
    }

    public static boolean addToFolder(Context ctx, String folderName, String itemKey) {
        if (folderName == null || itemKey == null) return false;
        String cleanFolder = folderName.trim();
        String cleanItem = itemKey.trim();
        if (cleanFolder.isEmpty() || cleanItem.isEmpty()) return false;

        Map<String, List<String>> map = getFoldersMap(ctx);
        // Remove item from any other folder so it lives in one crisp home
        List<String> emptyFolders = new ArrayList<>();
        for (Map.Entry<String, List<String>> entry : map.entrySet()) {
            if (!entry.getKey().equals(cleanFolder)) {
                entry.getValue().remove(cleanItem);
                if (entry.getValue().isEmpty()) {
                    emptyFolders.add(entry.getKey());
                }
            }
        }
        for (String ef : emptyFolders) {
            map.remove(ef);
        }

        List<String> target = map.get(cleanFolder);
        if (target == null) {
            target = new ArrayList<>();
            map.put(cleanFolder, target);
        }
        if (!target.contains(cleanItem)) {
            target.add(cleanItem);
        }
        saveFoldersMap(ctx, map);
        return true;
    }

    public static boolean removeFromFolder(Context ctx, String folderName, String itemKey) {
        if (folderName == null || itemKey == null) return false;
        String cleanFolder = folderName.trim();
        String cleanItem = itemKey.trim();
        if (cleanFolder.isEmpty() || cleanItem.isEmpty()) return false;

        Map<String, List<String>> map = getFoldersMap(ctx);
        List<String> target = map.get(cleanFolder);
        if (target == null || !target.remove(cleanItem)) {
            return false;
        }
        if (target.isEmpty()) {
            map.remove(cleanFolder);
        }
        saveFoldersMap(ctx, map);
        return true;
    }

    public static boolean renameFolder(Context ctx, String oldName, String newName) {
        if (oldName == null || newName == null) return false;
        String cleanOld = oldName.trim();
        String cleanNew = newName.trim();
        if (cleanOld.isEmpty() || cleanNew.isEmpty() || cleanOld.equals(cleanNew)) return false;

        Map<String, List<String>> map = getFoldersMap(ctx);
        List<String> items = map.get(cleanOld);
        if (items == null) return false;

        Map<String, List<String>> rebuilt = new LinkedHashMap<>();
        for (Map.Entry<String, List<String>> entry : map.entrySet()) {
            if (entry.getKey().equals(cleanOld)) {
                List<String> merged = rebuilt.get(cleanNew);
                if (merged == null) {
                    rebuilt.put(cleanNew, new ArrayList<>(items));
                } else {
                    for (String it : items) {
                        if (!merged.contains(it)) merged.add(it);
                    }
                }
            } else if (entry.getKey().equals(cleanNew)) {
                List<String> merged = rebuilt.get(cleanNew);
                if (merged == null) {
                    rebuilt.put(cleanNew, new ArrayList<>(entry.getValue()));
                } else {
                    for (String it : entry.getValue()) {
                        if (!merged.contains(it)) merged.add(it);
                    }
                }
            } else {
                rebuilt.put(entry.getKey(), entry.getValue());
            }
        }
        saveFoldersMap(ctx, rebuilt);
        return true;
    }

    public static boolean dissolveFolder(Context ctx, String folderName) {
        if (folderName == null || folderName.trim().isEmpty()) return false;
        Map<String, List<String>> map = getFoldersMap(ctx);
        if (map.remove(folderName.trim()) == null) return false;
        saveFoldersMap(ctx, map);
        return true;
    }

    private static void saveFoldersMap(Context ctx, Map<String, List<String>> map) {
        JSONObject obj = new JSONObject();
        try {
            for (Map.Entry<String, List<String>> entry : map.entrySet()) {
                if (entry.getValue() == null || entry.getValue().isEmpty()) continue;
                JSONArray arr = new JSONArray();
                for (String item : entry.getValue()) {
                    arr.put(item);
                }
                obj.put(entry.getKey(), arr);
            }
        } catch (Exception ignored) {}
        saveFoldersJson(ctx, obj.toString());
    }

    private static void saveStringListJson(Context ctx, String prefKey, List<String> list) {
        JSONArray arr = new JSONArray();
        if (list != null) {
            for (String s : list) {
                arr.put(s);
            }
        }
        prefs(ctx).edit().putString(prefKey, arr.toString()).apply();
    }

    // -------------------------------------------------------------------------
    // Material You Themed Icons & Hidden App Drawer Packages
    // -------------------------------------------------------------------------

    public static boolean isThemedIconsEnabled(Context ctx) {
        if (ctx == null) return true;
        return prefs(ctx).getBoolean(KEY_THEMED_ICONS_ENABLED, true);
    }

    public static void setThemedIconsEnabled(Context ctx, boolean enabled) {
        if (ctx == null) return;
        prefs(ctx).edit().putBoolean(KEY_THEMED_ICONS_ENABLED, enabled).apply();
    }

    public static Set<String> getHiddenPackages(Context ctx) {
        Set<String> out = new LinkedHashSet<>();
        if (ctx == null) return out;
        String raw = prefs(ctx).getString(KEY_HIDDEN_PACKAGES, "");
        if (raw == null || raw.isEmpty()) return out;
        try {
            JSONArray arr = new JSONArray(raw);
            for (int i = 0; i < arr.length(); i++) {
                String p = arr.optString(i, "").trim();
                if (!p.isEmpty()) {
                    out.add(p);
                }
            }
        } catch (Exception ignored) {
            String[] parts = raw.split("\n");
            for (String part : parts) {
                String p = part.trim();
                if (!p.isEmpty()) {
                    out.add(p);
                }
            }
        }
        return out;
    }

    public static void setPackageHidden(Context ctx, String pkg, boolean hidden) {
        if (ctx == null || pkg == null) return;
        String clean = pkg.trim();
        if (clean.isEmpty()) return;
        Set<String> current = getHiddenPackages(ctx);
        boolean changed = hidden ? current.add(clean) : current.remove(clean);
        if (changed) {
            saveStringListJson(ctx, KEY_HIDDEN_PACKAGES, new ArrayList<>(current));
        }
    }

    // -------------------------------------------------------------------------
    // On-Device App Launch Prediction (count + 6h time bucket + recency decay)
    // -------------------------------------------------------------------------

    public static void recordAppLaunch(Context ctx, String pkg) {
        if (ctx == null || pkg == null) return;
        String clean = pkg.trim();
        if (clean.isEmpty()) return;

        long nowMs = System.currentTimeMillis();
        int bucket = currentSixHourBucket();

        JSONObject root;
        String raw = prefs(ctx).getString(KEY_APP_LAUNCH_STATS, "{}");
        try {
            root = (raw != null && !raw.trim().isEmpty()) ? new JSONObject(raw) : new JSONObject();
        } catch (Exception ignored) {
            root = new JSONObject();
        }

        try {
            JSONObject entry = root.optJSONObject(clean);
            if (entry == null) {
                entry = new JSONObject();
            }
            int count = Math.max(0, entry.optInt("c", 0)) + 1;
            JSONArray buckets = entry.optJSONArray("b");
            int[] bucketCounts = new int[4];
            if (buckets != null) {
                for (int i = 0; i < 4; i++) {
                    bucketCounts[i] = Math.max(0, buckets.optInt(i, 0));
                }
            }
            bucketCounts[bucket]++;

            JSONArray nextBuckets = new JSONArray();
            for (int i = 0; i < 4; i++) {
                nextBuckets.put(bucketCounts[i]);
            }
            entry.put("c", count);
            entry.put("t", nowMs);
            entry.put("b", nextBuckets);
            root.put(clean, entry);

            if (root.length() > MAX_LAUNCH_STAT_ENTRIES) {
                pruneLaunchStats(root, MAX_LAUNCH_STAT_ENTRIES);
            }
            prefs(ctx).edit().putString(KEY_APP_LAUNCH_STATS, root.toString()).apply();
        } catch (Exception ignored) {}
    }

    public static List<String> getTopPredictedPackages(Context ctx, int limit) {
        if (ctx == null || limit <= 0) return Collections.emptyList();
        String raw = prefs(ctx).getString(KEY_APP_LAUNCH_STATS, "{}");
        if (raw == null || raw.trim().isEmpty()) return Collections.emptyList();

        Set<String> hidden = getHiddenPackages(ctx);
        long nowMs = System.currentTimeMillis();
        int bucket = currentSixHourBucket();

        final class ScoredPkg {
            final String pkg;
            final double score;
            final long lastMs;

            ScoredPkg(String pkg, double score, long lastMs) {
                this.pkg = pkg;
                this.score = score;
                this.lastMs = lastMs;
            }
        }

        List<ScoredPkg> scored = new ArrayList<>();
        try {
            JSONObject root = new JSONObject(raw);
            Iterator<String> keys = root.keys();
            while (keys.hasNext()) {
                String pkg = keys.next();
                if (pkg == null || pkg.trim().isEmpty() || hidden.contains(pkg)) continue;
                JSONObject entry = root.optJSONObject(pkg);
                if (entry == null) continue;

                int totalCount = Math.max(0, entry.optInt("c", 0));
                if (totalCount <= 0) continue;
                long lastMs = entry.optLong("t", 0L);
                JSONArray buckets = entry.optJSONArray("b");
                int bucketCount = (buckets != null) ? Math.max(0, buckets.optInt(bucket, 0)) : 0;

                double ageHours = Math.max(0.0, (nowMs - lastMs) / 3_600_000.0);
                double recencyDecay = Math.exp(-ageHours / 48.0);
                double totalComponent = Math.log1p(totalCount) * 2.0;
                double bucketAffinity = Math.log1p(bucketCount) * 1.5
                        + ((double) bucketCount / (double) totalCount) * 2.5;
                double score = totalComponent + bucketAffinity + (recencyDecay * 4.0);

                scored.add(new ScoredPkg(pkg, score, lastMs));
            }
        } catch (Exception ignored) {
            return Collections.emptyList();
        }

        scored.sort((a, b) -> {
            int cmp = Double.compare(b.score, a.score);
            if (cmp != 0) return cmp;
            return Long.compare(b.lastMs, a.lastMs);
        });

        int count = Math.min(limit, scored.size());
        List<String> out = new ArrayList<>(count);
        for (int i = 0; i < count; i++) {
            out.add(scored.get(i).pkg);
        }
        return out;
    }

    private static int currentSixHourBucket() {
        int hour = Calendar.getInstance().get(Calendar.HOUR_OF_DAY);
        return Math.max(0, Math.min(3, hour / 6));
    }

    private static void pruneLaunchStats(JSONObject root, int maxEntries) {
        List<Map.Entry<String, Long>> items = new ArrayList<>();
        Iterator<String> keys = root.keys();
        while (keys.hasNext()) {
            String k = keys.next();
            JSONObject obj = root.optJSONObject(k);
            long t = obj != null ? obj.optLong("t", 0L) : 0L;
            items.add(Map.entry(k, t));
        }
        items.sort((a, b) -> Long.compare(a.getValue(), b.getValue()));
        int toRemove = items.size() - maxEntries;
        for (int i = 0; i < toRemove; i++) {
            root.remove(items.get(i).getKey());
        }
    }

    // -------------------------------------------------------------------------
    // Pinned Android App Widgets
    // -------------------------------------------------------------------------

    public static List<PinnedWidget> getPinnedWidgets(Context ctx) {
        List<PinnedWidget> out = new ArrayList<>();
        if (ctx == null) return out;
        String raw = prefs(ctx).getString(KEY_PINNED_WIDGETS, "[]");
        if (raw == null || raw.trim().isEmpty()) return out;
        try {
            JSONArray arr = new JSONArray(raw);
            Set<Integer> seen = new LinkedHashSet<>();
            for (int i = 0; i < arr.length(); i++) {
                JSONObject obj = arr.optJSONObject(i);
                if (obj == null) continue;
                int id = obj.optInt("id", -1);
                if (id <= 0 || !seen.add(id)) continue;
                int h = clampWidgetHeightDp(obj.optInt("h", 180));
                out.add(new PinnedWidget(id, h));
            }
        } catch (Exception ignored) {}
        return out;
    }

    public static void addPinnedWidget(Context ctx, int id, int heightDp) {
        if (ctx == null || id <= 0) return;
        int clamped = clampWidgetHeightDp(heightDp);
        List<PinnedWidget> current = getPinnedWidgets(ctx);
        List<PinnedWidget> updated = new ArrayList<>(current.size() + 1);
        boolean replaced = false;
        for (PinnedWidget w : current) {
            if (w.appWidgetId == id) {
                updated.add(new PinnedWidget(id, clamped));
                replaced = true;
            } else {
                updated.add(w);
            }
        }
        if (!replaced) {
            updated.add(new PinnedWidget(id, clamped));
        }
        savePinnedWidgets(ctx, updated);
    }

    public static void updatePinnedWidgetHeight(Context ctx, int id, int heightDp) {
        if (ctx == null || id <= 0) return;
        int clamped = clampWidgetHeightDp(heightDp);
        List<PinnedWidget> current = getPinnedWidgets(ctx);
        boolean found = false;
        List<PinnedWidget> updated = new ArrayList<>(current.size());
        for (PinnedWidget w : current) {
            if (w.appWidgetId == id) {
                updated.add(new PinnedWidget(id, clamped));
                found = true;
            } else {
                updated.add(w);
            }
        }
        if (found) {
            savePinnedWidgets(ctx, updated);
        }
    }

    public static void removePinnedWidget(Context ctx, int id) {
        if (ctx == null || id <= 0) return;
        List<PinnedWidget> current = getPinnedWidgets(ctx);
        List<PinnedWidget> updated = new ArrayList<>(current.size());
        boolean removed = false;
        for (PinnedWidget w : current) {
            if (w.appWidgetId == id) {
                removed = true;
            } else {
                updated.add(w);
            }
        }
        if (removed) {
            savePinnedWidgets(ctx, updated);
        }
    }

    private static int clampWidgetHeightDp(int heightDp) {
        if (heightDp <= 0) return 180;
        return Math.max(MIN_WIDGET_HEIGHT_DP, Math.min(MAX_WIDGET_HEIGHT_DP, heightDp));
    }

    private static void savePinnedWidgets(Context ctx, List<PinnedWidget> widgets) {
        JSONArray arr = new JSONArray();
        try {
            for (PinnedWidget w : widgets) {
                JSONObject obj = new JSONObject();
                obj.put("id", w.appWidgetId);
                obj.put("h", clampWidgetHeightDp(w.heightDp));
                arr.put(obj);
            }
        } catch (Exception ignored) {}
        prefs(ctx).edit().putString(KEY_PINNED_WIDGETS, arr.toString()).apply();
    }

    // -------------------------------------------------------------------------
    // Standalone Web Apps
    // -------------------------------------------------------------------------

    public static List<WebAppItem> getWebApps(Context ctx) {
        List<WebAppItem> out = new ArrayList<>();
        if (ctx == null) return out;
        String raw = prefs(ctx).getString(KEY_WEB_APPS, "[]");
        if (raw == null || raw.trim().isEmpty()) return out;
        try {
            JSONArray arr = new JSONArray(raw);
            Set<String> seen = new LinkedHashSet<>();
            for (int i = 0; i < arr.length(); i++) {
                JSONObject obj = arr.optJSONObject(i);
                if (obj == null) continue;
                String id = obj.optString("id", "").trim();
                String title = obj.optString("title", "").trim();
                String url = obj.optString("url", "").trim();
                if (id.isEmpty() || url.isEmpty() || !seen.add(id)) continue;
                if (title.isEmpty()) title = url;
                out.add(new WebAppItem(id, title, url));
            }
        } catch (Exception ignored) {}
        return out;
    }

    public static WebAppItem addWebApp(Context ctx, String title, String url) {
        if (ctx == null || url == null) return null;
        String cleanUrl = normalizeWebAppUrl(url);
        if (cleanUrl == null) return null;
        String cleanTitle = (title != null && !title.trim().isEmpty()) ? title.trim() : cleanUrl;

        List<WebAppItem> current = getWebApps(ctx);
        List<WebAppItem> updated = new ArrayList<>(current.size() + 1);
        WebAppItem result = null;
        for (WebAppItem item : current) {
            if (cleanUrl.equalsIgnoreCase(item.url)) {
                result = new WebAppItem(item.id, cleanTitle, cleanUrl);
                updated.add(result);
            } else {
                updated.add(item);
            }
        }
        if (result == null) {
            String newId = "web_" + UUID.randomUUID().toString().substring(0, 8);
            result = new WebAppItem(newId, cleanTitle, cleanUrl);
            updated.add(result);
        }
        saveWebApps(ctx, updated);
        return result;
    }

    public static boolean removeWebApp(Context ctx, String id) {
        if (ctx == null || id == null || id.trim().isEmpty()) return false;
        String cleanId = id.trim();
        List<WebAppItem> current = getWebApps(ctx);
        List<WebAppItem> updated = new ArrayList<>(current.size());
        boolean removed = false;
        for (WebAppItem item : current) {
            if (cleanId.equals(item.id)) {
                removed = true;
            } else {
                updated.add(item);
            }
        }
        if (removed) {
            saveWebApps(ctx, updated);
        }
        return removed;
    }

    private static String normalizeWebAppUrl(String raw) {
        if (raw == null) return null;
        String s = raw.trim();
        if (s.isEmpty()) return null;
        if (s.startsWith("http://") || s.startsWith("https://")) {
            return s;
        }
        if (!s.contains("://") && !s.contains(" ")) {
            return "https://" + s;
        }
        return null;
    }

    private static void saveWebApps(Context ctx, List<WebAppItem> items) {
        JSONArray arr = new JSONArray();
        try {
            for (WebAppItem item : items) {
                JSONObject obj = new JSONObject();
                obj.put("id", item.id);
                obj.put("title", item.title);
                obj.put("url", item.url);
                arr.put(obj);
            }
        } catch (Exception ignored) {}
        prefs(ctx).edit().putString(KEY_WEB_APPS, arr.toString()).apply();
    }

    // -------------------------------------------------------------------------
    // Fold 1-Tap Side-by-Side App Pairs
    // -------------------------------------------------------------------------

    public static List<AppPairItem> getAppPairs(Context ctx) {
        List<AppPairItem> out = new ArrayList<>();
        if (ctx == null) return out;
        String raw = prefs(ctx).getString(KEY_APP_PAIRS, "[]");
        if (raw == null || raw.trim().isEmpty()) return out;
        try {
            JSONArray arr = new JSONArray(raw);
            Set<String> seen = new LinkedHashSet<>();
            for (int i = 0; i < arr.length(); i++) {
                JSONObject obj = arr.optJSONObject(i);
                if (obj == null) continue;
                String id = obj.optString("id", "").trim();
                String title = obj.optString("title", "").trim();
                String leftPkg = obj.optString("left", "").trim();
                String rightPkg = obj.optString("right", "").trim();
                if (id.isEmpty() || leftPkg.isEmpty() || rightPkg.isEmpty() || !seen.add(id)) {
                    continue;
                }
                if (title.isEmpty()) {
                    title = leftPkg + " + " + rightPkg;
                }
                out.add(new AppPairItem(id, title, leftPkg, rightPkg));
            }
        } catch (Exception ignored) {}
        return out;
    }

    public static AppPairItem addAppPair(
            Context ctx,
            String title,
            String leftPkg,
            String rightPkg) {
        if (ctx == null || leftPkg == null || rightPkg == null) return null;
        String cleanLeft = leftPkg.trim();
        String cleanRight = rightPkg.trim();
        if (cleanLeft.isEmpty() || cleanRight.isEmpty()) return null;
        String cleanTitle = (title != null && !title.trim().isEmpty())
                ? title.trim()
                : (cleanLeft + " + " + cleanRight);

        List<AppPairItem> current = getAppPairs(ctx);
        List<AppPairItem> updated = new ArrayList<>(current.size() + 1);
        AppPairItem result = null;
        for (AppPairItem item : current) {
            if (cleanLeft.equals(item.leftPkg) && cleanRight.equals(item.rightPkg)) {
                result = new AppPairItem(item.id, cleanTitle, cleanLeft, cleanRight);
                updated.add(result);
            } else {
                updated.add(item);
            }
        }
        if (result == null) {
            String newId = "pair_" + UUID.randomUUID().toString().substring(0, 8);
            result = new AppPairItem(newId, cleanTitle, cleanLeft, cleanRight);
            updated.add(result);
        }
        saveAppPairs(ctx, updated);
        return result;
    }

    public static boolean removeAppPair(Context ctx, String id) {
        if (ctx == null || id == null || id.trim().isEmpty()) return false;
        String cleanId = id.trim();
        List<AppPairItem> current = getAppPairs(ctx);
        List<AppPairItem> updated = new ArrayList<>(current.size());
        boolean removed = false;
        for (AppPairItem item : current) {
            if (cleanId.equals(item.id)) {
                removed = true;
            } else {
                updated.add(item);
            }
        }
        if (removed) {
            saveAppPairs(ctx, updated);
        }
        return removed;
    }

    private static void saveAppPairs(Context ctx, List<AppPairItem> items) {
        JSONArray arr = new JSONArray();
        try {
            for (AppPairItem item : items) {
                JSONObject obj = new JSONObject();
                obj.put("id", item.id);
                obj.put("title", item.title);
                obj.put("left", item.leftPkg);
                obj.put("right", item.rightPkg);
                arr.put(obj);
            }
        } catch (Exception ignored) {}
        prefs(ctx).edit().putString(KEY_APP_PAIRS, arr.toString()).apply();
    }
}
