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
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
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
import android.transition.AutoTransition;
import android.transition.TransitionManager;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.animation.AlphaAnimation;
import android.view.animation.Animation;
import android.view.animation.DecelerateInterpolator;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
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
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Pure OLED, Wallpaper-Aware, Fold-Aware Android HOME Launcher built around the Rex + Kiln fleet.
 *
 * Design principles:
 * - Editorial restraint: crisp sans-serif hierarchy paired with monospace telemetry.
 * - Zero button-wall clutter: tiered spotlight cards for blocked/working sessions, whisper-clean
 *   grouped rows for ready/idle sessions, rich haptic swipe gestures (right Approve, left Beam).
 * - Pixel 9 Pro Fold native: 1-thumb cover-screen flow; 46/54 hinge-split dual-pane stage when
 *   unfolded (>=580dp) with live Terminal Peek, Quick Reply, and Port Mesh WebView Preview.
 * - Floating translucent pill dock with swipe-up A-Z App Drawer and universal fuzzy search.
 */
public final class LauncherActivity extends Activity {
    private static final int UNFOLDED_DP_THRESHOLD = 580;
    private static final int DEFAULT_VISIBLE_IDLE = 5;
    private static final long PEEK_REFRESH_MS = 3500L;
    private static final long DATE_TICK_MS = 30000L;
    private static final String[] CANONICAL_HOSTS = new String[] { "bd", "a3", "a1", "a2", "air", "if" };

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final AtomicBoolean sseRunning = new AtomicBoolean(false);
    private Thread sseThread;

    // Header & Search
    private LinearLayout rootLayout;
    private TextView dateView;
    private View liveDotView;
    private TextView telemetryView;
    private EditText searchInput;
    private ImageButton searchClearBtn;
    private LinearLayout hostPillsContainer;
    private TextView toastView;

    // Feed Pane
    private ScrollView leftScroll;
    private LinearLayout feedContainer;
    private LinearLayout kilnSection;
    private TextView kilnHeader;
    private LinearLayout kilnList;
    private LinearLayout spotlightList;
    private LinearLayout groupHeaderRow;
    private TextView sessionsHeader;
    private LinearLayout sessionsGroup;
    private TextView idleToggleBtn;
    private LinearLayout portsSection;
    private LinearLayout portsRow;

    // Right Stage Pane
    private LinearLayout rightStage;
    private ImageButton stageBackBtn;
    private TextView stageTabTerm;
    private TextView stageTabPreview;
    private LinearLayout stagePaneTerm;
    private LinearLayout stagePanePreview;
    private TextView stageSessionTitle;
    private TextView stageSessionPwd;
    private ScrollView stagePeekScroll;
    private TextView stagePeekOutput;
    private EditText stageReplyInput;
    private TextView stagePreviewUrl;
    private WebView stageWebView;

    // Overlays & Floating Dock
    private ScrollView searchOverlay;
    private LinearLayout searchResults;
    private LinearLayout appsOverlay;
    private EditText appsFilterInput;
    private GridView appsGrid;
    private LinearLayout dockLayout;

    // Live State
    private FleetModels.FleetSnapshot currentSnapshot;
    private FleetModels.SessionInfo selectedSession;
    private String selectedHostSlug = null; // null = All
    private boolean showAllIdle = false;
    private boolean sseConnected = false;
    private boolean isSwiping = false;
    private String lastFeedFingerprint = "";
    private String currentPreviewUrl = "";
    private boolean previewTabActive = false;
    private boolean mobileStageOpen = false;
    private boolean isUnfolded = false;
    private int touchSlop;

    // Apps Catalog
    private List<AppCatalog.AppEntry> allApps = new ArrayList<>();
    private List<AppCatalog.AppEntry> filteredApps = new ArrayList<>();
    private AppGridAdapter appsAdapter;

    private final Runnable dateTicker = new Runnable() {
        @Override
        public void run() {
            updateDateHeader();
            mainHandler.postDelayed(this, DATE_TICK_MS);
        }
    };

    private final Runnable peekTicker = new Runnable() {
        @Override
        public void run() {
            if (!previewTabActive && selectedSession != null && rightStage.getVisibility() == View.VISIBLE) {
                refreshSelectedPeek(false);
            }
            mainHandler.postDelayed(this, PEEK_REFRESH_MS);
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
        touchSlop = ViewConfiguration.get(this).getScaledTouchSlop();

        bindViews();
        applyEdgeToEdgeInsets();
        configureWebView();
        wireControls();
        startPulseAnimation(liveDotView);

        // Keep background notifications / tile / widget synced seamlessly.
        FleetMonitorService.start(this);

        // Frame-0 cached render for instant wake.
        FleetModels.FleetSnapshot cached = FleetClient.getCachedSnapshot(this);
        if (cached != null) {
            currentSnapshot = cached;
            renderSnapshot(cached, true);
        } else {
            renderEmptyState();
        }

        applyFoldLayout(getResources().getConfiguration());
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
        mainHandler.removeCallbacks(peekTicker);
        mainHandler.postDelayed(peekTicker, PEEK_REFRESH_MS);
        applyFoldLayout(getResources().getConfiguration());
        startLiveSync();
        loadAppsAsync();
    }

    @Override
    protected void onPause() {
        super.onPause();
        mainHandler.removeCallbacks(dateTicker);
        mainHandler.removeCallbacks(peekTicker);
        stopLiveSync();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        // Pressing HOME smoothly dismisses drawers/overlays back to the Fleet canvas.
        if (appsOverlay.getVisibility() == View.VISIBLE) {
            closeAppsDrawer();
        }
        if (searchOverlay.getVisibility() == View.VISIBLE || searchInput.getText().length() > 0) {
            searchInput.setText("");
            hideKeyboard(searchInput);
        }
        if (!isUnfolded && mobileStageOpen) {
            mobileStageOpen = false;
            applyFoldLayout(getResources().getConfiguration());
        }
    }

    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        applyFoldLayout(newConfig);
        if (appsGrid != null) {
            appsGrid.setNumColumns(isUnfolded ? 6 : 4);
        }
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        handleBackAction();
    }

    private void handleBackAction() {
        if (appsOverlay.getVisibility() == View.VISIBLE) {
            closeAppsDrawer();
            return;
        }
        if (searchOverlay.getVisibility() == View.VISIBLE || searchInput.getText().length() > 0) {
            searchInput.setText("");
            hideKeyboard(searchInput);
            return;
        }
        if (!isUnfolded && mobileStageOpen) {
            mobileStageOpen = false;
            applyFoldLayout(getResources().getConfiguration());
            return;
        }
        if (selectedHostSlug != null) {
            selectedHostSlug = null;
            if (currentSnapshot != null) {
                animateFeedChange();
                renderSnapshot(currentSnapshot, true);
            }
        }
        // Launcher never finishes on Back.
    }

