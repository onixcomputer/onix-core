package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Typeface;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.text.Editable;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.animation.AlphaAnimation;
import android.view.animation.Animation;
import android.view.animation.DecelerateInterpolator;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.BaseAdapter;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.GridView;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.window.OnBackInvokedCallback;
import android.window.OnBackInvokedDispatcher;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Calm, Minimalist, Wallpaper-Aware Android HOME Launcher where every Rex session
 * IS a first-class Android app icon on your Home screen and opens as its own standalone
 * Android Recents window ({@link SessionWindowActivity}).
 *
 * - Home screen: Pure At-a-Glance date + single live whisper line, spacious squircle grid
 *   of Rex sessions (4 cols folded / 6 cols unfolded), and floating glass pill dock.
 * - Swipe UP anywhere -> All Apps, universal search, Port Mesh, Spawn, Clipboard, Settings.
 * - Swipe DOWN anywhere -> Instant Spotlight search with keyboard ready.
 * - Tap any session icon -> Opens its own dedicated Android document window in Recents.
 * - Long-press any session icon -> Quick launcher shortcut menu (Approve, Beam, Chompy, ^C).
 */
public final class LauncherActivity extends Activity {
    private static final int UNFOLDED_DP_THRESHOLD = 580;
    private static final long DATE_TICK_MS = 30000L;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final AtomicBoolean sseRunning = new AtomicBoolean(false);
    private Thread sseThread;

    // Home Canvas
    private FrameLayout rootLayout;
    private TextView dateView;
    private View liveDotView;
    private TextView whisperView;
    private LinearLayout kilnBanner;
    private TextView toastView;
    private GridView sessionsGrid;
    private LinearLayout dockLayout;

    // Slide-Up Drawer / Spotlight
    private LinearLayout drawerOverlay;
    private EditText drawerSearch;
    private ImageButton drawerSearchClear;
    private LinearLayout drawerToolsRow;
    private ScrollView drawerSearchResultsScroll;
    private LinearLayout drawerSearchResults;
    private GridView drawerAppsGrid;

    // State
    private FleetModels.FleetSnapshot currentSnapshot;
    private final List<FleetModels.SessionInfo> homeSessions = new ArrayList<>();
    private List<AppCatalog.AppEntry> allApps = new ArrayList<>();
    private SessionGridAdapter sessionGridAdapter;
    private AppGridAdapter appGridAdapter;
    private boolean sseConnected = false;
    private boolean isUnfolded = false;
    private String lastFingerprint = "";

    private final Runnable dateTicker = new Runnable() {
        @Override
        public void run() {
            updateDateHeader();
            mainHandler.postDelayed(this, DATE_TICK_MS);
        }
    };

