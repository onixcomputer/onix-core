package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

public final class OpenPaneActivity extends Activity {
    public static final String EXTRA_HOST = "host";
    public static final String EXTRA_HOST_ID = "host_id";
    public static final String EXTRA_SESSION_ID = "session_id";
    public static final String EXTRA_BLOCK_ID = "block_id";
    public static final String EXTRA_TITLE = "title";
    public static final String EXTRA_STATUS = "status";
    public static final String EXTRA_NOTIF_ID = "notif_id";
    public static final String EXTRA_OPEN_NEXT_BLOCKED = "open_next_blocked";

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Intent intent = getIntent();
        if (intent == null) {
            finish();
            return;
        }

        int notifId = intent.getIntExtra(EXTRA_NOTIF_ID, 0);
        if (notifId > 0) {
            NotificationHelper.cancel(this, notifId);
        }

        if (intent.getBooleanExtra(EXTRA_OPEN_NEXT_BLOCKED, false)) {
            FleetModels.FleetSnapshot cached = FleetClient.getCachedSnapshot(this);
            FleetModels.SessionInfo target = cached != null ? cached.topAttentionSession() : null;
            if (target != null) {
                SessionWindowActivity.launch(this, target, cached.activeBaseUrl);
                finish();
                return;
            }
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    final FleetModels.FleetSnapshot live = FleetClient.fetchStatus(OpenPaneActivity.this);
                    runOnUiThread(new Runnable() {
                        @Override
                        public void run() {
                            FleetModels.SessionInfo next = live != null ? live.topAttentionSession() : null;
                            if (next != null) {
                                SessionWindowActivity.launch(OpenPaneActivity.this, next, live.activeBaseUrl);
                            } else {
                                ChompyLauncher.openPackage(OpenPaneActivity.this, ChompyLauncher.PKG_CHOMPY);
                            }
                            finish();
                        }
                    });
                }
            });
            return;
        }

        String host = intent.getStringExtra(EXTRA_HOST);
        String hostId = intent.getStringExtra(EXTRA_HOST_ID);
        String sessionId = intent.getStringExtra(EXTRA_SESSION_ID);
        String blockId = intent.getStringExtra(EXTRA_BLOCK_ID);
        String title = intent.getStringExtra(EXTRA_TITLE);
        String status = intent.getStringExtra(EXTRA_STATUS);

        if (sessionId != null && !sessionId.isEmpty()) {
            FleetModels.FleetSnapshot cached = FleetClient.getCachedSnapshot(this);
            String baseUrl = cached != null ? cached.activeBaseUrl : BridgePrefs.getPrimaryUrl(this);
            FleetModels.SessionInfo synth = new FleetModels.SessionInfo(
                    host != null ? host : "local",
                    hostId != null ? hostId : "",
                    sessionId,
                    blockId != null ? blockId : "",
                    title != null && !title.isEmpty() ? title : sessionId,
                    status != null ? status : "blocked",
                    "",
                    false,
                    false);
            SessionWindowActivity.launch(this, synth, baseUrl);
        } else {
            ChompyLauncher.openPane(this, hostId, sessionId, blockId);
        }
        finish();
    }
}
