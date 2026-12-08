package ch.onixresearch.rexbridge;

import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.widget.Toast;

import java.util.List;

public final class ChompyLauncher {
    public static final String PKG_CHOMPY = "com.jeffarese.chompy";
    public static final String PKG_RHUBARB = "dev.jwise.rhubarb";
    public static final String PKG_VANADIUM = "app.vanadium.browser";
    public static final String ACTION_CHOMPY_OPEN_PANE = "com.jeffarese.rexmobile.OPEN_PANE";
    public static final String CHOMPY_MAIN_ACTIVITY = "com.jeffarese.rexmobile.MainActivity";

    private ChompyLauncher() {}

    public static void openPane(Context ctx, String hostId, String sessionId, String blockId) {
        FleetClient.disownAllAsync(ctx);

        if (hostId != null && !hostId.isEmpty() && sessionId != null && !sessionId.isEmpty()) {
            Intent intent = new Intent(ACTION_CHOMPY_OPEN_PANE);
            intent.setClassName(PKG_CHOMPY, CHOMPY_MAIN_ACTIVITY);
            intent.putExtra("host_id", hostId);
            intent.putExtra("session_id", sessionId);
            if (blockId != null && !blockId.isEmpty()) {
                intent.putExtra("block_id", blockId);
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
            try {
                ctx.startActivity(intent);
                return;
            } catch (Exception ignored) {
                // Fall through to app launcher fallback
            }
        }

        if (openPackage(ctx, PKG_CHOMPY)) return;
        if (openPackage(ctx, PKG_RHUBARB)) return;
        Toast.makeText(ctx, "Chompy / Rhubarb not installed", Toast.LENGTH_SHORT).show();
    }

    public static void openSession(Context ctx, FleetModels.SessionInfo session) {
        if (session == null) {
            openPane(ctx, null, null, null);
        } else {
            openPane(ctx, session.hostId, session.id, session.blockId);
        }
    }

    public static boolean openPackage(Context ctx, String pkg) {
        try {
            PackageManager pm = ctx.getPackageManager();
            Intent launch = pm.getLaunchIntentForPackage(pkg);
            if (launch != null) {
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                ctx.startActivity(launch);
                return true;
            }
        } catch (Exception ignored) {}
        return false;
    }

    public static void openUrlInBrowser(Context ctx, String url) {
        Uri uri = Uri.parse(url);
        Intent vanadium = new Intent(Intent.ACTION_VIEW, uri);
        vanadium.setPackage(PKG_VANADIUM);
        vanadium.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            ctx.startActivity(vanadium);
            return;
        } catch (Exception ignored) {}

        Intent generic = new Intent(Intent.ACTION_VIEW, uri);
        generic.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        try {
            PackageManager pm = ctx.getPackageManager();
            List<ResolveInfo> resolved = pm.queryIntentActivities(generic, 0);
            for (ResolveInfo ri : resolved) {
                if (ri.activityInfo != null && !ctx.getPackageName().equals(ri.activityInfo.packageName)) {
                    generic.setPackage(ri.activityInfo.packageName);
                    ctx.startActivity(generic);
                    return;
                }
            }
            ctx.startActivity(generic);
        } catch (Exception e) {
            Toast.makeText(ctx, "No browser available for " + url, Toast.LENGTH_SHORT).show();
        }
    }
}
