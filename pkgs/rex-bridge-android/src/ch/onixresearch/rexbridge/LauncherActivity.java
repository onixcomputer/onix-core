package ch.onixresearch.rexbridge;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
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
import android.window.BackEvent;
import android.window.OnBackAnimationCallback;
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
 * Calm, Minimalist, Wallpaper-Aware Android HOME Launcher where every Rex session
 * IS a first-class Android app icon on your Home screen and opens as its own standalone
 * Android Recents window ({@link SessionWindowActivity}).
 *
 * - Page 0 (Serene Home): Pure At-a-Glance date + single live whisper line, spacious squircle
 *   grid of Rex sessions (with warm-live glow rings) + pinned favorite Android apps, subtle
 *   2-page dot indicator, and floating glass pill dock.
 * - Swipe LEFT -> Page 1 (Fleet Space): Clean Material 3 host health pills, Kiln decisions,
 *   and Live Port Mesh cards. Swipe RIGHT or Back glides back to serene Page 0.
 * - Swipe UP anywhere -> All Apps, universal search, pin-to-home, and Fleet tools.
 * - Swipe DOWN anywhere -> Instant Spotlight search with keyboard ready.
 * - API 34+ Predictive Back smoothly scales/translates the App Drawer or Fleet Space with finger progress.
 */
public final class LauncherActivity extends Activity {
    private static final int UNFOLDED_DP_THRESHOLD = 580;
    private static final long DATE_TICK_MS = 30000L;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final AtomicBoolean sseRunning = new AtomicBoolean(false);
    private Thread sseThread;

    // Page 0: Home Canvas
    private FrameLayout rootLayout;
    private LinearLayout homeCanvas;
    private TextView dateView;
    private View liveDotView;
    private TextView whisperView;
    private LinearLayout kilnBanner;
    private TextView toastView;
    private GridView sessionsGrid;
    private LinearLayout dockLayout;

