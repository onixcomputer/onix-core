package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.res.ColorStateList;
import android.graphics.Bitmap;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.animation.AlphaAnimation;
import android.view.animation.Animation;
import android.view.inputmethod.InputMethodManager;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.nio.charset.StandardCharsets;
import java.util.Locale;

/**
 * Standalone native Android app window for an individual Rex session, powered by native
 * libghostty-vt (ARM64 SIMD JNI) and direct Rex wss://.../api/control + /api/data streaming.
 *
 * Each session opens as its own document task in Android Recents with its custom squircle icon,
 * supports Pixel Fold split-screen & bottom-bar switching, direct soft-keyboard PTY typing,
 * native GHOSTSNP snapshot restoration, 24-bit TrueColor rendering, pinch-to-zoom, and scrollback.
 */
public final class SessionWindowActivity extends Activity {
    public static final String EXTRA_HOST = "host";
    public static final String EXTRA_HOST_ID = "host_id";
    public static final String EXTRA_SESSION_ID = "session_id";
    public static final String EXTRA_BLOCK_ID = "block_id";
    public static final String EXTRA_TITLE = "title";
    public static final String EXTRA_HOST_SLUG = "host_slug";
    public static final String EXTRA_RESOLVED_HOST = "resolved_host";
    public static final String EXTRA_STATUS = "status";
    public static final String EXTRA_BASE_URL = "base_url";

    private static final long FALLBACK_POLL_MS = 1200L;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private LinearLayout rootLayout;
    private View statusDot;
    private TextView titleView;
    private TextView subtitleView;
    private TextView toastView;
    private GhosttyTerminalView ghosttyView;
    private LinearLayout keybar;

    private String host = "";
    private String hostId = "";
    private String sessionId = "";
    private String blockId = "";
    private String title = "Rex Session";
    private String hostSlug = "bd";
    private String resolvedHost = "britton-desktop";
    private String status = "idle";
    private String activeBaseUrl = "";

    private RexSocketClient rexClient;
    private volatile boolean directConnected = false;
    private volatile boolean fallbackActive = false;
    private String lastFallbackText = "";

