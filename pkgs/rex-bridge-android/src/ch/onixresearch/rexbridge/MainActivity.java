package ch.onixresearch.rexbridge;

import android.Manifest;
import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.PowerManager;
import android.provider.Settings;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.List;

public final class MainActivity extends Activity {
    private static final int REQ_PERMS = 101;

    private TextView tvConnectionBadge;
    private TextView tvFleetSummary;
    private TextView tvHostsLine;
    private Button btnMonitorToggle;
    private LinearLayout sessionsContainer;
    private EditText etPrimaryUrl;
    private EditText etFallbackUrl;

    private final BroadcastReceiver updateReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            renderSnapshot(FleetClient.getCachedSnapshot(MainActivity.this));
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        NotificationHelper.ensureChannels(this);

        tvConnectionBadge = findViewById(R.id.tv_connection_badge);
        tvFleetSummary = findViewById(R.id.tv_fleet_summary);
        tvHostsLine = findViewById(R.id.tv_hosts_line);
        btnMonitorToggle = findViewById(R.id.btn_monitor_toggle);
        sessionsContainer = findViewById(R.id.sessions_container);
        etPrimaryUrl = findViewById(R.id.et_primary_url);
        etFallbackUrl = findViewById(R.id.et_fallback_url);

        etPrimaryUrl.setText(BridgePrefs.getPrimaryUrl(this));
        etFallbackUrl.setText(BridgePrefs.getFallbackUrl(this));

