package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.content.ClipData;
import android.content.Intent;
import android.database.Cursor;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.OpenableColumns;
import android.view.View;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;

public final class ProcessTextActivity extends Activity {
    private static final int MAX_UPLOAD_BYTES = 8 * 1024 * 1024;

    private EditText etSharedText;
    private TextView tvStatus;
    private LinearLayout sessionsContainer;
    private Button btnPrimaryAction;
    private Button btnSecondaryAction;
    private Button btnCancel;

    private Uri sharedImageUri;
    private String sharedImageName = "screenshot.png";
    private FleetModels.SessionInfo defaultTargetSession;
    private boolean busy = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        int blurPx = Math.round(24f * getResources().getDisplayMetrics().density);
        LiquidGlass.applyWindowBlur(getWindow(), blurPx);
        setContentView(R.layout.activity_process_text);

        etSharedText = findViewById(R.id.et_shared_text);
        tvStatus = findViewById(R.id.tv_picker_status);
        sessionsContainer = findViewById(R.id.picker_sessions_container);
        btnPrimaryAction = findViewById(R.id.btn_spawn_omp);
        btnSecondaryAction = findViewById(R.id.btn_spawn_claude);
        btnCancel = findViewById(R.id.btn_cancel_picker);

        SpringAnimator.attachPressSpring(btnPrimaryAction, 0.94f);
        SpringAnimator.attachPressSpring(btnSecondaryAction, 0.94f);
        SpringAnimator.attachPressSpring(btnCancel, 0.94f);

        Intent incomingIntent = getIntent();
        sharedImageUri = extractIncomingImageUri(incomingIntent);
        String incomingText = extractIncomingText(incomingIntent);
        etSharedText.setText(incomingText);

