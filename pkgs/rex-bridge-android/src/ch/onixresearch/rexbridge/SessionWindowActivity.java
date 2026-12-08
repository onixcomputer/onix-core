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
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.animation.AlphaAnimation;
import android.view.animation.Animation;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.Locale;

/**
 * Standalone native Android app window for an individual Rex session.
 *
 * Launched with FLAG_ACTIVITY_NEW_DOCUMENT | FLAG_ACTIVITY_MULTIPLE_TASK and a unique
 * `rex://session/<host>/<session_id>` document URI so each Rex session appears as its
 * own first-class app task in Android Recents, bottom-bar gesture switching, and Fold
 * split-screen — with its own custom squircle icon and session title.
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

    private static final long POLL_INTERVAL_MS = 1000L;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private LinearLayout rootLayout;
    private View statusDot;
    private TextView titleView;
    private TextView subtitleView;
    private TextView toastView;
    private ScrollView terminalScroll;
    private TextView terminalText;
    private LinearLayout keybar;
    private EditText inputEdit;

    private String host = "";
    private String hostId = "";
    private String sessionId = "";
    private String blockId = "";
    private String title = "Rex Session";
    private String hostSlug = "bd";
    private String resolvedHost = "britton-desktop";
    private String status = "idle";
    private String lastTerminalText = "";
    private boolean userScrolledUp = false;
    private boolean polling = false;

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
        ctx.startActivity(intent);
    }

    private final Runnable pollRunnable = new Runnable() {
        @Override
        public void run() {
            if (!polling) return;
            refreshLive(false);
            mainHandler.postDelayed(this, POLL_INTERVAL_MS);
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
        loadFromIntent(intent);
        refreshLive(false);
    }

    @Override
    protected void onResume() {
        super.onResume();
        polling = true;
        mainHandler.removeCallbacks(pollRunnable);
        refreshLive(lastTerminalText.isEmpty());
        mainHandler.postDelayed(pollRunnable, POLL_INTERVAL_MS);
    }

    @Override
    protected void onPause() {
        super.onPause();
        polling = false;
        mainHandler.removeCallbacks(pollRunnable);
    }

    private void bindViews() {
        rootLayout = findViewById(R.id.session_root);
        statusDot = findViewById(R.id.session_status_dot);
        titleView = findViewById(R.id.session_title);
        subtitleView = findViewById(R.id.session_subtitle);
        toastView = findViewById(R.id.session_toast);
        terminalScroll = findViewById(R.id.session_scroll);
        terminalText = findViewById(R.id.session_terminal);
        keybar = findViewById(R.id.session_keybar);
        inputEdit = findViewById(R.id.session_input);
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
                if (sys.bottom > 0 && !userScrolledUp) {
                    scrollTerminalToBottom();
                }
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

        titleView.setText(title);
        subtitleView.setText(resolvedHost);
        inputEdit.setHint("Message " + title + "…");
        applyStatusDot(status);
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

    private void applyStatusDot(String st) {
        int col;
        boolean pulse = false;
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
            case "done":
                col = getColor(R.color.status_ok);
                break;
            default:
                col = getColor(R.color.status_idle);
                break;
        }
        statusDot.setBackgroundTintList(ColorStateList.valueOf(col));
        statusDot.clearAnimation();
        if (pulse) {
            AlphaAnimation a = new AlphaAnimation(1.0f, 0.3f);
            a.setDuration(1200L);
            a.setRepeatMode(Animation.REVERSE);
            a.setRepeatCount(Animation.INFINITE);
            statusDot.startAnimation(a);
        }
    }

    private void buildKeybar() {
        keybar.removeAllViews();
        addKeyCap("esc", "\u001b", false, R.color.text_secondary);
        addKeyCap("^C", null, true, R.color.status_error);
        addKeyCap("tab", "\t", false, R.color.text_secondary);
        addKeyCap("↑", "\u001b[A", false, R.color.text_primary);
        addKeyCap("↓", "\u001b[B", false, R.color.text_primary);
        addKeyCap("↵", "ENTER", false, R.color.accent_blue);
        addKeyCap("✓ y", "APPROVE", false, R.color.status_ok);
        addKeyCap("n", "DENY", false, R.color.text_muted);
    }

    private void addKeyCap(final String label, final String seq, final boolean isCtrlC, int colorRes) {
        TextView btn = new TextView(this);
        btn.setText(label);
        btn.setTextColor(getColor(colorRes));
        btn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        btn.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        btn.setGravity(Gravity.CENTER);
        btn.setBackgroundResource(R.drawable.bg_key_cap);
        btn.setPadding(dp(12), dp(6), dp(12), dp(6));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(32));
        lp.setMarginEnd(dp(6));
        btn.setLayoutParams(lp);

        btn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                if (isCtrlC) {
                    sendInterruptAction();
                } else if ("ENTER".equals(seq)) {
                    sendEnterAction();
                } else if ("APPROVE".equals(seq)) {
                    sendApproveAction();
                } else if ("DENY".equals(seq)) {
                    sendDenyAction();
                } else {
                    sendRawKeyAction(seq);
                }
            }
        });
        keybar.addView(btn);
    }

    private void wireControls() {
        findViewById(R.id.session_btn_back).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                // Return straight to Home while keeping this session app alive in Recents!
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
                sendApproveAction();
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

        findViewById(R.id.session_btn_send).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                submitCommand();
            }
        });

        inputEdit.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_SEND
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    submitCommand();
                    return true;
                }
                return false;
            }
        });

        terminalScroll.setOnScrollChangeListener(new View.OnScrollChangeListener() {
            @Override
            public void onScrollChange(View v, int scrollX, int scrollY, int oldScrollX, int oldScrollY) {
                View child = terminalScroll.getChildAt(0);
                if (child != null) {
                    int diff = child.getBottom() - (terminalScroll.getHeight() + scrollY);
                    userScrolledUp = diff > dp(40);
                }
            }
        });
    }

    private void showMoreMenu() {
        String[] options = new String[] {
                "Open full PTY in Chompy",
                "Pull Fleet Clipboard → Pixel",
                "Push Pixel Clipboard → Fleet",
                "Send Interrupt (^C)",
                "Close Session Window"
        };
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle(title + " · " + resolvedHost)
                .setItems(options, new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        switch (which) {
                            case 0:
                                ChompyLauncher.openPane(SessionWindowActivity.this, hostId, sessionId, blockId);
                                break;
                            case 1:
                                pullClipboard();
                                break;
                            case 2:
                                pushClipboard();
                                break;
                            case 3:
                                sendInterruptAction();
                                break;
                            case 4:
                                finishAndRemoveTask();
                                break;
                        }
                    }
                })
                .show();
    }

    private void refreshLive(final boolean showSpinner) {
        if (sessionId.isEmpty()) return;
        if (showSpinner) {
            terminalText.setText("Connecting to " + resolvedHost + "…");
        }
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.fetchPeek(
                        SessionWindowActivity.this, host, sessionId, 200);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (isFinishing() || isDestroyed()) return;
                        if (res.ok && res.json != null) {
                            String pwd = res.json.optString("pwd", "");
                            String bid = res.json.optString("block_id", "");
                            if (!bid.isEmpty()) blockId = bid;
                            if (!pwd.isEmpty()) {
                                String shortPwd = pwd.replace("/home/brittonr", "~");
                                subtitleView.setText(resolvedHost + " · " + shortPwd);
                            }
                            String content = FleetClient.extractPeekText(res.json);
                            if (content.isEmpty()) content = "(empty terminal)";
                            if (!content.equals(lastTerminalText)) {
                                lastTerminalText = content;
                                terminalText.setText(content);
                                if (!userScrolledUp) {
                                    scrollTerminalToBottom();
                                }
                            }
                        } else if (showSpinner && lastTerminalText.isEmpty()) {
                            terminalText.setText("Unable to reach session (" + res.message + ")");
                        }
                    }
                });
            }
        });
    }

    private void scrollTerminalToBottom() {
        terminalScroll.post(new Runnable() {
            @Override
            public void run() {
                terminalScroll.fullScroll(View.FOCUS_DOWN);
            }
        });
    }

    private void submitCommand() {
        final String text = inputEdit.getText().toString();
        if (text.trim().isEmpty()) {
            sendEnterAction();
            return;
        }
        inputEdit.setText("");
        userScrolledUp = false;
        vibrateTick();
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendTextInput(
                        SessionWindowActivity.this, host, sessionId, text);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (!res.ok) {
                            showBanner("Send failed: " + res.message, true);
                        } else {
                            scheduleQuickRefresh();
                        }
                    }
                });
            }
        });
    }

    private void sendApproveAction() {
        showBanner("Approved ✓", false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendApprove(
                        SessionWindowActivity.this, host, sessionId);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (!res.ok) showBanner("Approve failed: " + res.message, true);
                        else scheduleQuickRefresh();
                    }
                });
            }
        });
    }

    private void sendDenyAction() {
        showBanner("Sent n", false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetClient.sendDeny(SessionWindowActivity.this, host, sessionId);
                scheduleQuickRefresh();
            }
        });
    }

    private void sendInterruptAction() {
        showBanner("Sent ^C", false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetClient.sendInterrupt(SessionWindowActivity.this, host, sessionId);
                scheduleQuickRefresh();
            }
        });
    }

    private void sendEnterAction() {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetClient.sendEnter(SessionWindowActivity.this, host, sessionId);
                scheduleQuickRefresh();
            }
        });
    }

    private void sendRawKeyAction(final String seq) {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetClient.sendRawKeys(SessionWindowActivity.this, host, sessionId, seq);
                scheduleQuickRefresh();
            }
        });
    }

    private void scheduleQuickRefresh() {
        mainHandler.postDelayed(new Runnable() {
            @Override
            public void run() {
                refreshLive(false);
            }
        }, 220L);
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
        toastView.setTextColor(getColor(err ? R.color.status_error : R.color.accent_blue));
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