        findViewById(R.id.btn_refresh).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                refreshLive();
            }
        });

        findViewById(R.id.btn_voice_overlay).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                startActivity(new Intent(MainActivity.this, AssistActivity.class));
            }
        });

        btnMonitorToggle.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (FleetMonitorService.isRunning()) {
                    BridgePrefs.setMonitorEnabled(MainActivity.this, false);
                    FleetMonitorService.stop(MainActivity.this);
                    toast("Fleet monitor stopped");
                } else {
                    BridgePrefs.setMonitorEnabled(MainActivity.this, true);
                    FleetMonitorService.start(MainActivity.this);
                    toast("Fleet monitor started");
                }
                updateMonitorButton();
            }
        });

        findViewById(R.id.btn_open_chompy).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                FleetClient.disownAllAsync(MainActivity.this);
                if (!ChompyLauncher.openPackage(MainActivity.this, ChompyLauncher.PKG_CHOMPY)) {
                    toast("Chompy not installed");
                }
            }
        });

        findViewById(R.id.btn_open_rhubarb).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (!ChompyLauncher.openPackage(MainActivity.this, ChompyLauncher.PKG_RHUBARB)) {
                    toast("Rhubarb not installed");
                }
            }
        });

        findViewById(R.id.btn_clip_pull).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                pullClipboard();
            }
        });

        findViewById(R.id.btn_clip_push).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                pushClipboard();
            }
        });

        findViewById(R.id.btn_set_home).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                openHomeSettings();
            }
        });

        findViewById(R.id.btn_set_assistant).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                openAssistantSettings();
            }
        });

        findViewById(R.id.btn_disown_desk).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                FleetClient.runAsync(new Runnable() {
                    @Override
                    public void run() {
                        final FleetModels.ActionResult res = FleetClient.disownAll(MainActivity.this);
                        runOnUiThread(new Runnable() {
                            @Override
                            public void run() {
                                toast(res.ok ? "Desktop tiles disowned" : ("Disown failed: " + res.message));
                            }
                        });
                    }
                });
            }
        });

        findViewById(R.id.btn_save_urls).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                String p = etPrimaryUrl.getText().toString().trim();
                String f = etFallbackUrl.getText().toString().trim();
                BridgePrefs.setUrls(MainActivity.this, p, f);
                etPrimaryUrl.setText(BridgePrefs.getPrimaryUrl(MainActivity.this));
                etFallbackUrl.setText(BridgePrefs.getFallbackUrl(MainActivity.this));
                toast("Saved HTTPS endpoints");
                refreshLive();
            }
        });

        findViewById(R.id.btn_permissions).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                requestRuntimePermissions(true);
            }
        });

        requestRuntimePermissions(false);
        FleetMonitorService.startIfEnabled(this);
        renderSnapshot(FleetClient.getCachedSnapshot(this));
    }

    @Override
    protected void onResume() {
        super.onResume();
        IntentFilter filter = new IntentFilter(FleetMonitorService.ACTION_BROADCAST_UPDATE);
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(updateReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(updateReceiver, filter);
        }
        updateMonitorButton();
        refreshLive();
    }

    @Override
    protected void onPause() {
        super.onPause();
        try {
            unregisterReceiver(updateReceiver);
        } catch (Exception ignored) {}
    }

    private void updateMonitorButton() {
        boolean running = FleetMonitorService.isRunning();
        btnMonitorToggle.setText(running ? "Stop Mon" : "Start Mon");
        btnMonitorToggle.setTextColor(running ? 0xFFF85149 : 0xFF3FB950);
    }

    private void refreshLive() {
        tvConnectionBadge.setText("SYNC…");
        tvConnectionBadge.setTextColor(0xFF58A6FF);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(MainActivity.this);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        renderSnapshot(snap != null ? snap : FleetClient.getCachedSnapshot(MainActivity.this), snap != null);
                        if (snap != null) {
                            FleetWidgetProvider.updateAllWidgets(MainActivity.this, snap);
                            FleetTileService.requestRefresh(MainActivity.this);
                        }
                    }
                });
            }
        });
    }

    private void renderSnapshot(FleetModels.FleetSnapshot snap) {
        renderSnapshot(snap, snap != null);
    }

    private void renderSnapshot(FleetModels.FleetSnapshot snap, boolean online) {
        updateMonitorButton();
        if (snap == null) {
            tvConnectionBadge.setText("OFFLINE");
            tvConnectionBadge.setTextColor(0xFFF85149);
            tvFleetSummary.setText("Unable to reach Port Mesh over Tailscale HTTPS.");
            tvHostsLine.setText("○bd ○a3 ○a1 ○a2 ○air");
            sessionsContainer.removeAllViews();
            return;
        }

        tvConnectionBadge.setText(online ? "ONLINE" : "CACHED");
        tvConnectionBadge.setTextColor(online ? 0xFF3FB950 : 0xFFD29922);

        int blocked = snap.blockedCount();
        int active = snap.activeCount();
        int kiln = snap.kilnDecisions.size();
        tvFleetSummary.setText(blocked + " blocked · " + active + " active · " + snap.sessions.size()
                + " sessions" + (kiln > 0 ? " · " + kiln + " kiln" : "")
                + "\n" + snap.activeBaseUrl);
        tvHostsLine.setText(snap.formatHostDots());

        sessionsContainer.removeAllViews();
        if (snap.sessions.isEmpty()) {
            TextView empty = new TextView(this);
            empty.setText("No active Rex sessions across reachable hosts.");
            empty.setTextColor(0xFF8B949E);
            empty.setTextSize(12f);
            empty.setTypeface(Typeface.MONOSPACE);
            sessionsContainer.addView(empty);
            return;
        }

        int maxShow = Math.min(12, snap.sessions.size());
        for (int i = 0; i < maxShow; i++) {
            final FleetModels.SessionInfo s = snap.sessions.get(i);
            TextView row = new TextView(this);
            String title = FleetModels.statusGlyph(s.status) + " " + s.displayTitle() + "  [" + s.host + "]";
            if (s.attentionMessage != null && !s.attentionMessage.isEmpty()) {
                title += "\n   " + s.attentionMessage;
            }
            row.setText(title);
            row.setTextColor(s.needsAttention() ? 0xFFD29922 : 0xFFE6EDF3);
            row.setTextSize(12f);
            row.setTypeface(Typeface.MONOSPACE);
            row.setBackgroundResource(R.drawable.bg_oled_chip);
            int pad = dp(10);
            row.setPadding(pad, pad, pad, pad);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            lp.topMargin = dp(6);
            row.setLayoutParams(lp);
            final String baseUrl = snap.activeBaseUrl;
            row.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    SessionWindowActivity.launch(MainActivity.this, s, baseUrl);
                }
            });
            sessionsContainer.addView(row);
        }
    }

    private void pullClipboard() {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.pullClipboard(MainActivity.this);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (res.ok && res.json != null) {
                            String text = res.json.optString("text", "");
                            if (!text.isEmpty()) {
                                ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                                if (cm != null) {
                                    cm.setPrimaryClip(ClipData.newPlainText("Rex Fleet", text));
                                }
                                toast("Pulled " + text.length() + " chars to Pixel clipboard");
                            } else {
                                toast("Fleet clipboard is empty");
                            }
                        } else {
                            toast("Pull failed: " + res.message);
                        }
                    }
                });
            }
        });
    }

    private void pushClipboard() {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm == null || !cm.hasPrimaryClip()) {
            toast("Pixel clipboard is empty");
            return;
        }
        ClipData clip = cm.getPrimaryClip();
        if (clip == null || clip.getItemCount() == 0) {
            toast("Pixel clipboard is empty");
            return;
        }
        CharSequence seq = clip.getItemAt(0).coerceToText(this);
        final String text = seq != null ? seq.toString() : "";
        if (text.isEmpty()) {
            toast("Pixel clipboard is empty");
            return;
        }
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.pushClipboard(MainActivity.this, text);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        toast(res.ok ? ("Pushed " + text.length() + " chars to fleet") : ("Push failed: " + res.message));
                    }
                });
            }
        });
    }

    private void openHomeSettings() {
        try {
            startActivity(new Intent(Settings.ACTION_HOME_SETTINGS));
            return;
        } catch (Exception ignored) {}
        try {
            startActivity(new Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS));
        } catch (Exception e) {
            toast("Open Settings → Apps → Default apps → Home app");
        }
    }

    private void openAssistantSettings() {
        try {
            startActivity(new Intent(Settings.ACTION_VOICE_INPUT_SETTINGS));
            return;
        } catch (Exception ignored) {}
        try {
            startActivity(new Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS));
        } catch (Exception e) {
            toast("Open Settings → Apps → Default apps → Digital assistant");
        }
    }

    private void requestRuntimePermissions(boolean includeBattery) {
        List<String> needed = new ArrayList<>();
        if (Build.VERSION.SDK_INT >= 33
                && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.POST_NOTIFICATIONS);
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.RECORD_AUDIO);
        }
        if (!needed.isEmpty()) {
            requestPermissions(needed.toArray(new String[0]), REQ_PERMS);
        }
        if (includeBattery) {
            PowerManager pm = getSystemService(PowerManager.class);
            if (pm != null && !pm.isIgnoringBatteryOptimizations(getPackageName())) {
                try {
                    Intent i = new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS);
                    i.setData(Uri.parse("package:" + getPackageName()));
                    startActivity(i);
                } catch (Exception ignored) {}
            } else if (needed.isEmpty()) {
                toast("All permissions & battery exemption granted");
            }
        }
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private void toast(String msg) {
        Toast.makeText(this, msg, Toast.LENGTH_SHORT).show();
    }
}
