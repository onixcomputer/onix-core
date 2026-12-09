package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.appwidget.AppWidgetHost;
import android.appwidget.AppWidgetHostView;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProviderInfo;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Outline;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.UserHandle;
import android.util.SizeF;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewOutlineProvider;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

/**
 * Real Android AppWidgetHost manager for embedding live third-party and system widgets
 * inside pure matte Material 3 containers without flickering or losing widget scroll state.
 */
public final class LauncherWidgetHost {
    public static final int REQ_BIND_WIDGET = 4101;
    public static final int REQ_CONFIGURE_WIDGET = 4102;

    private static final int APPWIDGET_HOST_ID = 0x52455801;
    private static final int HEIGHT_COMPACT_DP = 120;
    private static final int HEIGHT_MEDIUM_DP = 180;
    private static final int HEIGHT_TALL_DP = 260;
    private static final int CARD_CORNER_RADIUS_DP = 24;

    public interface Listener {
        void onWidgetsChanged();
    }

    private final Activity activity;
    private final Context appCtx;
    private final Listener listener;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final AppWidgetManager appWidgetManager;
    private final AppWidgetHost appWidgetHost;
    private final Map<Integer, AppWidgetHostView> hostViewCache = new HashMap<>();

    private boolean listening = false;
    private int pendingWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID;
    private AppWidgetProviderInfo pendingProviderInfo = null;
    private boolean pendingIsReconfigure = false;

    public LauncherWidgetHost(Activity activity, Listener listener) {
        this.activity = activity;
        this.appCtx = activity.getApplicationContext();
        this.listener = listener;
        this.appWidgetManager = AppWidgetManager.getInstance(appCtx);
        this.appWidgetHost = new AppWidgetHost(appCtx, APPWIDGET_HOST_ID);
    }

    public void startListening() {
        if (listening) return;
        try {
            appWidgetHost.startListening();
            listening = true;
        } catch (Throwable ignored) {
            listening = false;
        }
    }

    public void stopListening() {
        if (!listening) return;
        try {
            appWidgetHost.stopListening();
        } catch (Throwable ignored) {
        }
        listening = false;
    }