        if (isImageShare()) {
            sharedImageName = resolveDisplayName(sharedImageUri);
            etSharedText.setHint("Optional note with " + sharedImageName);
            btnPrimaryAction.setText("↑ Send image");
            btnPrimaryAction.setEnabled(false);
            btnSecondaryAction.setVisibility(View.GONE);
            btnPrimaryAction.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(ProcessTextActivity.this);
                    if (defaultTargetSession != null) {
                        uploadImageToSession(defaultTargetSession);
                    } else {
                        Haptics.error(ProcessTextActivity.this);
                        Toast.makeText(ProcessTextActivity.this,
                                "No active Rex session available", Toast.LENGTH_SHORT).show();
                    }
                }
            });
        } else {
            btnPrimaryAction.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(ProcessTextActivity.this);
                    spawnWithText("omp");
                }
            });
            btnSecondaryAction.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(ProcessTextActivity.this);
                    spawnWithText("claude");
                }
            });
        }

        btnCancel.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(ProcessTextActivity.this);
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
                        if (isFinishing() || isDestroyed()) return;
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

    private boolean isImageShare() {
        return sharedImageUri != null;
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

    private static Uri extractIncomingImageUri(Intent intent) {
        if (intent == null) return null;
        if (!Intent.ACTION_SEND.equals(intent.getAction())) return null;
        String mime = intent.getType();
        boolean isImageMime = mime != null && mime.startsWith("image/");

        Uri streamUri = null;
        if (Build.VERSION.SDK_INT >= 33) {
            streamUri = intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri.class);
        } else {
            streamUri = getLegacyStreamUri(intent);
        }
        if (streamUri == null) {
            ClipData clip = intent.getClipData();
            if (clip != null && clip.getItemCount() > 0) {
                streamUri = clip.getItemAt(0).getUri();
            }
        }
        return (isImageMime && streamUri != null) ? streamUri : null;
    }

    @SuppressWarnings("deprecation")
    private static Uri getLegacyStreamUri(Intent intent) {
        return intent.getParcelableExtra(Intent.EXTRA_STREAM);
    }

    private static FleetModels.SessionInfo pickDefaultTargetSession(FleetModels.FleetSnapshot snap) {
        if (snap == null || snap.sessions.isEmpty()) return null;
        for (FleetModels.SessionInfo s : snap.sessions) {
            if ("working".equalsIgnoreCase(s.status)) {
                return s;
            }
        }
        for (FleetModels.SessionInfo s : snap.sessions) {
            if (s.needsAttention()) {
                return s;
            }
        }
        return snap.sessions.get(0);
    }

    private void renderSessions(FleetModels.FleetSnapshot snap, boolean live) {
        sessionsContainer.removeAllViews();
        defaultTargetSession = pickDefaultTargetSession(snap);

        if (snap.sessions.isEmpty()) {
            if (isImageShare()) {
                btnPrimaryAction.setEnabled(false);
                btnPrimaryAction.setText("↑ No active session");
                tvStatus.setText("Image: " + sharedImageName + " · no active sessions.");
            } else {
                tvStatus.setText("No active sessions — spawn a new agent below.");
            }
            return;
        }

        if (isImageShare()) {
            btnPrimaryAction.setEnabled(!busy && defaultTargetSession != null);
            if (defaultTargetSession != null) {
                btnPrimaryAction.setText("↑ Send to " + defaultTargetSession.cleanTitle());
            }
            tvStatus.setText("Image: " + sharedImageName + " · " + (live ? "Live" : "Cached")
                    + " · tap a session (" + snap.sessions.size() + "):");
        } else {
            tvStatus.setText((live ? "Live" : "Cached")
                    + " · tap a session to inject text (" + snap.sessions.size() + "):");
        }

        String defaultKey = defaultTargetSession != null ? defaultTargetSession.uniqueKey() : "";
        for (final FleetModels.SessionInfo s : snap.sessions) {
            boolean isDefault = isImageShare() && defaultKey.equals(s.uniqueKey());
            TextView row = new TextView(this);
            String label = FleetModels.statusGlyph(s.status) + " " + s.cleanTitle()
                    + "  [" + s.resolvedHostName(snap.activeBaseUrl) + " · " + s.status + "]"
                    + (isDefault ? "  ★" : "");
            row.setText(label);
            row.setTextColor(isDefault
                    ? getColor(R.color.m3_on_primary_container)
                    : (s.needsAttention() ? getColor(R.color.status_blocked) : getColor(R.color.m3_on_surface)));
            row.setTextSize(12f);
            row.setTypeface(Typeface.MONOSPACE);
            row.setBackgroundResource(isDefault ? R.drawable.bg_m3_chip_active : R.drawable.bg_oled_chip);
            int pad = Math.round(10 * getResources().getDisplayMetrics().density);
            row.setPadding(pad, pad, pad, pad);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            lp.topMargin = Math.round(6 * getResources().getDisplayMetrics().density);
            row.setLayoutParams(lp);
            SpringAnimator.attachPressSpring(row, 0.96f);
            row.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(ProcessTextActivity.this);
                    if (isImageShare()) {
                        uploadImageToSession(s);
                    } else {
                        sendToSession(s);
                    }
                }
            });
            sessionsContainer.addView(row);
        }
    }

    private void uploadImageToSession(final FleetModels.SessionInfo session) {
        if (busy || sharedImageUri == null) return;
        busy = true;
        btnPrimaryAction.setEnabled(false);
        final String caption = etSharedText.getText().toString().trim();
        tvStatus.setText("Uploading " + sharedImageName + " → " + session.cleanTitle() + "…");

        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final byte[] bytes;
                try {
                    bytes = readUriBytesBounded(sharedImageUri, MAX_UPLOAD_BYTES);
                } catch (IllegalArgumentException tooBig) {
                    finishUploadError("Image exceeds 8 MB limit");
                    return;
                } catch (Exception e) {
                    finishUploadError("Could not read shared image");
                    return;
                }

                if (bytes == null || bytes.length == 0) {
                    finishUploadError("Shared image was empty");
                    return;
                }

                final FleetModels.ActionResult res = FleetClient.uploadFile(
                        ProcessTextActivity.this, session.host, session.id, sharedImageName, bytes);

                String injectedPath = "";
                if (res.ok && res.json != null) {
                    injectedPath = extractRemotePath(res.json);
                    boolean serverInjected = res.json.optBoolean("injected", false);
                    if (!injectedPath.isEmpty() && !serverInjected) {
                        if (!caption.isEmpty()) {
                            FleetClient.sendTextInput(
                                    ProcessTextActivity.this, session.host, session.id,
                                    caption + " " + injectedPath);
                        } else {
                            FleetClient.sendRawKeys(
                                    ProcessTextActivity.this, session.host, session.id,
                                    injectedPath + " ");
                        }
                    } else if (!caption.isEmpty()) {
                        FleetClient.sendTextInput(
                                ProcessTextActivity.this, session.host, session.id, caption);
                    }
                }

                final String finalPath = injectedPath;
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        busy = false;
                        if (isFinishing() || isDestroyed()) return;
                        if (res.ok) {
                            Haptics.approve(ProcessTextActivity.this);
                            String msg = !finalPath.isEmpty()
                                    ? ("Dropped into " + session.cleanTitle() + ": " + finalPath)
                                    : ("Uploaded " + sharedImageName + " → " + session.cleanTitle());
                            Toast.makeText(ProcessTextActivity.this, msg, Toast.LENGTH_SHORT).show();
                            finish();
                        } else {
                            btnPrimaryAction.setEnabled(defaultTargetSession != null);
                            Haptics.error(ProcessTextActivity.this);
                            tvStatus.setText("Upload failed: " + res.message);
                        }
                    }
                });
            }
        });
    }

    private void finishUploadError(final String message) {
        runOnUiThread(new Runnable() {
            @Override
            public void run() {
                busy = false;
                if (isFinishing() || isDestroyed()) return;
                btnPrimaryAction.setEnabled(defaultTargetSession != null);
                Haptics.error(ProcessTextActivity.this);
                tvStatus.setText(message);
            }
        });
    }

    private String resolveDisplayName(Uri uri) {
        if (uri == null) return "screenshot.png";
        String name = null;
        try (Cursor c = getContentResolver().query(
                uri, new String[] { OpenableColumns.DISPLAY_NAME }, null, null, null)) {
            if (c != null && c.moveToFirst()) {
                int idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                if (idx >= 0) {
                    name = c.getString(idx);
                }
            }
        } catch (Exception ignored) {}
        if (name != null && !name.trim().isEmpty()) {
            return name.trim();
        }
        String mime = null;
        try {
            mime = getContentResolver().getType(uri);
        } catch (Exception ignored) {}
        if (mime != null) {
            if (mime.contains("jpeg") || mime.contains("jpg")) return "screenshot.jpg";
            if (mime.contains("webp")) return "screenshot.webp";
            if (mime.contains("gif")) return "screenshot.gif";
        }
        return "screenshot.png";
    }

    private byte[] readUriBytesBounded(Uri uri, int maxBytes) throws Exception {
        try (InputStream is = getContentResolver().openInputStream(uri)) {
            if (is == null) return null;
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[16384];
            int total = 0;
            int n;
            while ((n = is.read(buf)) != -1) {
                total += n;
                if (total > maxBytes) {
                    throw new IllegalArgumentException("exceeds limit");
                }
                out.write(buf, 0, n);
            }
            return out.toByteArray();
        }
    }

    private static String extractRemotePath(JSONObject json) {
        if (json == null) return "";
        String[] keys = new String[] { "path", "remote_path", "file_path", "file" };
        for (String k : keys) {
            String v = json.optString(k, "").trim();
            if (!v.isEmpty()) return v;
        }
        return "";
    }

    private void sendToSession(final FleetModels.SessionInfo session) {
        if (busy) return;
        final String text = etSharedText.getText().toString().trim();
        if (text.isEmpty()) {
            Haptics.error(this);
            Toast.makeText(this, "Text is empty", Toast.LENGTH_SHORT).show();
            return;
        }
        busy = true;
        tvStatus.setText("Sending to " + session.cleanTitle() + "…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendTextInput(
                        ProcessTextActivity.this, session.host, session.id, text);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        busy = false;
                        if (isFinishing() || isDestroyed()) return;
                        if (res.ok) {
                            Haptics.approve(ProcessTextActivity.this);
                            Toast.makeText(ProcessTextActivity.this,
                                    "Sent to " + session.cleanTitle(), Toast.LENGTH_SHORT).show();
                            finish();
                        } else {
                            Haptics.error(ProcessTextActivity.this);
                            tvStatus.setText("Send failed: " + res.message);
                        }
                    }
                });
            }
        });
    }

    private void spawnWithText(final String agent) {
        if (busy) return;
        final String prompt = etSharedText.getText().toString().trim();
        if (prompt.isEmpty()) {
            Haptics.error(this);
            Toast.makeText(this, "Text is empty", Toast.LENGTH_SHORT).show();
            return;
        }
        busy = true;
        tvStatus.setText("Spawning " + agent + "…");
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.spawnSession(
                        ProcessTextActivity.this, "auto", agent, null, null, prompt);
                runOnUiThread(new Runnable() {
                    @Override
                    public void run() {
                        busy = false;
                        if (isFinishing() || isDestroyed()) return;
                        if (res.ok) {
                            Haptics.approve(ProcessTextActivity.this);
                            Toast.makeText(ProcessTextActivity.this,
                                    "Spawned " + agent + " session", Toast.LENGTH_SHORT).show();
                            finish();
                        } else {
                            Haptics.error(ProcessTextActivity.this);
                            tvStatus.setText("Spawn failed: " + res.message);
                        }
                    }
                });
            }
        });
    }
}
