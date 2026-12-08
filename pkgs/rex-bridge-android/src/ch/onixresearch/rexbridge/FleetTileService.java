package ch.onixresearch.rexbridge;

import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

public final class FleetTileService extends TileService {

    public static void requestRefresh(Context ctx) {
        try {
            requestListeningState(ctx, new ComponentName(ctx, FleetTileService.class));
        } catch (Exception ignored) {}
    }

    @Override
    public void onStartListening() {
        super.onStartListening();
        updateTileFromSnapshot(FleetClient.getCachedSnapshot(this));

        long age = System.currentTimeMillis() - BridgePrefs.getLastUpdatedMs(this);
        if (age > 8000L) {
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    final FleetModels.FleetSnapshot live = FleetClient.fetchStatus(FleetTileService.this);
                    if (live != null) {
                        new Handler(Looper.getMainLooper()).post(new Runnable() {
                            @Override
                            public void run() {
                                updateTileFromSnapshot(live);
                            }
                        });
                    }
                }
            });
        }
    }

    private void updateTileFromSnapshot(FleetModels.FleetSnapshot snap) {
        Tile tile = getQsTile();
        if (tile == null) return;
        tile.setLabel("Rex Fleet");
        if (snap == null) {
            tile.setState(Tile.STATE_INACTIVE);
            tile.setSubtitle("Offline");
        } else {
            int blocked = snap.blockedCount();
            int active = snap.activeCount();
            tile.setSubtitle(blocked + " blocked · " + active + " active");
            tile.setState((blocked > 0 || active > 0) ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        }
        tile.updateTile();
    }

    @Override
    public void onClick() {
        super.onClick();
        FleetModels.FleetSnapshot snap = FleetClient.getCachedSnapshot(this);
        FleetModels.SessionInfo blocked = snap != null ? snap.topBlockedOnly() : null;

        Intent launchIntent;
        if (blocked != null) {
            launchIntent = new Intent(this, OpenPaneActivity.class);
            launchIntent.putExtra(OpenPaneActivity.EXTRA_HOST_ID, blocked.hostId);
            launchIntent.putExtra(OpenPaneActivity.EXTRA_SESSION_ID, blocked.id);
            launchIntent.putExtra(OpenPaneActivity.EXTRA_BLOCK_ID, blocked.blockId);
        } else {
            launchIntent = new Intent(this, AssistActivity.class);
        }
        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);

        if (Build.VERSION.SDK_INT >= 34) {
            PendingIntent pi = PendingIntent.getActivity(
                    this, 701, launchIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            startActivityAndCollapse(pi);
        } else {
            startActivity(launchIntent);
        }
    }
}