    public void showWidgetPickerSheet() {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final Map<String, List<WidgetEntry>> grouped = loadGroupedProviders();
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (activity.isFinishing() || activity.isDestroyed()) return;
                        presentAppGroupsSheet(grouped);
                    }
                });
            }
        });
    }

    public boolean handleActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode != REQ_BIND_WIDGET && requestCode != REQ_CONFIGURE_WIDGET) {
            return false;
        }

        int resolvedId = pendingWidgetId;
        if (data != null) {
            int fromData = data.getIntExtra(
                    AppWidgetManager.EXTRA_APPWIDGET_ID,
                    AppWidgetManager.INVALID_APPWIDGET_ID);
            if (fromData != AppWidgetManager.INVALID_APPWIDGET_ID) {
                resolvedId = fromData;
            }
        }

        AppWidgetProviderInfo savedInfo = pendingProviderInfo;
        int savedPendingId = pendingWidgetId;
        boolean wasReconfigure = pendingIsReconfigure;
        clearPendingState();

        if (requestCode == REQ_BIND_WIDGET) {
            if (resultCode == Activity.RESULT_OK && resolvedId != AppWidgetManager.INVALID_APPWIDGET_ID) {
                AppWidgetProviderInfo info = appWidgetManager.getAppWidgetInfo(resolvedId);
                if (info == null) {
                    info = savedInfo;
                }
                completeWidgetBind(resolvedId, info);
            } else {
                safeDeleteWidgetId(resolvedId);
                if (savedPendingId != resolvedId) {
                    safeDeleteWidgetId(savedPendingId);
                }
            }
            return true;
        }

        // REQ_CONFIGURE_WIDGET
        if (resultCode == Activity.RESULT_OK && resolvedId != AppWidgetManager.INVALID_APPWIDGET_ID) {
            if (!wasReconfigure) {
                AppWidgetProviderInfo info = appWidgetManager.getAppWidgetInfo(resolvedId);
                if (info == null) {
                    info = savedInfo;
                }
                int heightDp = computeDefaultHeightDp(info);
                BridgePrefs.addPinnedWidget(appCtx, resolvedId, heightDp);
            }
            notifyWidgetsChanged();
        } else if (!wasReconfigure) {
            // Cancelled initial configuration: clean up orphan ID so it never leaks
            safeDeleteWidgetId(resolvedId);
            if (savedPendingId != resolvedId) {
                safeDeleteWidgetId(savedPendingId);
            }
        }
        return true;
    }

    public void populateWidgetsContainer(LinearLayout container, int availableWidthDp) {
        if (container == null) return;

        List<BridgePrefs.PinnedWidget> pinned = BridgePrefs.getPinnedWidgets(appCtx);
        container.removeAllViews();

        if (pinned == null || pinned.isEmpty()) {
            hostViewCache.clear();
            return;
        }

        int widthDp = availableWidthDp > 0
                ? availableWidthDp
                : Math.max(240, activity.getResources().getConfiguration().screenWidthDp - 32);

        Set<Integer> activeIds = new HashSet<>();
        PackageManager pm = appCtx.getPackageManager();

        for (BridgePrefs.PinnedWidget pw : pinned) {
            if (pw == null) continue;
            final int id = pw.appWidgetId;
            final AppWidgetProviderInfo info = appWidgetManager.getAppWidgetInfo(id);
            if (info == null) {
                // Prune stale widget IDs from uninstalled apps
                safeDeleteWidgetId(id);
                hostViewCache.remove(id);
                BridgePrefs.removePinnedWidget(appCtx, id);
                continue;
            }

            activeIds.add(id);
            final int heightDp = clampHeightDp(pw.heightDp);

            AppWidgetHostView hostView = hostViewCache.get(id);
            if (hostView == null) {
                try {
                    hostView = appWidgetHost.createView(appCtx, id, info);
                    hostView.setAppWidget(id, info);
                    hostViewCache.put(id, hostView);
                } catch (Throwable ignored) {
                    continue;
                }
            } else if (hostView.getParent() instanceof ViewGroup) {
                ((ViewGroup) hostView.getParent()).removeView(hostView);
            }

            try {
                List<SizeF> sizes = Collections.singletonList(new SizeF((float) widthDp, (float) heightDp));
                hostView.updateAppWidgetSize(new Bundle(), sizes);
            } catch (Throwable ignored) {
            }

            FrameLayout card = buildWidgetCard(id, info, hostView, heightDp, pm);
            container.addView(card);
        }

        // Evict cached views for widgets no longer pinned
        Iterator<Map.Entry<Integer, AppWidgetHostView>> it = hostViewCache.entrySet().iterator();
        while (it.hasNext()) {
            Map.Entry<Integer, AppWidgetHostView> entry = it.next();
            if (!activeIds.contains(entry.getKey())) {
                AppWidgetHostView stale = entry.getValue();
                if (stale != null && stale.getParent() instanceof ViewGroup) {
                    ((ViewGroup) stale.getParent()).removeView(stale);
                }
                it.remove();
            }
        }
    }

    public int getPinnedWidgetCount() {
        List<BridgePrefs.PinnedWidget> pinned = BridgePrefs.getPinnedWidgets(appCtx);
        return pinned != null ? pinned.size() : 0;
    }

    private FrameLayout buildWidgetCard(
            final int widgetId,
            final AppWidgetProviderInfo info,
            AppWidgetHostView hostView,
            final int heightDp,
            PackageManager pm) {
        final float radiusPx = dp(CARD_CORNER_RADIUS_DP);

        FrameLayout card = new FrameLayout(activity);
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setShape(GradientDrawable.RECTANGLE);
        cardBg.setCornerRadius(radiusPx);
        cardBg.setColor(activity.getColor(R.color.m3_surface_container_low));
        cardBg.setStroke(dp(1), activity.getColor(R.color.m3_outline_variant));
        card.setBackground(cardBg);
        card.setOutlineProvider(new ViewOutlineProvider() {
            @Override
            public void getOutline(View view, Outline outline) {
                outline.setRoundRect(0, 0, view.getWidth(), view.getHeight(), radiusPx);
            }
        });
        card.setClipToOutline(true);

        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(heightDp));
        cardLp.bottomMargin = dp(12);
        card.setLayoutParams(cardLp);

        FrameLayout.LayoutParams hostLp = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT);
        card.addView(hostView, hostLp);

        // Discreet compact Material 3 overflow chip (top-end) for Resize / Remove
        ImageButton menuChip = new ImageButton(activity);
        GradientDrawable chipBg = new GradientDrawable();
        chipBg.setShape(GradientDrawable.OVAL);
        chipBg.setColor(activity.getColor(R.color.m3_surface_container_high));
        chipBg.setStroke(dp(1), activity.getColor(R.color.m3_outline_variant));
        menuChip.setBackground(chipBg);
        menuChip.setImageResource(R.drawable.ic_more);
        menuChip.setImageTintList(ColorStateList.valueOf(activity.getColor(R.color.m3_on_surface_variant)));
        menuChip.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        menuChip.setPadding(dp(5), dp(5), dp(5), dp(5));
        menuChip.setElevation(dp(4));
        menuChip.setAlpha(0.86f);
        menuChip.setContentDescription("Widget options");
        SpringAnimator.attachPressSpring(menuChip, 0.90f);

        final String widgetLabel = resolveWidgetTitle(info, pm);
        menuChip.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(activity);
                showWidgetOptionsSheet(widgetId, info, widgetLabel, heightDp);
            }
        });

        FrameLayout.LayoutParams chipLp = new FrameLayout.LayoutParams(dp(28), dp(28));
        chipLp.gravity = Gravity.TOP | Gravity.END;
        chipLp.topMargin = dp(8);
        chipLp.rightMargin = dp(8);
        card.addView(menuChip, chipLp);

        return card;
    }

    private void showWidgetOptionsSheet(
            final int widgetId,
            final AppWidgetProviderInfo info,
            String widgetLabel,
            int currentHeightDp) {
        List<M3BottomSheet.ActionItem> actions = new ArrayList<>();

        actions.add(new M3BottomSheet.ActionItem(
                "Compact (120dp)",
                currentHeightDp == HEIGHT_COMPACT_DP ? "Current size" : "Single-band compact height",
                currentHeightDp == HEIGHT_COMPACT_DP ? R.drawable.ic_check : R.drawable.ic_tune,
                currentHeightDp == HEIGHT_COMPACT_DP ? R.color.m3_primary : 0,
                new Runnable() {
                    @Override
                    public void run() {
                        BridgePrefs.updatePinnedWidgetHeight(appCtx, widgetId, HEIGHT_COMPACT_DP);
                        notifyWidgetsChanged();
                    }
                }));

        actions.add(new M3BottomSheet.ActionItem(
                "Medium (180dp)",
                currentHeightDp == HEIGHT_MEDIUM_DP ? "Current size" : "Balanced standard height",
                currentHeightDp == HEIGHT_MEDIUM_DP ? R.drawable.ic_check : R.drawable.ic_tune,
                currentHeightDp == HEIGHT_MEDIUM_DP ? R.color.m3_primary : 0,
                new Runnable() {
                    @Override
                    public void run() {
                        BridgePrefs.updatePinnedWidgetHeight(appCtx, widgetId, HEIGHT_MEDIUM_DP);
                        notifyWidgetsChanged();
                    }
                }));

        actions.add(new M3BottomSheet.ActionItem(
                "Tall (260dp)",
                currentHeightDp == HEIGHT_TALL_DP ? "Current size" : "Expanded list or feed height",
                currentHeightDp == HEIGHT_TALL_DP ? R.drawable.ic_check : R.drawable.ic_tune,
                currentHeightDp == HEIGHT_TALL_DP ? R.color.m3_primary : 0,
                new Runnable() {
                    @Override
                    public void run() {
                        BridgePrefs.updatePinnedWidgetHeight(appCtx, widgetId, HEIGHT_TALL_DP);
                        notifyWidgetsChanged();
                    }
                }));

        if (info != null && info.configure != null
                && (info.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_RECONFIGURABLE) != 0) {
            actions.add(new M3BottomSheet.ActionItem(
                    "Configure Widget",
                    "Open widget settings",
                    R.drawable.ic_apps,
                    0,
                    new Runnable() {
                        @Override
                        public void run() {
                            launchConfigureActivity(widgetId, info, true);
                        }
                    }));
        }

        actions.add(new M3BottomSheet.ActionItem(
                "Remove Widget",
                "Delete from Home",
                R.drawable.ic_close,
                R.color.m3_error,
                new Runnable() {
                    @Override
                    public void run() {
                        safeDeleteWidgetId(widgetId);
                        AppWidgetHostView cached = hostViewCache.remove(widgetId);
                        if (cached != null && cached.getParent() instanceof ViewGroup) {
                            ((ViewGroup) cached.getParent()).removeView(cached);
                        }
                        BridgePrefs.removePinnedWidget(appCtx, widgetId);
                        notifyWidgetsChanged();
                    }
                }));

        M3BottomSheet.showActions(
                activity,
                widgetLabel,
                "Current height: " + currentHeightDp + "dp",
                actions);
    }

    private Map<String, List<WidgetEntry>> loadGroupedProviders() {
        Map<String, List<WidgetEntry>> grouped = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        PackageManager pm = appCtx.getPackageManager();
        List<AppWidgetProviderInfo> providers;
        try {
            providers = appWidgetManager.getInstalledProviders();
        } catch (Throwable ignored) {
            return grouped;
        }
        if (providers == null) return grouped;

        for (AppWidgetProviderInfo info : providers) {
            if (info == null || info.provider == null) continue;
            if ((info.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_HIDE_FROM_PICKER) != 0) {
                continue;
            }
            String pkg = info.provider.getPackageName();
            String appLabel = resolveAppLabel(pm, pkg);
            String widgetLabel = resolveWidgetTitle(info, pm);
            String sizeHint = formatSizeHint(info);

            List<WidgetEntry> list = grouped.get(appLabel);
            if (list == null) {
                list = new ArrayList<>();
                grouped.put(appLabel, list);
            }
            list.add(new WidgetEntry(appLabel, widgetLabel, sizeHint, info));
        }

        Comparator<WidgetEntry> byLabel = new Comparator<WidgetEntry>() {
            @Override
            public int compare(WidgetEntry a, WidgetEntry b) {
                return a.widgetLabel.compareToIgnoreCase(b.widgetLabel);
            }
        };
        for (List<WidgetEntry> list : grouped.values()) {
            Collections.sort(list, byLabel);
        }
        return grouped;
    }

    private void presentAppGroupsSheet(Map<String, List<WidgetEntry>> grouped) {
        if (grouped.isEmpty()) {
            Toast.makeText(activity, "No Android widgets available", Toast.LENGTH_SHORT).show();
            return;
        }

        int totalWidgets = 0;
        for (List<WidgetEntry> list : grouped.values()) {
            totalWidgets += list.size();
        }

        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        for (Map.Entry<String, List<WidgetEntry>> entry : grouped.entrySet()) {
            final String appLabel = entry.getKey();
            final List<WidgetEntry> entries = entry.getValue();
            if (entries == null || entries.isEmpty()) continue;

            if (entries.size() == 1) {
                final WidgetEntry single = entries.get(0);
                String subtitle = single.widgetLabel.equalsIgnoreCase(appLabel)
                        ? single.sizeHint
                        : (single.widgetLabel + " · " + single.sizeHint);
                items.add(new M3BottomSheet.ActionItem(
                        appLabel,
                        subtitle,
                        R.drawable.ic_plus,
                        R.color.m3_primary,
                        new Runnable() {
                            @Override
                            public void run() {
                                beginAddWidget(single.info);
                            }
                        }));
            } else {
                StringBuilder preview = new StringBuilder();
                preview.append(entries.size()).append(" widgets");
                int maxNames = Math.min(2, entries.size());
                for (int i = 0; i < maxNames; i++) {
                    preview.append(i == 0 ? " · " : ", ").append(entries.get(i).widgetLabel);
                }
                items.add(new M3BottomSheet.ActionItem(
                        appLabel,
                        preview.toString(),
                        R.drawable.ic_apps,
                        0,
                        new Runnable() {
                            @Override
                            public void run() {
                                presentSingleAppWidgetsSheet(appLabel, entries);
                            }
                        }));
            }
        }

        M3BottomSheet.showActions(
                activity,
                "Add Widget",
                grouped.size() + " apps · " + totalWidgets + " widgets",
                items);
    }

    private void presentSingleAppWidgetsSheet(String appLabel, List<WidgetEntry> entries) {
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        for (final WidgetEntry entry : entries) {
            items.add(new M3BottomSheet.ActionItem(
                    entry.widgetLabel,
                    entry.sizeHint,
                    R.drawable.ic_plus,
                    R.color.m3_primary,
                    new Runnable() {
                        @Override
                        public void run() {
                            beginAddWidget(entry.info);
                        }
                    }));
        }
        M3BottomSheet.showActions(
                activity,
                appLabel,
                "Choose a widget to pin on Home",
                items);
    }

    private void beginAddWidget(AppWidgetProviderInfo info) {
        if (info == null || info.provider == null) return;

        // Clean up any abandoned pending ID before allocating a fresh one
        if (pendingWidgetId != AppWidgetManager.INVALID_APPWIDGET_ID && !pendingIsReconfigure) {
            safeDeleteWidgetId(pendingWidgetId);
        }
        clearPendingState();

        int id;
        try {
            id = appWidgetHost.allocateAppWidgetId();
        } catch (Throwable t) {
            Toast.makeText(activity, "Unable to allocate widget", Toast.LENGTH_SHORT).show();
            return;
        }

        boolean allowed = false;
        try {
            UserHandle profile = info.getProfile();
            if (profile != null) {
                allowed = appWidgetManager.bindAppWidgetIdIfAllowed(id, profile, info.provider, null);
            } else {
                allowed = appWidgetManager.bindAppWidgetIdIfAllowed(id, info.provider);
            }
        } catch (Throwable ignored) {
            allowed = false;
        }

        if (allowed) {
            completeWidgetBind(id, info);
            return;
        }

        pendingWidgetId = id;
        pendingProviderInfo = info;
        pendingIsReconfigure = false;

        Intent bindIntent = new Intent(AppWidgetManager.ACTION_APPWIDGET_BIND);
        bindIntent.putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id);
        bindIntent.putExtra(AppWidgetManager.EXTRA_APPWIDGET_PROVIDER, info.provider);
        UserHandle profile = info.getProfile();
        if (profile != null) {
            bindIntent.putExtra(AppWidgetManager.EXTRA_APPWIDGET_PROVIDER_PROFILE, profile);
        }

        try {
            activity.startActivityForResult(bindIntent, REQ_BIND_WIDGET);
        } catch (Exception e) {
            safeDeleteWidgetId(id);
            clearPendingState();
            Toast.makeText(activity, "Could not request widget permission", Toast.LENGTH_SHORT).show();
        }
    }

    private void completeWidgetBind(int id, AppWidgetProviderInfo info) {
        AppWidgetProviderInfo resolved = info != null ? info : appWidgetManager.getAppWidgetInfo(id);
        if (resolved != null && resolved.configure != null) {
            launchConfigureActivity(id, resolved, false);
            return;
        }

        int heightDp = computeDefaultHeightDp(resolved);
        BridgePrefs.addPinnedWidget(appCtx, id, heightDp);
        notifyWidgetsChanged();
    }

    private void launchConfigureActivity(int id, AppWidgetProviderInfo info, boolean isReconfigure) {
        pendingWidgetId = id;
        pendingProviderInfo = info;
        pendingIsReconfigure = isReconfigure;
        try {
            appWidgetHost.startAppWidgetConfigureActivityForResult(
                    activity,
                    id,
                    0,
                    REQ_CONFIGURE_WIDGET,
                    null);
        } catch (ActivityNotFoundException | SecurityException e) {
            clearPendingState();
            if (!isReconfigure) {
                boolean optional = info != null
                        && (info.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_CONFIGURATION_OPTIONAL) != 0;
                if (optional) {
                    BridgePrefs.addPinnedWidget(appCtx, id, computeDefaultHeightDp(info));
                    notifyWidgetsChanged();
                } else {
                    safeDeleteWidgetId(id);
                    Toast.makeText(activity, "Widget configuration unavailable", Toast.LENGTH_SHORT).show();
                }
            }
        } catch (Throwable e) {
            clearPendingState();
            if (!isReconfigure) {
                safeDeleteWidgetId(id);
            }
        }
    }

    private void clearPendingState() {
        pendingWidgetId = AppWidgetManager.INVALID_APPWIDGET_ID;
        pendingProviderInfo = null;
        pendingIsReconfigure = false;
    }

    private void safeDeleteWidgetId(int id) {
        if (id == AppWidgetManager.INVALID_APPWIDGET_ID) return;
        try {
            appWidgetHost.deleteAppWidgetId(id);
        } catch (Throwable ignored) {
        }
    }

    private void notifyWidgetsChanged() {
        if (listener != null) {
            listener.onWidgetsChanged();
        }
    }

    private String resolveAppLabel(PackageManager pm, String pkg) {
        if (pkg == null || pkg.isEmpty()) return "App";
        try {
            ApplicationInfo ai = getApplicationInfoCompat(pm, pkg);
            CharSequence label = pm.getApplicationLabel(ai);
            if (label != null && label.length() > 0) {
                return label.toString().trim();
            }
        } catch (Exception ignored) {
        }
        return pkg;
    }

    @SuppressWarnings("deprecation")
    private static ApplicationInfo getApplicationInfoCompat(PackageManager pm, String pkg)
            throws PackageManager.NameNotFoundException {
        if (Build.VERSION.SDK_INT >= 33) {
            return pm.getApplicationInfo(pkg, PackageManager.ApplicationInfoFlags.of(0));
        }
        return pm.getApplicationInfo(pkg, 0);
    }

    private String resolveWidgetTitle(AppWidgetProviderInfo info, PackageManager pm) {
        if (info == null) return "Widget";
        try {
            String loaded = info.loadLabel(pm);
            if (loaded != null && !loaded.trim().isEmpty()) {
                return loaded.trim();
            }
        } catch (Throwable ignored) {
        }
        if (info.provider != null) {
            return resolveAppLabel(pm, info.provider.getPackageName());
        }
        return "Widget";
    }

    private static String formatSizeHint(AppWidgetProviderInfo info) {
        if (info == null) return "Widget";
        int cols = info.targetCellWidth;
        int rows = info.targetCellHeight;
        if (cols > 0 && rows > 0) {
            return String.format(Locale.US, "%d×%d", cols, rows);
        }
        int approxCols = Math.max(1, Math.min(5, (info.minWidth + 30) / 70));
        int approxRows = Math.max(1, Math.min(5, (info.minHeight + 30) / 70));
        return String.format(Locale.US, "%d×%d", approxCols, approxRows);
    }

    private static int computeDefaultHeightDp(AppWidgetProviderInfo info) {
        if (info == null) return HEIGHT_MEDIUM_DP;
        if (info.targetCellHeight >= 3) return HEIGHT_TALL_DP;
        if (info.targetCellHeight == 1) return HEIGHT_COMPACT_DP;
        if (info.targetCellHeight == 2) return HEIGHT_MEDIUM_DP;
        if (info.minHeight >= 220) return HEIGHT_TALL_DP;
        if (info.minHeight > 0 && info.minHeight <= 110) return HEIGHT_COMPACT_DP;
        return HEIGHT_MEDIUM_DP;
    }

    private static int clampHeightDp(int heightDp) {
        if (heightDp <= 0) return HEIGHT_MEDIUM_DP;
        return Math.max(96, Math.min(420, heightDp));
    }

    private int dp(int value) {
        return Math.round(value * activity.getResources().getDisplayMetrics().density);
    }

    private static final class WidgetEntry {
        final String appLabel;
        final String widgetLabel;
        final String sizeHint;
        final AppWidgetProviderInfo info;

        WidgetEntry(String appLabel, String widgetLabel, String sizeHint, AppWidgetProviderInfo info) {
            this.appLabel = appLabel;
            this.widgetLabel = widgetLabel;
            this.sizeHint = sizeHint;
            this.info = info;
        }
    }
}