    public static void launch(Context ctx, FleetModels.SessionInfo session, String activeBaseUrl) {
        if (session == null) return;
        FleetClient.disownAllAsync(ctx);

        String clean = session.cleanTitle();
        String slug = session.hostSlug(activeBaseUrl);
        String resolved = session.resolvedHostName(activeBaseUrl);

        Intent intent = new Intent(ctx, SessionWindowActivity.class);
        intent.setAction(Intent.ACTION_VIEW);
        intent.setData(Uri.parse("rex://session/"
                + Uri.encode(session.host) + "/" + Uri.encode(session.id)));
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT
                | Intent.FLAG_ACTIVITY_MULTIPLE_TASK
                | Intent.FLAG_ACTIVITY_NEW_TASK);
        intent.putExtra(EXTRA_HOST, session.host);
        intent.putExtra(EXTRA_HOST_ID, session.hostId);
        intent.putExtra(EXTRA_SESSION_ID, session.id);
        intent.putExtra(EXTRA_BLOCK_ID, session.blockId);
        intent.putExtra(EXTRA_TITLE, clean);
        intent.putExtra(EXTRA_HOST_SLUG, slug);
        intent.putExtra(EXTRA_RESOLVED_HOST, resolved);
        intent.putExtra(EXTRA_STATUS, session.status);
        intent.putExtra(EXTRA_BASE_URL, activeBaseUrl != null ? activeBaseUrl : "");
        ctx.startActivity(intent);
    }

    private final Runnable fallbackPollTask = new Runnable() {
        @Override
        public void run() {
            if (!fallbackActive || directConnected) return;
            pollFallbackOnce();
            mainHandler.postDelayed(this, FALLBACK_POLL_MS);
        }
    };

    private final Runnable clearToastRunnable = new Runnable() {
        @Override
        public void run() {
            toastView.setVisibility(View.GONE);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_session_window);

        bindViews();
        applyEdgeToEdgeInsets();
        buildKeybar();
        wireControls();
        loadFromIntent(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        disconnectStream();
        loadFromIntent(intent);
        connectStream();
    }

    @Override
    protected void onResume() {
        super.onResume();
        connectStream();
    }

    @Override
    protected void onPause() {
        super.onPause();
        disconnectStream();
    }

    @Override
    protected void onDestroy() {
        disconnectStream();
        if (ghosttyView != null) {
            ghosttyView.destroyNative();
        }
        super.onDestroy();
    }

    private void bindViews() {
        rootLayout = findViewById(R.id.session_root);
        statusDot = findViewById(R.id.session_status_dot);
        titleView = findViewById(R.id.session_title);
        subtitleView = findViewById(R.id.session_subtitle);
        toastView = findViewById(R.id.session_toast);
        ghosttyView = findViewById(R.id.session_ghostty_view);
        keybar = findViewById(R.id.session_keybar);
    }

    @SuppressWarnings("deprecation")
    private void applyEdgeToEdgeInsets() {
        getWindow().setDecorFitsSystemWindows(false);
        rootLayout.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public WindowInsets onApplyWindowInsets(View v, WindowInsets insets) {
                int mask = WindowInsets.Type.systemBars()
                        | WindowInsets.Type.displayCutout()
                        | WindowInsets.Type.ime();
                android.graphics.Insets sys = insets.getInsets(mask);
                v.setPadding(sys.left, sys.top, sys.right, sys.bottom);
                return insets;
            }
        });
    }

    private void loadFromIntent(Intent intent) {
        if (intent == null) return;
        host = safeStr(intent.getStringExtra(EXTRA_HOST), "local");
        hostId = safeStr(intent.getStringExtra(EXTRA_HOST_ID), "");
        sessionId = safeStr(intent.getStringExtra(EXTRA_SESSION_ID), "");
        blockId = safeStr(intent.getStringExtra(EXTRA_BLOCK_ID), "");
        title = safeStr(intent.getStringExtra(EXTRA_TITLE), "Rex Session");
        hostSlug = safeStr(intent.getStringExtra(EXTRA_HOST_SLUG), "bd");
        resolvedHost = safeStr(intent.getStringExtra(EXTRA_RESOLVED_HOST), host);
        status = safeStr(intent.getStringExtra(EXTRA_STATUS), "idle");
        activeBaseUrl = safeStr(intent.getStringExtra(EXTRA_BASE_URL), BridgePrefs.getPrimaryUrl(this));

        titleView.setText(title);
        subtitleView.setText(resolvedHost + " · libghostty");
        applyStatusDot(status, false);
        applyTaskDescription();
    }

    @SuppressWarnings("deprecation")
    private void applyTaskDescription() {
        try {
            Bitmap icon = SessionIconFactory.createIcon(this, title, hostSlug, status);
            ActivityManager.TaskDescription td = new ActivityManager.TaskDescription(title, icon, 0xFF000000);
            setTaskDescription(td);
        } catch (Exception ignored) {}
    }

    private void applyStatusDot(String st, boolean liveStream) {
        int col;
        boolean pulse = false;
        if (liveStream) {
            col = getColor(R.color.status_ok);
            pulse = "working".equalsIgnoreCase(st);
        } else {
            switch (st == null ? "" : st.toLowerCase(Locale.US)) {
                case "blocked":
                    col = getColor(R.color.status_blocked);
                    pulse = true;
                    break;
                case "error":
                    col = getColor(R.color.status_error);
                    break;
                case "working":
                    col = getColor(R.color.accent_blue);
                    pulse = true;
                    break;
                default:
                    col = getColor(R.color.status_idle);
                    break;
            }
        }
        statusDot.setBackgroundTintList(ColorStateList.valueOf(col));
        statusDot.clearAnimation();
        if (pulse) {
            AlphaAnimation a = new AlphaAnimation(1.0f, 0.35f);
            a.setDuration(1200L);
            a.setRepeatMode(Animation.REVERSE);
            a.setRepeatCount(Animation.INFINITE);
            statusDot.startAnimation(a);
        }
    }

    private void connectStream() {
        disconnectStream();
        if (sessionId.isEmpty()) return;

        if (!ghosttyView.isNativeReady()) {
            subtitleView.setText(resolvedHost + " · libghostty failed to load");
            return;
        }

        subtitleView.setText(resolvedHost + " · connecting…");
        rexClient = new RexSocketClient(host, activeBaseUrl, sessionId, blockId, new RexSocketClient.Callback() {
            @Override
            public void onConnected(final String liveBlockId) {
                directConnected = true;
                fallbackActive = false;
                if (liveBlockId != null && !liveBlockId.isEmpty()) {
                    blockId = liveBlockId;
                }
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        subtitleView.setText(resolvedHost + " · live libghostty");
                        applyStatusDot(status, true);
                    }
                });
            }

            @Override
            public void onSnapshot(byte[] snapshotBytes, int len) {
                boolean ok = ghosttyView.restoreSnapshot(snapshotBytes, len);
                if (!ok) {
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            showBanner("Snapshot decode fallback", true);
                        }
                    });
                }
            }

            @Override
            public void onVtBytes(byte[] vtBytes, int offset, int len) {
                ghosttyView.writeVtBytes(vtBytes, offset, len);
            }

            @Override
            public void onDisconnected(final String reason) {
                directConnected = false;
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (isFinishing() || isDestroyed()) return;
                        subtitleView.setText(resolvedHost + " · mesh peek");
                        applyStatusDot(status, false);
                        startFallbackPeek();
                    }
                });
            }
        });

        rexClient.connectAsync(
                ghosttyView.getGridCols(),
                ghosttyView.getGridRows(),
                ghosttyView.getCellWidthPx(),
                ghosttyView.getCellHeightPx());
    }

    private void disconnectStream() {
        directConnected = false;
        fallbackActive = false;
        mainHandler.removeCallbacks(fallbackPollTask);
        RexSocketClient c = rexClient;
        rexClient = null;
        if (c != null) {
            c.close();
        }
    }

    private void startFallbackPeek() {
        if (fallbackActive || directConnected) return;
        fallbackActive = true;
        mainHandler.removeCallbacks(fallbackPollTask);
        pollFallbackOnce();
        mainHandler.postDelayed(fallbackPollTask, FALLBACK_POLL_MS);
    }

    private void pollFallbackOnce() {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.fetchPeek(
                        SessionWindowActivity.this, host, sessionId, 160);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (!fallbackActive || directConnected || isFinishing() || isDestroyed()) return;
                        if (res.ok && res.json != null) {
                            String pwd = res.json.optString("pwd", "");
                            if (!pwd.isEmpty()) {
                                subtitleView.setText(resolvedHost + " · " + pwd.replace("/home/brittonr", "~"));
                            }
                            String content = FleetClient.extractPeekText(res.json);
                            if (!content.equals(lastFallbackText)) {
                                lastFallbackText = content;
                                ghosttyView.resetTerminal();
                                String vt = content.replace("\n", "\r\n");
                                byte[] b = vt.getBytes(StandardCharsets.UTF_8);
                                ghosttyView.writeVtBytes(b, 0, b.length);
                            }
                        }
                    }
                });
            }
        });
    }

    private void sendToSession(final String utf8Data) {
        if (utf8Data == null || utf8Data.isEmpty()) return;
        if (directConnected && rexClient != null) {
            rexClient.sendInput(utf8Data);
            return;
        }
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetClient.sendRawKeys(SessionWindowActivity.this, host, sessionId, utf8Data);
                if (fallbackActive) {
                    mainHandler.postDelayed(new Runnable() {
                        @Override
                        public void run() {
                            pollFallbackOnce();
                        }
                    }, 220L);
                }
            }
        });
    }

    private void buildKeybar() {
        keybar.removeAllViews();
        addKeyCap("esc", "\u001b", R.color.m3_on_surface_variant);
        addKeyCap("^C", "\u0003", R.color.m3_error);
        addKeyCap("tab", "\t", R.color.m3_on_surface_variant);
        addKeyCap("↑", "\u001b[A", R.color.m3_on_surface);
        addKeyCap("↓", "\u001b[B", R.color.m3_on_surface);
        addKeyCap("←", "\u001b[D", R.color.m3_on_surface);
        addKeyCap("→", "\u001b[C", R.color.m3_on_surface);
        addKeyCap("↵", "\r", R.color.m3_primary);
        addKeyCap("✓ y", "y\r", R.color.status_ok);
        addKeyCap("kbd", "KBD", R.color.m3_on_surface_variant);
    }

    private void addKeyCap(final String label, final String seq, int colorRes) {
        TextView btn = new TextView(this);
        btn.setText(label);
        btn.setTextColor(getColor(colorRes));
        btn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
        btn.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        btn.setGravity(Gravity.CENTER);
        btn.setBackgroundResource(R.drawable.bg_key_cap);
        btn.setPadding(dp(12), dp(6), dp(12), dp(6));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(34));
        lp.setMarginEnd(dp(6));
        btn.setLayoutParams(lp);

        btn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                if ("KBD".equals(seq)) {
                    ghosttyView.requestFocus();
                    InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
                    if (imm != null) {
                        imm.showSoftInput(ghosttyView, InputMethodManager.SHOW_IMPLICIT);
                    }
                    return;
                }
                ghosttyView.scrollToBottom();
                sendToSession(seq);
            }
        });
        keybar.addView(btn);
    }

    private void wireControls() {
        ghosttyView.setListener(new GhosttyTerminalView.Listener() {
            @Override
            public void onTerminalResize(int cols, int rows, int cellWidthPx, int cellHeightPx) {
                if (directConnected && rexClient != null) {
                    rexClient.sendResize(cols, rows, cellWidthPx, cellHeightPx);
                }
            }

            @Override
            public void onTerminalInput(String utf8Bytes) {
                sendToSession(utf8Bytes);
            }
        });

        findViewById(R.id.session_btn_back).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Intent home = new Intent(Intent.ACTION_MAIN);
                home.addCategory(Intent.CATEGORY_HOME);
                home.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                startActivity(home);
            }
        });

        findViewById(R.id.session_btn_approve).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                showBanner("Approved ✓", false);
                sendToSession("y\r");
            }
        });

        findViewById(R.id.session_btn_beam).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                showBanner("Beamed " + title + " → desktop", false);
                FleetClient.runAsync(new Runnable() {
                    @Override
                    public void run() {
                        final FleetModels.ActionResult res = FleetClient.beamSession(
                                SessionWindowActivity.this, host, sessionId);
                        if (!res.ok) {
                            mainHandler.post(new Runnable() {
                                @Override
                                public void run() {
                                    showBanner("Beam failed: " + res.message, true);
                                }
                            });
                        }
                    }
                });
            }
        });

        findViewById(R.id.session_btn_more).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                showMoreMenu();
            }
        });

        findViewById(R.id.session_btn_voice).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                startActivity(new Intent(SessionWindowActivity.this, AssistActivity.class));
            }
        });
    }

    private void showMoreMenu() {
        String[] options = new String[] {
                "Reconnect live libghostty",
                "Paste Pixel Clipboard into terminal",
                "Pull Fleet Clipboard → Pixel",
                "Push Pixel Clipboard → Fleet",
                "Open in Chompy",
                "Close Session Window"
        };
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle(title + " · " + resolvedHost)
                .setItems(options, new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        switch (which) {
                            case 0:
                                connectStream();
                                break;
                            case 1:
                                pasteClipboardToPty();
                                break;
                            case 2:
                                pullClipboard();
                                break;
                            case 3:
                                pushClipboard();
                                break;
                            case 4:
                                ChompyLauncher.openPane(SessionWindowActivity.this, hostId, sessionId, blockId);
                                break;
                            case 5:
                                finishAndRemoveTask();
                                break;
                        }
                    }
                })
                .show();
    }

    private void pasteClipboardToPty() {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm == null || !cm.hasPrimaryClip() || cm.getPrimaryClip() == null
                || cm.getPrimaryClip().getItemCount() == 0) {
            showBanner("Pixel clipboard empty", true);
            return;
        }
        CharSequence cs = cm.getPrimaryClip().getItemAt(0).coerceToText(this);
        if (cs != null && cs.length() > 0) {
            sendToSession(cs.toString());
            showBanner("Pasted " + cs.length() + " chars", false);
        }
    }

    private void pullClipboard() {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.pullClipboard(SessionWindowActivity.this);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (res.ok && res.json != null) {
                            String txt = res.json.optString("text", "");
                            if (!txt.isEmpty()) {
                                ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                                if (cm != null) cm.setPrimaryClip(ClipData.newPlainText("rex-fleet", txt));
                                showBanner("Pulled " + txt.length() + " chars", false);
                            } else {
                                showBanner("Fleet clipboard empty", false);
                            }
                        } else {
                            showBanner("Pull failed: " + res.message, true);
                        }
                    }
                });
            }
        });
    }

    private void pushClipboard() {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        String txt = "";
        if (cm != null && cm.hasPrimaryClip() && cm.getPrimaryClip() != null
                && cm.getPrimaryClip().getItemCount() > 0) {
            CharSequence cs = cm.getPrimaryClip().getItemAt(0).coerceToText(this);
            if (cs != null) txt = cs.toString();
        }
        if (txt.isEmpty()) {
            showBanner("Pixel clipboard empty", true);
            return;
        }
        final String payload = txt;
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.pushClipboard(SessionWindowActivity.this, payload);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        showBanner(res.ok ? ("Pushed " + payload.length() + " chars")
                                : ("Push failed: " + res.message), !res.ok);
                    }
                });
            }
        });
    }

    private void showBanner(String msg, boolean err) {
        toastView.setText(msg);
        toastView.setBackgroundColor(getColor(err ? R.color.m3_error_container : R.color.m3_primary_container));
        toastView.setTextColor(getColor(err ? R.color.m3_error : R.color.m3_on_primary_container));
        toastView.setVisibility(View.VISIBLE);
        mainHandler.removeCallbacks(clearToastRunnable);
        mainHandler.postDelayed(clearToastRunnable, 2200L);
    }

    private void vibrateTick() {
        try {
            Vibrator v = null;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                VibratorManager vm = (VibratorManager) getSystemService(Context.VIBRATOR_MANAGER_SERVICE);
                if (vm != null) v = vm.getDefaultVibrator();
            }
            if (v != null && v.hasVibrator()) {
                v.vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK));
            }
        } catch (Exception ignored) {}
    }

    private static String safeStr(String v, String fallback) {
        return (v != null && !v.trim().isEmpty()) ? v.trim() : fallback;
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
