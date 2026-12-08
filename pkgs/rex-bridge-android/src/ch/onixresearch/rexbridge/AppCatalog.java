package ch.onixresearch.rexbridge;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.drawable.Drawable;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

public final class AppCatalog {
    public static final class AppEntry {
        public final String label;
        public final String packageName;
        public final String activityName;
        public final Drawable icon;

        public AppEntry(String label, String packageName, String activityName, Drawable icon) {
            this.label = label;
            this.packageName = packageName;
            this.activityName = activityName;
            this.icon = icon;
        }

        public boolean matches(String queryLower) {
            if (queryLower == null || queryLower.isEmpty()) return true;
            if (label.toLowerCase(Locale.US).contains(queryLower)) return true;
            return packageName.toLowerCase(Locale.US).contains(queryLower);
        }

        public boolean launch(Context ctx) {
            try {
                Intent intent = new Intent(Intent.ACTION_MAIN);
                intent.addCategory(Intent.CATEGORY_LAUNCHER);
                intent.setComponent(new ComponentName(packageName, activityName));
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
                ctx.startActivity(intent);
                return true;
            } catch (Exception ignored) {
                return ChompyLauncher.openPackage(ctx, packageName);
            }
        }
    }

    private static final String[] PREFERRED_DOCK_PACKAGES = new String[] {
            ChompyLauncher.PKG_CHOMPY,
            ChompyLauncher.PKG_RHUBARB,
            ChompyLauncher.PKG_VANADIUM,
            "com.zulipmobile",
            "io.element.android.x",
            "org.thoughtcrime.securesms",
            "com.android.camera2",
            "app.grapheneos.camera"
    };

    private AppCatalog() {}

    public static List<AppEntry> loadAll(Context ctx) {
        PackageManager pm = ctx.getPackageManager();
        Intent query = new Intent(Intent.ACTION_MAIN);
        query.addCategory(Intent.CATEGORY_LAUNCHER);
        List<ResolveInfo> resolved = pm.queryIntentActivities(query, 0);
        List<AppEntry> entries = new ArrayList<>(resolved.size());
        String selfPkg = ctx.getPackageName();
        Set<String> seen = new HashSet<>();

        for (ResolveInfo ri : resolved) {
            if (ri.activityInfo == null) continue;
            String pkg = ri.activityInfo.packageName;
            String cls = ri.activityInfo.name;
            if (pkg == null || cls == null || pkg.equals(selfPkg)) continue;
            String key = pkg + "/" + cls;
            if (!seen.add(key)) continue;
            CharSequence rawLabel = ri.loadLabel(pm);
            String label = rawLabel != null ? rawLabel.toString().trim() : pkg;
            if (label.isEmpty()) label = pkg;
            Drawable icon = null;
            try {
                icon = ri.loadIcon(pm);
            } catch (Exception ignored) {}
            entries.add(new AppEntry(label, pkg, cls, icon));
        }

        Collections.sort(entries, new Comparator<AppEntry>() {
            @Override
            public int compare(AppEntry a, AppEntry b) {
                return a.label.compareToIgnoreCase(b.label);
            }
        });
        return entries;
    }

    public static List<AppEntry> pickDockApps(List<AppEntry> all, int maxCount) {
        List<AppEntry> dock = new ArrayList<>(maxCount);
        Set<String> picked = new HashSet<>();
        for (String preferred : PREFERRED_DOCK_PACKAGES) {
            if (dock.size() >= maxCount) break;
            for (AppEntry app : all) {
                if (preferred.equals(app.packageName) && picked.add(app.packageName)) {
                    dock.add(app);
                    break;
                }
            }
        }
        for (AppEntry app : all) {
            if (dock.size() >= maxCount) break;
            if (picked.add(app.packageName)) {
                dock.add(app);
            }
        }
        return dock;
    }
}