    private final Runnable clearToastRunnable = new Runnable() {
        @Override
        public void run() {
            toastView.animate().alpha(0f).setDuration(180L).withEndAction(new Runnable() {
                @Override
                public void run() {
                    toastView.setVisibility(View.GONE);
                    toastView.setAlpha(1f);
                }
            }).start();
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_launcher);

        bindViews();
        applyEdgeToEdgeInsets();
        wireControls();
        startPulseAnimation(liveDotView);

        sessionGridAdapter = new SessionGridAdapter();
        sessionsGrid.setAdapter(sessionGridAdapter);

        appGridAdapter = new AppGridAdapter();
        drawerAppsGrid.setAdapter(appGridAdapter);

        FleetMonitorService.start(this);

        // Instant frame-0 cached render
        FleetModels.FleetSnapshot cached = FleetClient.getCachedSnapshot(this);
        if (cached != null) {
            currentSnapshot = cached;
            renderSnapshot(cached, true);
        } else {
            updateWhisper(null);
        }

        applyFoldColumns(getResources().getConfiguration());
        loadAppsAsync();

        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    OnBackInvokedDispatcher.PRIORITY_DEFAULT,
                    new OnBackInvokedCallback() {
                        @Override
                        public void onBackInvoked() {
                            handleBackAction();
                        }
                    });
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        updateDateHeader();
        mainHandler.removeCallbacks(dateTicker);
        mainHandler.postDelayed(dateTicker, DATE_TICK_MS);
        applyFoldColumns(getResources().getConfiguration());
        startLiveSync();
        loadAppsAsync();
    }

    @Override
    protected void onPause() {
        super.onPause();
        mainHandler.removeCallbacks(dateTicker);
        stopLiveSync();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (drawerOverlay.getVisibility() == View.VISIBLE) {
            closeDrawer();
        }
    }

    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        applyFoldColumns(newConfig);
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        handleBackAction();
    }

    private void handleBackAction() {
        if (drawerOverlay.getVisibility() == View.VISIBLE) {
            if (drawerSearch.getText().length() > 0) {
                drawerSearch.setText("");
                hideKeyboard(drawerSearch);
            } else {
                closeDrawer();
            }
        }
        // Launcher never finishes on Back.
    }

    private void bindViews() {
        rootLayout = findViewById(R.id.launcher_root);
        dateView = findViewById(R.id.launcher_date);
        liveDotView = findViewById(R.id.launcher_live_dot);
        whisperView = findViewById(R.id.launcher_whisper);
        kilnBanner = findViewById(R.id.launcher_kiln_banner);
        toastView = findViewById(R.id.launcher_toast);
        sessionsGrid = findViewById(R.id.launcher_sessions_grid);
        dockLayout = findViewById(R.id.launcher_dock);

        drawerOverlay = findViewById(R.id.launcher_drawer_overlay);
        drawerSearch = findViewById(R.id.drawer_search);
        drawerSearchClear = findViewById(R.id.drawer_search_clear);
        drawerToolsRow = findViewById(R.id.drawer_tools_row);
        drawerSearchResultsScroll = findViewById(R.id.drawer_search_results_scroll);
        drawerSearchResults = findViewById(R.id.drawer_search_results);
        drawerAppsGrid = findViewById(R.id.drawer_apps_grid);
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

    private void applyFoldColumns(Configuration cfg) {
        int sw = cfg != null ? cfg.screenWidthDp : getResources().getConfiguration().screenWidthDp;
        isUnfolded = sw >= UNFOLDED_DP_THRESHOLD;
        int cols = isUnfolded ? 6 : 4;
        sessionsGrid.setNumColumns(cols);
        drawerAppsGrid.setNumColumns(cols);
    }

    private void wireControls() {
        // Tap At-a-Glance whisper to jump right into the top active/blocked session
        findViewById(R.id.launcher_glance).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (currentSnapshot != null && !currentSnapshot.sessions.isEmpty()) {
                    FleetModels.SessionInfo top = currentSnapshot.topAttentionSession();
                    if (top != null) {
                        vibrateTick();
                        SessionWindowActivity.launch(LauncherActivity.this, top, currentSnapshot.activeBaseUrl);
                        return;
                    }
                }
                vibrateTick();
                fetchOnceAsync();
            }
        });

        // Vertical swipe gestures on the Home Canvas & Dock:
        // Swipe UP -> Open All Apps Drawer; Swipe DOWN -> Open Spotlight Search!
        View.OnTouchListener homeSwipeListener = new View.OnTouchListener() {
            private float downY;
            private float downX;
            @Override
            public boolean onTouch(View v, MotionEvent event) {
                switch (event.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        downY = event.getRawY();
                        downX = event.getRawX();
                        return false;
                    case MotionEvent.ACTION_UP:
                        float dy = event.getRawY() - downY;
                        float dx = Math.abs(event.getRawX() - downX);
                        if (Math.abs(dy) > dp(52) && Math.abs(dy) > dx * 1.4f) {
                            if (dy < 0) {
                                openDrawer(false);
                                return true;
                            } else if (v == dockLayout || !sessionsGrid.canScrollVertically(-1)) {
                                openDrawer(true);
                                return true;
                            }
                        }
                        return false;
                    default:
                        return false;
                }
            }
        };
        dockLayout.setOnTouchListener(homeSwipeListener);
        sessionsGrid.setOnTouchListener(homeSwipeListener);

        // Drawer controls
        findViewById(R.id.drawer_handle).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeDrawer();
            }
        });

        findViewById(R.id.drawer_btn_close).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeDrawer();
            }
        });

        findViewById(R.id.drawer_btn_voice).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                closeDrawer();
                startActivity(new Intent(LauncherActivity.this, AssistActivity.class));
            }
        });

        drawerSearchClear.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                drawerSearch.setText("");
                hideKeyboard(drawerSearch);
            }
        });

        drawerSearch.addTextChangedListener(new TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
            @Override
            public void onTextChanged(CharSequence s, int start, int before, int count) {}
            @Override
            public void afterTextChanged(Editable s) {
                String q = s.toString().trim();
                drawerSearchClear.setVisibility(q.isEmpty() ? View.GONE : View.VISIBLE);
                if (q.isEmpty()) {
                    drawerSearchResultsScroll.setVisibility(View.GONE);
                    drawerAppsGrid.setVisibility(View.VISIBLE);
                } else {
                    drawerAppsGrid.setVisibility(View.GONE);
                    drawerSearchResultsScroll.setVisibility(View.VISIBLE);
                    renderSearchResults(q);
                }
            }
        });

        drawerSearch.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_GO || actionId == EditorInfo.IME_ACTION_SEARCH
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    String q = drawerSearch.getText().toString().trim();
                    if (!q.isEmpty()) {
                        dispatchVoiceCommand(q);
                    }
                    return true;
                }
                return false;
            }
        });

        buildDrawerTools();
    }

    private void buildDrawerTools() {
        drawerToolsRow.removeAllViews();
        drawerToolsRow.addView(makeToolPill("+ New Session", R.color.accent_blue, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeDrawer();
                showSpawnDialog();
            }
        }));
        drawerToolsRow.addView(makeToolPill("Clipboard", R.color.text_secondary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeDrawer();
                showClipboardMenu();
            }
        }));
        drawerToolsRow.addView(makeToolPill("Live Ports", R.color.status_ok, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeDrawer();
                showPortsDialog();
            }
        }));
        drawerToolsRow.addView(makeToolPill("Disown Desk", R.color.text_secondary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                FleetClient.disownAllAsync(LauncherActivity.this);
                closeDrawer();
                showToast("Disowned desktop tiles", false);
            }
        }));
        drawerToolsRow.addView(makeToolPill("Settings", R.color.text_muted, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeDrawer();
                startActivity(new Intent(LauncherActivity.this, MainActivity.class));
            }
        }));
    }

    private TextView makeToolPill(String label, int colorRes, View.OnClickListener click) {
        TextView tv = new TextView(this);
        tv.setText(label);
        tv.setTextColor(getColor(colorRes));
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        tv.setBackgroundResource(R.drawable.bg_pill_filter);
        tv.setPadding(dp(12), dp(7), dp(12), dp(7));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMarginEnd(dp(8));
        tv.setLayoutParams(lp);
        tv.setOnClickListener(click);
        return tv;
    }

    private void openDrawer(final boolean focusSearch) {
        if (drawerOverlay.getVisibility() == View.VISIBLE) {
            if (focusSearch) focusSearchInput();
            return;
        }
        vibrateTick();
        drawerSearch.setText("");
        drawerSearchResultsScroll.setVisibility(View.GONE);
        drawerAppsGrid.setVisibility(View.VISIBLE);
        drawerOverlay.setVisibility(View.VISIBLE);
        drawerOverlay.setAlpha(0f);
        drawerOverlay.setTranslationY(dp(focusSearch ? -32 : 72));
        drawerOverlay.animate()
                .alpha(1f)
                .translationY(0f)
                .setDuration(200L)
                .setInterpolator(new DecelerateInterpolator(2.0f))
                .withEndAction(new Runnable() {
                    @Override
                    public void run() {
                        if (focusSearch) focusSearchInput();
                    }
                })
                .start();
    }

    private void focusSearchInput() {
        drawerSearch.requestFocus();
        InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null) {
            imm.showSoftInput(drawerSearch, InputMethodManager.SHOW_IMPLICIT);
        }
    }

    private void closeDrawer() {
        if (drawerOverlay.getVisibility() != View.VISIBLE) return;
        hideKeyboard(drawerSearch);
        drawerOverlay.animate()
                .alpha(0f)
                .translationY(dp(56))
                .setDuration(150L)
                .setInterpolator(new DecelerateInterpolator())
                .withEndAction(new Runnable() {
                    @Override
                    public void run() {
                        drawerOverlay.setVisibility(View.GONE);
                        drawerOverlay.setAlpha(1f);
                        drawerOverlay.setTranslationY(0f);
                    }
                })
                .start();
    }

    private void updateDateHeader() {
        dateView.setText(new SimpleDateFormat("EEE, MMM d", Locale.US).format(new Date()));
    }

    private void startPulseAnimation(View dot) {
        AlphaAnimation pulse = new AlphaAnimation(1.0f, 0.30f);
        pulse.setDuration(1500L);
        pulse.setRepeatMode(Animation.REVERSE);
        pulse.setRepeatCount(Animation.INFINITE);
        dot.startAnimation(pulse);
    }

    private void startLiveSync() {
        stopLiveSync();
        fetchOnceAsync();
        sseRunning.set(true);
        sseThread = new Thread(new Runnable() {
            @Override
            public void run() {
                while (sseRunning.get()) {
                    boolean ok = FleetClient.streamEventsOnce(LauncherActivity.this,
                            new FleetClient.SseListener() {
                                @Override
                                public void onSnapshot(final FleetModels.FleetSnapshot snapshot) {
                                    mainHandler.post(new Runnable() {
                                        @Override
                                        public void run() {
                                            sseConnected = true;
                                            currentSnapshot = snapshot;
                                            renderSnapshot(snapshot, false);
                                        }
                                    });
                                }
                            }, sseRunning);
                    if (!sseRunning.get()) break;
                    if (!ok) {
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                sseConnected = false;
                                updateWhisper(currentSnapshot);
                            }
                        });
                    }
                    try {
                        Thread.sleep(ok ? 1200L : 4000L);
                    } catch (InterruptedException ignored) {
                        break;
                    }
                }
            }
        }, "RexHomeSSE");
        sseThread.setDaemon(true);
        sseThread.start();
    }

    private void stopLiveSync() {
        sseRunning.set(false);
        Thread t = sseThread;
        sseThread = null;
        if (t != null) t.interrupt();
    }

    private void fetchOnceAsync() {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(LauncherActivity.this);
                if (snap != null) {
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            sseConnected = true;
                            currentSnapshot = snap;
                            renderSnapshot(snap, false);
                        }
                    });
                }
            }
        });
    }

    private void updateWhisper(FleetModels.FleetSnapshot snap) {
        if (snap == null) {
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.status_idle)));
            whisperView.setText("Connecting to Tailscale fleet…");
            whisperView.setTextColor(getColor(R.color.text_muted));
            return;
        }

        int blocked = snap.blockedCount();
        FleetModels.SessionInfo firstWorking = null;
        int workingCount = 0;
        for (FleetModels.SessionInfo s : snap.sessions) {
            if ("working".equalsIgnoreCase(s.status)) {
                if (firstWorking == null) firstWorking = s;
                workingCount++;
            }
        }

        if (blocked > 0) {
            FleetModels.SessionInfo top = snap.topBlockedOnly();
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.status_blocked)));
            whisperView.setTextColor(getColor(R.color.status_blocked));
            whisperView.setText(blocked == 1 && top != null
                    ? (top.cleanTitle() + " needs approval")
                    : (blocked + " sessions need approval"));
        } else if (workingCount > 0 && firstWorking != null) {
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.accent_blue)));
            whisperView.setTextColor(getColor(R.color.text_secondary));
            whisperView.setText(workingCount == 1
                    ? (firstWorking.cleanTitle() + " · working")
                    : (workingCount + " active · " + firstWorking.cleanTitle()));
        } else {
            int reachableHosts = 0;
            for (FleetModels.HostInfo h : snap.hosts) {
                if (h.reachable) reachableHosts++;
            }
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(
                    getColor(sseConnected ? R.color.status_ok : R.color.status_blocked)));
            whisperView.setTextColor(getColor(R.color.text_muted));
            whisperView.setText(reachableHosts + " hosts online · " + snap.sessions.size() + " sessions");
        }
    }

    private String computeFingerprint(FleetModels.FleetSnapshot snap) {
        StringBuilder sb = new StringBuilder();
        sb.append(sseConnected).append('|');
        for (FleetModels.KilnDecision d : snap.kilnDecisions) {
            sb.append(d.id).append(':').append(d.question).append(',');
        }
        sb.append('#');
        for (FleetModels.SessionInfo s : snap.sessions) {
            sb.append(s.uniqueKey()).append(':').append(s.status).append(':').append(s.displayTitle()).append(',');
        }
        return sb.toString();
    }

    private void renderSnapshot(FleetModels.FleetSnapshot snap, boolean force) {
        if (snap == null) {
            updateWhisper(null);
            return;
        }
        updateWhisper(snap);

        String fp = computeFingerprint(snap);
        if (!force && fp.equals(lastFingerprint)) {
            return;
        }
        lastFingerprint = fp;

        renderKilnBanner(snap);

        homeSessions.clear();
        homeSessions.addAll(snap.sessions);
        sessionGridAdapter.notifyDataSetChanged();
    }

    private void renderKilnBanner(FleetModels.FleetSnapshot snap) {
        kilnBanner.removeAllViews();
        if (snap.kilnDecisions.isEmpty()) {
            kilnBanner.setVisibility(View.GONE);
            return;
        }
        kilnBanner.setVisibility(View.VISIBLE);
        final FleetModels.KilnDecision d = snap.kilnDecisions.get(0);

        TextView q = new TextView(this);
        q.setText(d.question);
        q.setTextColor(getColor(R.color.text_primary));
        q.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
        q.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        kilnBanner.addView(q);

        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setPadding(0, dp(10), 0, 0);

        if (!d.options.isEmpty()) {
            int max = Math.min(3, d.options.size());
            for (int i = 0; i < max; i++) {
                final FleetModels.KilnOption opt = d.options.get(i);
                row.addView(makeActionPill(
                        opt.label,
                        i == 0 ? R.drawable.bg_pill_approve : R.drawable.bg_pill_ghost,
                        getColor(i == 0 ? R.color.status_ok : R.color.text_primary),
                        new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                answerKiln(d, opt.value);
                            }
                        }));
            }
        } else {
            row.addView(makeActionPill("Approve", R.drawable.bg_pill_approve,
                    getColor(R.color.status_ok), new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            answerKiln(d, "approve");
                        }
                    }));
            row.addView(makeActionPill("Reject", R.drawable.bg_pill_ghost,
                    getColor(R.color.status_error), new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            answerKiln(d, "reject");
                        }
                    }));
        }
        kilnBanner.addView(row);
    }

    private TextView makeActionPill(String label, int bgRes, int textColor, View.OnClickListener click) {
        TextView pill = new TextView(this);
        pill.setText(label);
        pill.setTextColor(textColor);
        pill.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        pill.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        pill.setBackgroundResource(bgRes);
        pill.setPadding(dp(12), dp(6), dp(12), dp(6));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMarginEnd(dp(8));
        pill.setLayoutParams(lp);
        pill.setOnClickListener(click);
        return pill;
    }

    private void showSessionShortcutMenu(final FleetModels.SessionInfo s) {
        final String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
        String[] choices = new String[] {
                "Open Window (" + s.cleanTitle() + ")",
                "Approve (send y)",
                "Beam to Desktop",
                "Open full PTY in Chompy",
                "Send Interrupt (^C)"
        };
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle(s.cleanTitle() + " · " + s.resolvedHostName(baseUrl))
                .setItems(choices, new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        switch (which) {
                            case 0:
                                SessionWindowActivity.launch(LauncherActivity.this, s, baseUrl);
                                break;
                            case 1:
                                approveSession(s);
                                break;
                            case 2:
                                beamSession(s);
                                break;
                            case 3:
                                ChompyLauncher.openSession(LauncherActivity.this, s);
                                break;
                            case 4:
                                interruptSession(s);
                                break;
                        }
                    }
                })
                .show();
    }

    private void approveSession(final FleetModels.SessionInfo s) {
        vibrateTick();
        showToast("Approved " + s.cleanTitle(), false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendApprove(LauncherActivity.this, s.host, s.id);
                if (!res.ok) {
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            showToast("Approve failed: " + res.message, true);
                        }
                    });
                } else {
                    fetchOnceAsync();
                }
            }
        });
    }

    private void beamSession(final FleetModels.SessionInfo s) {
        vibrateTick();
        showToast("Beamed " + s.cleanTitle() + " → desktop", false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.beamSession(LauncherActivity.this, s.host, s.id);
                if (!res.ok) {
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            showToast("Beam failed: " + res.message, true);
                        }
                    });
                }
            }
        });
    }

    private void interruptSession(final FleetModels.SessionInfo s) {
        vibrateTick();
        showToast("Sent ^C to " + s.cleanTitle(), false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetClient.sendInterrupt(LauncherActivity.this, s.host, s.id);
            }
        });
    }

    private void answerKiln(final FleetModels.KilnDecision d, final String answer) {
        vibrateTick();
        showToast("Answered Kiln: " + answer, false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.answerKiln(LauncherActivity.this, d.id, answer);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (!res.ok) showToast("Kiln error: " + res.message, true);
                        else fetchOnceAsync();
                    }
                });
            }
        });
    }

    private void renderSearchResults(final String query) {
        drawerSearchResults.removeAllViews();
        final String qLower = query.toLowerCase(Locale.US);
        final String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";

        // 1. Matching Rex Sessions (each opens its own window!)
        if (currentSnapshot != null) {
            boolean hdr = false;
            int cnt = 0;
            for (final FleetModels.SessionInfo s : currentSnapshot.sessions) {
                String hay = (s.cleanTitle() + " " + s.resolvedHostName(baseUrl) + " "
                        + s.hostSlug(baseUrl) + " " + s.status).toLowerCase(Locale.US);
                if (hay.contains(qLower)) {
                    if (!hdr) {
                        drawerSearchResults.addView(makeSectionLabel("REX SESSIONS"));
                        hdr = true;
                    }
                    Bitmap ico = SessionIconFactory.createIcon(this, s.cleanTitle(), s.hostSlug(baseUrl), s.status);
                    drawerSearchResults.addView(makeSearchRowBitmap(
                            s.cleanTitle(),
                            s.resolvedHostName(baseUrl) + " · " + s.status,
                            ico,
                            new View.OnClickListener() {
                                @Override
                                public void onClick(View v) {
                                    closeDrawer();
                                    SessionWindowActivity.launch(LauncherActivity.this, s, baseUrl);
                                }
                            }));
                    if (++cnt >= 6) break;
                }
            }
        }

        // 2. Matching Android Apps
        boolean appHdr = false;
        int appCnt = 0;
        for (final AppCatalog.AppEntry app : allApps) {
            if (app.matches(qLower)) {
                if (!appHdr) {
                    drawerSearchResults.addView(makeSectionLabel("APPS"));
                    appHdr = true;
                }
                drawerSearchResults.addView(makeSearchRowDrawable(
                        app.label,
                        app.packageName,
                        app.icon,
                        new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                closeDrawer();
                                app.launch(LauncherActivity.this);
                            }
                        }));
                if (++appCnt >= 8) break;
            }
        }

        // 3. Matching Live Ports
        if (currentSnapshot != null && !currentSnapshot.ports.isEmpty()) {
            boolean pHdr = false;
            int pCnt = 0;
            for (final FleetModels.PortEntry p : currentSnapshot.ports) {
                final String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
                if (url == null || url.isEmpty()) continue;
                String hay = (p.host + " " + p.port + " " + p.process + " " + url).toLowerCase(Locale.US);
                if (hay.contains(qLower)) {
                    if (!pHdr) {
                        drawerSearchResults.addView(makeSectionLabel("PORT MESH"));
                        pHdr = true;
                    }
                    drawerSearchResults.addView(makeSearchRowDrawable(
                            ":" + p.port + (p.process.isEmpty() ? "" : " · " + p.process),
                            url,
                            null,
                            new View.OnClickListener() {
                                @Override
                                public void onClick(View v) {
                                    closeDrawer();
                                    ChompyLauncher.openUrlInBrowser(LauncherActivity.this, url);
                                }
                            }));
                    if (++pCnt >= 4) break;
                }
            }
        }

        // 4. Direct Fleet Command
        drawerSearchResults.addView(makeSectionLabel("FLEET COMMAND"));
        drawerSearchResults.addView(makeSearchRowDrawable(
                "Run \"" + query + "\"",
                "Voice dispatch across Rex fleet",
                null,
                new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        dispatchVoiceCommand(query);
                    }
                }));
    }

    private void dispatchVoiceCommand(final String query) {
        closeDrawer();
        vibrateTick();
        showToast("Dispatching: " + query, false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.voiceDispatch(LauncherActivity.this, query);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        String summary = res.json != null
                                ? res.json.optString("summary", res.message)
                                : res.message;
                        showToast(res.ok ? summary : ("Dispatch: " + summary), !res.ok);
                        fetchOnceAsync();
                    }
                });
            }
        });
    }

    private void loadAppsAsync() {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final List<AppCatalog.AppEntry> loaded = AppCatalog.loadAll(LauncherActivity.this);
                final List<AppCatalog.AppEntry> dockApps = AppCatalog.pickDockApps(loaded, 4);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        allApps = loaded;
                        appGridAdapter.notifyDataSetChanged();
                        renderDock(dockApps);
                    }
                });
            }
        });
    }

    private void renderDock(List<AppCatalog.AppEntry> dockApps) {
        dockLayout.removeAllViews();
        for (final AppCatalog.AppEntry app : dockApps) {
            dockLayout.addView(makeDockAppItem(app.label, app.icon, new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    vibrateTick();
                    if (ChompyLauncher.PKG_CHOMPY.equals(app.packageName)
                            || ChompyLauncher.PKG_RHUBARB.equals(app.packageName)) {
                        FleetClient.disownAllAsync(LauncherActivity.this);
                    }
                    app.launch(LauncherActivity.this);
                }
            }));
        }
        dockLayout.addView(makeDockVectorItem("Apps", R.drawable.ic_apps, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                openDrawer(false);
            }
        }));
    }

    private View makeDockAppItem(String label, android.graphics.drawable.Drawable icon, View.OnClickListener click) {
        LinearLayout item = new LinearLayout(this);
        item.setOrientation(LinearLayout.VERTICAL);
        item.setGravity(Gravity.CENTER);
        item.setBackgroundResource(R.drawable.bg_row_ripple);
        item.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        item.setPadding(dp(4), dp(4), dp(4), dp(2));

        ImageView iv = new ImageView(this);
        iv.setLayoutParams(new LinearLayout.LayoutParams(dp(42), dp(42)));
        if (icon != null) iv.setImageDrawable(icon);
        item.addView(iv);

        TextView tv = new TextView(this);
        tv.setText(label);
        tv.setTextColor(getColor(R.color.text_secondary));
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        tv.setMaxLines(1);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        tv.setPadding(0, dp(4), 0, 0);
        item.addView(tv);

        item.setOnClickListener(click);
        return item;
    }

    private View makeDockVectorItem(String label, int iconRes, View.OnClickListener click) {
        LinearLayout item = new LinearLayout(this);
        item.setOrientation(LinearLayout.VERTICAL);
        item.setGravity(Gravity.CENTER);
        item.setBackgroundResource(R.drawable.bg_row_ripple);
        item.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        item.setPadding(dp(4), dp(4), dp(4), dp(2));

        FrameLayout circle = new FrameLayout(this);
        circle.setLayoutParams(new LinearLayout.LayoutParams(dp(42), dp(42)));
        circle.setBackgroundResource(R.drawable.bg_icon_circle);

        ImageView iv = new ImageView(this);
        FrameLayout.LayoutParams ilp = new FrameLayout.LayoutParams(dp(20), dp(20));
        ilp.gravity = Gravity.CENTER;
        iv.setLayoutParams(ilp);
        iv.setImageResource(iconRes);
        iv.setImageTintList(ColorStateList.valueOf(getColor(R.color.text_primary)));
        circle.addView(iv);
        item.addView(circle);

        TextView tv = new TextView(this);
        tv.setText(label);
        tv.setTextColor(getColor(R.color.text_secondary));
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        tv.setPadding(0, dp(4), 0, 0);
        item.addView(tv);

        item.setOnClickListener(click);
        return item;
    }

    private void showPortsDialog() {
        if (currentSnapshot == null || currentSnapshot.ports.isEmpty()) {
            showToast("No live dev ports", false);
            return;
        }
        final List<String> labels = new ArrayList<>();
        final List<String> urls = new ArrayList<>();
        for (FleetModels.PortEntry p : currentSnapshot.ports) {
            String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
            if (url == null || url.isEmpty()) continue;
            String slug = FleetModels.canonicalHostSlug(p.host, false, currentSnapshot.activeBaseUrl);
            String proc = (p.process != null && !p.process.isEmpty()) ? (" " + p.process) : "";
            labels.add(":" + p.port + proc + "  ·  " + (slug != null ? slug : p.host));
            urls.add(url);
        }
        if (labels.isEmpty()) {
            showToast("No live dev ports", false);
            return;
        }
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle("Live Port Mesh")
                .setItems(labels.toArray(new String[0]), new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        ChompyLauncher.openUrlInBrowser(LauncherActivity.this, urls.get(which));
                    }
                })
                .show();
    }

    private void showSpawnDialog() {
        final String[] agents = new String[] { "omp", "claude", "codex", "agy" };
        final String[] hosts = new String[] { "britton-desktop", "aspen3", "aspen1", "britton-air", "instantfill-vm" };

        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(20), dp(14), dp(20), dp(8));

        final EditText cwdInput = new EditText(this);
        cwdInput.setHint("Working directory (e.g. ~/git/onix-core)");
        cwdInput.setText("~/git/onix-core");
        cwdInput.setSingleLine(true);
        box.addView(cwdInput);

        final int[] chosenAgent = new int[] { 0 };
        final int[] chosenHost = new int[] { 0 };

        final TextView agentPick = new TextView(this);
        agentPick.setText("Agent: " + agents[0] + "  (tap to cycle)");
        agentPick.setPadding(0, dp(14), 0, dp(8));
        agentPick.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
        agentPick.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                chosenAgent[0] = (chosenAgent[0] + 1) % agents.length;
                agentPick.setText("Agent: " + agents[chosenAgent[0]] + "  (tap to cycle)");
            }
        });
        box.addView(agentPick);

        final TextView hostPick = new TextView(this);
        hostPick.setText("Host: " + hosts[0] + "  (tap to cycle)");
        hostPick.setPadding(0, dp(8), 0, dp(8));
        hostPick.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
        hostPick.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                chosenHost[0] = (chosenHost[0] + 1) % hosts.length;
                hostPick.setText("Host: " + hosts[chosenHost[0]] + "  (tap to cycle)");
            }
        });
        box.addView(hostPick);

        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle("New Rex Session")
                .setView(box)
                .setPositiveButton("Spawn", new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        final String agent = agents[chosenAgent[0]];
                        final String host = hosts[chosenHost[0]];
                        final String cwd = cwdInput.getText().toString().trim();
                        showToast("Spawning " + agent + " on " + host + "…", false);
                        FleetClient.runAsync(new Runnable() {
                            @Override
                            public void run() {
                                final FleetModels.ActionResult res = FleetClient.spawnSession(
                                        LauncherActivity.this, host, agent, cwd.isEmpty() ? "~" : cwd, "", "");
                                mainHandler.post(new Runnable() {
                                    @Override
                                    public void run() {
                                        showToast(res.ok ? "Spawned " + agent : ("Spawn failed: " + res.message), !res.ok);
                                        fetchOnceAsync();
                                    }
                                });
                            }
                        });
                    }
                })
                .setNegativeButton("Cancel", null)
                .show();
    }

    private void showClipboardMenu() {
        String[] choices = new String[] {
                "Pull Fleet Clipboard → Pixel",
                "Push Pixel Clipboard → Fleet",
                "Disown All Desktop Tiles"
        };
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle("Fleet Clipboard & Handoff")
                .setItems(choices, new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        if (which == 0) {
                            FleetClient.runAsync(new Runnable() {
                                @Override
                                public void run() {
                                    final FleetModels.ActionResult res = FleetClient.pullClipboard(LauncherActivity.this);
                                    mainHandler.post(new Runnable() {
                                        @Override
                                        public void run() {
                                            if (res.ok && res.json != null) {
                                                String text = res.json.optString("text", "");
                                                if (!text.isEmpty()) {
                                                    ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                                                    if (cm != null) cm.setPrimaryClip(ClipData.newPlainText("rex-fleet", text));
                                                    showToast("Pulled " + text.length() + " chars", false);
                                                } else {
                                                    showToast("Fleet clipboard is empty", false);
                                                }
                                            } else {
                                                showToast("Pull failed: " + res.message, true);
                                            }
                                        }
                                    });
                                }
                            });
                        } else if (which == 1) {
                            ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                            String clip = "";
                            if (cm != null && cm.hasPrimaryClip() && cm.getPrimaryClip() != null
                                    && cm.getPrimaryClip().getItemCount() > 0) {
                                CharSequence cs = cm.getPrimaryClip().getItemAt(0).coerceToText(LauncherActivity.this);
                                if (cs != null) clip = cs.toString();
                            }
                            if (clip.isEmpty()) {
                                showToast("Pixel clipboard is empty", true);
                                return;
                            }
                            final String payload = clip;
                            FleetClient.runAsync(new Runnable() {
                                @Override
                                public void run() {
                                    final FleetModels.ActionResult res = FleetClient.pushClipboard(LauncherActivity.this, payload);
                                    mainHandler.post(new Runnable() {
                                        @Override
                                        public void run() {
                                            showToast(res.ok ? ("Pushed " + payload.length() + " chars")
                                                    : ("Push failed: " + res.message), !res.ok);
                                        }
                                    });
                                }
                            });
                        } else {
                            FleetClient.disownAllAsync(LauncherActivity.this);
                            showToast("Disowned desktop tiles", false);
                        }
                    }
                })
                .show();
    }

    private TextView makeSectionLabel(String text) {
        TextView tv = new TextView(this);
        tv.setText(text);
        tv.setTextColor(getColor(R.color.text_muted));
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        tv.setLetterSpacing(0.08f);
        tv.setPadding(dp(4), dp(12), dp(4), dp(6));
        return tv;
    }

    private View makeSearchRowBitmap(String title, String subtitle, Bitmap icon, View.OnClickListener click) {
        ImageView iv = new ImageView(this);
        LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(36), dp(36));
        ilp.setMarginEnd(dp(12));
        iv.setLayoutParams(ilp);
        iv.setImageBitmap(icon);
        return buildSearchRow(title, subtitle, iv, click);
    }

    private View makeSearchRowDrawable(String title, String subtitle,
                                       android.graphics.drawable.Drawable icon, View.OnClickListener click) {
        ImageView iv = null;
        if (icon != null) {
            iv = new ImageView(this);
            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(34), dp(34));
            ilp.setMarginEnd(dp(12));
            iv.setLayoutParams(ilp);
            iv.setImageDrawable(icon);
        }
        return buildSearchRow(title, subtitle, iv, click);
    }

    private View buildSearchRow(String title, String subtitle, View leading, View.OnClickListener click) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setBackgroundResource(R.drawable.bg_session_group);
        row.setPadding(dp(12), dp(10), dp(12), dp(10));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(6);
        row.setLayoutParams(lp);

        if (leading != null) {
            row.addView(leading);
        }

        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));

        TextView t = new TextView(this);
        t.setText(title);
        t.setTextColor(getColor(R.color.text_primary));
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
        t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        t.setMaxLines(1);
        t.setEllipsize(TextUtils.TruncateAt.END);
        col.addView(t);

        if (subtitle != null && !subtitle.isEmpty()) {
            TextView sub = new TextView(this);
            sub.setText(subtitle);
            sub.setTextColor(getColor(R.color.text_muted));
            sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
            sub.setMaxLines(1);
            sub.setEllipsize(TextUtils.TruncateAt.END);
            col.addView(sub);
        }

        row.addView(col);
        row.setOnClickListener(click);
        return row;
    }

    private void showToast(String msg, boolean err) {
        toastView.animate().cancel();
        toastView.setAlpha(1f);
        toastView.setText(msg);
        toastView.setTextColor(getColor(err ? R.color.status_error : R.color.accent_blue));
        toastView.setVisibility(View.VISIBLE);
        mainHandler.removeCallbacks(clearToastRunnable);
        mainHandler.postDelayed(clearToastRunnable, 2600L);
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

    private void hideKeyboard(View v) {
        InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null) imm.hideSoftInputFromWindow(v.getWindowToken(), 0);
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    /**
     * Renders every Rex session as a first-class Android squircle App Icon on the Home grid,
     * plus a subtle "+ New" icon at the end to spawn a fresh session effortlessly.
     */
    private final class SessionGridAdapter extends BaseAdapter {
        @Override
        public int getCount() {
            return homeSessions.size() + 1;
        }

        @Override
        public Object getItem(int position) {
            return position < homeSessions.size() ? homeSessions.get(position) : null;
        }

        @Override
        public long getItemId(int position) {
            return position;
        }

        @Override
        public View getView(int position, View convertView, ViewGroup parent) {
            LinearLayout cell = new LinearLayout(LauncherActivity.this);
            cell.setOrientation(LinearLayout.VERTICAL);
            cell.setGravity(Gravity.CENTER_HORIZONTAL);
            cell.setBackgroundResource(R.drawable.bg_row_ripple);
            cell.setPadding(dp(4), dp(6), dp(4), dp(6));

            if (position == homeSessions.size()) {
                // Final icon: subtle "+ New" glass squircle
                FrameLayout sq = new FrameLayout(LauncherActivity.this);
                sq.setLayoutParams(new LinearLayout.LayoutParams(dp(58), dp(58)));
                sq.setBackgroundResource(R.drawable.bg_session_group);

                ImageView plus = new ImageView(LauncherActivity.this);
                FrameLayout.LayoutParams plp = new FrameLayout.LayoutParams(dp(24), dp(24));
                plp.gravity = Gravity.CENTER;
                plus.setLayoutParams(plp);
                plus.setImageResource(R.drawable.ic_plus);
                plus.setImageTintList(ColorStateList.valueOf(getColor(R.color.text_muted)));
                sq.addView(plus);
                cell.addView(sq);

                TextView lbl = makeIconLabel("New");
                lbl.setTextColor(getColor(R.color.text_muted));
                cell.addView(lbl);

                cell.setOnClickListener(new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        vibrateTick();
                        showSpawnDialog();
                    }
                });
                return cell;
            }

            final FleetModels.SessionInfo s = homeSessions.get(position);
            final String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
            String clean = s.cleanTitle();
            String slug = s.hostSlug(baseUrl);

            ImageView iv = new ImageView(LauncherActivity.this);
            iv.setLayoutParams(new LinearLayout.LayoutParams(dp(62), dp(62)));
            iv.setImageBitmap(SessionIconFactory.createIcon(LauncherActivity.this, clean, slug, s.status));
            cell.addView(iv);

            TextView lbl = makeIconLabel(clean);
            cell.addView(lbl);

            cell.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    vibrateTick();
                    SessionWindowActivity.launch(LauncherActivity.this, s, baseUrl);
                }
            });

            cell.setOnLongClickListener(new View.OnLongClickListener() {
                @Override
                public boolean onLongClick(View v) {
                    vibrateTick();
                    showSessionShortcutMenu(s);
                    return true;
                }
            });

            return cell;
        }

        private TextView makeIconLabel(String text) {
            TextView tv = new TextView(LauncherActivity.this);
            tv.setText(text);
            tv.setTextColor(getColor(R.color.text_primary));
            tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
            tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            tv.setGravity(Gravity.CENTER);
            tv.setMaxLines(1);
            tv.setEllipsize(TextUtils.TruncateAt.END);
            tv.setShadowLayer(4f, 0f, 1.5f, 0xCC000000);
            tv.setPadding(dp(2), dp(6), dp(2), 0);
            return tv;
        }
    }

    private final class AppGridAdapter extends BaseAdapter {
        @Override
        public int getCount() {
            return allApps.size();
        }

        @Override
        public Object getItem(int position) {
            return allApps.get(position);
        }

        @Override
        public long getItemId(int position) {
            return position;
        }

        @Override
        public View getView(int position, View convertView, ViewGroup parent) {
            final AppCatalog.AppEntry app = allApps.get(position);
            LinearLayout cell;
            ImageView iv;
            TextView tv;
            if (convertView instanceof LinearLayout && convertView.getTag() instanceof View[]) {
                cell = (LinearLayout) convertView;
                View[] h = (View[]) convertView.getTag();
                iv = (ImageView) h[0];
                tv = (TextView) h[1];
            } else {
                cell = new LinearLayout(LauncherActivity.this);
                cell.setOrientation(LinearLayout.VERTICAL);
                cell.setGravity(Gravity.CENTER_HORIZONTAL);
                cell.setBackgroundResource(R.drawable.bg_row_ripple);
                cell.setPadding(dp(4), dp(6), dp(4), dp(6));

                iv = new ImageView(LauncherActivity.this);
                iv.setLayoutParams(new LinearLayout.LayoutParams(dp(48), dp(48)));
                cell.addView(iv);

                tv = new TextView(LauncherActivity.this);
                tv.setTextColor(getColor(R.color.text_secondary));
                tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f);
                tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
                tv.setGravity(Gravity.CENTER);
                tv.setMaxLines(1);
                tv.setEllipsize(TextUtils.TruncateAt.END);
                tv.setPadding(0, dp(6), 0, 0);
                cell.addView(tv);

                cell.setTag(new View[] { iv, tv });
            }

            iv.setImageDrawable(app.icon);
            tv.setText(app.label);
            cell.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    vibrateTick();
                    closeDrawer();
                    if (ChompyLauncher.PKG_CHOMPY.equals(app.packageName)
                            || ChompyLauncher.PKG_RHUBARB.equals(app.packageName)) {
                        FleetClient.disownAllAsync(LauncherActivity.this);
                    }
                    app.launch(LauncherActivity.this);
                }
            });
            return cell;
        }
    }
}