    // Page 1: Fleet / Kiln / Port Mesh Space
    private LinearLayout fleetPage;
    private TextView fleetPageSubtitle;
    private ScrollView fleetPageScroll;
    private LinearLayout fleetHostsRow;
    private LinearLayout fleetKilnContainer;
    private LinearLayout fleetPortsContainer;
    private LinearLayout fleetActionsRow;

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
    private final List<AppCatalog.AppEntry> pinnedHomeApps = new ArrayList<>();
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
            renderFleetPage(null);
        }

        applyFoldColumns(getResources().getConfiguration());
        loadAppsAsync();
        registerBackCallbacks();
    }

    @Override
    protected void onResume() {
        super.onResume();
        updateDateHeader();
        mainHandler.removeCallbacks(dateTicker);
        mainHandler.postDelayed(dateTicker, DATE_TICK_MS);
        applyFoldColumns(getResources().getConfiguration());
        // Immediately reflect any newly warm live sessions from RexSessionPool
        sessionGridAdapter.notifyDataSetChanged();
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
        if (fleetPage.getVisibility() == View.VISIBLE) {
            closeFleetPage();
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

    private void registerBackCallbacks() {
        if (Build.VERSION.SDK_INT >= 34) {
            registerPredictiveBackApi34();
        } else if (Build.VERSION.SDK_INT >= 33) {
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

    private void registerPredictiveBackApi34() {
        getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                OnBackInvokedDispatcher.PRIORITY_DEFAULT,
                new OnBackAnimationCallback() {
                    private boolean trackingDrawer = false;
                    private boolean trackingFleet = false;

                    @Override
                    public void onBackStarted(BackEvent backEvent) {
                        trackingDrawer = drawerOverlay.getVisibility() == View.VISIBLE;
                        trackingFleet = !trackingDrawer && fleetPage.getVisibility() == View.VISIBLE;
                        if (trackingDrawer) {
                            drawerOverlay.animate().cancel();
                        } else if (trackingFleet) {
                            fleetPage.animate().cancel();
                            homeCanvas.animate().cancel();
                        }
                    }

                    @Override
                    public void onBackProgressed(BackEvent backEvent) {
                        float p = backEvent != null ? backEvent.getProgress() : 0f;
                        if (trackingDrawer && drawerOverlay.getVisibility() == View.VISIBLE) {
                            float scale = 1.0f - (0.08f * p);
                            drawerOverlay.setScaleX(scale);
                            drawerOverlay.setScaleY(scale);
                            drawerOverlay.setTranslationY(dp(72) * p);
                            drawerOverlay.setAlpha(1.0f - (0.28f * p));
                        } else if (trackingFleet && fleetPage.getVisibility() == View.VISIBLE) {
                            float scale = 1.0f - (0.05f * p);
                            fleetPage.setScaleX(scale);
                            fleetPage.setScaleY(scale);
                            fleetPage.setTranslationX(dp(140) * p);
                            fleetPage.setAlpha(1.0f - (0.30f * p));
                            homeCanvas.setAlpha(0.35f + (0.65f * p));
                            homeCanvas.setTranslationX(-dp(48) * (1.0f - p));
                        }
                    }

                    @Override
                    public void onBackInvoked() {
                        trackingDrawer = false;
                        trackingFleet = false;
                        handleBackAction();
                    }

                    @Override
                    public void onBackCancelled() {
                        if (trackingDrawer && drawerOverlay.getVisibility() == View.VISIBLE) {
                            drawerOverlay.animate()
                                    .scaleX(1f)
                                    .scaleY(1f)
                                    .translationY(0f)
                                    .alpha(1f)
                                    .setDuration(140L)
                                    .setInterpolator(new DecelerateInterpolator())
                                    .start();
                        } else if (trackingFleet && fleetPage.getVisibility() == View.VISIBLE) {
                            fleetPage.animate()
                                    .scaleX(1f)
                                    .scaleY(1f)
                                    .translationX(0f)
                                    .alpha(1f)
                                    .setDuration(140L)
                                    .setInterpolator(new DecelerateInterpolator())
                                    .start();
                            homeCanvas.animate()
                                    .alpha(0.35f)
                                    .translationX(-dp(48))
                                    .setDuration(140L)
                                    .setInterpolator(new DecelerateInterpolator())
                                    .start();
                        }
                        trackingDrawer = false;
                        trackingFleet = false;
                    }
                });
    }

    private void handleBackAction() {
        if (drawerOverlay.getVisibility() == View.VISIBLE) {
            if (drawerSearch.getText().length() > 0) {
                drawerSearch.setText("");
                hideKeyboard(drawerSearch);
                resetDrawerTransform();
            } else {
                closeDrawer();
            }
            return;
        }
        if (fleetPage.getVisibility() == View.VISIBLE) {
            closeFleetPage();
        }
        // Launcher never finishes on Back.
    }

    private void bindViews() {
        rootLayout = findViewById(R.id.launcher_root);
        homeCanvas = findViewById(R.id.launcher_home_canvas);
        dateView = findViewById(R.id.launcher_date);
        liveDotView = findViewById(R.id.launcher_live_dot);
        whisperView = findViewById(R.id.launcher_whisper);
        kilnBanner = findViewById(R.id.launcher_kiln_banner);
        toastView = findViewById(R.id.launcher_toast);
        sessionsGrid = findViewById(R.id.launcher_sessions_grid);
        dockLayout = findViewById(R.id.launcher_dock);

        fleetPage = findViewById(R.id.launcher_fleet_page);
        fleetPageSubtitle = findViewById(R.id.fleet_page_subtitle);
        fleetPageScroll = findViewById(R.id.fleet_page_scroll);
        fleetHostsRow = findViewById(R.id.fleet_hosts_row);
        fleetKilnContainer = findViewById(R.id.fleet_kiln_container);
        fleetPortsContainer = findViewById(R.id.fleet_ports_container);
        fleetActionsRow = findViewById(R.id.fleet_actions_row);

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

    @SuppressLint("ClickableViewAccessibility")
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

        findViewById(R.id.launcher_page_dots).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                openFleetPage();
            }
        });

        findViewById(R.id.launcher_pixel_search).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                openDrawer(true);
            }
        });

        findViewById(R.id.launcher_pill_voice).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                startActivity(new Intent(LauncherActivity.this, AssistActivity.class));
            }
        });

        findViewById(R.id.launcher_pill_fleet).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                openFleetPage();
            }
        });

        findViewById(R.id.fleet_btn_back).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                closeFleetPage();
            }
        });

        findViewById(R.id.fleet_btn_spawn).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                showSpawnSheet();
            }
        });

        // Page 0 swipe gestures:
        // Swipe UP -> All Apps Drawer; Swipe DOWN -> Spotlight Search; Swipe LEFT -> Page 1 Fleet Space!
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
                        float dx = event.getRawX() - downX;
                        if (dx < -dp(56) && Math.abs(dx) > Math.abs(dy) * 1.3f) {
                            openFleetPage();
                            return true;
                        }
                        if (Math.abs(dy) > dp(52) && Math.abs(dy) > Math.abs(dx) * 1.4f) {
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
        homeCanvas.setOnTouchListener(homeSwipeListener);
        dockLayout.setOnTouchListener(homeSwipeListener);
        sessionsGrid.setOnTouchListener(homeSwipeListener);

        // Page 1 swipe gesture: Swipe RIGHT glides back to serene Page 0!
        View.OnTouchListener fleetSwipeListener = new View.OnTouchListener() {
            private float downX;
            private float downY;

            @Override
            public boolean onTouch(View v, MotionEvent event) {
                switch (event.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        downX = event.getRawX();
                        downY = event.getRawY();
                        return false;
                    case MotionEvent.ACTION_UP:
                        float dx = event.getRawX() - downX;
                        float dy = event.getRawY() - downY;
                        if (dx > dp(56) && Math.abs(dx) > Math.abs(dy) * 1.3f) {
                            closeFleetPage();
                            return true;
                        }
                        return false;
                    default:
                        return false;
                }
            }
        };
        fleetPage.setOnTouchListener(fleetSwipeListener);
        fleetPageScroll.setOnTouchListener(fleetSwipeListener);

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
        buildFleetActions();
    }

    private void buildDrawerTools() {
        drawerToolsRow.removeAllViews();
        drawerToolsRow.addView(makeToolPill("+ New Session", R.color.accent_blue, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeDrawer();
                showSpawnSheet();
            }
        }));
        drawerToolsRow.addView(makeToolPill("Fleet Space", R.color.m3_tertiary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                closeDrawer();
                openFleetPage();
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
                showPortsSheet();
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

    private void buildFleetActions() {
        fleetActionsRow.removeAllViews();
        fleetActionsRow.addView(makeToolPill("+ New Session", R.color.accent_blue, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                showSpawnSheet();
            }
        }));
        fleetActionsRow.addView(makeToolPill("Clipboard", R.color.text_secondary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                showClipboardMenu();
            }
        }));
        fleetActionsRow.addView(makeToolPill("Disown Desk", R.color.text_secondary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                FleetClient.disownAllAsync(LauncherActivity.this);
                showToast("Disowned desktop tiles", false);
            }
        }));
        fleetActionsRow.addView(makeToolPill("Refresh", R.color.status_ok, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
                fetchOnceAsync();
                showToast("Refreshing fleet…", false);
            }
        }));
        fleetActionsRow.addView(makeToolPill("Settings", R.color.text_muted, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                vibrateTick();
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

    // -------------------------------------------------------------------------
    // Calm 2-Page Transitions (Page 0 Home <-> Page 1 Fleet Space) & Drawer
    // -------------------------------------------------------------------------

    private void openFleetPage() {
        if (fleetPage.getVisibility() == View.VISIBLE) return;
        vibrateTick();
        renderFleetPage(currentSnapshot);
        int w = rootLayout.getWidth();
        if (w <= 0) w = getResources().getDisplayMetrics().widthPixels;

        fleetPage.animate().cancel();
        homeCanvas.animate().cancel();
        fleetPage.setScaleX(1f);
        fleetPage.setScaleY(1f);
        fleetPage.setAlpha(1f);
        fleetPage.setTranslationX(w);
        fleetPage.setVisibility(View.VISIBLE);

        fleetPage.animate()
                .translationX(0f)
                .setDuration(220L)
                .setInterpolator(new DecelerateInterpolator(2.0f))
                .start();
        homeCanvas.animate()
                .alpha(0.35f)
                .translationX(-dp(48))
                .setDuration(220L)
                .setInterpolator(new DecelerateInterpolator(2.0f))
                .start();
    }

    private void closeFleetPage() {
        if (fleetPage.getVisibility() != View.VISIBLE) return;
        int w = rootLayout.getWidth();
        if (w <= 0) w = getResources().getDisplayMetrics().widthPixels;

        fleetPage.animate().cancel();
        homeCanvas.animate().cancel();
        homeCanvas.animate()
                .alpha(1f)
                .translationX(0f)
                .setDuration(190L)
                .setInterpolator(new DecelerateInterpolator(2.0f))
                .start();
        fleetPage.animate()
                .translationX(w)
                .alpha(0.4f)
                .scaleX(1f)
                .scaleY(1f)
                .setDuration(190L)
                .setInterpolator(new DecelerateInterpolator(2.0f))
                .withEndAction(new Runnable() {
                    @Override
                    public void run() {
                        fleetPage.setVisibility(View.GONE);
                        fleetPage.setTranslationX(0f);
                        fleetPage.setAlpha(1f);
                        fleetPage.setScaleX(1f);
                        fleetPage.setScaleY(1f);
                    }
                })
                .start();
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
        resetDrawerTransform();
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
                .scaleX(0.96f)
                .scaleY(0.96f)
                .setDuration(160L)
                .setInterpolator(new DecelerateInterpolator())
                .withEndAction(new Runnable() {
                    @Override
                    public void run() {
                        drawerOverlay.setVisibility(View.GONE);
                        resetDrawerTransform();
                    }
                })
                .start();
    }

    private void resetDrawerTransform() {
        drawerOverlay.setAlpha(1f);
        drawerOverlay.setTranslationY(0f);
        drawerOverlay.setScaleX(1f);
        drawerOverlay.setScaleY(1f);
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
        sb.append(sseConnected).append('|').append(snap.kilnClaimsCount).append('|');
        for (FleetModels.HostInfo h : snap.hosts) {
            sb.append(h.name).append(':').append(h.reachable).append(':').append(h.sessionCount).append(',');
        }
        sb.append('|');
        for (FleetModels.KilnDecision d : snap.kilnDecisions) {
            sb.append(d.id).append(':').append(d.question).append(',');
        }
        sb.append('|');
        for (FleetModels.PortEntry p : snap.ports) {
            sb.append(p.host).append(':').append(p.port).append(':').append(p.process).append(',');
        }
        sb.append('#');
        RexSessionPool pool = RexSessionPool.getInstance(this);
        for (FleetModels.SessionInfo s : snap.sessions) {
            sb.append(s.uniqueKey()).append(':').append(s.status).append(':')
                    .append(s.displayTitle()).append(':').append(pool.isWarmLive(s.uniqueKey())).append(',');
        }
        return sb.toString();
    }

    private void renderSnapshot(FleetModels.FleetSnapshot snap, boolean force) {
        if (snap == null) {
            updateWhisper(null);
            renderFleetPage(null);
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

        renderFleetPage(snap);
    }

    private void renderKilnBanner(FleetModels.FleetSnapshot snap) {
        kilnBanner.removeAllViews();
        if (snap.kilnDecisions.isEmpty()) {
            kilnBanner.setVisibility(View.GONE);
            return;
        }
        kilnBanner.setVisibility(View.VISIBLE);
        final FleetModels.KilnDecision d = snap.kilnDecisions.get(0);
        populateKilnCard(kilnBanner, d);
    }

    private void populateKilnCard(LinearLayout container, final FleetModels.KilnDecision d) {
        TextView q = new TextView(this);
        q.setText(d.question);
        q.setTextColor(getColor(R.color.text_primary));
        q.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
        q.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        container.addView(q);

        if (d.context != null && !d.context.isEmpty()) {
            TextView ctxView = new TextView(this);
            ctxView.setText(d.context);
            ctxView.setTextColor(getColor(R.color.text_muted));
            ctxView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
            ctxView.setPadding(0, dp(3), 0, 0);
            container.addView(ctxView);
        }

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
        container.addView(row);
    }

    private void renderFleetPage(FleetModels.FleetSnapshot snap) {
        fleetHostsRow.removeAllViews();
        fleetKilnContainer.removeAllViews();
        fleetPortsContainer.removeAllViews();

        if (snap == null) {
            fleetPageSubtitle.setText("Connecting to Tailscale fleet…");
            fleetKilnContainer.addView(makeQuietCard("Connecting to Kiln…", "Waiting for fleet snapshot"));
            fleetPortsContainer.addView(makeQuietCard("No live dev ports", "Ports appear automatically when servers listen"));
            return;
        }

        int upCount = 0;
        for (FleetModels.HostInfo h : snap.hosts) {
            if (h.reachable) upCount++;
        }
        fleetPageSubtitle.setText(upCount + " hosts online · "
                + snap.sessions.size() + " sessions · "
                + snap.ports.size() + " live ports");

        // 1. Canonical Host Health Pills (bd · a3 · a1 · a2 · air · if)
        String[] canonicalOrder = new String[] { "bd", "a3", "a1", "a2", "air", "if" };
        Map<String, FleetModels.HostInfo> bySlug = new HashMap<>();
        for (FleetModels.HostInfo h : snap.hosts) {
            String slug = FleetModels.canonicalHostSlug(h.name, h.local, snap.activeBaseUrl);
            if (slug != null) {
                FleetModels.HostInfo prev = bySlug.get(slug);
                if (prev == null || (!prev.reachable && h.reachable)) {
                    bySlug.put(slug, h);
                }
            }
        }

        for (final String slug : canonicalOrder) {
            final FleetModels.HostInfo info = bySlug.get(slug);
            boolean reachable = info != null && info.reachable;
            int sessions = info != null ? info.sessionCount : 0;
            int attention = info != null ? info.attentionCount : 0;

            LinearLayout pill = new LinearLayout(this);
            pill.setOrientation(LinearLayout.HORIZONTAL);
            pill.setGravity(Gravity.CENTER_VERTICAL);
            pill.setBackgroundResource(attention > 0 ? R.drawable.bg_card_attention : R.drawable.bg_pill_filter);
            pill.setPadding(dp(11), dp(7), dp(12), dp(7));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.setMarginEnd(dp(8));
            pill.setLayoutParams(lp);

            View dot = new View(this);
            LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(dp(7), dp(7));
            dlp.setMarginEnd(dp(7));
            dot.setLayoutParams(dlp);
            dot.setBackgroundResource(R.drawable.bg_dot_circle);
            int dotCol = attention > 0 ? R.color.status_blocked
                    : (reachable ? R.color.status_ok : R.color.status_idle);
            dot.setBackgroundTintList(ColorStateList.valueOf(getColor(dotCol)));
            pill.addView(dot);

            TextView lbl = new TextView(this);
            lbl.setText(sessions > 0 ? (slug + " · " + sessions) : slug);
            lbl.setTextColor(getColor(reachable ? R.color.m3_on_surface : R.color.text_muted));
            lbl.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
            lbl.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            pill.addView(lbl);

            pill.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    vibrateTick();
                    showToast(slug + (reachable ? (" online · " + sessions + " sessions") : " offline"), !reachable);
                }
            });
            fleetHostsRow.addView(pill);
        }

        // 2. Kiln Decisions
        if (snap.kilnDecisions.isEmpty()) {
            String title = snap.kilnReachable ? "All clear" : "Kiln offline";
            String sub = snap.kilnReachable
                    ? (snap.kilnClaimsCount + " active claims · no pending decisions")
                    : "Will reconnect automatically via fleet SSE";
            fleetKilnContainer.addView(makeQuietCard(title, sub));
        } else {
            for (FleetModels.KilnDecision d : snap.kilnDecisions) {
                LinearLayout card = new LinearLayout(this);
                card.setOrientation(LinearLayout.VERTICAL);
                card.setBackgroundResource(R.drawable.bg_card_attention);
                card.setPadding(dp(14), dp(14), dp(14), dp(14));
                LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
                clp.bottomMargin = dp(8);
                card.setLayoutParams(clp);
                populateKilnCard(card, d);
                fleetKilnContainer.addView(card);
            }
        }

        // 3. Live Port Mesh Cards
        int portCards = 0;
        for (final FleetModels.PortEntry p : snap.ports) {
            final String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
            if (url == null || url.isEmpty()) continue;
            String slug = FleetModels.canonicalHostSlug(p.host, false, snap.activeBaseUrl);
            String title = ":" + p.port + (p.process.isEmpty() ? "" : " · " + p.process);
            String sub = (slug != null ? slug : p.host) + " · " + url;

            LinearLayout card = new LinearLayout(this);
            card.setOrientation(LinearLayout.HORIZONTAL);
            card.setGravity(Gravity.CENTER_VERTICAL);
            card.setBackgroundResource(R.drawable.bg_session_group);
            card.setPadding(dp(14), dp(12), dp(14), dp(12));
            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            clp.bottomMargin = dp(8);
            card.setLayoutParams(clp);

            FrameLayout iconCircle = new FrameLayout(this);
            LinearLayout.LayoutParams icLp = new LinearLayout.LayoutParams(dp(36), dp(36));
            icLp.setMarginEnd(dp(12));
            iconCircle.setLayoutParams(icLp);
            iconCircle.setBackgroundResource(R.drawable.bg_icon_circle);

            ImageView globe = new ImageView(this);
            FrameLayout.LayoutParams glp = new FrameLayout.LayoutParams(dp(18), dp(18));
            glp.gravity = Gravity.CENTER;
            globe.setLayoutParams(glp);
            globe.setImageResource(R.drawable.ic_globe);
            globe.setImageTintList(ColorStateList.valueOf(getColor(R.color.status_ok)));
            iconCircle.addView(globe);
            card.addView(iconCircle);

            LinearLayout col = new LinearLayout(this);
            col.setOrientation(LinearLayout.VERTICAL);
            col.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));

            TextView t = new TextView(this);
            t.setText(title);
            t.setTextColor(getColor(R.color.m3_on_surface));
            t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
            t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            t.setMaxLines(1);
            t.setEllipsize(TextUtils.TruncateAt.END);
            col.addView(t);

            TextView s = new TextView(this);
            s.setText(sub);
            s.setTextColor(getColor(R.color.m3_on_surface_variant));
            s.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
            s.setMaxLines(1);
            s.setEllipsize(TextUtils.TruncateAt.MIDDLE);
            col.addView(s);
            card.addView(col);

            card.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    vibrateTick();
                    ChompyLauncher.openUrlInBrowser(LauncherActivity.this, url);
                }
            });
            fleetPortsContainer.addView(card);
            portCards++;
        }
        if (portCards == 0) {
            fleetPortsContainer.addView(makeQuietCard(
                    "No live dev ports", "Listening dev servers across the tailnet show up here"));
        }
    }

    private View makeQuietCard(String title, String subtitle) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackgroundResource(R.drawable.bg_session_group);
        card.setPadding(dp(14), dp(12), dp(14), dp(12));

        TextView t = new TextView(this);
        t.setText(title);
        t.setTextColor(getColor(R.color.m3_on_surface));
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f);
        t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        card.addView(t);

        TextView s = new TextView(this);
        s.setText(subtitle);
        s.setTextColor(getColor(R.color.text_muted));
        s.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        s.setPadding(0, dp(2), 0, 0);
        card.addView(s);
        return card;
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

    // -------------------------------------------------------------------------
    // Material 3 Expressive Bottom Sheets (Zero AlertDialogs!)
    // -------------------------------------------------------------------------

    private void showSessionShortcutMenu(final FleetModels.SessionInfo s) {
        final String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                "Open Window",
                "Instant 0ms pooled libghostty session",
                R.drawable.ic_terminal,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        SessionWindowActivity.launch(LauncherActivity.this, s, baseUrl);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Open Split-Screen",
                "Launch side-by-side in Android Split-Screen",
                R.drawable.ic_split,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        SessionWindowActivity.launchSplitAdjacent(LauncherActivity.this, s, baseUrl);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Approve (send y)",
                "Confirm pending tool or prompt",
                R.drawable.ic_check,
                R.color.status_ok,
                new Runnable() {
                    @Override
                    public void run() {
                        approveSession(s);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Beam to Desktop",
                "Focus session tile on Niri desktop",
                R.drawable.ic_beam,
                R.color.m3_on_surface,
                new Runnable() {
                    @Override
                    public void run() {
                        beamSession(s);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Open full PTY in Chompy",
                "Hand off pane to Chompy client",
                R.drawable.ic_globe,
                R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        ChompyLauncher.openSession(LauncherActivity.this, s);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Send Interrupt (^C)",
                "Send SIGINT to active command",
                R.drawable.ic_close,
                R.color.m3_error,
                new Runnable() {
                    @Override
                    public void run() {
                        interruptSession(s);
                    }
                }));

        M3BottomSheet.showActions(
                this,
                s.cleanTitle(),
                s.resolvedHostName(baseUrl) + " · " + s.status,
                items);
    }

    private void showAppPinSheet(final AppCatalog.AppEntry app) {
        final boolean currentlyPinned = BridgePrefs.isPinnedHomePackage(this, app.packageName);
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                currentlyPinned ? "Unpin from Home" : "Pin to Home",
                currentlyPinned
                        ? "Remove from your calm Home grid"
                        : "Show alongside your Rex sessions on Home",
                currentlyPinned ? R.drawable.ic_close : R.drawable.ic_plus,
                currentlyPinned ? R.color.m3_error : R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        boolean pinned = BridgePrefs.togglePinnedHomePackage(LauncherActivity.this, app.packageName);
                        rebuildPinnedHomeApps();
                        showToast(pinned ? ("Pinned " + app.label + " to Home")
                                : ("Unpinned " + app.label), false);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Open " + app.label,
                app.packageName,
                R.drawable.ic_apps,
                R.color.m3_on_surface,
                new Runnable() {
                    @Override
                    public void run() {
                        closeDrawer();
                        launchAndroidApp(app);
                    }
                }));

        M3BottomSheet.showActions(this, app.label, app.packageName, items);
    }

    private void showPortsSheet() {
        if (currentSnapshot == null || currentSnapshot.ports.isEmpty()) {
            showToast("No live dev ports", false);
            return;
        }
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        for (final FleetModels.PortEntry p : currentSnapshot.ports) {
            final String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
            if (url == null || url.isEmpty()) continue;
            String slug = FleetModels.canonicalHostSlug(p.host, false, currentSnapshot.activeBaseUrl);
            String proc = (p.process != null && !p.process.isEmpty()) ? (" · " + p.process) : "";
            items.add(new M3BottomSheet.ActionItem(
                    ":" + p.port + proc,
                    (slug != null ? slug : p.host) + " · " + url,
                    R.drawable.ic_globe,
                    R.color.status_ok,
                    new Runnable() {
                        @Override
                        public void run() {
                            ChompyLauncher.openUrlInBrowser(LauncherActivity.this, url);
                        }
                    }));
        }
        if (items.isEmpty()) {
            showToast("No live dev ports", false);
            return;
        }
        M3BottomSheet.showActions(this, "Live Port Mesh", "Open Tailnet dev server in browser", items);
    }

    private void showSpawnSheet() {
        M3BottomSheet.showSpawnSheet(this, new M3BottomSheet.SpawnCallback() {
            @Override
            public void onSpawn(final String host, final String agent, final String cwd) {
                final String targetCwd = (cwd == null || cwd.trim().isEmpty()) ? "~" : cwd.trim();
                showToast("Spawning " + agent + " on " + host + "…", false);
                FleetClient.runAsync(new Runnable() {
                    @Override
                    public void run() {
                        final FleetModels.ActionResult res = FleetClient.spawnSession(
                                LauncherActivity.this, host, agent, targetCwd, "", "");
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                showToast(res.ok ? ("Spawned " + agent) : ("Spawn failed: " + res.message), !res.ok);
                                fetchOnceAsync();
                            }
                        });
                    }
                });
            }
        });
    }

    private void showClipboardMenu() {
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                "Pull Fleet Clipboard → Pixel",
                "Copy shared fleet clipboard to Android",
                R.drawable.ic_clipboard,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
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
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Push Pixel Clipboard → Fleet",
                "Share Android clipboard across hosts",
                R.drawable.ic_send,
                R.color.m3_on_surface,
                new Runnable() {
                    @Override
                    public void run() {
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
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Disown All Desktop Tiles",
                "Release Niri resize ownership for mobile",
                R.drawable.ic_beam,
                R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        FleetClient.disownAllAsync(LauncherActivity.this);
                        showToast("Disowned desktop tiles", false);
                    }
                }));

        M3BottomSheet.showActions(this, "Fleet Clipboard & Handoff", "Cross-device sync", items);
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
        final RexSessionPool pool = RexSessionPool.getInstance(this);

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
                    boolean warmLive = pool.isWarmLive(s.uniqueKey());
                    Bitmap ico = SessionIconFactory.createIcon(
                            this, s.cleanTitle(), s.hostSlug(baseUrl), s.status, warmLive);
                    drawerSearchResults.addView(makeSearchRowBitmap(
                            s.cleanTitle(),
                            s.resolvedHostName(baseUrl) + " · " + s.status + (warmLive ? " · live" : ""),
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
                View row = makeSearchRowDrawable(
                        app.label,
                        app.packageName,
                        app.icon,
                        new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                closeDrawer();
                                launchAndroidApp(app);
                            }
                        });
                row.setOnLongClickListener(new View.OnLongClickListener() {
                    @Override
                    public boolean onLongClick(View v) {
                        vibrateTick();
                        showAppPinSheet(app);
                        return true;
                    }
                });
                drawerSearchResults.addView(row);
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
                        rebuildPinnedHomeApps();
                        renderDock(dockApps);
                    }
                });
            }
        });
    }

    private void rebuildPinnedHomeApps() {
        pinnedHomeApps.clear();
        List<String> pinnedPkgs = BridgePrefs.getPinnedHomePackages(this);
        if (!pinnedPkgs.isEmpty() && !allApps.isEmpty()) {
            Map<String, AppCatalog.AppEntry> byPkg = new HashMap<>();
            for (AppCatalog.AppEntry app : allApps) {
                if (!byPkg.containsKey(app.packageName)) {
                    byPkg.put(app.packageName, app);
                }
            }
            for (String pkg : pinnedPkgs) {
                AppCatalog.AppEntry entry = byPkg.get(pkg);
                if (entry != null) {
                    pinnedHomeApps.add(entry);
                }
            }
        }
        sessionGridAdapter.notifyDataSetChanged();
    }

    private void launchAndroidApp(AppCatalog.AppEntry app) {
        if (app == null) return;
        vibrateTick();
        if (ChompyLauncher.PKG_CHOMPY.equals(app.packageName)
                || ChompyLauncher.PKG_RHUBARB.equals(app.packageName)) {
            FleetClient.disownAllAsync(LauncherActivity.this);
        }
        app.launch(LauncherActivity.this);
    }

    private void renderDock(List<AppCatalog.AppEntry> dockApps) {
        dockLayout.removeAllViews();
        for (final AppCatalog.AppEntry app : dockApps) {
            dockLayout.addView(makeDockAppItem(app.label, app.icon, new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    launchAndroidApp(app);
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
     * Renders every Rex session as a first-class Android squircle App Icon on the Home grid
     * (with warm-live glow indicators from {@link RexSessionPool}), followed by pinned favorite
     * Android apps from {@link BridgePrefs}, plus a subtle "+ New" icon at the end.
     */
    private final class SessionGridAdapter extends BaseAdapter {
        @Override
        public int getCount() {
            return homeSessions.size() + pinnedHomeApps.size() + 1;
        }

        @Override
        public Object getItem(int position) {
            if (position < homeSessions.size()) {
                return homeSessions.get(position);
            }
            int appIdx = position - homeSessions.size();
            if (appIdx < pinnedHomeApps.size()) {
                return pinnedHomeApps.get(appIdx);
            }
            return null;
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

            int sessionCount = homeSessions.size();
            int pinnedCount = pinnedHomeApps.size();

            // 1. Active Rex Session Squircle
            if (position < sessionCount) {
                final FleetModels.SessionInfo s = homeSessions.get(position);
                final String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
                String clean = s.cleanTitle();
                String slug = s.hostSlug(baseUrl);
                boolean warmLive = RexSessionPool.getInstance(LauncherActivity.this).isWarmLive(s.uniqueKey());

                ImageView iv = new ImageView(LauncherActivity.this);
                iv.setLayoutParams(new LinearLayout.LayoutParams(dp(62), dp(62)));
                iv.setImageBitmap(SessionIconFactory.createIcon(
                        LauncherActivity.this, clean, slug, s.status, warmLive));
                cell.addView(iv);

                cell.addView(makeIconLabel(clean));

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

            // 2. Pinned Favorite Android App
            int appIdx = position - sessionCount;
            if (appIdx < pinnedCount) {
                final AppCatalog.AppEntry app = pinnedHomeApps.get(appIdx);
                ImageView iv = new ImageView(LauncherActivity.this);
                LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(56), dp(56));
                ilp.topMargin = dp(3);
                ilp.bottomMargin = dp(3);
                iv.setLayoutParams(ilp);
                if (app.icon != null) {
                    iv.setImageDrawable(app.icon);
                }
                cell.addView(iv);

                cell.addView(makeIconLabel(app.label));

                cell.setOnClickListener(new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        launchAndroidApp(app);
                    }
                });

                cell.setOnLongClickListener(new View.OnLongClickListener() {
                    @Override
                    public boolean onLongClick(View v) {
                        vibrateTick();
                        showAppPinSheet(app);
                        return true;
                    }
                });
                return cell;
            }

            // 3. Final icon: Material You circular "+ New" action
            FrameLayout sq = new FrameLayout(LauncherActivity.this);
            LinearLayout.LayoutParams sqlp = new LinearLayout.LayoutParams(dp(56), dp(56));
            sqlp.topMargin = dp(3);
            sqlp.bottomMargin = dp(3);
            sq.setLayoutParams(sqlp);
            sq.setBackgroundResource(R.drawable.bg_icon_circle);

            ImageView plus = new ImageView(LauncherActivity.this);
            FrameLayout.LayoutParams plp = new FrameLayout.LayoutParams(dp(24), dp(24));
            plp.gravity = Gravity.CENTER;
            plus.setLayoutParams(plp);
            plus.setImageResource(R.drawable.ic_plus);
            plus.setImageTintList(ColorStateList.valueOf(getColor(R.color.m3_primary)));
            sq.addView(plus);
            cell.addView(sq);

            TextView lbl = makeIconLabel("New");
            lbl.setTextColor(getColor(R.color.m3_on_surface_variant));
            cell.addView(lbl);

            cell.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    vibrateTick();
                    showSpawnSheet();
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
                    closeDrawer();
                    launchAndroidApp(app);
                }
            });
            cell.setOnLongClickListener(new View.OnLongClickListener() {
                @Override
                public boolean onLongClick(View v) {
                    vibrateTick();
                    showAppPinSheet(app);
                    return true;
                }
            });
            return cell;
        }
    }
}
