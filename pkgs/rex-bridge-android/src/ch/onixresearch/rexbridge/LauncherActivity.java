package ch.onixresearch.rexbridge;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.Typeface;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.text.Editable;
import android.text.TextWatcher;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.window.OnBackInvokedCallback;
import android.window.OnBackInvokedDispatcher;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.BaseAdapter;
import android.widget.Button;
import android.widget.EditText;
import android.widget.GridView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Pure-black OLED, Fold-Aware Android HOME Launcher built around the Rex + Kiln fleet.
 *
 * - Cover screen (<580dp): 1-thumb live SSE session/Kiln feed with swipe right -> Approve,
 *   swipe left -> Beam, tap -> Chompy OPEN_PANE, plus universal fuzzy jump & bottom dock.
 * - Unfolded screen (>=580dp): 50/50 hinge-split dual-pane launcher with live Terminal Peek +
 *   inline Quick Reply + live Port Mesh WebView preview on the right half.
 */
public final class LauncherActivity extends Activity {
    private static final int UNFOLDED_DP_THRESHOLD = 580;
    private static final long PEEK_REFRESH_MS = 3500L;
    private static final long CLOCK_TICK_MS = 15000L;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final AtomicBoolean sseRunning = new AtomicBoolean(false);
    private Thread sseThread;

    private LinearLayout rootLayout;
    private TextView clockView;
    private TextView dateView;
    private TextView ssePillView;
    private TextView hostsView;
    private TextView toastView;
    private EditText searchInput;
    private Button searchClearBtn;

    private ScrollView leftScroll;
    private LinearLayout kilnSection;
    private TextView kilnHeader;
    private LinearLayout kilnList;
    private TextView sessionsHeader;
    private LinearLayout sessionsList;
    private LinearLayout portsSection;
    private LinearLayout portsRow;

    private LinearLayout rightStage;
    private Button stageBackBtn;
    private Button stageTabTerm;
    private Button stageTabPreview;
    private LinearLayout stagePaneTerm;
    private LinearLayout stagePanePreview;
    private TextView stageSessionTitle;
    private TextView stageSessionPwd;
    private ScrollView stagePeekScroll;
    private TextView stagePeekOutput;
    private EditText stageReplyInput;
    private TextView stagePreviewUrl;
    private WebView stageWebView;

    private ScrollView searchOverlay;
    private LinearLayout searchResults;
    private LinearLayout appsOverlay;
    private GridView appsGrid;
    private LinearLayout dockLayout;

    private FleetModels.FleetSnapshot currentSnapshot;
    private FleetModels.SessionInfo selectedSession;
    private String currentPreviewUrl = "";
    private boolean previewTabActive = false;
    private boolean mobileStageOpen = false;
    private boolean isUnfolded = false;

    private List<AppCatalog.AppEntry> allApps = new ArrayList<>();
    private AppGridAdapter appsAdapter;

    private final Runnable clockTicker = new Runnable() {
        @Override
        public void run() {
            updateClock();
            mainHandler.postDelayed(this, CLOCK_TICK_MS);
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
            toastView.setVisibility(View.GONE);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_launcher);

        bindViews();
        applyEdgeToEdgeInsets();
        configureWebView();
        wireControls();

        // Start background monitor service for notifications/tile/widget continuity.
        FleetMonitorService.start(this);

        // Render cached fleet snapshot immediately on frame 0.
        FleetModels.FleetSnapshot cached = FleetClient.getCachedSnapshot(this);
        if (cached != null) {
            currentSnapshot = cached;
            renderSnapshot(cached);
        } else {
            renderEmptySessions();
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
        updateClock();
        mainHandler.removeCallbacks(clockTicker);
        mainHandler.postDelayed(clockTicker, CLOCK_TICK_MS);
        mainHandler.removeCallbacks(peekTicker);
        mainHandler.postDelayed(peekTicker, PEEK_REFRESH_MS);
        applyFoldLayout(getResources().getConfiguration());
        startLiveSync();
        loadAppsAsync();
    }

    @Override
    protected void onPause() {
        super.onPause();
        mainHandler.removeCallbacks(clockTicker);
        mainHandler.removeCallbacks(peekTicker);
        stopLiveSync();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        // Pressing HOME while overlays are open returns cleanly to the Fleet Home screen.
        if (appsOverlay.getVisibility() == View.VISIBLE) {
            appsOverlay.setVisibility(View.GONE);
        }
        if (searchOverlay.getVisibility() == View.VISIBLE) {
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
            appsOverlay.setVisibility(View.GONE);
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
        }
        // Launcher never finishes on Back.
    }

    private void bindViews() {
        rootLayout = findViewById(R.id.launcher_root);
        clockView = findViewById(R.id.launcher_clock);
        dateView = findViewById(R.id.launcher_date);
        ssePillView = findViewById(R.id.launcher_sse_pill);
        hostsView = findViewById(R.id.launcher_hosts);
        toastView = findViewById(R.id.launcher_toast);
        searchInput = findViewById(R.id.launcher_search);
        searchClearBtn = findViewById(R.id.launcher_search_clear);

        leftScroll = findViewById(R.id.launcher_left_scroll);
        kilnSection = findViewById(R.id.launcher_kiln_section);
        kilnHeader = findViewById(R.id.launcher_kiln_header);
        kilnList = findViewById(R.id.launcher_kiln_list);
        sessionsHeader = findViewById(R.id.launcher_sessions_header);
        sessionsList = findViewById(R.id.launcher_sessions_list);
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
        appsGrid = findViewById(R.id.launcher_apps_grid);
        dockLayout = findViewById(R.id.launcher_dock);
    }

    @SuppressWarnings("deprecation")
    private void applyEdgeToEdgeInsets() {
        getWindow().setDecorFitsSystemWindows(false);
        rootLayout.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public WindowInsets onApplyWindowInsets(View v, WindowInsets insets) {
                int mask = WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime();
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
        findViewById(R.id.launcher_btn_voice).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                startActivity(new Intent(LauncherActivity.this, AssistActivity.class));
            }
        });

