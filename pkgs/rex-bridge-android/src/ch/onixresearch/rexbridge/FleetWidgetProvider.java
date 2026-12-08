package ch.onixresearch.rexbridge;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.view.View;
import android.widget.RemoteViews;

public final class FleetWidgetProvider extends AppWidgetProvider {

    @Override
    public void onUpdate(final Context context, AppWidgetManager appWidgetManager, int[] appWidgetIds) {
        FleetModels.FleetSnapshot cached = FleetClient.getCachedSnapshot(context);
        for (int id : appWidgetIds) {
            appWidgetManager.updateAppWidget(id, buildViews(context, cached));
        }

        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetModels.FleetSnapshot live = FleetClient.fetchStatus(context);
                if (live != null) {
                    updateAllWidgets(context, live);
                }
            }
        });
    }

    public static void updateAllWidgets(Context context, FleetModels.FleetSnapshot snapshot) {
        AppWidgetManager mgr = AppWidgetManager.getInstance(context);
        if (mgr == null) return;
        int[] ids = mgr.getAppWidgetIds(new ComponentName(context, FleetWidgetProvider.class));
        if (ids == null || ids.length == 0) return;
        RemoteViews views = buildViews(context, snapshot);
        for (int id : ids) {
            mgr.updateAppWidget(id, views);
        }
    }

    private static RemoteViews buildViews(Context ctx, FleetModels.FleetSnapshot snap) {
        RemoteViews rv = new RemoteViews(ctx.getPackageName(), R.layout.widget_fleet);

        Intent openMain = new Intent(ctx, MainActivity.class);
        openMain.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        rv.setOnClickPendingIntent(R.id.widget_title,
                PendingIntent.getActivity(ctx, 800, openMain, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));

        if (snap == null) {
            rv.setTextViewText(R.id.widget_hosts, "○bd ○a3 ○a1 ○a2 ○air");
            rv.setTextViewText(R.id.widget_attention, "OFF");
            rv.setTextColor(R.id.widget_attention, 0xFF8B949E);
            rv.setTextViewText(R.id.widget_row_0, "Fleet offline — tap ↻ to sync");
            rv.setViewVisibility(R.id.widget_row_0, View.VISIBLE);
            rv.setViewVisibility(R.id.widget_row_1, View.GONE);
            rv.setViewVisibility(R.id.widget_row_2, View.GONE);
        } else {
            rv.setTextViewText(R.id.widget_hosts, snap.formatHostDots());
            int blocked = snap.blockedCount();
            rv.setTextViewText(R.id.widget_attention, blocked + "!");
            rv.setTextColor(R.id.widget_attention, blocked > 0 ? 0xFFD29922 : 0xFF3FB950);

            int[] rowIds = new int[] { R.id.widget_row_0, R.id.widget_row_1, R.id.widget_row_2 };
            if (snap.sessions.isEmpty()) {
                rv.setTextViewText(R.id.widget_row_0, "No active Rex sessions");
                rv.setTextColor(R.id.widget_row_0, 0xFF8B949E);
                rv.setViewVisibility(R.id.widget_row_0, View.VISIBLE);
                rv.setViewVisibility(R.id.widget_row_1, View.GONE);
                rv.setViewVisibility(R.id.widget_row_2, View.GONE);
            } else {
                for (int i = 0; i < rowIds.length; i++) {
                    if (i < snap.sessions.size()) {
                        FleetModels.SessionInfo s = snap.sessions.get(i);
                        String line = FleetModels.statusGlyph(s.status) + " " + s.displayTitle() + " · " + s.host;
                        rv.setTextViewText(rowIds[i], line);
                        rv.setTextColor(rowIds[i], colorForStatus(s.status));
                        rv.setViewVisibility(rowIds[i], View.VISIBLE);

                        Intent openPane = new Intent(ctx, OpenPaneActivity.class);
                        openPane.putExtra(OpenPaneActivity.EXTRA_HOST_ID, s.hostId);
                        openPane.putExtra(OpenPaneActivity.EXTRA_SESSION_ID, s.id);
                        openPane.putExtra(OpenPaneActivity.EXTRA_BLOCK_ID, s.blockId);
                        openPane.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
                        rv.setOnClickPendingIntent(rowIds[i],
                                PendingIntent.getActivity(ctx, 810 + i, openPane,
                                        PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
                    } else {
                        rv.setViewVisibility(rowIds[i], View.GONE);
                    }
                }
            }
        }

        // Action buttons
        Intent nextIntent = new Intent(ctx, OpenPaneActivity.class);
        nextIntent.putExtra(OpenPaneActivity.EXTRA_OPEN_NEXT_BLOCKED, true);
        nextIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        rv.setOnClickPendingIntent(R.id.widget_btn_next,
                PendingIntent.getActivity(ctx, 820, nextIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));

        Intent voiceIntent = new Intent(ctx, AssistActivity.class);
        voiceIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        rv.setOnClickPendingIntent(R.id.widget_btn_voice,
                PendingIntent.getActivity(ctx, 821, voiceIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));

        Intent clipIntent = new Intent(ctx, ActionReceiver.class);
        clipIntent.setAction(ActionReceiver.ACTION_WIDGET_CLIP);
        rv.setOnClickPendingIntent(R.id.widget_btn_clip,
                PendingIntent.getBroadcast(ctx, 822, clipIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));

        Intent refreshIntent = new Intent(ctx, ActionReceiver.class);
        refreshIntent.setAction(ActionReceiver.ACTION_WIDGET_REFRESH);
        rv.setOnClickPendingIntent(R.id.widget_btn_refresh,
                PendingIntent.getBroadcast(ctx, 823, refreshIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));

        return rv;
    }

    private static int colorForStatus(String status) {
        if ("blocked".equalsIgnoreCase(status)) return 0xFFD29922;
        if ("error".equalsIgnoreCase(status)) return 0xFFF85149;
        if ("working".equalsIgnoreCase(status)) return 0xFF58A6FF;
        if ("done".equalsIgnoreCase(status)) return 0xFF3FB950;
        return 0xFFE6EDF3;
    }
}
