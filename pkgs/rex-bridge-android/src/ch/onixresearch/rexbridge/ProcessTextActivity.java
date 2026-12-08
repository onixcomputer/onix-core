package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Typeface;
import android.os.Bundle;
import android.view.View;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

public final class ProcessTextActivity extends Activity {
    private EditText etSharedText;
    private TextView tvStatus;
    private LinearLayout sessionsContainer;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_process_text);

        etSharedText = findViewById(R.id.et_shared_text);
        tvStatus = findViewById(R.id.tv_picker_status);
        sessionsContainer = findViewById(R.id.picker_sessions_container);

        String incoming = extractIncomingText(getIntent());
        etSharedText.setText(incoming);

        findViewById(R.id.btn_spawn_omp).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                spawnWithText("omp");
            }
        });

        findViewById(R.id.btn_spawn_claude).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                spawnWithText("claude");
            }
        });

        findViewById(R.id.btn_cancel_picker).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                finish();
            }
        });

        FleetModels.FleetSnapshot cached = FleetClient.getCachedSnapshot(this);
        if (cached != null) {
            renderSessions(cached, false);
        }

        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.FleetSnapshot live = FleetClient.fetchStatus(ProcessTextActivity.this);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (live != null) {
                            renderSessions(live, true);
                        } else if (FleetClient.getCachedSnapshot(ProcessTextActivity.this) == null) {
                            tvStatus.setText("Fleet offline — check Tailscale.");
                        }
                    }
                });
            }
        });
    }

    private static String extractIncomingText(Intent intent) {
        if (intent == null) return "";
        CharSequence processText = intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT);
        if (processText != null && processText.length() > 0) {
            return processText.toString().trim();
        }
        String sendText = intent.getStringExtra(Intent.EXTRA_TEXT);
        if (sendText != null && !sendText.trim().isEmpty()) {
            return sendText.trim();
        }
        return "";
    }

    private void renderSessions(FleetModels.FleetSnapshot snap, boolean live) {
        sessionsContainer.removeAllViews();
        if (snap.sessions.isEmpty()) {
            tvStatus.setText("No active sessions — spawn a new agent below.");
            return;
        }
        tvStatus.setText((live ? "Live" : "Cached") + " · tap a session to inject text (" + snap.sessions.size() + "):");

        for (final FleetModels.SessionInfo s : snap.sessions) {
            TextView row = new TextView(this);
            String label = FleetModels.statusGlyph(s.status) + " " + s.displayTitle() + "  [" + s.host + " · " + s.status + "]";
            row.setText(label);
            row.setTextColor(s.needsAttention() ? 0xFFD29922 : 0xFFE6EDF3);
            row.setTextSize(12f);
            row.setTypeface(Typeface.MONOSPACE);
            row.setBackgroundResource(R.drawable.bg_oled_chip);
            int pad = Math.round(10 * getResources().getDisplayMetrics().density);
            row.setPadding(pad, pad, pad, pad);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            lp.topMargin = Math.round(6 * getResources().getDisplayMetrics().density);
            row.setLayoutParams(lp);
            row.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    sendToSession(s);
                }
            });
            sessionsContainer.addView(row);
        }
    }

    private void sendToSession(final FleetModels.SessionInfo session) {
        final String text = etSharedText.getText().toString().trim();
        if (text.isEmpty()) {
            Toast.makeText(this, "Text is empty", Toast.LENGTH_SHORT).show();
            return;
        }
        tvStatus.setText("Sending to " + session.displayTitle() + "…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendTextInput(
                        ProcessTextActivity.this, session.host, session.id, text);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (res.ok) {
                            Toast.makeText(ProcessTextActivity.this,
                                    "Sent to " + session.displayTitle(), Toast.LENGTH_SHORT).show();
                            finish();
                        } else {
                            tvStatus.setText("Send failed: " + res.message);
                        }
                    }
                });
            }
        });
    }

    private void spawnWithText(final String agent) {
        final String prompt = etSharedText.getText().toString().trim();
        if (prompt.isEmpty()) {
            Toast.makeText(this, "Text is empty", Toast.LENGTH_SHORT).show();
            return;
        }
        tvStatus.setText("Spawning " + agent + "…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.spawnSession(
                        ProcessTextActivity.this, "auto", agent, null, null, prompt);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        if (res.ok) {
                            Toast.makeText(ProcessTextActivity.this,
                                    "Spawned " + agent + " session", Toast.LENGTH_SHORT).show();
                            finish();
                        } else {
                            tvStatus.setText("Spawn failed: " + res.message);
                        }
                    }
                });
            }
        });
    }
}