        findViewById(R.id.launcher_btn_spawn).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                showQuickSpawnDialog();
            }
        });

        findViewById(R.id.launcher_btn_clip).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                showClipboardMenu();
            }
        });

        findViewById(R.id.launcher_btn_settings).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                startActivity(new Intent(LauncherActivity.this, MainActivity.class));
            }
        });

        findViewById(R.id.launcher_refresh_link).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                showToast("Refreshing fleet…", false);
                fetchOnceAsync();
            }
        });

        searchInput.addTextChangedListener(new TextWatcher() {
            @Override
            public void beforeTextChanged(CharSequence s, int start, int count, int after) {}

            @Override
            public void onTextChanged(CharSequence s, int start, int before, int count) {
                String q = s != null ? s.toString().trim() : "";
                searchClearBtn.setVisibility(q.isEmpty() ? View.GONE : View.VISIBLE);
                if (q.isEmpty()) {
                    searchOverlay.setVisibility(View.GONE);
                } else {
                    appsOverlay.setVisibility(View.GONE);
                    searchOverlay.setVisibility(View.VISIBLE);
                    renderSearchResults(q);
                }
            }

            @Override
            public void afterTextChanged(Editable s) {}
        });

        searchInput.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_GO
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    String q = searchInput.getText().toString().trim();
                    if (!q.isEmpty()) {
                        dispatchVoiceOrTopSearch(q);
                    }
                    return true;
                }
                return false;
            }
        });

        searchClearBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                searchInput.setText("");
                hideKeyboard(searchInput);
            }
        });

        findViewById(R.id.launcher_apps_close).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                appsOverlay.setVisibility(View.GONE);
            }
        });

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

        findViewById(R.id.stage_btn_open_chompy).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (selectedSession != null) {
                    ChompyLauncher.openSession(LauncherActivity.this, selectedSession);
                } else {
                    ChompyLauncher.openPane(LauncherActivity.this, null, null, null);
                }
            }
        });

        findViewById(R.id.stage_act_approve).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (selectedSession != null) {
                    performApprove(selectedSession);
                }
            }
        });

        findViewById(R.id.stage_act_deny).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (selectedSession != null) {
                    performDeny(selectedSession);
                }
            }
        });

        findViewById(R.id.stage_act_ctrlc).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (selectedSession != null) {
                    performInterrupt(selectedSession);
                }
            }
        });

        findViewById(R.id.stage_act_beam).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (selectedSession != null) {
                    performBeam(selectedSession);
                }
            }
        });

        findViewById(R.id.stage_act_refresh).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                refreshSelectedPeek(true);
            }
        });

        findViewById(R.id.stage_reply_send).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                sendInlineReply();
            }
        });

        stageReplyInput.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_SEND
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    sendInlineReply();
                    return true;
                }
                return false;
            }
        });

        findViewById(R.id.stage_preview_reload).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (!currentPreviewUrl.isEmpty()) {
                    stageWebView.reload();
                }
            }
        });

        findViewById(R.id.stage_preview_popout).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (!currentPreviewUrl.isEmpty()) {
                    ChompyLauncher.openUrlInBrowser(LauncherActivity.this, currentPreviewUrl);
                }
            }
        });
    }

    private void applyFoldLayout(Configuration cfg) {
        isUnfolded = cfg.screenWidthDp >= UNFOLDED_DP_THRESHOLD;
        LinearLayout.LayoutParams leftLp = (LinearLayout.LayoutParams) leftScroll.getLayoutParams();
        LinearLayout.LayoutParams rightLp = (LinearLayout.LayoutParams) rightStage.getLayoutParams();

        if (isUnfolded) {
            leftScroll.setVisibility(View.VISIBLE);
            rightStage.setVisibility(View.VISIBLE);
            stageBackBtn.setVisibility(View.GONE);
            leftLp.width = 0;
            leftLp.weight = 1.0f;
            rightLp.width = 0;
            rightLp.weight = 1.05f;
            rightLp.setMarginStart(dp(10));
            leftScroll.setLayoutParams(leftLp);
            rightStage.setLayoutParams(rightLp);
            if (selectedSession == null && currentSnapshot != null && !currentSnapshot.sessions.isEmpty()) {
                selectSession(currentSnapshot.topAttentionSession(), false);
            }
        } else if (mobileStageOpen) {
            leftScroll.setVisibility(View.GONE);
            rightStage.setVisibility(View.VISIBLE);
            stageBackBtn.setVisibility(View.VISIBLE);
            rightLp.width = ViewGroup.LayoutParams.MATCH_PARENT;
            rightLp.weight = 1.0f;
            rightLp.setMarginStart(0);
            rightStage.setLayoutParams(rightLp);
        } else {
            leftScroll.setVisibility(View.VISIBLE);
            rightStage.setVisibility(View.GONE);
            stageBackBtn.setVisibility(View.GONE);
            leftLp.width = ViewGroup.LayoutParams.MATCH_PARENT;
            leftLp.weight = 1.0f;
            leftScroll.setLayoutParams(leftLp);
        }
    }

    private void setStageTab(boolean showPreview) {
        previewTabActive = showPreview;
        stagePaneTerm.setVisibility(showPreview ? View.GONE : View.VISIBLE);
        stagePanePreview.setVisibility(showPreview ? View.VISIBLE : View.GONE);
        stageTabTerm.setBackgroundResource(showPreview ? R.drawable.bg_oled_chip : R.drawable.bg_oled_primary_btn);
        stageTabTerm.setTextColor(getColor(showPreview ? R.color.text_muted : R.color.text_primary));
        stageTabPreview.setBackgroundResource(showPreview ? R.drawable.bg_oled_primary_btn : R.drawable.bg_oled_chip);
        stageTabPreview.setTextColor(getColor(showPreview ? R.color.text_primary : R.color.text_muted));
    }

    private void updateClock() {
        Date now = new Date();
        clockView.setText(new SimpleDateFormat("HH:mm", Locale.US).format(now));
        dateView.setText(new SimpleDateFormat("EEE MMM d", Locale.US).format(now));
    }

    private void startLiveSync() {
        if (!sseRunning.compareAndSet(false, true)) return;
        fetchOnceAsync();
        sseThread = new Thread(new Runnable() {
            @Override
            public void run() {
                long backoffMs = 2000L;
                while (sseRunning.get()) {
                    boolean connected = FleetClient.streamEventsOnce(
                            LauncherActivity.this,
                            new FleetClient.SseListener() {
                                @Override
                                public void onSnapshot(final FleetModels.FleetSnapshot snap) {
                                    mainHandler.post(new Runnable() {
                                        @Override
                                        public void run() {
                                            setSseLive(true);
                                            currentSnapshot = snap;
                                            renderSnapshot(snap);
                                        }
                                    });
                                }
                            },
                            sseRunning);
                    if (!sseRunning.get()) break;
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            setSseLive(false);
                        }
                    });
                    FleetModels.FleetSnapshot poll = FleetClient.fetchStatus(LauncherActivity.this);
                    if (poll != null) {
                        final FleetModels.FleetSnapshot snap = poll;
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                currentSnapshot = snap;
                                renderSnapshot(snap);
                            }
                        });
                    }
                    try {
                        Thread.sleep(connected ? 2000L : backoffMs);
                    } catch (InterruptedException ignored) {
                        break;
                    }
                    backoffMs = Math.min(backoffMs * 2L, 15000L);
                }
            }
        }, "rex-launcher-sse");
        sseThread.start();
    }

    private void stopLiveSync() {
        sseRunning.set(false);
        if (sseThread != null) {
            sseThread.interrupt();
            sseThread = null;
        }
    }

    private void setSseLive(boolean live) {
        ssePillView.setText(live ? "● live" : "○ sync");
        ssePillView.setTextColor(getColor(live ? R.color.status_ok : R.color.text_muted));
    }

    private void fetchOnceAsync() {
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.FleetSnapshot snap = FleetClient.fetchStatus(LauncherActivity.this);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (snap != null) {
                            currentSnapshot = snap;
                            renderSnapshot(snap);
                        } else {
                            setSseLive(false);
                        }
                    }
                });
            }
        });
    }

    private void renderSnapshot(FleetModels.FleetSnapshot snap) {
        String hostLine = snap.formatHostDots();
        if (snap.kilnReachable) {
            hostLine += " · " + snap.kilnClaimsCount + " claims";
        }
        hostsView.setText(hostLine);

        // Kiln Decisions
        kilnList.removeAllViews();
        if (snap.kilnDecisions.isEmpty()) {
            kilnSection.setVisibility(View.GONE);
        } else {
            kilnSection.setVisibility(View.VISIBLE);
            kilnHeader.setText("KILN DECISIONS (" + snap.kilnDecisions.size() + " OPEN)");
            for (FleetModels.KilnDecision d : snap.kilnDecisions) {
                kilnList.addView(buildKilnCard(d));
            }
        }

        // Rex Sessions
        sessionsList.removeAllViews();
        int blocked = snap.blockedCount();
        sessionsHeader.setText("REX FLEET · " + snap.sessions.size() + " SESSIONS"
                + (blocked > 0 ? " · " + blocked + " BLOCKED" : "")
                + " · SWIPE → APPROVE · ← BEAM");
        if (snap.sessions.isEmpty()) {
            renderEmptySessions();
        } else {
            for (FleetModels.SessionInfo s : snap.sessions) {
                sessionsList.addView(buildSessionCard(s));
            }
        }

        // Live Dev Ports
        portsRow.removeAllViews();
        if (snap.ports.isEmpty()) {
            portsSection.setVisibility(View.GONE);
        } else {
            portsSection.setVisibility(View.VISIBLE);
            for (FleetModels.PortEntry p : snap.ports) {
                portsRow.addView(buildPortPill(p, snap));
            }
        }

        // Refresh selection if unfolded and nothing selected yet, or update selected metadata.
        if (selectedSession != null) {
            for (FleetModels.SessionInfo s : snap.sessions) {
                if (s.uniqueKey().equals(selectedSession.uniqueKey())) {
                    selectedSession = s;
                    stageSessionTitle.setText(FleetModels.statusGlyph(s.status) + " [" + s.host + "] " + s.displayTitle());
                    break;
                }
            }
        } else if (isUnfolded && !snap.sessions.isEmpty()) {
            selectSession(snap.topAttentionSession(), false);
        }

        if (searchOverlay.getVisibility() == View.VISIBLE) {
            renderSearchResults(searchInput.getText().toString().trim());
        }
    }

    private void renderEmptySessions() {
        sessionsList.removeAllViews();
        TextView empty = new TextView(this);
        empty.setText("No live Rex sessions yet — tap + to spawn or ↻ sync.");
        empty.setTextColor(getColor(R.color.text_muted));
        empty.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        empty.setTypeface(Typeface.MONOSPACE);
        empty.setPadding(dp(12), dp(14), dp(12), dp(14));
        empty.setBackgroundResource(R.drawable.bg_oled_card);
        sessionsList.addView(empty);
    }

    private View buildKilnCard(final FleetModels.KilnDecision d) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundResource(R.drawable.bg_oled_card);
        card.setPadding(dp(10), dp(8), dp(10), dp(8));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(6);
        card.setLayoutParams(lp);

        TextView q = new TextView(this);
        q.setText("⚠ " + d.question);
        q.setTextColor(getColor(R.color.text_primary));
        q.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        q.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        card.addView(q);

        if (d.context != null && !d.context.isEmpty()) {
            TextView ctxView = new TextView(this);
            ctxView.setText(d.context);
            ctxView.setTextColor(getColor(R.color.text_muted));
            ctxView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10);
            ctxView.setTypeface(Typeface.MONOSPACE);
            card.addView(ctxView);
        }

        LinearLayout optsRow = new LinearLayout(this);
        optsRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams olp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        olp.topMargin = dp(6);
        optsRow.setLayoutParams(olp);

        int limit = Math.min(d.options.size(), 3);
        for (int i = 0; i < limit; i++) {
            final FleetModels.KilnOption opt = d.options.get(i);
            Button btn = makeMiniButton(opt.label, R.color.accent_blue, true);
            btn.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    vibrateTick();
                    showToast("Answering Kiln: " + opt.label, false);
                    FleetClient.runAsync(new Runnable() {
                        @Override
                        public void run() {
                            final FleetModels.ActionResult res = FleetClient.answerKiln(LauncherActivity.this, d.id, opt.value);
                            mainHandler.post(new Runnable() {
                                @Override
                                public void run() {
                                    showToast(res.ok ? "Kiln answered: " + opt.label : ("Kiln error: " + res.message), !res.ok);
                                    fetchOnceAsync();
                                }
                            });
                        }
                    });
                }
            });
            optsRow.addView(btn);
        }
        card.addView(optsRow);
        return card;
    }

    private View buildSessionCard(final FleetModels.SessionInfo s) {
        final LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundResource(R.drawable.bg_oled_card);
        card.setPadding(dp(10), dp(8), dp(10), dp(8));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(6);
        card.setLayoutParams(lp);

        // Header row: status glyph + [host] + label + status pill
        LinearLayout head = new LinearLayout(this);
        head.setOrientation(LinearLayout.HORIZONTAL);
        head.setGravity(Gravity.CENTER_VERTICAL);

        TextView title = new TextView(this);
        title.setText(FleetModels.statusGlyph(s.status) + " [" + s.host + "] " + s.displayTitle());
        title.setTextColor(statusColor(s.status));
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        title.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        title.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        head.addView(title);

        TextView badge = new TextView(this);
        badge.setText(s.status.toUpperCase(Locale.US));
        badge.setTextColor(statusColor(s.status));
        badge.setTextSize(TypedValue.COMPLEX_UNIT_SP, 9);
        badge.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        badge.setBackgroundResource(R.drawable.bg_oled_chip);
        badge.setPadding(dp(6), dp(2), dp(6), dp(2));
        head.addView(badge);
        card.addView(head);

        if (s.attentionMessage != null && !s.attentionMessage.isEmpty()) {
            TextView msg = new TextView(this);
            msg.setText(s.attentionMessage);
            msg.setTextColor(getColor(R.color.text_muted));
            msg.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
            msg.setTypeface(Typeface.MONOSPACE);
            msg.setMaxLines(2);
            LinearLayout.LayoutParams mlp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            mlp.topMargin = dp(3);
            msg.setLayoutParams(mlp);
            card.addView(msg);
        }

        // Action row: Chompy ↗ | Peek | Approve (if blocked/error) | Beam
        LinearLayout actions = new LinearLayout(this);
        actions.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams alp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        alp.topMargin = dp(6);
        actions.setLayoutParams(alp);

        Button openBtn = makeMiniButton("Open ↗", R.color.text_primary, true);
        openBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                ChompyLauncher.openSession(LauncherActivity.this, s);
            }
        });
        actions.addView(openBtn);

        Button peekBtn = makeMiniButton("Peek", R.color.accent_blue, false);
        peekBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                selectSession(s, true);
            }
        });
        actions.addView(peekBtn);

        if (s.needsAttention()) {
            Button approveBtn = makeMiniButton("Approve", R.color.status_ok, false);
            approveBtn.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    performApprove(s);
                }
            });
            actions.addView(approveBtn);
        }

        Button beamBtn = makeMiniButton("Beam", R.color.text_muted, false);
        beamBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                performBeam(s);
            }
        });
        actions.addView(beamBtn);
        card.addView(actions);

        // Swipe right -> Approve (y), Swipe left -> Beam -> Desk, Tap -> select (unfolded) or Chompy OPEN_PANE (folded)
        card.setOnTouchListener(new View.OnTouchListener() {
            private float downX;
            private float downY;
            private boolean swiped;

            @Override
            public boolean onTouch(View v, MotionEvent ev) {
                switch (ev.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        downX = ev.getRawX();
                        downY = ev.getRawY();
                        swiped = false;
                        return false;
                    case MotionEvent.ACTION_MOVE: {
                        float dx = ev.getRawX() - downX;
                        float dy = ev.getRawY() - downY;
                        if (Math.abs(dx) > dp(24) && Math.abs(dx) > Math.abs(dy) * 1.4f) {
                            v.setTranslationX(Math.max(-dp(96), Math.min(dp(96), dx * 0.5f)));
                            swiped = true;
                            return true;
                        }
                        return false;
                    }
                    case MotionEvent.ACTION_UP:
                    case MotionEvent.ACTION_CANCEL: {
                        float dx = ev.getRawX() - downX;
                        v.animate().translationX(0f).setDuration(140).start();
                        if (swiped) {
                            if (dx > dp(72)) {
                                performApprove(s);
                            } else if (dx < -dp(72)) {
                                performBeam(s);
                            }
                            return true;
                        }
                        return false;
                    }
                    default:
                        return false;
                }
            }
        });

        card.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (isUnfolded) {
                    selectSession(s, true);
                } else {
                    ChompyLauncher.openSession(LauncherActivity.this, s);
                }
            }
        });

        return card;
    }

    private View buildPortPill(final FleetModels.PortEntry p, final FleetModels.FleetSnapshot snap) {
        Button pill = makeMiniButton(p.host + ":" + p.port + (p.process.isEmpty() ? "" : " " + p.process),
                R.color.accent_blue, false);
        pill.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                String url = resolvePortUrl(p, snap);
                if (isUnfolded) {
                    openPortInStage(url);
                } else {
                    ChompyLauncher.openUrlInBrowser(LauncherActivity.this, url);
                }
            }
        });
        return pill;
    }

    private String resolvePortUrl(FleetModels.PortEntry p, FleetModels.FleetSnapshot snap) {
        if (p.tailnetUrl != null && !p.tailnetUrl.isEmpty()) return p.tailnetUrl;
        String base = (snap != null && snap.activeBaseUrl != null && !snap.activeBaseUrl.isEmpty())
                ? snap.activeBaseUrl
                : BridgePrefs.getActiveUrl(this);
        if (p.pathUrl != null && !p.pathUrl.isEmpty()) {
            return base + p.pathUrl;
        }
        return base + "/p/" + p.host + "/" + p.port + "/";
    }

    private void openPortInStage(String url) {
        currentPreviewUrl = url;
        stagePreviewUrl.setText(url);
        setStageTab(true);
        if (!isUnfolded) {
            mobileStageOpen = true;
            applyFoldLayout(getResources().getConfiguration());
        }
        stageWebView.loadUrl(url);
    }

    private void selectSession(FleetModels.SessionInfo s, boolean openOnCover) {
        selectedSession = s;
        if (s == null) return;
        stageSessionTitle.setText(FleetModels.statusGlyph(s.status) + " [" + s.host + "] " + s.displayTitle());
        stageSessionPwd.setText("Loading peek…");
        stagePeekOutput.setText("Connecting to " + s.host + "/" + s.displayTitle() + "…");
        setStageTab(false);
        if (!isUnfolded && openOnCover) {
            mobileStageOpen = true;
            applyFoldLayout(getResources().getConfiguration());
        }
        refreshSelectedPeek(true);
    }

    private void refreshSelectedPeek(final boolean scrollBottom) {
        final FleetModels.SessionInfo target = selectedSession;
        if (target == null) return;
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.fetchPeek(
                        LauncherActivity.this, target.host, target.id, 60);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (selectedSession == null || !selectedSession.uniqueKey().equals(target.uniqueKey())) {
                            return;
                        }
                        if (res.ok && res.json != null) {
                            String pwd = res.json.optString("pwd", "");
                            String text = res.json.optString("text", "");
                            stageSessionPwd.setText(pwd.isEmpty() ? (target.host + " · " + target.status) : pwd);
                            stagePeekOutput.setText(text.isEmpty() ? "(empty scrollback)" : text);
                            if (scrollBottom) {
                                stagePeekScroll.post(new Runnable() {
                                    @Override
                                    public void run() {
                                        stagePeekScroll.fullScroll(View.FOCUS_DOWN);
                                    }
                                });
                            }
                        } else {
                            stageSessionPwd.setText("Peek unavailable: " + res.message);
                        }
                    }
                });
            }
        });
    }

    private void sendInlineReply() {
        if (selectedSession == null) {
            showToast("Select a session first", true);
            return;
        }
        final String text = stageReplyInput.getText().toString().trim();
        if (text.isEmpty()) return;
        final FleetModels.SessionInfo target = selectedSession;
        stageReplyInput.setText("");
        vibrateTick();
        showToast("Sending to " + target.displayTitle() + "…", false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendTextInput(
                        LauncherActivity.this, target.host, target.id, text);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        showToast(res.ok ? ("Sent to " + target.displayTitle()) : ("Send failed: " + res.message), !res.ok);
                        mainHandler.postDelayed(new Runnable() {
                            @Override
                            public void run() {
                                refreshSelectedPeek(true);
                            }
                        }, 450);
                    }
                });
            }
        });
    }

    private void performApprove(final FleetModels.SessionInfo s) {
        vibrateTick();
        showToast("Approving " + s.displayTitle() + "…", false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendApprove(LauncherActivity.this, s.host, s.id);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        showToast(res.ok ? ("Approved " + s.displayTitle()) : ("Approve failed: " + res.message), !res.ok);
                        fetchOnceAsync();
                        if (selectedSession != null && selectedSession.uniqueKey().equals(s.uniqueKey())) {
                            refreshSelectedPeek(true);
                        }
                    }
                });
            }
        });
    }

    private void performDeny(final FleetModels.SessionInfo s) {
        vibrateTick();
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendDeny(LauncherActivity.this, s.host, s.id);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        showToast(res.ok ? ("Denied " + s.displayTitle()) : ("Deny failed: " + res.message), !res.ok);
                        refreshSelectedPeek(true);
                    }
                });
            }
        });
    }

    private void performInterrupt(final FleetModels.SessionInfo s) {
        vibrateTick();
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendInterrupt(LauncherActivity.this, s.host, s.id);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        showToast(res.ok ? ("Sent Ctrl+C to " + s.displayTitle()) : ("Ctrl+C failed: " + res.message), !res.ok);
                        refreshSelectedPeek(true);
                    }
                });
            }
        });
    }

    private void performBeam(final FleetModels.SessionInfo s) {
        vibrateTick();
        showToast("Beaming " + s.displayTitle() + " → Desk…", false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.beamSession(LauncherActivity.this, s.host, s.id);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        showToast(res.ok ? ("Beamed " + s.displayTitle() + " → Desk") : ("Beam failed: " + res.message), !res.ok);
                    }
                });
            }
        });
    }

    private void renderSearchResults(final String query) {
        searchResults.removeAllViews();
        String qLower = query.toLowerCase(Locale.US);

        // 1. Matching Rex Sessions
        if (currentSnapshot != null) {
            boolean addedHeader = false;
            for (final FleetModels.SessionInfo s : currentSnapshot.sessions) {
                if ((s.displayTitle() + " " + s.host + " " + s.status + " " + s.attentionMessage)
                        .toLowerCase(Locale.US).contains(qLower)) {
                    if (!addedHeader) {
                        searchResults.addView(makeSectionLabel("REX SESSIONS"));
                        addedHeader = true;
                    }
                    searchResults.addView(makeSearchRow(
                            FleetModels.statusGlyph(s.status) + " [" + s.host + "] " + s.displayTitle(),
                            s.status + (s.attentionMessage.isEmpty() ? "" : " · " + s.attentionMessage),
                            null,
                            new View.OnClickListener() {
                                @Override
                                public void onClick(View v) {
                                    searchInput.setText("");
                                    hideKeyboard(searchInput);
                                    ChompyLauncher.openSession(LauncherActivity.this, s);
                                }
                            }));
                }
            }

            // 2. Matching Dev Ports
            boolean portHeader = false;
            for (final FleetModels.PortEntry p : currentSnapshot.ports) {
                if ((p.host + ":" + p.port + " " + p.process).toLowerCase(Locale.US).contains(qLower)) {
                    if (!portHeader) {
                        searchResults.addView(makeSectionLabel("LIVE PORT MESH"));
                        portHeader = true;
                    }
                    searchResults.addView(makeSearchRow(
                            "🌐 " + p.host + ":" + p.port,
                            p.process.isEmpty() ? "Open via Port Mesh" : p.process,
                            null,
                            new View.OnClickListener() {
                                @Override
                                public void onClick(View v) {
                                    String url = resolvePortUrl(p, currentSnapshot);
                                    searchInput.setText("");
                                    hideKeyboard(searchInput);
                                    if (isUnfolded) {
                                        openPortInStage(url);
                                    } else {
                                        ChompyLauncher.openUrlInBrowser(LauncherActivity.this, url);
                                    }
                                }
                            }));
                }
            }
        }

        // 3. Matching Installed Android Apps
        boolean appHeader = false;
        int appCount = 0;
        for (final AppCatalog.AppEntry app : allApps) {
            if (app.matches(qLower)) {
                if (!appHeader) {
                    searchResults.addView(makeSectionLabel("ANDROID APPS"));
                    appHeader = true;
                }
                searchResults.addView(makeSearchRow(
                        app.label,
                        app.packageName,
                        app.icon,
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

        // 4. Direct Fleet Voice-Dispatch Action
        searchResults.addView(makeSectionLabel("FLEET COMMAND"));
        searchResults.addView(makeSearchRow(
                "⚡ Dispatch: \"" + query + "\"",
                "Run via /api/action/voice-dispatch (approve, spawn, tell, beam…)",
                null,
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
                        appsAdapter = new AppGridAdapter(loaded);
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
            dockLayout.addView(makeDockItem(app.label, app.icon, new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    if (ChompyLauncher.PKG_CHOMPY.equals(app.packageName)
                            || ChompyLauncher.PKG_RHUBARB.equals(app.packageName)) {
                        FleetClient.disownAllAsync(LauncherActivity.this);
                    }
                    app.launch(LauncherActivity.this);
                }
            }));
        }
        // Final dock button: All Apps drawer toggle
        dockLayout.addView(makeDockTextItem("Apps", "▦", new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                boolean open = appsOverlay.getVisibility() != View.VISIBLE;
                searchOverlay.setVisibility(View.GONE);
                appsOverlay.setVisibility(open ? View.VISIBLE : View.GONE);
            }
        }));
    }

    private View makeDockItem(String label, android.graphics.drawable.Drawable icon, View.OnClickListener click) {
        LinearLayout item = new LinearLayout(this);
        item.setOrientation(LinearLayout.VERTICAL);
        item.setGravity(Gravity.CENTER);
        item.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        item.setPadding(dp(4), dp(2), dp(4), dp(2));

        ImageView iv = new ImageView(this);
        iv.setLayoutParams(new LinearLayout.LayoutParams(dp(36), dp(36)));
        if (icon != null) iv.setImageDrawable(icon);
        item.addView(iv);

        TextView tv = new TextView(this);
        tv.setText(label);
        tv.setTextColor(getColor(R.color.text_muted));
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10);
        tv.setTypeface(Typeface.MONOSPACE);
        tv.setMaxLines(1);
        tv.setGravity(Gravity.CENTER);
        item.addView(tv);

        item.setOnClickListener(click);
        return item;
    }

    private View makeDockTextItem(String label, String glyph, View.OnClickListener click) {
        LinearLayout item = new LinearLayout(this);
        item.setOrientation(LinearLayout.VERTICAL);
        item.setGravity(Gravity.CENTER);
        item.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        item.setPadding(dp(4), dp(2), dp(4), dp(2));

        TextView icon = new TextView(this);
        icon.setText(glyph);
        icon.setTextColor(getColor(R.color.accent_blue));
        icon.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        icon.setGravity(Gravity.CENTER);
        icon.setLayoutParams(new LinearLayout.LayoutParams(dp(36), dp(36)));
        icon.setBackgroundResource(R.drawable.bg_oled_chip);
        item.addView(icon);

        TextView tv = new TextView(this);
        tv.setText(label);
        tv.setTextColor(getColor(R.color.text_muted));
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10);
        tv.setTypeface(Typeface.MONOSPACE);
        tv.setMaxLines(1);
        tv.setGravity(Gravity.CENTER);
        item.addView(tv);

        item.setOnClickListener(click);
        return item;
    }

    private void showQuickSpawnDialog() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(16), dp(12), dp(16), dp(4));

        final EditText hostEt = new EditText(this);
        hostEt.setHint("Host (auto, britton-desktop, aspen3, aspen1…)");
        hostEt.setText("auto");
        hostEt.setTypeface(Typeface.MONOSPACE);
        box.addView(hostEt);

        final EditText agentEt = new EditText(this);
        agentEt.setHint("Agent (agy, claude, omp, codex, shell)");
        agentEt.setText("agy");
        agentEt.setTypeface(Typeface.MONOSPACE);
        box.addView(agentEt);

        final EditText cwdEt = new EditText(this);
        cwdEt.setHint("Directory (e.g. ~/git/onix-core)");
        cwdEt.setText("~/git/onix-core");
        cwdEt.setTypeface(Typeface.MONOSPACE);
        box.addView(cwdEt);

        final EditText promptEt = new EditText(this);
        promptEt.setHint("Optional initial prompt");
        promptEt.setTypeface(Typeface.MONOSPACE);
        box.addView(promptEt);

        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle("Spawn Fleet Agent")
                .setView(box)
                .setPositiveButton("Launch", new DialogInterface.OnClickListener() {
                    @Override
                    public void onClick(DialogInterface dialog, int which) {
                        final String host = hostEt.getText().toString().trim();
                        final String agent = agentEt.getText().toString().trim();
                        final String cwd = cwdEt.getText().toString().trim();
                        final String prompt = promptEt.getText().toString().trim();
                        showToast("Spawning " + agent + "…", false);
                        FleetClient.runAsync(new Runnable() {
                            @Override
                            public void run() {
                                final FleetModels.ActionResult res = FleetClient.spawnSession(
                                        LauncherActivity.this, host, agent, cwd, "", prompt);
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
                                                    showToast("Pulled " + text.length() + " chars to Pixel clipboard", false);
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
                                            showToast(res.ok ? ("Pushed " + payload.length() + " chars to fleet")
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
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10);
        tv.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        tv.setPadding(dp(4), dp(8), dp(4), dp(4));
        return tv;
    }

    private View makeSearchRow(String title, String subtitle, android.graphics.drawable.Drawable icon, View.OnClickListener click) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setBackgroundResource(R.drawable.bg_oled_card);
        row.setPadding(dp(10), dp(8), dp(10), dp(8));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(5);
        row.setLayoutParams(lp);

        if (icon != null) {
            ImageView iv = new ImageView(this);
            LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(28), dp(28));
            ilp.setMarginEnd(dp(10));
            iv.setLayoutParams(ilp);
            iv.setImageDrawable(icon);
            row.addView(iv);
        }

        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));

        TextView t = new TextView(this);
        t.setText(title);
        t.setTextColor(getColor(R.color.text_primary));
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        t.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        col.addView(t);

        if (subtitle != null && !subtitle.isEmpty()) {
            TextView sub = new TextView(this);
            sub.setText(subtitle);
            sub.setTextColor(getColor(R.color.text_muted));
            sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10);
            sub.setTypeface(Typeface.MONOSPACE);
            sub.setMaxLines(1);
            col.addView(sub);
        }

        row.addView(col);
        row.setOnClickListener(click);
        return row;
    }

    private Button makeMiniButton(String label, int colorRes, boolean primary) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextColor(getColor(colorRes));
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        b.setTypeface(Typeface.MONOSPACE);
        b.setBackgroundResource(primary ? R.drawable.bg_oled_primary_btn : R.drawable.bg_oled_chip);
        b.setMinWidth(0);
        b.setMinimumWidth(0);
        b.setMinHeight(0);
        b.setMinimumHeight(0);
        b.setPadding(dp(9), dp(4), dp(9), dp(4));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(28));
        lp.setMarginEnd(dp(6));
        b.setLayoutParams(lp);
        return b;
    }

    private int statusColor(String status) {
        if (status == null) return getColor(R.color.text_muted);
        switch (status.toLowerCase(Locale.US)) {
            case "blocked": return getColor(R.color.status_blocked);
            case "error": return getColor(R.color.status_error);
            case "working": return getColor(R.color.accent_blue);
            case "done": return getColor(R.color.status_ok);
            default: return getColor(R.color.text_primary);
        }
    }

    private void showToast(String msg, boolean err) {
        toastView.setText(msg);
        toastView.setTextColor(getColor(err ? R.color.status_error : R.color.accent_blue));
        toastView.setVisibility(View.VISIBLE);
        mainHandler.removeCallbacks(clearToastRunnable);
        mainHandler.postDelayed(clearToastRunnable, 3500L);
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
        private final List<AppCatalog.AppEntry> items;

        AppGridAdapter(List<AppCatalog.AppEntry> items) {
            this.items = items;
        }

        @Override
        public int getCount() {
            return items.size();
        }

        @Override
        public Object getItem(int position) {
            return items.get(position);
        }

        @Override
        public long getItemId(int position) {
            return position;
        }

        @Override
        public View getView(int position, View convertView, ViewGroup parent) {
            final AppCatalog.AppEntry app = items.get(position);
            LinearLayout cell = new LinearLayout(LauncherActivity.this);
            cell.setOrientation(LinearLayout.VERTICAL);
            cell.setGravity(Gravity.CENTER);
            cell.setPadding(dp(4), dp(6), dp(4), dp(6));

            ImageView iv = new ImageView(LauncherActivity.this);
            iv.setLayoutParams(new LinearLayout.LayoutParams(dp(44), dp(44)));
            if (app.icon != null) iv.setImageDrawable(app.icon);
            cell.addView(iv);

            TextView tv = new TextView(LauncherActivity.this);
            tv.setText(app.label);
            tv.setTextColor(getColor(R.color.text_primary));
            tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10);
            tv.setTypeface(Typeface.MONOSPACE);
            tv.setMaxLines(2);
            tv.setGravity(Gravity.CENTER);
            LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            tlp.topMargin = dp(4);
            tv.setLayoutParams(tlp);
            cell.addView(tv);

            cell.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    appsOverlay.setVisibility(View.GONE);
                    app.launch(LauncherActivity.this);
                }
            });
            return cell;
        }
    }
}