    private void bindViews() {
        rootLayout = findViewById(R.id.launcher_root);
        dateView = findViewById(R.id.launcher_date);
        liveDotView = findViewById(R.id.launcher_live_dot);
        telemetryView = findViewById(R.id.launcher_telemetry);
        searchInput = findViewById(R.id.launcher_search);
        searchClearBtn = findViewById(R.id.launcher_search_clear);
        hostPillsContainer = findViewById(R.id.launcher_host_pills);
        toastView = findViewById(R.id.launcher_toast);

        leftScroll = findViewById(R.id.launcher_left_scroll);
        feedContainer = findViewById(R.id.launcher_feed_container);
        kilnSection = findViewById(R.id.launcher_kiln_section);
        kilnHeader = findViewById(R.id.launcher_kiln_header);
        kilnList = findViewById(R.id.launcher_kiln_list);
        spotlightList = findViewById(R.id.launcher_spotlight_list);
        groupHeaderRow = findViewById(R.id.launcher_group_header_row);
        sessionsHeader = findViewById(R.id.launcher_sessions_header);
        sessionsGroup = findViewById(R.id.launcher_sessions_group);
        idleToggleBtn = findViewById(R.id.launcher_idle_toggle);
        portsSection = findViewById(R.id.launcher_ports_section);
        portsRow = findViewById(R.id.launcher_ports_row);

        rightStage = findViewById(R.id.launcher_right_stage);
        stageBackBtn = findViewById(R.id.stage_btn_back);
        stageTabTerm = findViewById(R.id.stage_tab_term);
        stageTabPreview = findViewById(R.id.stage_tab_preview);
        stagePaneTerm = findViewById(R.id.stage_pane_term);
        stagePanePreview = findViewById(R.id.stage_pane_preview);
        stageSessionTitle = findViewById(R.id.stage_session_title);
        stageSessionPwd = findViewById(R.id.stage_session_pwd);
        stagePeekScroll = findViewById(R.id.stage_peek_scroll);
        stagePeekOutput = findViewById(R.id.stage_peek_output);
        stageReplyInput = findViewById(R.id.stage_reply_input);
        stagePreviewUrl = findViewById(R.id.stage_preview_url);
        stageWebView = findViewById(R.id.stage_webview);

        searchOverlay = findViewById(R.id.launcher_search_overlay);
        searchResults = findViewById(R.id.launcher_search_results);
        appsOverlay = findViewById(R.id.launcher_apps_overlay);
        appsFilterInput = findViewById(R.id.launcher_apps_filter);
        appsGrid = findViewById(R.id.launcher_apps_grid);
        dockLayout = findViewById(R.id.launcher_dock);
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

    private void configureWebView() {
        WebSettings ws = stageWebView.getSettings();
        ws.setJavaScriptEnabled(true);
        ws.setDomStorageEnabled(true);
        ws.setLoadWithOverviewMode(true);
        ws.setUseWideViewPort(true);
        stageWebView.setWebViewClient(new WebViewClient());
    }

    private void wireControls() {
        // Tap header title/pulse row for tactile immediate fleet refresh
        findViewById(R.id.launcher_title_cluster).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                showToast("Syncing fleet…", false);
                fetchOnceAsync();
            }
        });

        findViewById(R.id.launcher_btn_voice).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                startActivity(new Intent(LauncherActivity.this, AssistActivity.class));
            }
        });

        findViewById(R.id.launcher_btn_spawn).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                showSpawnDialog();
            }
        });

        findViewById(R.id.launcher_btn_clip).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                showClipboardMenu();
            }
        });

        findViewById(R.id.launcher_btn_settings).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                startActivity(new Intent(LauncherActivity.this, MainActivity.class));
            }
        });

        idleToggleBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                showAllIdle = !showAllIdle;
                animateFeedChange();
                if (currentSnapshot != null) {
                    renderSnapshot(currentSnapshot, true);
                }
            }
        });

        // Universal Search Bar
        searchClearBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                searchInput.setText("");
                hideKeyboard(searchInput);
            }
        });

        searchInput.addTextChangedListener(new TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
            @Override
            public void onTextChanged(CharSequence s, int start, int before, int count) {}
            @Override
            public void afterTextChanged(Editable s) {
                String q = s.toString().trim();
                searchClearBtn.setVisibility(q.isEmpty() ? View.GONE : View.VISIBLE);
                if (q.isEmpty()) {
                    searchOverlay.setVisibility(View.GONE);
                } else {
                    if (appsOverlay.getVisibility() == View.VISIBLE) {
                        appsOverlay.setVisibility(View.GONE);
                    }
                    searchOverlay.setVisibility(View.VISIBLE);
                    renderSearchResults(q);
                }
            }
        });

        searchInput.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_GO || actionId == EditorInfo.IME_ACTION_SEARCH
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    String q = searchInput.getText().toString().trim();
                    if (!q.isEmpty()) {
                        dispatchVoiceOrTopSearch(q);
                    }
                    return true;
                }
                return false;
            }
        });

        // App Drawer controls + filter + swipe-down handle to dismiss
        findViewById(R.id.launcher_apps_close).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeAppsDrawer();
            }
        });

        View handle = findViewById(R.id.launcher_apps_handle);
        handle.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeAppsDrawer();
            }
        });

        appsFilterInput.addTextChangedListener(new TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
            @Override
            public void onTextChanged(CharSequence s, int start, int before, int count) {}
            @Override
            public void afterTextChanged(Editable s) {
                filterAppDrawer(s.toString().trim());
            }
        });

        // Swipe up anywhere on the Floating Dock to slide open the App Drawer
        dockLayout.setOnTouchListener(new View.OnTouchListener() {
            private float downY;
            @Override
            public boolean onTouch(View v, MotionEvent event) {
                switch (event.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        downY = event.getRawY();
                        return false;
                    case MotionEvent.ACTION_UP:
                        if (downY - event.getRawY() > dp(36)) {
                            openAppsDrawer();
                            return true;
                        }
                        return false;
                    default:
                        return false;
                }
            }
        });

        // Stage controls
        stageBackBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                mobileStageOpen = false;
                applyFoldLayout(getResources().getConfiguration());
            }
        });

        stageTabTerm.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                setStageTab(false);
            }
        });

        stageTabPreview.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                setStageTab(true);
            }
        });

        findViewById(R.id.stage_btn_chompy).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (selectedSession != null) {
                    ChompyLauncher.openSession(LauncherActivity.this, selectedSession);
                } else {
                    ChompyLauncher.openPackage(LauncherActivity.this, ChompyLauncher.PKG_CHOMPY);
                }
            }
        });

        findViewById(R.id.stage_btn_approve).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (selectedSession != null) {
                    approveSession(selectedSession);
                }
            }
        });

        findViewById(R.id.stage_btn_beam).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (selectedSession != null) {
                    beamSession(selectedSession);
                }
            }
        });

        findViewById(R.id.stage_btn_ctrlc).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (selectedSession != null) {
                    interruptSession(selectedSession);
                }
            }
        });

        findViewById(R.id.stage_btn_refresh_peek).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                refreshSelectedPeek(true);
            }
        });

        findViewById(R.id.stage_btn_send).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                sendQuickReply();
            }
        });

        stageReplyInput.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_SEND
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    sendQuickReply();
                    return true;
                }
                return false;
            }
        });

        findViewById(R.id.stage_preview_external).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (!currentPreviewUrl.isEmpty()) {
                    ChompyLauncher.openUrlInBrowser(LauncherActivity.this, currentPreviewUrl);
                }
            }
        });
    }

    private void openAppsDrawer() {
        if (appsOverlay.getVisibility() == View.VISIBLE) return;
        vibrateTick();
        searchOverlay.setVisibility(View.GONE);
        appsFilterInput.setText("");
        filterAppDrawer("");
        appsOverlay.setVisibility(View.VISIBLE);
        appsOverlay.setAlpha(0f);
        appsOverlay.setTranslationY(dp(64));
        appsOverlay.animate()
                .alpha(1f)
                .translationY(0f)
                .setDuration(210L)
                .setInterpolator(new DecelerateInterpolator(2.0f))
                .start();
    }

    private void closeAppsDrawer() {
        if (appsOverlay.getVisibility() != View.VISIBLE) return;
        hideKeyboard(appsFilterInput);
        appsOverlay.animate()
                .alpha(0f)
                .translationY(dp(48))
                .setDuration(150L)
                .setInterpolator(new DecelerateInterpolator())
                .withEndAction(new Runnable() {
                    @Override
                    public void run() {
                        appsOverlay.setVisibility(View.GONE);
                        appsOverlay.setAlpha(1f);
                        appsOverlay.setTranslationY(0f);
                    }
                })
                .start();
    }

    private void filterAppDrawer(String query) {
        String q = query.toLowerCase(Locale.US);
        List<AppCatalog.AppEntry> next = new ArrayList<>();
        for (AppCatalog.AppEntry app : allApps) {
            if (q.isEmpty() || app.matches(q)) {
                next.add(app);
            }
        }
        filteredApps = next;
        if (appsAdapter != null) {
            appsAdapter.notifyDataSetChanged();
        }
    }

    private void applyFoldLayout(Configuration cfg) {
        int sw = cfg != null ? cfg.screenWidthDp : getResources().getConfiguration().screenWidthDp;
        isUnfolded = sw >= UNFOLDED_DP_THRESHOLD;

        if (isUnfolded) {
            leftScroll.setVisibility(View.VISIBLE);
            leftScroll.setPadding(dp(16), 0, dp(8), dp(12));
            rightStage.setVisibility(View.VISIBLE);
            stageBackBtn.setVisibility(View.GONE);
            if (selectedSession == null && currentSnapshot != null && !currentSnapshot.sessions.isEmpty()) {
                selectSessionForStage(currentSnapshot.sessions.get(0), false);
            }
        } else {
            leftScroll.setPadding(dp(16), 0, dp(16), dp(12));
            if (mobileStageOpen) {
                leftScroll.setVisibility(View.GONE);
                rightStage.setVisibility(View.VISIBLE);
                stageBackBtn.setVisibility(View.VISIBLE);
            } else {
                leftScroll.setVisibility(View.VISIBLE);
                rightStage.setVisibility(View.GONE);
                stageBackBtn.setVisibility(View.GONE);
            }
        }
    }

    private void setStageTab(boolean preview) {
        previewTabActive = preview;
        stagePaneTerm.setVisibility(preview ? View.GONE : View.VISIBLE);
        stagePanePreview.setVisibility(preview ? View.VISIBLE : View.GONE);

        stageTabTerm.setBackgroundResource(preview ? R.drawable.bg_pill_filter : R.drawable.bg_pill_filter_active);
        stageTabTerm.setTextColor(getColor(preview ? R.color.text_muted : R.color.accent_blue));

        stageTabPreview.setBackgroundResource(preview ? R.drawable.bg_pill_filter_active : R.drawable.bg_pill_filter);
        stageTabPreview.setTextColor(getColor(preview ? R.color.accent_blue : R.color.text_muted));
    }

    private void updateDateHeader() {
        dateView.setText(new SimpleDateFormat("EEE, MMM d", Locale.US).format(new Date()));
    }

    private void startPulseAnimation(View dot) {
        AlphaAnimation pulse = new AlphaAnimation(1.0f, 0.30f);
        pulse.setDuration(1400L);
        pulse.setRepeatMode(Animation.REVERSE);
        pulse.setRepeatCount(Animation.INFINITE);
        dot.startAnimation(pulse);
    }

    private void animateFeedChange() {
        AutoTransition tr = new AutoTransition();
        tr.setDuration(170L);
        tr.setInterpolator(new DecelerateInterpolator());
        TransitionManager.beginDelayedTransition(feedContainer, tr);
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
                                            if (!isSwiping) {
                                                renderSnapshot(snapshot, false);
                                            }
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
                                updateHeaderTelemetry(currentSnapshot);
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
        }, "RexLauncherSSE");
        sseThread.setDaemon(true);
        sseThread.start();
    }

    private void stopLiveSync() {
        sseRunning.set(false);
        Thread t = sseThread;
        sseThread = null;
        if (t != null) {
            t.interrupt();
        }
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
                            if (!isSwiping) {
                                renderSnapshot(snap, false);
                            }
                        }
                    });
                }
            }
        });
    }

    private void updateHeaderTelemetry(FleetModels.FleetSnapshot snap) {
        if (snap == null) {
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.status_idle)));
            telemetryView.setText("Connecting to Tailscale fleet…");
            telemetryView.setTextColor(getColor(R.color.text_muted));
            return;
        }
        int blocked = snap.blockedCount();
        int working = 0;
        for (FleetModels.SessionInfo s : snap.sessions) {
            if ("working".equalsIgnoreCase(s.status)) working++;
        }
        int kiln = snap.kilnDecisions.size();

        int dotColor;
        if (!sseConnected) {
            dotColor = getColor(R.color.status_blocked);
        } else if (blocked > 0 || kiln > 0) {
            dotColor = getColor(R.color.status_blocked);
        } else if (working > 0) {
            dotColor = getColor(R.color.accent_blue);
        } else {
            dotColor = getColor(R.color.status_ok);
        }
        liveDotView.setBackgroundTintList(ColorStateList.valueOf(dotColor));

        StringBuilder sb = new StringBuilder();
        if (blocked > 0) {
            sb.append(blocked).append(" attention");
        }
        if (working > 0) {
            if (sb.length() > 0) sb.append(" · ");
            sb.append(working).append(" working");
        }
        if (sb.length() > 0) sb.append(" · ");
        sb.append(snap.sessions.size()).append(snap.sessions.size() == 1 ? " session" : " sessions");
        if (kiln > 0) {
            sb.append(" · ").append(kiln).append(" kiln");
        } else if (snap.kilnClaimsCount > 0) {
            sb.append(" · ").append(snap.kilnClaimsCount).append(" claims");
        }
        if (!sseConnected) {
            sb.append(" · cached");
        }

        telemetryView.setText(sb.toString());
        telemetryView.setTextColor(getColor(blocked > 0 || kiln > 0
                ? R.color.status_blocked
                : R.color.text_secondary));
    }

    private void renderEmptyState() {
        updateHeaderTelemetry(null);
        spotlightList.removeAllViews();
        sessionsGroup.removeAllViews();
        groupHeaderRow.setVisibility(View.GONE);
        idleToggleBtn.setVisibility(View.GONE);
        TextView empty = new TextView(this);
        empty.setText("Connecting to Port Mesh…\nMake sure Tailscale is connected.");
        empty.setTextColor(getColor(R.color.text_muted));
        empty.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f);
        empty.setGravity(Gravity.CENTER);
        empty.setPadding(dp(20), dp(36), dp(20), dp(36));
        sessionsGroup.addView(empty);
    }

    private String computeFingerprint(FleetModels.FleetSnapshot snap) {
        StringBuilder sb = new StringBuilder();
        sb.append(sseConnected).append('|')
                .append(selectedHostSlug).append('|')
                .append(showAllIdle).append('|')
                .append(selectedSession != null ? selectedSession.uniqueKey() : "").append('|')
                .append(snap.kilnClaimsCount).append('|');
        for (FleetModels.HostInfo h : snap.hosts) {
            sb.append(h.name).append(':').append(h.reachable).append(':').append(h.sessionCount).append(',');
        }
        sb.append('#');
        for (FleetModels.KilnDecision d : snap.kilnDecisions) {
            sb.append(d.id).append(':').append(d.question).append(',');
        }
        sb.append('#');
        for (FleetModels.SessionInfo s : snap.sessions) {
            sb.append(s.uniqueKey()).append(':').append(s.status).append(':')
                    .append(s.displayTitle()).append(':').append(s.attentionMessage).append(',');
        }
        sb.append('#');
        for (FleetModels.PortEntry p : snap.ports) {
            sb.append(p.host).append(':').append(p.port).append(',');
        }
        return sb.toString();
    }

    private void renderSnapshot(FleetModels.FleetSnapshot snap, boolean force) {
        if (snap == null) {
            renderEmptyState();
            return;
        }

        updateHeaderTelemetry(snap);

        String fp = computeFingerprint(snap);
        if (!force && fp.equals(lastFeedFingerprint)) {
            return;
        }
        lastFeedFingerprint = fp;

        renderHostFilterPills(snap);
        renderKilnDecisions(snap);
        renderTieredSessions(snap);
        renderPorts(snap);

        if (isUnfolded && selectedSession == null && !snap.sessions.isEmpty()) {
            selectSessionForStage(snap.sessions.get(0), false);
        } else if (selectedSession != null) {
            for (FleetModels.SessionInfo s : snap.sessions) {
                if (s.uniqueKey().equals(selectedSession.uniqueKey())) {
                    selectedSession = s;
                    updateStageHeader(s);
                    break;
                }
            }
        }
    }

    private void renderHostFilterPills(FleetModels.FleetSnapshot snap) {
        Map<String, Boolean> upBySlug = new HashMap<>();
        Map<String, Integer> countBySlug = new HashMap<>();
        Map<String, Integer> attnBySlug = new HashMap<>();

        for (FleetModels.HostInfo h : snap.hosts) {
            String slug = FleetModels.canonicalHostSlug(h.name, h.local, snap.activeBaseUrl);
            if (slug != null) {
                upBySlug.put(slug, Boolean.TRUE.equals(upBySlug.get(slug)) || h.reachable);
            }
        }
        for (FleetModels.SessionInfo s : snap.sessions) {
            String slug = s.hostSlug(snap.activeBaseUrl);
            countBySlug.put(slug, (countBySlug.containsKey(slug) ? countBySlug.get(slug) : 0) + 1);
            if (s.needsAttention()) {
                attnBySlug.put(slug, (attnBySlug.containsKey(slug) ? attnBySlug.get(slug) : 0) + 1);
            }
        }

        hostPillsContainer.removeAllViews();

        // "All" pill
        hostPillsContainer.addView(makeFilterPill(
                null,
                "All",
                snap.sessions.size(),
                true,
                snap.blockedCount() > 0,
                selectedHostSlug == null));

        for (String slug : CANONICAL_HOSTS) {
            boolean up = Boolean.TRUE.equals(upBySlug.get(slug));
            int count = countBySlug.containsKey(slug) ? countBySlug.get(slug) : 0;
            boolean attn = attnBySlug.containsKey(slug) && attnBySlug.get(slug) > 0;
            hostPillsContainer.addView(makeFilterPill(
                    slug,
                    slug,
                    count,
                    up || count > 0,
                    attn,
                    slug.equals(selectedHostSlug)));
        }
    }

    private View makeFilterPill(final String slug, String label, int count,
                                boolean reachable, boolean attention, boolean active) {
        LinearLayout pill = new LinearLayout(this);
        pill.setOrientation(LinearLayout.HORIZONTAL);
        pill.setGravity(Gravity.CENTER_VERTICAL);
        pill.setBackgroundResource(active ? R.drawable.bg_pill_filter_active : R.drawable.bg_pill_filter);
        pill.setPadding(dp(11), dp(6), dp(11), dp(6));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMarginEnd(dp(7));
        pill.setLayoutParams(lp);
        pill.setAlpha(reachable || active ? 1.0f : 0.42f);

        if (slug != null) {
            View dot = new View(this);
            LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(dp(6), dp(6));
            dlp.setMarginEnd(dp(6));
            dot.setLayoutParams(dlp);
            dot.setBackgroundResource(R.drawable.bg_dot_circle);
            int dotColor = attention ? getColor(R.color.status_blocked)
                    : (reachable ? getColor(R.color.status_ok) : getColor(R.color.status_idle));
            dot.setBackgroundTintList(ColorStateList.valueOf(dotColor));
            pill.addView(dot);
        }

        TextView tv = new TextView(this);
        String text = count > 0 ? (label + " " + count) : label;
        tv.setText(text);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        tv.setTypeface(slug == null ? Typeface.create("sans-serif-medium", Typeface.NORMAL) : Typeface.MONOSPACE,
                active ? Typeface.BOLD : Typeface.NORMAL);
        tv.setTextColor(getColor(active ? R.color.accent_blue : R.color.text_secondary));
        pill.addView(tv);

        pill.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                selectedHostSlug = (slug != null && slug.equals(selectedHostSlug)) ? null : slug;
                animateFeedChange();
                if (currentSnapshot != null) {
                    renderSnapshot(currentSnapshot, true);
                }
            }
        });
        return pill;
    }

    private void renderKilnDecisions(FleetModels.FleetSnapshot snap) {
        kilnList.removeAllViews();
        if (snap.kilnDecisions.isEmpty()) {
            kilnSection.setVisibility(View.GONE);
            return;
        }
        kilnSection.setVisibility(View.VISIBLE);
        kilnHeader.setText("KILN DECISIONS · " + snap.kilnDecisions.size());

        for (final FleetModels.KilnDecision d : snap.kilnDecisions) {
            LinearLayout card = new LinearLayout(this);
            card.setOrientation(LinearLayout.VERTICAL);
            card.setBackgroundResource(R.drawable.bg_card_attention);
            card.setPadding(dp(14), dp(12), dp(14), dp(12));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.bottomMargin = dp(8);
            card.setLayoutParams(lp);

            TextView q = new TextView(this);
            q.setText(d.question);
            q.setTextColor(getColor(R.color.text_primary));
            q.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
            q.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            card.addView(q);

            if (d.context != null && !d.context.isEmpty()) {
                TextView ctx = new TextView(this);
                ctx.setText(d.context);
                ctx.setTextColor(getColor(R.color.text_secondary));
                ctx.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
                ctx.setPadding(0, dp(3), 0, 0);
                card.addView(ctx);
            }

            LinearLayout btnRow = new LinearLayout(this);
            btnRow.setOrientation(LinearLayout.HORIZONTAL);
            btnRow.setPadding(0, dp(10), 0, 0);

            if (!d.options.isEmpty()) {
                int max = Math.min(3, d.options.size());
                for (int i = 0; i < max; i++) {
                    final FleetModels.KilnOption opt = d.options.get(i);
                    btnRow.addView(makeActionPill(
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
                btnRow.addView(makeActionPill("Approve", R.drawable.bg_pill_approve,
                        getColor(R.color.status_ok), new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                answerKiln(d, "approve");
                            }
                        }));
                btnRow.addView(makeActionPill("Reject", R.drawable.bg_pill_ghost,
                        getColor(R.color.status_error), new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                answerKiln(d, "reject");
                            }
                        }));
            }
            card.addView(btnRow);
            kilnList.addView(card);
        }
    }

    private void renderTieredSessions(FleetModels.FleetSnapshot snap) {
        spotlightList.removeAllViews();
        sessionsGroup.removeAllViews();

        List<FleetModels.SessionInfo> spotlight = new ArrayList<>();
        List<FleetModels.SessionInfo> doneRows = new ArrayList<>();
        List<FleetModels.SessionInfo> idleRows = new ArrayList<>();

        for (FleetModels.SessionInfo s : snap.sessions) {
            if (selectedHostSlug != null && !selectedHostSlug.equals(s.hostSlug(snap.activeBaseUrl))) {
                continue;
            }
            if (s.needsAttention() || "working".equalsIgnoreCase(s.status)) {
                spotlight.add(s);
            } else if ("done".equalsIgnoreCase(s.status)) {
                doneRows.add(s);
            } else {
                idleRows.add(s);
            }
        }

        // Tier 1 & 2: Spotlight Cards (Attention + Working)
        for (FleetModels.SessionInfo s : spotlight) {
            spotlightList.addView(buildSpotlightCard(s, snap.activeBaseUrl));
        }

        // Tier 3: Grouped Scannable Card (Done + Idle)
        List<FleetModels.SessionInfo> visibleGrouped = new ArrayList<>(doneRows);
        int hiddenIdle = 0;
        if (showAllIdle || selectedHostSlug != null || idleRows.size() <= DEFAULT_VISIBLE_IDLE) {
            visibleGrouped.addAll(idleRows);
        } else {
            for (int i = 0; i < DEFAULT_VISIBLE_IDLE; i++) {
                visibleGrouped.add(idleRows.get(i));
            }
            hiddenIdle = idleRows.size() - DEFAULT_VISIBLE_IDLE;
        }

        if (spotlight.isEmpty() && visibleGrouped.isEmpty()) {
            groupHeaderRow.setVisibility(View.GONE);
            idleToggleBtn.setVisibility(View.GONE);
            TextView empty = new TextView(this);
            empty.setText(selectedHostSlug != null
                    ? ("No active sessions on " + selectedHostSlug)
                    : "All quiet across the fleet");
            empty.setTextColor(getColor(R.color.text_muted));
            empty.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f);
            empty.setGravity(Gravity.CENTER);
            empty.setPadding(dp(16), dp(28), dp(16), dp(28));
            sessionsGroup.addView(empty);
            sessionsGroup.setVisibility(View.VISIBLE);
            return;
        }

        if (visibleGrouped.isEmpty()) {
            groupHeaderRow.setVisibility(View.GONE);
            sessionsGroup.setVisibility(View.GONE);
            idleToggleBtn.setVisibility(View.GONE);
            return;
        }

        groupHeaderRow.setVisibility(View.VISIBLE);
        sessionsGroup.setVisibility(View.VISIBLE);
        int totalGrouped = doneRows.size() + idleRows.size();
        sessionsHeader.setText((spotlight.isEmpty() ? "FLEET · " : "READY & IDLE · ") + totalGrouped);

        for (int i = 0; i < visibleGrouped.size(); i++) {
            FleetModels.SessionInfo s = visibleGrouped.get(i);
            sessionsGroup.addView(buildCompactRow(s, snap.activeBaseUrl));
            if (i < visibleGrouped.size() - 1) {
                View divider = new View(this);
                LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, 1);
                dlp.setMarginStart(dp(34));
                dlp.setMarginEnd(dp(14));
                divider.setLayoutParams(dlp);
                divider.setBackgroundColor(getColor(R.color.oled_hairline));
                sessionsGroup.addView(divider);
            }
        }

        if (hiddenIdle > 0) {
            idleToggleBtn.setText("Show " + hiddenIdle + " more idle");
            idleToggleBtn.setVisibility(View.VISIBLE);
        } else if (showAllIdle && selectedHostSlug == null && idleRows.size() > DEFAULT_VISIBLE_IDLE) {
            idleToggleBtn.setText("Show fewer");
            idleToggleBtn.setVisibility(View.VISIBLE);
        } else {
            idleToggleBtn.setVisibility(View.GONE);
        }
    }

    private View buildSpotlightCard(final FleetModels.SessionInfo s, String baseUrl) {
        final boolean isAttention = s.needsAttention();
        final boolean isError = "error".equalsIgnoreCase(s.status);
        final int accentColor = getColor(isError ? R.color.status_error
                : (isAttention ? R.color.status_blocked : R.color.accent_blue));

        FrameLayout wrapper = wrapWithSwipeBackdrop(s, dp(18), dp(10));

        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.HORIZONTAL);
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setBackgroundResource(isAttention ? R.drawable.bg_card_attention : R.drawable.bg_card_working);
        card.setPadding(dp(12), dp(12), dp(12), dp(12));
        card.setLayoutParams(new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        // Left vertical accent pill
        View accentBar = new View(this);
        LinearLayout.LayoutParams barLp = new LinearLayout.LayoutParams(dp(3), dp(36));
        barLp.setMarginEnd(dp(12));
        accentBar.setLayoutParams(barLp);
        GradientDrawable barBg = new GradientDrawable();
        barBg.setColor(accentColor);
        barBg.setCornerRadius(dp(3));
        accentBar.setBackground(barBg);
        card.addView(accentBar);

        // Main text column
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));

        // Top line: Pulsing dot + clean title + host pill
        LinearLayout topRow = new LinearLayout(this);
        topRow.setOrientation(LinearLayout.HORIZONTAL);
        topRow.setGravity(Gravity.CENTER_VERTICAL);

        View dot = new View(this);
        LinearLayout.LayoutParams dotLp = new LinearLayout.LayoutParams(dp(7), dp(7));
        dotLp.setMarginEnd(dp(7));
        dot.setLayoutParams(dotLp);
        dot.setBackgroundResource(R.drawable.bg_dot_circle);
        dot.setBackgroundTintList(ColorStateList.valueOf(accentColor));
        if (!isAttention) {
            startPulseAnimation(dot);
        }
        topRow.addView(dot);

        TextView title = new TextView(this);
        title.setText(s.cleanTitle());
        title.setTextColor(getColor(R.color.text_primary));
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15.5f);
        title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        title.setMaxLines(1);
        title.setEllipsize(TextUtils.TruncateAt.END);
        title.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        topRow.addView(title);

        topRow.addView(makeHostTag(s.hostSlug(baseUrl)));
        col.addView(topRow);

        // Subtitle: host · status (or attention message)
        TextView sub = new TextView(this);
        String subtitleText;
        if (s.attentionMessage != null && !s.attentionMessage.isEmpty()) {
            subtitleText = s.attentionMessage;
            sub.setTextColor(accentColor);
            sub.setMaxLines(2);
        } else {
            String stateLabel = isError ? "Error" : (isAttention ? "Needs input" : "Working");
            subtitleText = s.resolvedHostName(baseUrl) + " · " + stateLabel;
            sub.setTextColor(getColor(R.color.text_secondary));
            sub.setMaxLines(1);
        }
        sub.setText(subtitleText);
        sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
        sub.setEllipsize(TextUtils.TruncateAt.END);
        sub.setPadding(0, dp(3), 0, 0);
        col.addView(sub);

        // Inline action pills ONLY for blocked/attention sessions (zero clutter on working cards!)
        if (isAttention) {
            LinearLayout actions = new LinearLayout(this);
            actions.setOrientation(LinearLayout.HORIZONTAL);
            actions.setPadding(0, dp(10), 0, 0);

            actions.addView(makeActionPill("Approve", R.drawable.bg_pill_approve,
                    getColor(R.color.status_ok), new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            approveSession(s);
                        }
                    }));
            actions.addView(makeActionPill("Open ↗", R.drawable.bg_pill_filter_active,
                    getColor(R.color.accent_blue), new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            ChompyLauncher.openSession(LauncherActivity.this, s);
                        }
                    }));
            actions.addView(makeActionPill("Peek", R.drawable.bg_pill_ghost,
                    getColor(R.color.text_secondary), new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            selectSessionForStage(s, true);
                        }
                    }));
            col.addView(actions);
        }

        card.addView(col);

        // On working cards, add one whisper-clean Terminal Peek icon button on the far right
        if (!isAttention) {
            ImageButton peekBtn = new ImageButton(this);
            LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(dp(34), dp(34));
            plp.setMarginStart(dp(8));
            peekBtn.setLayoutParams(plp);
            peekBtn.setBackgroundResource(R.drawable.bg_icon_circle);
            peekBtn.setImageResource(R.drawable.ic_terminal);
            peekBtn.setImageTintList(ColorStateList.valueOf(getColor(R.color.text_secondary)));
            peekBtn.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
            peekBtn.setPadding(dp(8), dp(8), dp(8), dp(8));
            peekBtn.setContentDescription("Terminal Peek");
            peekBtn.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    vibrateTick();
                    selectSessionForStage(s, true);
                }
            });
            card.addView(peekBtn);
        }

        wrapper.addView(card);
        attachSwipeAndTap(wrapper, card, s);
        return wrapper;
    }

    private View buildCompactRow(final FleetModels.SessionInfo s, String baseUrl) {
        final boolean isSelected = selectedSession != null && selectedSession.uniqueKey().equals(s.uniqueKey()) && isUnfolded;
        final boolean isDone = "done".equalsIgnoreCase(s.status);
        final int dotColor = getColor(isDone ? R.color.status_ok : R.color.status_idle);

        FrameLayout wrapper = wrapWithSwipeBackdrop(s, 0, 0);

        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setBackgroundResource(R.drawable.bg_row_ripple);
        if (isSelected) {
            row.setBackgroundColor(getColor(R.color.accent_blue_soft));
        }
        row.setPadding(dp(14), dp(13), dp(12), dp(13));
        row.setLayoutParams(new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));

        // Status dot
        View dot = new View(this);
        LinearLayout.LayoutParams dotLp = new LinearLayout.LayoutParams(dp(7), dp(7));
        dotLp.setMarginEnd(dp(13));
        dot.setLayoutParams(dotLp);
        dot.setBackgroundResource(R.drawable.bg_dot_circle);
        dot.setBackgroundTintList(ColorStateList.valueOf(dotColor));
        row.addView(dot);

        // Clean title
        TextView title = new TextView(this);
        title.setText(s.cleanTitle());
        title.setTextColor(getColor(isDone ? R.color.text_primary : R.color.text_secondary));
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14.5f);
        title.setTypeface(Typeface.create(isDone ? "sans-serif-medium" : "sans-serif", Typeface.NORMAL));
        title.setMaxLines(1);
        title.setEllipsize(TextUtils.TruncateAt.END);
        title.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        row.addView(title);

        // Compact host pill
        row.addView(makeHostTag(s.hostSlug(baseUrl)));

        // Subtle chevron
        ImageView chevron = new ImageView(this);
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(dp(15), dp(15));
        clp.setMarginStart(dp(6));
        chevron.setLayoutParams(clp);
        chevron.setImageResource(R.drawable.ic_chevron_right);
        chevron.setImageTintList(ColorStateList.valueOf(getColor(R.color.status_idle)));
        row.addView(chevron);

        wrapper.addView(row);
        attachSwipeAndTap(wrapper, row, s);
        return wrapper;
    }

    /**
     * Creates a FrameLayout container with glowing Approve (left) / Beam (right) backdrop labels
     * that reveal smoothly as the user drags the foreground card horizontally.
     */
    private FrameLayout wrapWithSwipeBackdrop(FleetModels.SessionInfo s, int cornerRadiusPx, int bottomMarginPx) {
        FrameLayout frame = new FrameLayout(this);
        LinearLayout.LayoutParams flp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        flp.bottomMargin = bottomMarginPx;
        frame.setLayoutParams(flp);

        LinearLayout bg = new LinearLayout(this);
        bg.setOrientation(LinearLayout.HORIZONTAL);
        bg.setGravity(Gravity.CENTER_VERTICAL);
        bg.setLayoutParams(new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        bg.setPadding(dp(18), 0, dp(18), 0);
        bg.setVisibility(View.INVISIBLE);
        bg.setTag("swipe_bg");

        TextView leftLbl = new TextView(this);
        leftLbl.setText("✓ Approve");
        leftLbl.setTextColor(getColor(R.color.status_ok));
        leftLbl.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f);
        leftLbl.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        leftLbl.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        bg.addView(leftLbl);

        TextView rightLbl = new TextView(this);
        rightLbl.setText("Beam → Desk");
        rightLbl.setTextColor(getColor(R.color.accent_blue));
        rightLbl.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f);
        rightLbl.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        rightLbl.setGravity(Gravity.END);
        bg.addView(rightLbl);

        if (cornerRadiusPx > 0) {
            GradientDrawable gd = new GradientDrawable();
            gd.setCornerRadius(cornerRadiusPx);
            gd.setColor(0x00000000);
            bg.setBackground(gd);
        }

        frame.addView(bg);
        return frame;
    }

    private void attachSwipeAndTap(final FrameLayout wrapper, final View foreground, final FleetModels.SessionInfo s) {
        final View swipeBg = wrapper.findViewWithTag("swipe_bg");
        final int swipeThreshold = dp(86);

        foreground.setOnTouchListener(new View.OnTouchListener() {
            private float downX;
            private float downY;
            private long downTime;
            private boolean dragging = false;
            private boolean crossedThreshold = false;
            private boolean longPressFired = false;

            private final Runnable longPressRunnable = new Runnable() {
                @Override
                public void run() {
                    if (!dragging) {
                        longPressFired = true;
                        vibrateTick();
                        showSessionActionSheet(s);
                    }
                }
            };

            @Override
            public boolean onTouch(View v, MotionEvent ev) {
                switch (ev.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        downX = ev.getRawX();
                        downY = ev.getRawY();
                        downTime = ev.getEventTime();
                        dragging = false;
                        crossedThreshold = false;
                        longPressFired = false;
                        mainHandler.postDelayed(longPressRunnable, 420L);
                        return true;

                    case MotionEvent.ACTION_MOVE: {
                        float dx = ev.getRawX() - downX;
                        float dy = ev.getRawY() - downY;
                        if (!dragging && Math.abs(dy) > touchSlop) {
                            mainHandler.removeCallbacks(longPressRunnable);
                            return false;
                        }
                        if (!dragging && Math.abs(dx) > touchSlop * 1.4f && Math.abs(dx) > Math.abs(dy) * 1.5f) {
                            dragging = true;
                            isSwiping = true;
                            mainHandler.removeCallbacks(longPressRunnable);
                            v.getParent().requestDisallowInterceptTouchEvent(true);
                            if (swipeBg != null) swipeBg.setVisibility(View.VISIBLE);
                        }
                        if (dragging) {
                            float clamped = Math.max(-dp(150), Math.min(dp(150), dx));
                            foreground.setTranslationX(clamped);
                            if (swipeBg != null) {
                                int bgCol = clamped > 0 ? 0x2634D399 : 0x2638BDF8;
                                if (swipeBg.getBackground() instanceof GradientDrawable) {
                                    ((GradientDrawable) swipeBg.getBackground()).setColor(bgCol);
                                } else {
                                    swipeBg.setBackgroundColor(bgCol);
                                }
                            }
                            boolean nowCrossed = Math.abs(clamped) >= swipeThreshold;
                            if (nowCrossed && !crossedThreshold) {
                                crossedThreshold = true;
                                vibrateTick();
                            } else if (!nowCrossed) {
                                crossedThreshold = false;
                            }
                            return true;
                        }
                        return false;
                    }

                    case MotionEvent.ACTION_UP:
                    case MotionEvent.ACTION_CANCEL:
                        mainHandler.removeCallbacks(longPressRunnable);
                        if (dragging) {
                            float dx = foreground.getTranslationX();
                            v.getParent().requestDisallowInterceptTouchEvent(false);
                            foreground.animate()
                                    .translationX(0f)
                                    .setDuration(190L)
                                    .setInterpolator(new DecelerateInterpolator(2.0f))
                                    .withEndAction(new Runnable() {
                                        @Override
                                        public void run() {
                                            isSwiping = false;
                                            if (swipeBg != null) swipeBg.setVisibility(View.INVISIBLE);
                                        }
                                    })
                                    .start();
                            if (ev.getActionMasked() == MotionEvent.ACTION_UP) {
                                if (dx >= swipeThreshold) {
                                    approveSession(s);
                                } else if (dx <= -swipeThreshold) {
                                    beamSession(s);
                                }
                            }
                            return true;
                        }
                        if (ev.getActionMasked() == MotionEvent.ACTION_UP && !longPressFired
                                && (ev.getEventTime() - downTime) < 420L) {
                            float dx = Math.abs(ev.getRawX() - downX);
                            float dy = Math.abs(ev.getRawY() - downY);
                            if (dx < touchSlop && dy < touchSlop) {
                                onSessionTapped(s);
                                return true;
                            }
                        }
                        return false;
                }
                return false;
            }
        });
    }

    private void onSessionTapped(FleetModels.SessionInfo s) {
        vibrateTick();
        if (isUnfolded) {
            if (selectedSession != null && selectedSession.uniqueKey().equals(s.uniqueKey())) {
                ChompyLauncher.openSession(this, s);
            } else {
                selectSessionForStage(s, true);
            }
        } else {
            ChompyLauncher.openSession(this, s);
        }
    }

    private void showSessionActionSheet(final FleetModels.SessionInfo s) {
        String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
        String[] choices = new String[] {
                "Open in Chompy",
                "Live Terminal Peek",
                "Approve (send y)",
                "Beam to Desktop",
                "Send Interrupt (^C)"
        };
        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle(s.cleanTitle() + " · " + s.resolvedHostName(baseUrl))
                .setItems(choices, new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        switch (which) {
                            case 0:
                                ChompyLauncher.openSession(LauncherActivity.this, s);
                                break;
                            case 1:
                                selectSessionForStage(s, true);
                                break;
                            case 2:
                                approveSession(s);
                                break;
                            case 3:
                                beamSession(s);
                                break;
                            case 4:
                                interruptSession(s);
                                break;
                        }
                    }
                })
                .show();
    }

    private TextView makeHostTag(String slug) {
        TextView tag = new TextView(this);
        tag.setText(slug);
        tag.setTextColor(getColor(R.color.text_muted));
        tag.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f);
        tag.setTypeface(Typeface.MONOSPACE);
        tag.setBackgroundResource(R.drawable.bg_host_tag);
        tag.setPadding(dp(6), dp(2), dp(6), dp(2));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMarginStart(dp(8));
        tag.setLayoutParams(lp);
        return tag;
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
        lp.setMarginEnd(dp(7));
        pill.setLayoutParams(lp);
        pill.setOnClickListener(click);
        return pill;
    }

    private void renderPorts(FleetModels.FleetSnapshot snap) {
        portsRow.removeAllViews();
        if (snap.ports.isEmpty()) {
            portsSection.setVisibility(View.GONE);
            return;
        }
        portsSection.setVisibility(View.VISIBLE);
        int count = 0;
        for (final FleetModels.PortEntry p : snap.ports) {
            final String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
            if (url == null || url.isEmpty()) continue;

            LinearLayout chip = new LinearLayout(this);
            chip.setOrientation(LinearLayout.HORIZONTAL);
            chip.setGravity(Gravity.CENTER_VERTICAL);
            chip.setBackgroundResource(R.drawable.bg_pill_port);
            chip.setPadding(dp(11), dp(7), dp(12), dp(7));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.setMarginEnd(dp(8));
            chip.setLayoutParams(lp);

            ImageView iv = new ImageView(this);
            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(13), dp(13));
            ilp.setMarginEnd(dp(6));
            iv.setLayoutParams(ilp);
            iv.setImageResource(R.drawable.ic_globe);
            iv.setImageTintList(ColorStateList.valueOf(getColor(R.color.status_ok)));
            chip.addView(iv);

            String slug = FleetModels.canonicalHostSlug(p.host, false, snap.activeBaseUrl);
            String hostTag = slug != null ? slug : p.host;
            String proc = (p.process != null && !p.process.isEmpty()) ? (" " + p.process) : "";
            TextView tv = new TextView(this);
            tv.setText(":" + p.port + proc + " · " + hostTag);
            tv.setTextColor(getColor(R.color.status_ok));
            tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
            tv.setTypeface(Typeface.MONOSPACE);
            chip.addView(tv);

            chip.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    vibrateTick();
                    openPortPreview(url);
                }
            });
            portsRow.addView(chip);
            if (++count >= 12) break;
        }
        if (count == 0) {
            portsSection.setVisibility(View.GONE);
        }
    }

    private void selectSessionForStage(FleetModels.SessionInfo s, boolean openOnMobile) {
        selectedSession = s;
        updateStageHeader(s);
        setStageTab(false);
        if (!isUnfolded && openOnMobile) {
            mobileStageOpen = true;
            applyFoldLayout(getResources().getConfiguration());
        }
        if (currentSnapshot != null && isUnfolded) {
            renderSnapshot(currentSnapshot, true);
        }
        refreshSelectedPeek(true);
    }

    private void updateStageHeader(FleetModels.SessionInfo s) {
        if (s == null) return;
        String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
        stageSessionTitle.setText(s.cleanTitle());
        stageSessionPwd.setText(s.resolvedHostName(baseUrl) + " · " + s.status.toUpperCase(Locale.US));
    }

    private void refreshSelectedPeek(boolean showLoading) {
        final FleetModels.SessionInfo target = selectedSession;
        if (target == null) return;
        if (showLoading) {
            stagePeekOutput.setText("Streaming live terminal…");
        }
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.fetchPeek(LauncherActivity.this, target.host, target.id, 120);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (selectedSession == null || !selectedSession.uniqueKey().equals(target.uniqueKey())) {
                            return;
                        }
                        if (res.ok && res.json != null) {
                            String pwd = res.json.optString("pwd", "");
                            if (!pwd.isEmpty()) {
                                String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
                                stageSessionPwd.setText(target.resolvedHostName(baseUrl) + " · " + pwd);
                            }
                            String text = res.json.optString("text", "");
                            if (text.isEmpty()) text = res.json.optString("output", "");
                            if (text.isEmpty()) text = "(no recent terminal output)";
                            stagePeekOutput.setText(text);
                            stagePeekScroll.post(new Runnable() {
                                @Override
                                public void run() {
                                    stagePeekScroll.fullScroll(View.FOCUS_DOWN);
                                }
                            });
                        } else if (showLoading) {
                            stagePeekOutput.setText("Peek unavailable: " + res.message);
                        }
                    }
                });
            }
        });
    }

    private void openPortPreview(String url) {
        currentPreviewUrl = url;
        stagePreviewUrl.setText(url);
        if (isUnfolded) {
            setStageTab(true);
            stageWebView.loadUrl(url);
        } else {
            ChompyLauncher.openUrlInBrowser(this, url);
        }
    }

    private void approveSession(final FleetModels.SessionInfo s) {
        vibrateTick();
        showToast("Approved " + s.cleanTitle(), false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendApprove(LauncherActivity.this, s.host, s.id);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (!res.ok) {
                            showToast("Approve failed: " + res.message, true);
                        } else {
                            fetchOnceAsync();
                            if (selectedSession != null && selectedSession.uniqueKey().equals(s.uniqueKey())) {
                                mainHandler.postDelayed(new Runnable() {
                                    @Override
                                    public void run() {
                                        refreshSelectedPeek(false);
                                    }
                                }, 500L);
                            }
                        }
                    }
                });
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
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (!res.ok) {
                            showToast("Beam failed: " + res.message, true);
                        }
                    }
                });
            }
        });
    }

    private void interruptSession(final FleetModels.SessionInfo s) {
        vibrateTick();
        showToast("Sent ^C to " + s.cleanTitle(), false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendInterrupt(LauncherActivity.this, s.host, s.id);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (!res.ok) {
                            showToast("^C failed: " + res.message, true);
                        } else {
                            mainHandler.postDelayed(new Runnable() {
                                @Override
                                public void run() {
                                    refreshSelectedPeek(false);
                                }
                            }, 500L);
                        }
                    }
                });
            }
        });
    }

    private void sendQuickReply() {
        final FleetModels.SessionInfo target = selectedSession;
        if (target == null) return;
        final String text = stageReplyInput.getText().toString();
        if (text.trim().isEmpty()) return;
        stageReplyInput.setText("");
        hideKeyboard(stageReplyInput);
        vibrateTick();
        showToast("Sent to " + target.cleanTitle(), false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendTextInput(LauncherActivity.this, target.host, target.id, text);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (!res.ok) {
                            showToast("Send failed: " + res.message, true);
                        } else {
                            mainHandler.postDelayed(new Runnable() {
                                @Override
                                public void run() {
                                    refreshSelectedPeek(false);
                                }
                            }, 500L);
                        }
                    }
                });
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
                        if (!res.ok) {
                            showToast("Kiln answer failed: " + res.message, true);
                        } else {
                            fetchOnceAsync();
                        }
                    }
                });
            }
        });
    }

    private void renderSearchResults(final String query) {
        searchResults.removeAllViews();
        final String qLower = query.toLowerCase(Locale.US);
        String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";

        // 1. Matching Rex Sessions
        if (currentSnapshot != null && !currentSnapshot.sessions.isEmpty()) {
            boolean header = false;
            int count = 0;
            for (final FleetModels.SessionInfo s : currentSnapshot.sessions) {
                String hay = (s.cleanTitle() + " " + s.resolvedHostName(baseUrl) + " "
                        + s.hostSlug(baseUrl) + " " + s.status + " " + s.attentionMessage).toLowerCase(Locale.US);
                if (hay.contains(qLower)) {
                    if (!header) {
                        searchResults.addView(makeSectionLabel("SESSIONS"));
                        header = true;
                    }
                    searchResults.addView(makeSearchRow(
                            s.cleanTitle(),
                            s.resolvedHostName(baseUrl) + " · " + s.status,
                            null,
                            getStatusColor(s.status),
                            new View.OnClickListener() {
                                @Override
                                public void onClick(View v) {
                                    searchInput.setText("");
                                    hideKeyboard(searchInput);
                                    onSessionTapped(s);
                                }
                            }));
                    if (++count >= 6) break;
                }
            }
        }

        // 2. Matching Live Ports
        if (currentSnapshot != null && !currentSnapshot.ports.isEmpty()) {
            boolean header = false;
            int count = 0;
            for (final FleetModels.PortEntry p : currentSnapshot.ports) {
                final String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
                if (url == null || url.isEmpty()) continue;
                String hay = (p.host + " " + p.port + " " + p.process + " " + url).toLowerCase(Locale.US);
                if (hay.contains(qLower)) {
                    if (!header) {
                        searchResults.addView(makeSectionLabel("PORT MESH"));
                        header = true;
                    }
                    searchResults.addView(makeSearchRow(
                            ":" + p.port + (p.process.isEmpty() ? "" : " · " + p.process),
                            url,
                            null,
                            getColor(R.color.status_ok),
                            new View.OnClickListener() {
                                @Override
                                public void onClick(View v) {
                                    searchInput.setText("");
                                    hideKeyboard(searchInput);
                                    openPortPreview(url);
                                }
                            }));
                    if (++count >= 4) break;
                }
            }
        }

        // 3. Matching Android Apps
        boolean appHeader = false;
        int appCount = 0;
        for (final AppCatalog.AppEntry app : allApps) {
            if (app.matches(qLower)) {
                if (!appHeader) {
                    searchResults.addView(makeSectionLabel("APPS"));
                    appHeader = true;
                }
                searchResults.addView(makeSearchRow(
                        app.label,
                        app.packageName,
                        app.icon,
                        0,
                        new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                searchInput.setText("");
                                hideKeyboard(searchInput);
                                app.launch(LauncherActivity.this);
                            }
                        }));
                if (++appCount >= 8) break;
            }
        }

        // 4. Direct Fleet Command Dispatch
        searchResults.addView(makeSectionLabel("FLEET COMMAND"));
        searchResults.addView(makeSearchRow(
                "Dispatch \"" + query + "\"",
                "Run via voice-dispatch (approve, spawn, tell, beam…)",
                null,
                getColor(R.color.accent_blue),
                new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        dispatchVoiceOrTopSearch(query);
                    }
                }));
    }

    private void dispatchVoiceOrTopSearch(final String query) {
        searchInput.setText("");
        hideKeyboard(searchInput);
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
                        filteredApps = new ArrayList<>(loaded);
                        appsAdapter = new AppGridAdapter();
                        appsGrid.setNumColumns(isUnfolded ? 6 : 4);
                        appsGrid.setAdapter(appsAdapter);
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
        // Final dock button: crisp vector All Apps toggle
        dockLayout.addView(makeDockVectorItem("Apps", R.drawable.ic_apps, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (appsOverlay.getVisibility() == View.VISIBLE) {
                    closeAppsDrawer();
                } else {
                    openAppsDrawer();
                }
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
        iv.setLayoutParams(new LinearLayout.LayoutParams(dp(40), dp(40)));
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
        circle.setLayoutParams(new LinearLayout.LayoutParams(dp(40), dp(40)));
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

    private void showSpawnDialog() {
        final String[] agents = new String[] { "omp", "claude", "codex", "agy" };
        final String[] hosts = new String[] { "local", "britton-desktop", "aspen3", "aspen1", "britton-air", "instantfill-vm" };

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
                .setTitle("Spawn Agent")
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
                                                    if (cm != null) {
                                                        cm.setPrimaryClip(ClipData.newPlainText("rex-fleet", text));
                                                    }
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
                            showToast("Disowned desktop Rex tiles", false);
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

    private View makeSearchRow(String title, String subtitle,
                               android.graphics.drawable.Drawable icon, int dotColor,
                               View.OnClickListener click) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setBackgroundResource(R.drawable.bg_session_group);
        row.setPadding(dp(12), dp(10), dp(12), dp(10));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(6);
        row.setLayoutParams(lp);

        if (icon != null) {
            ImageView iv = new ImageView(this);
            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(32), dp(32));
            ilp.setMarginEnd(dp(12));
            iv.setLayoutParams(ilp);
            iv.setImageDrawable(icon);
            row.addView(iv);
        } else if (dotColor != 0) {
            View dot = new View(this);
            LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(dp(8), dp(8));
            dlp.setMarginEnd(dp(12));
            dot.setLayoutParams(dlp);
            dot.setBackgroundResource(R.drawable.bg_dot_circle);
            dot.setBackgroundTintList(ColorStateList.valueOf(dotColor));
            row.addView(dot);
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

    private int getStatusColor(String status) {
        if (status == null) return getColor(R.color.status_idle);
        switch (status.toLowerCase(Locale.US)) {
            case "blocked": return getColor(R.color.status_blocked);
            case "error": return getColor(R.color.status_error);
            case "working": return getColor(R.color.accent_blue);
            case "done": return getColor(R.color.status_ok);
            default: return getColor(R.color.status_idle);
        }
    }

    private void showToast(String msg, boolean err) {
        toastView.animate().cancel();
        toastView.setAlpha(1f);
        toastView.setText(msg);
        toastView.setTextColor(getColor(err ? R.color.status_error : R.color.accent_blue));
        toastView.setVisibility(View.VISIBLE);
        mainHandler.removeCallbacks(clearToastRunnable);
        mainHandler.postDelayed(clearToastRunnable, 2800L);
    }

    private void vibrateTick() {
        try {
            Vibrator v = null;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                VibratorManager vm = (VibratorManager) getSystemService(Context.VIBRATOR_MANAGER_SERVICE);
                if (vm != null) {
                    v = vm.getDefaultVibrator();
                }
            }
            if (v != null && v.hasVibrator()) {
                v.vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK));
            }
        } catch (Exception ignored) {}
    }

    private void hideKeyboard(View v) {
        InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null) {
            imm.hideSoftInputFromWindow(v.getWindowToken(), 0);
        }
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private final class AppGridAdapter extends BaseAdapter {
        @Override
        public int getCount() {
            return filteredApps.size();
        }

        @Override
        public Object getItem(int position) {
            return filteredApps.get(position);
        }

        @Override
        public long getItemId(int position) {
            return position;
        }

        @Override
        public View getView(int position, View convertView, ViewGroup parent) {
            final AppCatalog.AppEntry app = filteredApps.get(position);
            LinearLayout cell;
            ImageView iv;
            TextView tv;
            if (convertView instanceof LinearLayout && convertView.getTag() instanceof View[]) {
                cell = (LinearLayout) convertView;
                View[] holder = (View[]) convertView.getTag();
                iv = (ImageView) holder[0];
                tv = (TextView) holder[1];
            } else {
                cell = new LinearLayout(LauncherActivity.this);
                cell.setOrientation(LinearLayout.VERTICAL);
                cell.setGravity(Gravity.CENTER_HORIZONTAL);
                cell.setBackgroundResource(R.drawable.bg_row_ripple);
                cell.setPadding(dp(4), dp(8), dp(4), dp(8));

                iv = new ImageView(LauncherActivity.this);
                iv.setLayoutParams(new LinearLayout.LayoutParams(dp(46), dp(46)));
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
                    closeAppsDrawer();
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
