package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.app.ActivityOptions;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.pm.LauncherApps;
import android.content.pm.PackageManager;
import android.content.pm.ShortcutInfo;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.view.View;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;

/**
 * Helper for querying & launching real Android App Shortcuts (dynamic, manifest, pinned)
 * and launching side-by-side Fold App Pairs.
 */
public final class AppShortcutsHelper {
    private static final long APP_PAIR_ADJACENT_DELAY_MS = 120L;
    private static final Handler MAIN_HANDLER = new Handler(Looper.getMainLooper());
    private static final Comparator<ShortcutInfo> SHORTCUT_ORDER = (a, b) -> {
        int catA = shortcutCategoryRank(a);
        int catB = shortcutCategoryRank(b);
        if (catA != catB) return Integer.compare(catA, catB);
        return Integer.compare(a.getRank(), b.getRank());
    };

    private AppShortcutsHelper() {}

    public static List<ShortcutInfo> getShortcutsForPackage(
            Context ctx,
            String packageName,
            int maxCount) {
        if (ctx == null || packageName == null || maxCount <= 0) {
            return Collections.emptyList();
        }
        String pkg = packageName.trim();
        if (pkg.isEmpty()) return Collections.emptyList();

        try {
            LauncherApps launcherApps = ctx.getSystemService(LauncherApps.class);
            if (launcherApps == null || !launcherApps.hasShortcutHostPermission()) {
                return Collections.emptyList();
            }

            LauncherApps.ShortcutQuery query = new LauncherApps.ShortcutQuery();
            query.setPackage(pkg);
            query.setQueryFlags(
                    LauncherApps.ShortcutQuery.FLAG_MATCH_DYNAMIC
                            | LauncherApps.ShortcutQuery.FLAG_MATCH_MANIFEST
                            | LauncherApps.ShortcutQuery.FLAG_MATCH_PINNED);

            List<ShortcutInfo> raw = launcherApps.getShortcuts(query, Process.myUserHandle());
            if (raw == null || raw.isEmpty()) {
                return Collections.emptyList();
            }

            List<ShortcutInfo> filtered = new ArrayList<>(raw.size());
            for (ShortcutInfo info : raw) {
                if (info == null || !info.isEnabled()) continue;
                CharSequence label = info.getShortLabel();
                if (label == null || label.length() == 0) {
                    label = info.getLongLabel();
                }
                if (label == null || label.length() == 0) continue;
                filtered.add(info);
            }
            if (filtered.isEmpty()) {
                return Collections.emptyList();
            }

            filtered.sort(SHORTCUT_ORDER);
            if (filtered.size() > maxCount) {
                return new ArrayList<>(filtered.subList(0, maxCount));
            }
            return filtered;
        } catch (SecurityException | IllegalStateException ignored) {
            return Collections.emptyList();
        } catch (Throwable ignored) {
            return Collections.emptyList();
        }
    }

    public static boolean launchShortcut(Context ctx, ShortcutInfo info, View anchorView) {
        if (ctx == null || info == null) return false;
        try {
            LauncherApps launcherApps = ctx.getSystemService(LauncherApps.class);
            if (launcherApps == null) return false;

            Rect sourceBounds = null;
            Bundle options = null;
            if (anchorView != null && anchorView.getWidth() > 0 && anchorView.getHeight() > 0) {
                int[] loc = new int[2];
                anchorView.getLocationOnScreen(loc);
                sourceBounds = new Rect(
                        loc[0],
                        loc[1],
                        loc[0] + anchorView.getWidth(),
                        loc[1] + anchorView.getHeight());
                options = ActivityOptions.makeClipRevealAnimation(
                        anchorView, 0, 0, anchorView.getWidth(), anchorView.getHeight()).toBundle();
            }

            launcherApps.startShortcut(info, sourceBounds, options);
            return true;
        } catch (ActivityNotFoundException | SecurityException | IllegalStateException ignored) {
            return false;
        } catch (Throwable ignored) {
            return false;
        }
    }

    public static Drawable getShortcutIcon(Context ctx, ShortcutInfo info) {
        if (ctx == null || info == null) return null;
        try {
            LauncherApps launcherApps = ctx.getSystemService(LauncherApps.class);
            if (launcherApps == null) return null;
            int density = ctx.getResources() != null
                    ? ctx.getResources().getDisplayMetrics().densityDpi
                    : 0;
            return launcherApps.getShortcutIconDrawable(info, density);
        } catch (SecurityException | IllegalStateException ignored) {
            return null;
        } catch (Throwable ignored) {
            return null;
        }
    }

    public static boolean launchAppPair(Activity act, String leftPkg, String rightPkg) {
        if (act == null || leftPkg == null || rightPkg == null) return false;
        String left = leftPkg.trim();
        String right = rightPkg.trim();
        if (left.isEmpty() || right.isEmpty()) return false;

        try {
            PackageManager pm = act.getPackageManager();
            Intent leftIntent = pm.getLaunchIntentForPackage(left);
            Intent rightIntent = pm.getLaunchIntentForPackage(right);
            if (leftIntent == null || rightIntent == null) {
                return false;
            }

            leftIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            rightIntent.addFlags(
                    Intent.FLAG_ACTIVITY_LAUNCH_ADJACENT
                            | Intent.FLAG_ACTIVITY_NEW_TASK
                            | Intent.FLAG_ACTIVITY_MULTIPLE_TASK);

            act.startActivity(leftIntent);

            final Context appCtx = act.getApplicationContext();
            MAIN_HANDLER.postDelayed(() -> {
                try {
                    if (!act.isFinishing() && !act.isDestroyed()) {
                        act.startActivity(rightIntent);
                    } else {
                        appCtx.startActivity(rightIntent);
                    }
                } catch (Throwable ignored) {}
            }, APP_PAIR_ADJACENT_DELAY_MS);
            return true;
        } catch (ActivityNotFoundException | SecurityException ignored) {
            return false;
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static int shortcutCategoryRank(ShortcutInfo info) {
        if (info.isDynamic()) return 0;
        if (info.isDeclaredInManifest()) return 1;
        return 2;
    }
}
