package ch.onixresearch.rexbridge;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.Dialog;
import android.app.PendingIntent;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.ContentUris;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ShortcutInfo;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Outline;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.AlarmClock;
import android.provider.CalendarContract;
import android.provider.Settings;
import android.text.Editable;
import android.text.InputType;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.VelocityTracker;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.ViewOutlineProvider;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.animation.AlphaAnimation;
import android.view.animation.Animation;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.BaseAdapter;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.GridView;
import android.widget.HorizontalScrollView;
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
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Calm, Minimalist, Wallpaper-Aware Android HOME Launcher where every Rex session
 * IS a first-class Android app icon on your Home screen and opens as its own standalone
 * Android Recents window ({@link SessionWindowActivity}).
 *
 * - Page 0 (Serene Home): Material 3 At-a-Glance date + Apple Handoff Continuity Assist Chip,
 *   optional expandable 2x2 live libghostty-vt mini-terminal cards, spacious Liquid Glass
 *   superellipse grid of folders, Rex sessions (with warm-live glow rings), and pinned favorite
 *   Android apps, subtle 2-page dot indicator, floating glass dock, and Pixel search pill.
 * - 1:1 Finger-Tracked Interactive Gestures with 120Hz Spring Physics:
 *   - Swipe LEFT -> Page 1 (Fleet Space: hosts, Kiln decisions, live Port Mesh).
 *   - Swipe UP -> All Apps Drawer & Fleet tools.
 *   - Swipe DOWN -> Instant Spotlight search with keyboard ready.
 * - API 34+ Predictive Back smoothly scales/translates the App Drawer or Fleet Space with finger progress.
 */
public final class LauncherActivity extends Activity {
    private static final int UNFOLDED_DP_THRESHOLD = 580;
    private static final long DATE_TICK_MS = 30000L;

    // 1:1 Interactive Gesture Modes
    private static final int DRAG_NONE = 0;
    private static final int DRAG_OPEN_FLEET = 1;
    private static final int DRAG_CLOSE_FLEET = 2;
    private static final int DRAG_OPEN_DRAWER = 3;
    private static final int DRAG_CLOSE_DRAWER = 4;
    private static final int DRAG_OPEN_SPOTLIGHT = 5;

    private static final float SPRING_STIFFNESS = 340f;
    private static final float SPRING_DAMPING = 0.84f;
    private static final float SPRING_POP_STIFFNESS = 380f;
    private static final float SPRING_POP_DAMPING = 0.74f;

    // Direct Home Grid Drag-and-Drop Constants
    private static final int DRAG_START_SLOP_DP = 14;
    private static final long FOLDER_HOVER_DWELL_MS = 220L;
    private static final int TOP_DROP_NONE = 0;
    private static final int TOP_DROP_EXPAND = 1;
    private static final int TOP_DROP_REMOVE = 2;

    // Pro App Drawer Categories
    private static final String CAT_ALL = "All";
    private static final String CAT_COMMS = "Comms";
    private static final String CAT_MEDIA = "Media";
    private static final String CAT_PRODUCTIVITY = "Productivity";
    private static final String CAT_TOOLS = "Tools";
    private static final String CAT_GAMES = "Games";
    private static final String[] DRAWER_CATEGORIES = new String[] {
            CAT_ALL, CAT_COMMS, CAT_MEDIA, CAT_PRODUCTIVITY, CAT_TOOLS, CAT_GAMES
    };
    private static final int REQ_OPTIONAL_PERMS = 4201;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final AtomicBoolean sseRunning = new AtomicBoolean(false);
    private Thread sseThread;

    // Page 0: Home Canvas
    private FrameLayout rootLayout;
    private LinearLayout homeCanvas;
    private View glanceContainer;
    private TextView dateView;
    private ImageButton customizeBtn;
    private LinearLayout whisperRow;
    private View liveDotView;
    private TextView whisperView;
    private LinearLayout mediaControls;
    private TextView mediaPrevBtn;
    private TextView mediaPlayPauseBtn;
    private TextView mediaNextBtn;
    private TextView glanceSecondaryChip;
    private LinearLayout kilnBanner;
    private TextView toastView;
    private LinearLayout homeBody;
    private LinearLayout primaryColumn;
    private LinearLayout liveCardsRow;
    private GridView sessionsGrid;
    private ScrollView foldedWidgetsHost;
    private LinearLayout foldedWidgetsContainer;
    private LinearLayout widgetsColumn;
    private ScrollView widgetsScroll;
    private LinearLayout widgetsContainer;
    private TextView addWidgetBtn;
    private LinearLayout dockLayout;
    private LinearLayout pixelSearchPill;

    // Real Android AppWidgetHost Manager
    private LauncherWidgetHost widgetHost;

    // Direct Home Grid Drag-and-Drop Overlays
    private LinearLayout dragDropBar;
    private TextView dropExpandTarget;
    private TextView dropRemoveTarget;
    private FrameLayout dragGhost;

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
    private LinearLayout drawerBrowseChrome;
    private LinearLayout drawerPredictedRow;
    private LinearLayout drawerCategoryRow;
    private ScrollView drawerSearchResultsScroll;
    private LinearLayout drawerSearchResults;
    private FrameLayout drawerAppsFrame;
    private GridView drawerAppsGrid;
    private AlphaScrubberView drawerAlphaScrubber;
    private TextView drawerScrubBubble;

    // State
    private FleetModels.FleetSnapshot currentSnapshot;
    private FleetModels.SessionInfo handoffSession;
    private AtAGlanceEngine.GlanceSnapshot currentGlance;
    private final List<FleetModels.SessionInfo> homeSessions = new ArrayList<>();
    private final Map<String, FleetModels.SessionInfo> sessionsByKey = new LinkedHashMap<>();
    private final List<AppCatalog.AppEntry> pinnedHomeApps = new ArrayList<>();
    private final Map<String, AppCatalog.AppEntry> appsByPackage = new HashMap<>();
    private final Map<String, String> appCategoryCache = new HashMap<>();
    private final List<HomeGridItem> homeItems = new ArrayList<>();
    private List<AppCatalog.AppEntry> allApps = new ArrayList<>();
    private final List<AppCatalog.AppEntry> filteredDrawerApps = new ArrayList<>();
    private List<AppCatalog.AppEntry> currentDockApps = new ArrayList<>();
    private String selectedDrawerCategory = CAT_ALL;
    private int searchGeneration = 0;

    private final List<LiveCardBinding> activeLiveCards = new ArrayList<>();
    private String lastLiveCardKeys = "";

    private SessionGridAdapter sessionGridAdapter;
    private AppGridAdapter appGridAdapter;
    private boolean sseConnected = false;
    private boolean isUnfolded = false;
    private boolean activityResumed = false;
    private String lastFingerprint = "";

    // Open overlay dialogs tracked for clean lifecycle teardown
    private Dialog activePopoverDialog;

    // 1:1 Gesture Tracking State (multi-touch active pointer guarded)
    private int touchSlop;
    private int dragMode = DRAG_NONE;
    private int activePointerId = MotionEvent.INVALID_POINTER_ID;
    private float dragDownX;
    private float dragDownY;
    private float lastTouchRawX;
    private float lastTouchRawY;
    private boolean dragDownInBottomBar;
    private boolean dragDownInFleetHScroll;
    private boolean dragDownInWidgetsScroll;
    private boolean dragDownInDrawerScrubber;
    private boolean dragDownInDrawerHScroll;
    private VelocityTracker velocityTracker;
    private int transitionGen = 0;

    // Direct Home Grid Drag-and-Drop State
    private HomeGridItem dragPendingItem;
    private View dragPendingAnchorView;
    private float dragPendingDownX;
    private float dragPendingDownY;
    private HomeGridItem draggingHomeItem;
    private String draggingHomeItemKey;
    private int dragGhostMeasuredW;
    private int dragGhostMeasuredH;
    private float dragGhostOffsetX;
    private float dragGhostOffsetY;
    private int hoveredTopTarget = TOP_DROP_NONE;
    private String hoverFolderTargetKey;
    private HomeGridItem hoverFolderTargetItem;
    private boolean hoverRingActive = false;
    private final int[] tmpScreenLoc = new int[2];

    private final Runnable badgeChangeListener = new Runnable() {
        @Override
        public void run() {
            if (isFinishing() || isDestroyed()) return;
            refreshAtAGlance();
            if (sessionGridAdapter != null) {
                sessionGridAdapter.notifyDataSetChanged();
            }
            if (!currentDockApps.isEmpty()) {
                renderDock(currentDockApps);
            }
            if (drawerOverlay != null && drawerOverlay.getVisibility() == View.VISIBLE) {
                renderPredictedRow();
                if (appGridAdapter != null) {
                    appGridAdapter.notifyDataSetChanged();
                }
            }
        }
    };

    private final Runnable hoverFolderRunnable = new Runnable() {
        @Override
        public void run() {
            if (draggingHomeItem == null || hoverFolderTargetKey == null || hoverFolderTargetItem == null) {
                return;
            }
            if (!hoverRingActive) {
                hoverRingActive = true;
                Haptics.tick(LauncherActivity.this);
                updateGridHoverVisuals();
            }
        }
    };

    private final Runnable dateTicker = new Runnable() {
        @Override
        public void run() {
            updateDateHeader();
            refreshAtAGlance();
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

    private static final class HomeGridItem {
        static final int TYPE_FOLDER = 0;
        static final int TYPE_SESSION = 1;
        static final int TYPE_APP = 2;
        static final int TYPE_NEW = 3;
        static final int TYPE_WEB_APP = 4;
        static final int TYPE_APP_PAIR = 5;

        final int type;
        final String folderName;
        final List<String> folderKeys;
        final FleetModels.SessionInfo session;
        final AppCatalog.AppEntry app;
        final BridgePrefs.WebAppItem webApp;
        final BridgePrefs.AppPairItem appPair;

        private HomeGridItem(int type, String folderName, List<String> folderKeys,
                             FleetModels.SessionInfo session, AppCatalog.AppEntry app,
                             BridgePrefs.WebAppItem webApp, BridgePrefs.AppPairItem appPair) {
            this.type = type;
            this.folderName = folderName;
            this.folderKeys = folderKeys;
            this.session = session;
            this.app = app;
            this.webApp = webApp;
            this.appPair = appPair;
        }

        static HomeGridItem folder(String name, List<String> keys) {
            return new HomeGridItem(TYPE_FOLDER, name, keys, null, null, null, null);
        }

        static HomeGridItem session(FleetModels.SessionInfo s) {
            return new HomeGridItem(TYPE_SESSION, null, null, s, null, null, null);
        }

        static HomeGridItem app(AppCatalog.AppEntry a) {
            return new HomeGridItem(TYPE_APP, null, null, null, a, null, null);
        }

        static HomeGridItem webApp(BridgePrefs.WebAppItem w) {
            return new HomeGridItem(TYPE_WEB_APP, null, null, null, null, w, null);
        }

        static HomeGridItem appPair(BridgePrefs.AppPairItem p) {
            return new HomeGridItem(TYPE_APP_PAIR, null, null, null, null, null, p);
        }

        static HomeGridItem newButton() {
            return new HomeGridItem(TYPE_NEW, null, null, null, null, null, null);
        }

        String stableKey() {
            if (type == TYPE_SESSION && session != null) return session.uniqueKey();
            if (type == TYPE_APP && app != null) return app.packageName;
            if (type == TYPE_WEB_APP && webApp != null) return "webapp:" + webApp.id;
            if (type == TYPE_APP_PAIR && appPair != null) return "pair:" + appPair.id;
            if (type == TYPE_FOLDER && folderName != null) return "folder:" + folderName;
            return "__new__";
        }

        String itemPayloadKey() {
            if (type == TYPE_SESSION && session != null) return session.uniqueKey();
            if (type == TYPE_APP && app != null) return app.packageName;
            if (type == TYPE_WEB_APP && webApp != null) return "webapp:" + webApp.id;
            if (type == TYPE_APP_PAIR && appPair != null) return "pair:" + appPair.id;
            return null;
        }

        String displayLabel() {
            if (type == TYPE_SESSION && session != null) return session.cleanTitle();
            if (type == TYPE_APP && app != null) return app.label;
            if (type == TYPE_WEB_APP && webApp != null) return webApp.title;
            if (type == TYPE_APP_PAIR && appPair != null) return appPair.title;
            if (type == TYPE_FOLDER && folderName != null) return folderName;
            return "New";
        }
    }

    private static final class LiveCardBinding {
        final String sessionKey;
        FleetModels.SessionInfo session;
        final RexSessionPool.PooledSession pooledSession;
        final RexSessionPool.SessionUiListener uiListener;
        final GhosttyTerminalView terminalView;
        final View statusDot;
        final TextView titleView;
        final View approveBtn;
        boolean attached;

        LiveCardBinding(String sessionKey,
                        FleetModels.SessionInfo session,
                        RexSessionPool.PooledSession pooledSession,
                        RexSessionPool.SessionUiListener uiListener,
                        GhosttyTerminalView terminalView,
                        View statusDot,
                        TextView titleView,
                        View approveBtn) {
            this.sessionKey = sessionKey;
            this.session = session;
            this.pooledSession = pooledSession;
            this.uiListener = uiListener;
            this.terminalView = terminalView;
            this.statusDot = statusDot;
            this.titleView = titleView;
            this.approveBtn = approveBtn;
        }
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_launcher);

        touchSlop = ViewConfiguration.get(this).getScaledTouchSlop();

        widgetHost = new LauncherWidgetHost(this, new LauncherWidgetHost.Listener() {
            @Override
            public void onWidgetsChanged() {
                refreshWidgetsUI();
            }
        });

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
            rebuildHomeItems();
            updateWhisper(null);
            renderFleetPage(null);
        }

        applyFoldColumns(getResources().getConfiguration());
        refreshWidgetsUI();
        buildDrawerCategoryChips();
        loadAppsAsync();
        registerBackCallbacks();
    }

    @Override
    protected void onStart() {
        super.onStart();
        if (widgetHost != null) {
            widgetHost.startListening();
        }
        BadgeNotificationListener.addListener(badgeChangeListener);
    }

    @Override
    protected void onResume() {
        super.onResume();
        activityResumed = true;
        updateDateHeader();
        mainHandler.removeCallbacks(dateTicker);
        mainHandler.postDelayed(dateTicker, DATE_TICK_MS);
        applyFoldColumns(getResources().getConfiguration());
        refreshWidgetsUI();
        refreshAtAGlance();
        // Immediately reflect any newly warm live sessions from RexSessionPool & re-attach preview cards
        rebuildHomeItems();
        renderLiveCards(true);
        startLiveSync();
        loadAppsAsync();
    }

    @Override
    protected void onPause() {
        super.onPause();
        activityResumed = false;
        mainHandler.removeCallbacks(dateTicker);
        stopLiveSync();
        detachAllLiveCards();
        cancelHomeItemDrag();
        activePointerId = MotionEvent.INVALID_POINTER_ID;
        recycleVelocityTracker();
    }

    @Override
    protected void onStop() {
        BadgeNotificationListener.removeListener(badgeChangeListener);
        if (widgetHost != null) {
            widgetHost.stopListening();
        }
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        activityResumed = false;
        BadgeNotificationListener.removeListener(badgeChangeListener);
        if (widgetHost != null) {
            widgetHost.stopListening();
        }
        detachAllLiveCards();
        cancelHomeItemDrag();
        dismissActivePopover();
        recycleVelocityTracker();
        super.onDestroy();
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (widgetHost != null && widgetHost.handleActivityResult(requestCode, resultCode, data)) {
            refreshWidgetsUI();
        }
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQ_OPTIONAL_PERMS) {
            refreshAtAGlance();
        }
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (!hasFocus) {
            cancelHomeItemDrag();
        }
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        cancelHomeItemDrag();
        dismissActivePopover();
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
        ThemedIconFactory.clearCache();
        applyFoldColumns(newConfig);
        refreshWidgetsUI();
        rebuildHomeItems();
        if (!currentDockApps.isEmpty()) {
            renderDock(currentDockApps);
        }
        rebuildDrawerBrowseUi();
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
                            SpringAnimator.cancel(drawerOverlay);
                            SpringAnimator.cancel(homeCanvas);
                            drawerOverlay.animate().cancel();
                            homeCanvas.animate().cancel();
                        } else if (trackingFleet) {
                            SpringAnimator.cancel(fleetPage);
                            SpringAnimator.cancel(homeCanvas);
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
                            SpringAnimator.animateScale(drawerOverlay, 1f, SPRING_STIFFNESS, SPRING_DAMPING);
                            SpringAnimator.animateTranslationY(drawerOverlay, 0f, 0f, SPRING_STIFFNESS, SPRING_DAMPING, null);
                            drawerOverlay.animate().alpha(1f).setDuration(140L).start();
                            SpringAnimator.animateScale(homeCanvas, 1f, SPRING_STIFFNESS, SPRING_DAMPING);
                            SpringAnimator.animateTranslationX(homeCanvas, 0f, 0f, SPRING_STIFFNESS, SPRING_DAMPING, null);
                            homeCanvas.animate().alpha(1f).setDuration(140L).start();
                        } else if (trackingFleet && fleetPage.getVisibility() == View.VISIBLE) {
                            SpringAnimator.animateScale(fleetPage, 1f, SPRING_STIFFNESS, SPRING_DAMPING);
                            SpringAnimator.animateTranslationX(fleetPage, 0f, 0f, SPRING_STIFFNESS, SPRING_DAMPING, null);
                            fleetPage.animate().alpha(1f).setDuration(140L).start();
                            SpringAnimator.animateTranslationX(homeCanvas, -dp(48), 0f, SPRING_STIFFNESS, SPRING_DAMPING, null);
                            homeCanvas.animate().alpha(0.35f).setDuration(140L).start();
                        }
                        trackingDrawer = false;
                        trackingFleet = false;
                    }
                });
    }

    private void handleBackAction() {
        if (draggingHomeItem != null || dragPendingItem != null) {
            cancelHomeItemDrag();
            return;
        }
        if (activePopoverDialog != null && activePopoverDialog.isShowing()) {
            dismissActivePopover();
            return;
        }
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
        glanceContainer = findViewById(R.id.launcher_glance);
        dateView = findViewById(R.id.launcher_date);
        customizeBtn = findViewById(R.id.launcher_btn_customize);
        whisperRow = findViewById(R.id.launcher_whisper_row);
        liveDotView = findViewById(R.id.launcher_live_dot);
        whisperView = findViewById(R.id.launcher_whisper);
        mediaControls = findViewById(R.id.launcher_media_controls);
        mediaPrevBtn = findViewById(R.id.launcher_media_prev);
        mediaPlayPauseBtn = findViewById(R.id.launcher_media_play_pause);
        mediaNextBtn = findViewById(R.id.launcher_media_next);
        glanceSecondaryChip = findViewById(R.id.launcher_glance_secondary_chip);
        kilnBanner = findViewById(R.id.launcher_kiln_banner);
        toastView = findViewById(R.id.launcher_toast);
        homeBody = findViewById(R.id.launcher_home_body);
        primaryColumn = findViewById(R.id.launcher_primary_column);
        liveCardsRow = findViewById(R.id.launcher_live_cards_row);
        sessionsGrid = findViewById(R.id.launcher_sessions_grid);
        foldedWidgetsHost = findViewById(R.id.launcher_folded_widgets_host);
        foldedWidgetsContainer = findViewById(R.id.launcher_folded_widgets_container);
        widgetsColumn = findViewById(R.id.launcher_widgets_column);
        widgetsScroll = findViewById(R.id.launcher_widgets_scroll);
        widgetsContainer = findViewById(R.id.launcher_widgets_container);
        addWidgetBtn = findViewById(R.id.launcher_btn_add_widget);
        dockLayout = findViewById(R.id.launcher_dock);
        pixelSearchPill = findViewById(R.id.launcher_pixel_search);

        dragDropBar = findViewById(R.id.launcher_drag_drop_bar);
        dropExpandTarget = findViewById(R.id.launcher_drop_expand);
        dropRemoveTarget = findViewById(R.id.launcher_drop_remove);
        dragGhost = findViewById(R.id.launcher_drag_ghost);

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
        drawerBrowseChrome = findViewById(R.id.drawer_browse_chrome);
        drawerPredictedRow = findViewById(R.id.drawer_predicted_row);
        drawerCategoryRow = findViewById(R.id.drawer_category_row);
        drawerSearchResultsScroll = findViewById(R.id.drawer_search_results_scroll);
        drawerSearchResults = findViewById(R.id.drawer_search_results);
        drawerAppsFrame = findViewById(R.id.drawer_apps_frame);
        drawerAppsGrid = findViewById(R.id.drawer_apps_grid);
        drawerAlphaScrubber = findViewById(R.id.drawer_alpha_scrubber);
        drawerScrubBubble = findViewById(R.id.drawer_scrub_bubble);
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
        int homeCols = isUnfolded ? (sw >= 840 ? 5 : 4) : 4;
        int drawerCols = isUnfolded ? 6 : 4;
        sessionsGrid.setNumColumns(homeCols);
        drawerAppsGrid.setNumColumns(drawerCols);

        if (isUnfolded) {
            homeBody.setOrientation(LinearLayout.HORIZONTAL);
            primaryColumn.setLayoutParams(new LinearLayout.LayoutParams(
                    0, ViewGroup.LayoutParams.MATCH_PARENT, 1.15f));
            widgetsColumn.setLayoutParams(new LinearLayout.LayoutParams(
                    0, ViewGroup.LayoutParams.MATCH_PARENT, 0.85f));
            widgetsColumn.setVisibility(View.VISIBLE);
            foldedWidgetsHost.setVisibility(View.GONE);
        } else {
            homeBody.setOrientation(LinearLayout.VERTICAL);
            primaryColumn.setLayoutParams(new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, 0, 1.0f));
            widgetsColumn.setVisibility(View.GONE);
            boolean hasWidgets = widgetHost != null && widgetHost.getPinnedWidgetCount() > 0;
            foldedWidgetsHost.setVisibility(hasWidgets ? View.VISIBLE : View.GONE);
        }
    }

    private void refreshWidgetsUI() {
        if (widgetHost == null || widgetsContainer == null || foldedWidgetsContainer == null) {
            return;
        }
        int sw = getResources().getConfiguration().screenWidthDp;
        int count = widgetHost.getPinnedWidgetCount();
        if (isUnfolded) {
            foldedWidgetsHost.setVisibility(View.GONE);
            widgetsColumn.setVisibility(View.VISIBLE);
            int availWidthDp = Math.max(200, Math.round(sw * (0.85f / 2.0f)) - 24);
            widgetHost.populateWidgetsContainer(widgetsContainer, availWidthDp);
            foldedWidgetsContainer.removeAllViews();
        } else {
            widgetsColumn.setVisibility(View.GONE);
            if (count > 0) {
                int availWidthDp = Math.max(240, sw - 32);
                widgetHost.populateWidgetsContainer(foldedWidgetsContainer, availWidthDp);
                widgetsContainer.removeAllViews();
                foldedWidgetsHost.setVisibility(
                        foldedWidgetsContainer.getChildCount() > 0 ? View.VISIBLE : View.GONE);
            } else {
                foldedWidgetsHost.setVisibility(View.GONE);
                foldedWidgetsContainer.removeAllViews();
                widgetsContainer.removeAllViews();
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private void wireControls() {
        // Material 3 Home Customize Action + Long-Press At-a-Glance
        SpringAnimator.attachPressSpring(customizeBtn, 0.90f);
        customizeBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                showHomeCustomizeSheet();
            }
        });

        // At-a-Glance Continuity Assist Chip
        SpringAnimator.attachPressSpring(whisperRow, 0.95f);
        View.OnClickListener handoffClick = new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                FleetModels.SessionInfo target = handoffSession;
                if (target == null && currentSnapshot != null && !currentSnapshot.sessions.isEmpty()) {
                    target = currentSnapshot.topAttentionSession();
                }
                if (target != null && currentSnapshot != null) {
                    SessionWindowActivity.launchFromView(
                            LauncherActivity.this, target, currentSnapshot.activeBaseUrl, whisperRow);
                    return;
                }
                fetchOnceAsync();
            }
        };
        whisperRow.setOnClickListener(handoffClick);
        glanceContainer.setOnClickListener(handoffClick);
        View.OnLongClickListener customizeLongClick = new View.OnLongClickListener() {
            @Override
            public boolean onLongClick(View v) {
                Haptics.tick(LauncherActivity.this);
                showHomeCustomizeSheet();
                return true;
            }
        };
        glanceContainer.setOnLongClickListener(customizeLongClick);
        whisperRow.setOnLongClickListener(customizeLongClick);

        // Compact Material 3 Media Controls
        SpringAnimator.attachPressSpring(mediaPrevBtn, 0.88f);
        mediaPrevBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.tick(LauncherActivity.this);
                BadgeNotificationListener.mediaPrev();
            }
        });
        SpringAnimator.attachPressSpring(mediaPlayPauseBtn, 0.88f);
        mediaPlayPauseBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                BadgeNotificationListener.mediaPlayPause();
            }
        });
        SpringAnimator.attachPressSpring(mediaNextBtn, 0.88f);
        mediaNextBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.tick(LauncherActivity.this);
                BadgeNotificationListener.mediaNext();
            }
        });

        SpringAnimator.attachPressSpring(glanceSecondaryChip, 0.95f);

        // "+ Add Widget" tonal pill in Unfolded Right Widgets Column
        SpringAnimator.attachPressSpring(addWidgetBtn, 0.94f);
        addWidgetBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                if (widgetHost != null) {
                    widgetHost.showWidgetPickerSheet();
                }
            }
        });

        View pageDots = findViewById(R.id.launcher_page_dots);
        SpringAnimator.attachPressSpring(pageDots, 0.92f);
        pageDots.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                openFleetPage();
            }
        });

        SpringAnimator.attachPressSpring(pixelSearchPill, 0.97f);
        pixelSearchPill.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                openDrawer(true);
            }
        });

        View pillVoice = findViewById(R.id.launcher_pill_voice);
        SpringAnimator.attachPressSpring(pillVoice, 0.90f);
        pillVoice.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                startActivity(new Intent(LauncherActivity.this, AssistActivity.class));
            }
        });

        View pillFleet = findViewById(R.id.launcher_pill_fleet);
        SpringAnimator.attachPressSpring(pillFleet, 0.90f);
        pillFleet.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                openFleetPage();
            }
        });

        View fleetBack = findViewById(R.id.fleet_btn_back);
        SpringAnimator.attachPressSpring(fleetBack, 0.90f);
        fleetBack.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                closeFleetPage();
            }
        });

        View fleetSpawn = findViewById(R.id.fleet_btn_spawn);
        SpringAnimator.attachPressSpring(fleetSpawn, 0.90f);
        fleetSpawn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                showSpawnSheet();
            }
        });

        // Drawer controls
        findViewById(R.id.drawer_handle).setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.tick(LauncherActivity.this);
                closeDrawer();
            }
        });

        View drawerClose = findViewById(R.id.drawer_btn_close);
        SpringAnimator.attachPressSpring(drawerClose, 0.90f);
        drawerClose.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                closeDrawer();
            }
        });

        View drawerVoice = findViewById(R.id.drawer_btn_voice);
        SpringAnimator.attachPressSpring(drawerVoice, 0.90f);
        drawerVoice.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                closeDrawer();
                startActivity(new Intent(LauncherActivity.this, AssistActivity.class));
            }
        });

        drawerSearchClear.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.tick(LauncherActivity.this);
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
                    ++searchGeneration;
                    drawerSearchResultsScroll.setVisibility(View.GONE);
                    drawerBrowseChrome.setVisibility(View.VISIBLE);
                    drawerAppsFrame.setVisibility(View.VISIBLE);
                } else {
                    drawerBrowseChrome.setVisibility(View.GONE);
                    drawerAppsFrame.setVisibility(View.GONE);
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

        // Haptic A-Z Alpha Scrubber + Floating Matte M3 Letter Bubble
        drawerAlphaScrubber.setListener(new AlphaScrubberView.Listener() {
            @Override
            public void onLetterSelected(char letter, float centerY) {
                showScrubBubble(letter, centerY);
                scrollDrawerToLetter(letter);
            }

            @Override
            public void onScrubEnd() {
                hideScrubBubble();
            }
        });

        buildDrawerTools();
        buildFleetActions();
    }

    // -------------------------------------------------------------------------
    // 1:1 Finger-Tracked Interactive Drawer, Page Swipe & Home Grid Drag-and-Drop
    // -------------------------------------------------------------------------

    @Override
    public boolean dispatchTouchEvent(MotionEvent ev) {
        if (ev == null || rootLayout == null) {
            return super.dispatchTouchEvent(ev);
        }

        int action = ev.getActionMasked();

        switch (action) {
            case MotionEvent.ACTION_DOWN: {
                activePointerId = ev.getPointerId(0);
                float rawX = ev.getRawX(0);
                float rawY = ev.getRawY(0);
                lastTouchRawX = rawX;
                lastTouchRawY = rawY;
                dragMode = DRAG_NONE;
                dragDownX = rawX;
                dragDownY = rawY;
                dragDownInBottomBar = isPointInsideView(dockLayout, rawX, rawY)
                        || isPointInsideView(pixelSearchPill, rawX, rawY);
                dragDownInFleetHScroll = fleetPage.getVisibility() == View.VISIBLE
                        && (isPointInsideScrollableHView(fleetHostsRow, rawX, rawY)
                        || isPointInsideScrollableHView(fleetActionsRow, rawX, rawY));
                dragDownInWidgetsScroll = (widgetsColumn.getVisibility() == View.VISIBLE
                        && isPointInsideView(widgetsColumn, rawX, rawY))
                        || (foldedWidgetsHost.getVisibility() == View.VISIBLE
                        && isPointInsideView(foldedWidgetsHost, rawX, rawY));
                dragDownInDrawerScrubber = drawerOverlay.getVisibility() == View.VISIBLE
                        && drawerAppsFrame.getVisibility() == View.VISIBLE
                        && isPointInsideView(drawerAlphaScrubber, rawX, rawY);
                dragDownInDrawerHScroll = drawerOverlay.getVisibility() == View.VISIBLE
                        && (isPointInsideView(drawerToolsRow, rawX, rawY)
                        || isPointInsideView(drawerCategoryRow, rawX, rawY));
                recycleVelocityTracker();
                velocityTracker = VelocityTracker.obtain();
                addRawVelocityPoint(ev, 0);
                return super.dispatchTouchEvent(ev);
            }

            case MotionEvent.ACTION_POINTER_DOWN: {
                if (draggingHomeItem != null || dragPendingItem != null || dragMode != DRAG_NONE) {
                    return true;
                }
                return super.dispatchTouchEvent(ev);
            }

            case MotionEvent.ACTION_POINTER_UP: {
                int actionIndex = ev.getActionIndex();
                int pointerId = ev.getPointerId(actionIndex);
                if (pointerId == activePointerId) {
                    int newIndex = (actionIndex == 0) ? 1 : 0;
                    if (newIndex < ev.getPointerCount()) {
                        float oldX = ev.getRawX(actionIndex);
                        float oldY = ev.getRawY(actionIndex);
                        float newX = ev.getRawX(newIndex);
                        float newY = ev.getRawY(newIndex);
                        float shiftX = newX - oldX;
                        float shiftY = newY - oldY;
                        dragDownX += shiftX;
                        dragDownY += shiftY;
                        dragPendingDownX += shiftX;
                        dragPendingDownY += shiftY;
                        if (draggingHomeItem != null) {
                            dragGhostOffsetX += (oldX - newX);
                            dragGhostOffsetY += (oldY - newY);
                        }
                        lastTouchRawX = newX;
                        lastTouchRawY = newY;
                        activePointerId = ev.getPointerId(newIndex);
                        if (velocityTracker != null) {
                            velocityTracker.clear();
                        }
                    } else {
                        activePointerId = MotionEvent.INVALID_POINTER_ID;
                    }
                }
                if (draggingHomeItem != null || dragPendingItem != null || dragMode != DRAG_NONE) {
                    return true;
                }
                return super.dispatchTouchEvent(ev);
            }

            case MotionEvent.ACTION_MOVE: {
                int pointerIndex = resolveActivePointerIndex(ev);
                if (pointerIndex < 0) {
                    return (draggingHomeItem != null || dragPendingItem != null || dragMode != DRAG_NONE)
                            || super.dispatchTouchEvent(ev);
                }
                float rawX = ev.getRawX(pointerIndex);
                float rawY = ev.getRawY(pointerIndex);
                lastTouchRawX = rawX;
                lastTouchRawY = rawY;

                // Active Home Grid Drag-and-Drop suppresses page/drawer swipes
                if (draggingHomeItem != null) {
                    updateHomeItemDrag(rawX, rawY);
                    return true;
                }

                // Armed long-press: stay quiet until > 14dp lift, or open sheet on lift
                if (dragPendingItem != null) {
                    float pDx = rawX - dragPendingDownX;
                    float pDy = rawY - dragPendingDownY;
                    float thresholdPx = dp(DRAG_START_SLOP_DP);
                    if ((pDx * pDx) + (pDy * pDy) > (thresholdPx * thresholdPx)) {
                        startHomeItemDrag(dragPendingItem, dragPendingAnchorView, rawX, rawY, ev);
                    }
                    return true;
                }

                if (ev.getPointerCount() > 1 && dragMode == DRAG_NONE) {
                    return super.dispatchTouchEvent(ev);
                }

                addRawVelocityPoint(ev, pointerIndex);
                float dx = rawX - dragDownX;
                float dy = rawY - dragDownY;

                if (dragMode == DRAG_NONE) {
                    boolean drawerVisible = drawerOverlay.getVisibility() == View.VISIBLE;
                    boolean fleetVisible = fleetPage.getVisibility() == View.VISIBLE;

                    if (!drawerVisible && !fleetVisible) {
                        // Page 0: Home Canvas
                        if (dx < -touchSlop && Math.abs(dx) > Math.abs(dy) * 1.25f) {
                            beginInteractiveDrag(DRAG_OPEN_FLEET, ev);
                        } else if (dy < -touchSlop && Math.abs(dy) > Math.abs(dx) * 1.35f) {
                            // Never steal vertical swipes starting inside Android widgets (Calendar/Gmail/Tasks)
                            if (dragDownInBottomBar || (!dragDownInWidgetsScroll && !sessionsGrid.canScrollVertically(1))) {
                                beginInteractiveDrag(DRAG_OPEN_DRAWER, ev);
                            }
                        } else if (dy > touchSlop && Math.abs(dy) > Math.abs(dx) * 1.35f) {
                            if (!dragDownInBottomBar && !dragDownInWidgetsScroll && !sessionsGrid.canScrollVertically(-1)) {
                                beginInteractiveDrag(DRAG_OPEN_SPOTLIGHT, ev);
                            }
                        }
                    } else if (fleetVisible && !drawerVisible) {
                        // Page 1: Fleet Space -> Swipe RIGHT glides back to Home
                        if (!dragDownInFleetHScroll && dx > touchSlop && Math.abs(dx) > Math.abs(dy) * 1.25f) {
                            beginInteractiveDrag(DRAG_CLOSE_FLEET, ev);
                        }
                    } else if (drawerVisible) {
                        // App Drawer -> Swipe DOWN glides drawer closed when list is at top
                        boolean activeAtTop = drawerSearchResultsScroll.getVisibility() == View.VISIBLE
                                ? !drawerSearchResultsScroll.canScrollVertically(-1)
                                : !drawerAppsGrid.canScrollVertically(-1);
                        if (!dragDownInDrawerScrubber && !dragDownInDrawerHScroll
                                && dy > touchSlop && Math.abs(dy) > Math.abs(dx) * 1.35f && activeAtTop) {
                            beginInteractiveDrag(DRAG_CLOSE_DRAWER, ev);
                        }
                    }
                }

                if (dragMode != DRAG_NONE) {
                    updateInteractiveDrag(dx, dy);
                    return true;
                }
                return super.dispatchTouchEvent(ev);
            }

            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_CANCEL: {
                boolean cancelled = (action == MotionEvent.ACTION_CANCEL);
                int pointerIndex = resolveActivePointerIndex(ev);
                float rawX = pointerIndex >= 0 ? ev.getRawX(pointerIndex) : lastTouchRawX;
                float rawY = pointerIndex >= 0 ? ev.getRawY(pointerIndex) : lastTouchRawY;
                activePointerId = MotionEvent.INVALID_POINTER_ID;

                if (draggingHomeItem != null) {
                    if (cancelled) {
                        cancelHomeItemDrag();
                    } else {
                        finishHomeItemDrag(rawX, rawY);
                    }
                    recycleVelocityTracker();
                    return true;
                }

                if (dragPendingItem != null) {
                    HomeGridItem pending = dragPendingItem;
                    View anchor = dragPendingAnchorView;
                    dragPendingItem = null;
                    dragPendingAnchorView = null;
                    if (anchor != null) {
                        SpringAnimator.animateScale(anchor, 1f, SPRING_STIFFNESS, SPRING_DAMPING);
                    }
                    MotionEvent cancelEv = MotionEvent.obtain(ev);
                    cancelEv.setAction(MotionEvent.ACTION_CANCEL);
                    super.dispatchTouchEvent(cancelEv);
                    cancelEv.recycle();
                    recycleVelocityTracker();
                    if (!cancelled) {
                        openHomeItemShortcutMenu(pending, anchor);
                    }
                    return true;
                }

                if (dragMode != DRAG_NONE) {
                    if (pointerIndex >= 0) {
                        addRawVelocityPoint(ev, pointerIndex);
                    }
                    float vx = 0f;
                    float vy = 0f;
                    if (velocityTracker != null) {
                        velocityTracker.computeCurrentVelocity(1000);
                        vx = velocityTracker.getXVelocity();
                        vy = velocityTracker.getYVelocity();
                    }
                    finishInteractiveDrag(rawX - dragDownX, rawY - dragDownY, vx, vy, cancelled);
                    dragMode = DRAG_NONE;
                    recycleVelocityTracker();
                    return true;
                }
                recycleVelocityTracker();
                return super.dispatchTouchEvent(ev);
            }

            default:
                return super.dispatchTouchEvent(ev);
        }
    }

    private int resolveActivePointerIndex(MotionEvent ev) {
        if (ev == null || ev.getPointerCount() <= 0) return -1;
        if (activePointerId != MotionEvent.INVALID_POINTER_ID) {
            int idx = ev.findPointerIndex(activePointerId);
            if (idx >= 0 && idx < ev.getPointerCount()) {
                return idx;
            }
        }
        return 0;
    }

    private void addRawVelocityPoint(MotionEvent ev, int pointerIndex) {
        if (velocityTracker == null || ev == null
                || pointerIndex < 0 || pointerIndex >= ev.getPointerCount()) {
            return;
        }
        int vtAction = ev.getActionMasked() == MotionEvent.ACTION_DOWN
                ? MotionEvent.ACTION_DOWN : MotionEvent.ACTION_MOVE;
        MotionEvent copy = MotionEvent.obtain(
                ev.getDownTime(),
                ev.getEventTime(),
                vtAction,
                ev.getRawX(pointerIndex),
                ev.getRawY(pointerIndex),
                0);
        velocityTracker.addMovement(copy);
        copy.recycle();
    }

    private void recycleVelocityTracker() {
        if (velocityTracker != null) {
            velocityTracker.recycle();
            velocityTracker = null;
        }
    }

    // -------------------------------------------------------------------------
    // Direct Home Grid Drag-and-Drop (Lift -> Top Bar / Folder Merge / Reorder)
    // -------------------------------------------------------------------------

    private boolean armHomeItemLongPress(HomeGridItem item, View anchor) {
        if (item == null) return false;
        if (drawerOverlay.getVisibility() == View.VISIBLE
                || fleetPage.getVisibility() == View.VISIBLE
                || dragMode != DRAG_NONE
                || draggingHomeItem != null) {
            return false;
        }
        if (item.type == HomeGridItem.TYPE_NEW) {
            Haptics.tick(this);
            showHomeCustomizeSheet();
            return true;
        }
        Haptics.click(this);
        dragPendingItem = item;
        dragPendingAnchorView = anchor;
        dragPendingDownX = lastTouchRawX;
        dragPendingDownY = lastTouchRawY;
        if (anchor != null) {
            SpringAnimator.animateScale(anchor, 1.05f, 440f, 0.72f);
        }
        return true;
    }

    private void openHomeItemShortcutMenu(HomeGridItem item, View anchor) {
        if (item == null) return;
        if (item.type == HomeGridItem.TYPE_FOLDER && item.folderName != null) {
            showFolderOptionsSheet(item.folderName);
        } else if (item.type == HomeGridItem.TYPE_SESSION && item.session != null) {
            showSessionShortcutMenu(item.session, anchor);
        } else if (item.type == HomeGridItem.TYPE_APP && item.app != null) {
            showAppPinSheet(item.app, true);
        } else if (item.type == HomeGridItem.TYPE_WEB_APP && item.webApp != null) {
            showWebAppOptionsSheet(item.webApp, anchor);
        } else if (item.type == HomeGridItem.TYPE_APP_PAIR && item.appPair != null) {
            showAppPairOptionsSheet(item.appPair);
        }
    }

    private void startHomeItemDrag(HomeGridItem item, View anchor, float rawX, float rawY, MotionEvent ev) {
        if (item == null) return;

        // Cancel child press cleanly so icons rebound and clicks never misfire
        MotionEvent cancel = MotionEvent.obtain(ev);
        cancel.setAction(MotionEvent.ACTION_CANCEL);
        super.dispatchTouchEvent(cancel);
        cancel.recycle();

        if (anchor != null) {
            SpringAnimator.cancel(anchor);
            anchor.setScaleX(1f);
            anchor.setScaleY(1f);
        }

        dragPendingItem = null;
        dragPendingAnchorView = null;
        draggingHomeItem = item;
        draggingHomeItemKey = item.stableKey();
        dragGhostOffsetX = 0f;
        dragGhostOffsetY = 0f;
        hoveredTopTarget = TOP_DROP_NONE;
        clearFolderHoverState();

        // Populate floating ghost matching lifted icon
        SpringAnimator.cancel(dragGhost);
        dragGhost.animate().cancel();
        dragGhost.removeAllViews();
        dragGhost.addView(buildDragGhostContent(item));
        int unspec = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED);
        dragGhost.measure(unspec, unspec);
        dragGhostMeasuredW = Math.max(dp(72), dragGhost.getMeasuredWidth());
        dragGhostMeasuredH = Math.max(dp(84), dragGhost.getMeasuredHeight());
        dragGhost.setVisibility(View.VISIBLE);
        dragGhost.setAlpha(0.96f);
        dragGhost.setScaleX(1.0f);
        dragGhost.setScaleY(1.0f);
        positionDragGhost(rawX, rawY);
        SpringAnimator.animateScale(dragGhost, 1.14f, 440f, 0.72f);

        // Configure and spring frosted top drop bar into view
        configureTopDropBarForItem(item);
        SpringAnimator.cancel(dragDropBar);
        dragDropBar.animate().cancel();
        dragDropBar.setVisibility(View.VISIBLE);
        dragDropBar.setAlpha(0f);
        dragDropBar.setTranslationY(-dp(76));
        dragDropBar.animate().alpha(1f).setDuration(140L).start();
        SpringAnimator.animateTranslationY(dragDropBar, 0f, 0f, SPRING_STIFFNESS, SPRING_DAMPING, null);

        Haptics.tick(this);
        updateGridHoverVisuals();
    }

    private View buildDragGhostContent(HomeGridItem item) {
        LinearLayout cell = new LinearLayout(this);
        cell.setOrientation(LinearLayout.VERTICAL);
        cell.setGravity(Gravity.CENTER_HORIZONTAL);
        cell.setPadding(dp(6), dp(4), dp(6), dp(4));

        ImageView iv = new ImageView(this);
        if (item.type == HomeGridItem.TYPE_FOLDER) {
            iv.setLayoutParams(new LinearLayout.LayoutParams(dp(62), dp(62)));
            iv.setImageBitmap(SessionIconFactory.createFolderIcon(this, buildFolderPreviewBitmaps(item.folderKeys)));
        } else if (item.type == HomeGridItem.TYPE_SESSION && item.session != null) {
            String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
            boolean warmLive = RexSessionPool.getInstance(this).isWarmLive(item.session.uniqueKey());
            iv.setLayoutParams(new LinearLayout.LayoutParams(dp(62), dp(62)));
            iv.setImageBitmap(SessionIconFactory.createIcon(
                    this, item.session.cleanTitle(), item.session.hostSlug(baseUrl), item.session.status, warmLive));
        } else if (item.type == HomeGridItem.TYPE_APP && item.app != null) {
            iv.setLayoutParams(new LinearLayout.LayoutParams(dp(56), dp(56)));
            bindAppIcon(iv, item.app);
        } else if (item.type == HomeGridItem.TYPE_WEB_APP && item.webApp != null) {
            iv.setLayoutParams(new LinearLayout.LayoutParams(dp(56), dp(56)));
            iv.setImageBitmap(ThemedIconFactory.createWebAppIcon(this, item.webApp.title, item.webApp.url));
        } else if (item.type == HomeGridItem.TYPE_APP_PAIR && item.appPair != null) {
            iv.setLayoutParams(new LinearLayout.LayoutParams(dp(56), dp(56)));
            iv.setImageBitmap(resolveAppPairBitmap(item.appPair));
        }
        cell.addView(iv);

        TextView lbl = new TextView(this);
        lbl.setText(item.displayLabel());
        lbl.setTextColor(getColor(R.color.text_primary));
        lbl.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
        lbl.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        lbl.setGravity(Gravity.CENTER);
        lbl.setMaxLines(1);
        lbl.setMaxWidth(dp(86));
        lbl.setEllipsize(TextUtils.TruncateAt.END);
        lbl.setShadowLayer(6f, 0f, 2f, 0xE6000000);
        lbl.setPadding(dp(2), dp(5), dp(2), 0);
        cell.addView(lbl);
        return cell;
    }

    private void configureTopDropBarForItem(HomeGridItem item) {
        resetTopDropTargetStyles();
        if (item.type == HomeGridItem.TYPE_SESSION && item.session != null) {
            boolean expanded = BridgePrefs.isSessionExpanded(this, item.session.uniqueKey());
            dropExpandTarget.setVisibility(View.VISIBLE);
            dropExpandTarget.setText(expanded ? "◰ Collapse Card" : "◰ Live Card");
            dropRemoveTarget.setVisibility(View.VISIBLE);
            dropRemoveTarget.setText("✕ Cancel");
        } else if (item.type == HomeGridItem.TYPE_APP) {
            dropExpandTarget.setVisibility(View.GONE);
            dropRemoveTarget.setVisibility(View.VISIBLE);
            dropRemoveTarget.setText("✕ Unpin");
        } else if (item.type == HomeGridItem.TYPE_WEB_APP || item.type == HomeGridItem.TYPE_APP_PAIR) {
            dropExpandTarget.setVisibility(View.GONE);
            dropRemoveTarget.setVisibility(View.VISIBLE);
            dropRemoveTarget.setText("✕ Remove");
        } else if (item.type == HomeGridItem.TYPE_FOLDER) {
            dropExpandTarget.setVisibility(View.GONE);
            dropRemoveTarget.setVisibility(View.VISIBLE);
            dropRemoveTarget.setText("✕ Dissolve");
        }
    }

    private void resetTopDropTargetStyles() {
        SpringAnimator.cancel(dropExpandTarget);
        SpringAnimator.cancel(dropRemoveTarget);
        dropExpandTarget.setScaleX(1f);
        dropExpandTarget.setScaleY(1f);
        dropExpandTarget.setBackgroundResource(R.drawable.bg_pill_filter);
        dropExpandTarget.setTextColor(getColor(R.color.m3_primary));

        dropRemoveTarget.setScaleX(1f);
        dropRemoveTarget.setScaleY(1f);
        dropRemoveTarget.setBackgroundResource(R.drawable.bg_pill_ghost);
        dropRemoveTarget.setTextColor(getColor(R.color.m3_error));
    }

    private void positionDragGhost(float rawX, float rawY) {
        if (dragGhost == null || rootLayout == null) return;
        rootLayout.getLocationOnScreen(tmpScreenLoc);
        float originX = tmpScreenLoc[0] + rootLayout.getPaddingLeft();
        float originY = tmpScreenLoc[1] + rootLayout.getPaddingTop();
        int gw = dragGhost.getWidth() > 0 ? dragGhost.getWidth() : dragGhostMeasuredW;
        int gh = dragGhost.getHeight() > 0 ? dragGhost.getHeight() : dragGhostMeasuredH;
        dragGhost.setTranslationX(rawX - originX - (gw * 0.5f));
        dragGhost.setTranslationY(rawY - originY - (gh * 0.5f) - dp(12));
    }

    private void updateHomeItemDrag(float rawX, float rawY) {
        if (draggingHomeItem == null) return;
        float fx = rawX + dragGhostOffsetX;
        float fy = rawY + dragGhostOffsetY;
        positionDragGhost(fx, fy);

        int topTarget = hitTestTopDropBar(fx, fy);
        if (topTarget != hoveredTopTarget) {
            hoveredTopTarget = topTarget;
            applyTopDropHighlight(topTarget);
            if (topTarget != TOP_DROP_NONE) {
                Haptics.tick(this);
            }
        }
        if (topTarget != TOP_DROP_NONE) {
            clearFolderHoverState();
            return;
        }

        updateGridFolderHover(fx, fy);
    }

    private int hitTestTopDropBar(float rawX, float rawY) {
        if (dragDropBar == null || dragDropBar.getVisibility() != View.VISIBLE) {
            return TOP_DROP_NONE;
        }
        int pad = dp(12);
        if (dropExpandTarget.getVisibility() == View.VISIBLE
                && isPointInsideViewSlop(dropExpandTarget, rawX, rawY, pad)) {
            return TOP_DROP_EXPAND;
        }
        if (dropRemoveTarget.getVisibility() == View.VISIBLE
                && isPointInsideViewSlop(dropRemoveTarget, rawX, rawY, pad)) {
            return TOP_DROP_REMOVE;
        }
        return TOP_DROP_NONE;
    }

    private boolean isPointInsideViewSlop(View v, float rawX, float rawY, int slopPx) {
        if (v == null || v.getVisibility() != View.VISIBLE) return false;
        v.getLocationOnScreen(tmpScreenLoc);
        return rawX >= tmpScreenLoc[0] - slopPx
                && rawX <= tmpScreenLoc[0] + v.getWidth() + slopPx
                && rawY >= tmpScreenLoc[1] - slopPx
                && rawY <= tmpScreenLoc[1] + v.getHeight() + slopPx;
    }

    private void applyTopDropHighlight(int target) {
        if (target == TOP_DROP_EXPAND) {
            dropExpandTarget.setBackgroundResource(R.drawable.bg_m3_chip_active);
            dropExpandTarget.setTextColor(getColor(R.color.m3_on_primary_container));
            SpringAnimator.animateScale(dropExpandTarget, 1.05f, 420f, 0.72f);
        } else {
            dropExpandTarget.setBackgroundResource(R.drawable.bg_pill_filter);
            dropExpandTarget.setTextColor(getColor(R.color.m3_primary));
            SpringAnimator.animateScale(dropExpandTarget, 1.0f, 380f, 0.80f);
        }

        if (target == TOP_DROP_REMOVE) {
            dropRemoveTarget.setBackgroundResource(R.drawable.bg_card_attention);
            dropRemoveTarget.setTextColor(getColor(R.color.m3_error));
            SpringAnimator.animateScale(dropRemoveTarget, 1.05f, 420f, 0.72f);
        } else {
            dropRemoveTarget.setBackgroundResource(R.drawable.bg_pill_ghost);
            dropRemoveTarget.setTextColor(getColor(R.color.m3_error));
            SpringAnimator.animateScale(dropRemoveTarget, 1.0f, 380f, 0.80f);
        }
    }

    private void updateGridFolderHover(float rawX, float rawY) {
        if (draggingHomeItem == null || draggingHomeItem.type == HomeGridItem.TYPE_FOLDER) {
            clearFolderHoverState();
            return;
        }
        int first = sessionsGrid.getFirstVisiblePosition();
        int count = sessionsGrid.getChildCount();
        HomeGridItem matchedItem = null;
        String matchedKey = null;

        for (int i = 0; i < count; i++) {
            int pos = first + i;
            if (pos < 0 || pos >= homeItems.size()) continue;
            HomeGridItem candidate = homeItems.get(pos);
            if (candidate.type == HomeGridItem.TYPE_NEW) continue;
            String key = candidate.stableKey();
            if (key.equals(draggingHomeItemKey)) continue;

            View child = sessionsGrid.getChildAt(i);
            if (child == null) continue;
            child.getLocationOnScreen(tmpScreenLoc);
            int left = tmpScreenLoc[0];
            int top = tmpScreenLoc[1];
            int w = child.getWidth();
            int h = child.getHeight();
            if (rawY < top - dp(6) || rawY > top + h + dp(6)) continue;

            // Center zone triggers frosted folder hover; edges allow drag-between-slots reorder
            float edgeMargin = (candidate.type == HomeGridItem.TYPE_FOLDER) ? (w * 0.08f) : (w * 0.22f);
            if (rawX >= left + edgeMargin && rawX <= left + w - edgeMargin) {
                matchedItem = candidate;
                matchedKey = key;
                break;
            }
        }

        if (matchedItem == null || matchedKey == null) {
            clearFolderHoverState();
            return;
        }

        if (!matchedKey.equals(hoverFolderTargetKey)) {
            clearFolderHoverState();
            hoverFolderTargetKey = matchedKey;
            hoverFolderTargetItem = matchedItem;
            hoverRingActive = false;
            mainHandler.postDelayed(hoverFolderRunnable, FOLDER_HOVER_DWELL_MS);
        }
    }

    private void clearFolderHoverState() {
        mainHandler.removeCallbacks(hoverFolderRunnable);
        boolean hadVisual = hoverRingActive || hoverFolderTargetKey != null;
        hoverFolderTargetKey = null;
        hoverFolderTargetItem = null;
        hoverRingActive = false;
        if (hadVisual) {
            updateGridHoverVisuals();
        }
    }

    private void updateGridHoverVisuals() {
        if (sessionsGrid == null) return;
        int count = sessionsGrid.getChildCount();
        for (int i = 0; i < count; i++) {
            View child = sessionsGrid.getChildAt(i);
            if (child == null || !(child.getTag() instanceof SessionGridViewHolder)) continue;
            SessionGridViewHolder holder = (SessionGridViewHolder) child.getTag();
            if (holder.boundItem == null) continue;
            String key = holder.boundItem.stableKey();

            boolean isSource = (draggingHomeItem != null && key.equals(draggingHomeItemKey));
            holder.cell.setAlpha(isSource ? 0.25f : 1.0f);

            boolean showRing = (draggingHomeItem != null && hoverRingActive && key.equals(hoverFolderTargetKey));
            holder.folderRing.setVisibility(showRing ? View.VISIBLE : View.GONE);
            if (showRing) {
                SpringAnimator.animateScale(holder.iconFrame, 1.07f, 440f, 0.70f);
            } else if (Math.abs(holder.iconFrame.getScaleX() - 1f) > 0.005f) {
                SpringAnimator.animateScale(holder.iconFrame, 1.0f, 380f, 0.80f);
            }
        }
    }

    private void finishHomeItemDrag(float rawX, float rawY) {
        HomeGridItem dragged = draggingHomeItem;
        if (dragged == null) return;

        float fx = rawX + dragGhostOffsetX;
        float fy = rawY + dragGhostOffsetY;
        int topTarget = hitTestTopDropBar(fx, fy);
        HomeGridItem folderTarget = hoverRingActive ? hoverFolderTargetItem : null;

        dismissDragOverlaysSmoothly();

        // 1. Top Bar: Live Card toggle
        if (topTarget == TOP_DROP_EXPAND) {
            if (dragged.type == HomeGridItem.TYPE_SESSION && dragged.session != null) {
                boolean nowExpanded = toggleExpandedSessionWithPrune(dragged.session.uniqueKey());
                Haptics.approve(this);
                renderLiveCards(true);
                rebuildHomeItems();
                showToast(nowExpanded
                        ? ("Live card active: " + dragged.session.cleanTitle())
                        : ("Collapsed " + dragged.session.cleanTitle()), false);
            }
            return;
        }

        // 2. Top Bar: Unpin / Remove / Dissolve / Cancel
        if (topTarget == TOP_DROP_REMOVE) {
            if (dragged.type == HomeGridItem.TYPE_APP && dragged.app != null) {
                if (BridgePrefs.isPinnedHomePackage(this, dragged.app.packageName)) {
                    BridgePrefs.togglePinnedHomePackage(this, dragged.app.packageName);
                }
                Haptics.tick(this);
                rebuildPinnedHomeApps();
                showToast("Unpinned " + dragged.app.label, false);
            } else if (dragged.type == HomeGridItem.TYPE_WEB_APP && dragged.webApp != null) {
                BridgePrefs.removeWebApp(this, dragged.webApp.id);
                Haptics.tick(this);
                rebuildHomeItems();
                showToast("Removed " + dragged.webApp.title, false);
            } else if (dragged.type == HomeGridItem.TYPE_APP_PAIR && dragged.appPair != null) {
                BridgePrefs.removeAppPair(this, dragged.appPair.id);
                Haptics.tick(this);
                rebuildHomeItems();
                showToast("Removed " + dragged.appPair.title, false);
            } else if (dragged.type == HomeGridItem.TYPE_FOLDER && dragged.folderName != null) {
                if (BridgePrefs.dissolveFolder(this, dragged.folderName)) {
                    Haptics.tick(this);
                    rebuildHomeItems();
                    showToast("Dissolved " + dragged.folderName, false);
                }
            } else {
                Haptics.tick(this);
            }
            return;
        }

        // 3. Drop onto hovered icon/folder -> Add to folder or auto-create frosted folder
        if (folderTarget != null && dragged.type != HomeGridItem.TYPE_FOLDER) {
            String draggedKey = dragged.itemPayloadKey();
            if (folderTarget.type == HomeGridItem.TYPE_FOLDER && folderTarget.folderName != null) {
                if (draggedKey != null && BridgePrefs.addToFolder(this, folderTarget.folderName, draggedKey)) {
                    Haptics.approve(this);
                    rebuildHomeItems();
                    showToast("Added " + dragged.displayLabel() + " → " + folderTarget.folderName, false);
                }
                return;
            }
            String targetKey = folderTarget.itemPayloadKey();
            if (draggedKey != null && targetKey != null && !draggedKey.equals(targetKey)) {
                String newFolder = suggestFolderName(dragged, folderTarget);
                BridgePrefs.addToFolder(this, newFolder, targetKey);
                BridgePrefs.addToFolder(this, newFolder, draggedKey);
                Haptics.approve(this);
                rebuildHomeItems();
                showToast("Created folder " + newFolder, false);
                return;
            }
        }

        // 4. Drop near/between slots -> Reorder sessions or pinned apps
        tryReorderHomeItemOnDrop(dragged, fx, fy);
    }

    private void tryReorderHomeItemOnDrop(HomeGridItem dragged, float rawX, float rawY) {
        if (dragged == null || sessionsGrid == null) return;
        int first = sessionsGrid.getFirstVisiblePosition();
        int count = sessionsGrid.getChildCount();
        HomeGridItem targetItem = null;
        boolean dropAfter = false;
        int slop = dp(14);

        for (int i = 0; i < count; i++) {
            int pos = first + i;
            if (pos < 0 || pos >= homeItems.size()) continue;
            HomeGridItem candidate = homeItems.get(pos);
            if (candidate.type != dragged.type) continue;
            if (candidate.stableKey().equals(dragged.stableKey())) continue;

            View child = sessionsGrid.getChildAt(i);
            if (child == null) continue;
            child.getLocationOnScreen(tmpScreenLoc);
            int left = tmpScreenLoc[0];
            int top = tmpScreenLoc[1];
            int right = left + child.getWidth();
            int bottom = top + child.getHeight();
            if (rawX >= left - slop && rawX <= right + slop
                    && rawY >= top - slop && rawY <= bottom + slop) {
                targetItem = candidate;
                dropAfter = rawX >= ((left + right) * 0.5f);
                break;
            }
        }

        if (targetItem == null) return;

        if (dragged.type == HomeGridItem.TYPE_SESSION
                && dragged.session != null && targetItem.session != null) {
            List<String> keys = currentTopLevelSessionKeys();
            String draggedKey = dragged.session.uniqueKey();
            String targetKey = targetItem.session.uniqueKey();
            int oldIdx = keys.indexOf(draggedKey);
            if (oldIdx < 0) return;
            List<String> reordered = new ArrayList<>(keys);
            reordered.remove(oldIdx);
            int targetIdx = reordered.indexOf(targetKey);
            if (targetIdx < 0) return;
            int insertIdx = Math.max(0, Math.min(reordered.size(), dropAfter ? (targetIdx + 1) : targetIdx));
            reordered.add(insertIdx, draggedKey);
            if (!reordered.equals(keys)) {
                BridgePrefs.saveSessionOrder(this, reordered);
                Haptics.tick(this);
                rebuildHomeItems();
            }
        } else if (dragged.type == HomeGridItem.TYPE_APP
                && dragged.app != null && targetItem.app != null) {
            List<String> pkgs = BridgePrefs.getPinnedHomePackages(this);
            String draggedPkg = dragged.app.packageName;
            String targetPkg = targetItem.app.packageName;
            int oldIdx = pkgs.indexOf(draggedPkg);
            if (oldIdx < 0) return;
            List<String> reordered = new ArrayList<>(pkgs);
            reordered.remove(oldIdx);
            int targetIdx = reordered.indexOf(targetPkg);
            if (targetIdx < 0) return;
            int insertIdx = Math.max(0, Math.min(reordered.size(), dropAfter ? (targetIdx + 1) : targetIdx));
            reordered.add(insertIdx, draggedPkg);
            if (!reordered.equals(pkgs)) {
                BridgePrefs.savePinnedHomePackages(this, reordered);
                Haptics.tick(this);
                rebuildPinnedHomeApps();
            }
        }
    }

    private void dismissDragOverlaysSmoothly() {
        mainHandler.removeCallbacks(hoverFolderRunnable);
        draggingHomeItem = null;
        draggingHomeItemKey = null;
        dragPendingItem = null;
        dragPendingAnchorView = null;
        hoveredTopTarget = TOP_DROP_NONE;
        hoverFolderTargetKey = null;
        hoverFolderTargetItem = null;
        hoverRingActive = false;

        updateGridHoverVisuals();

        if (dragGhost != null && dragGhost.getVisibility() == View.VISIBLE) {
            SpringAnimator.cancel(dragGhost);
            dragGhost.animate().cancel();
            dragGhost.animate()
                    .alpha(0f)
                    .scaleX(0.86f)
                    .scaleY(0.86f)
                    .setDuration(120L)
                    .withEndAction(new Runnable() {
                        @Override
                        public void run() {
                            if (draggingHomeItem == null) {
                                dragGhost.setVisibility(View.GONE);
                                dragGhost.removeAllViews();
                                dragGhost.setAlpha(1f);
                                dragGhost.setScaleX(1f);
                                dragGhost.setScaleY(1f);
                            }
                        }
                    })
                    .start();
        }

        if (dragDropBar != null && dragDropBar.getVisibility() == View.VISIBLE) {
            SpringAnimator.cancel(dragDropBar);
            dragDropBar.animate().cancel();
            dragDropBar.animate().alpha(0f).setDuration(130L).start();
            SpringAnimator.animateTranslationY(dragDropBar, -dp(76), 0f, 360f, 0.88f, new Runnable() {
                @Override
                public void run() {
                    if (draggingHomeItem == null) {
                        dragDropBar.setVisibility(View.GONE);
                        dragDropBar.setTranslationY(0f);
                        dragDropBar.setAlpha(1f);
                        resetTopDropTargetStyles();
                    }
                }
            });
        }
    }

    private void cancelHomeItemDrag() {
        mainHandler.removeCallbacks(hoverFolderRunnable);
        if (dragPendingAnchorView != null) {
            SpringAnimator.cancel(dragPendingAnchorView);
            dragPendingAnchorView.setScaleX(1f);
            dragPendingAnchorView.setScaleY(1f);
        }
        dragPendingItem = null;
        dragPendingAnchorView = null;
        draggingHomeItem = null;
        draggingHomeItemKey = null;
        hoveredTopTarget = TOP_DROP_NONE;
        hoverFolderTargetKey = null;
        hoverFolderTargetItem = null;
        hoverRingActive = false;

        if (dragGhost != null) {
            SpringAnimator.cancel(dragGhost);
            dragGhost.animate().cancel();
            dragGhost.setVisibility(View.GONE);
            dragGhost.removeAllViews();
            dragGhost.setAlpha(1f);
            dragGhost.setScaleX(1f);
            dragGhost.setScaleY(1f);
            dragGhost.setTranslationX(0f);
            dragGhost.setTranslationY(0f);
        }
        if (dragDropBar != null) {
            SpringAnimator.cancel(dragDropBar);
            dragDropBar.animate().cancel();
            dragDropBar.setVisibility(View.GONE);
            dragDropBar.setTranslationY(0f);
            dragDropBar.setAlpha(1f);
            resetTopDropTargetStyles();
        }
        updateGridHoverVisuals();
    }

    private String suggestFolderName(HomeGridItem a, HomeGridItem b) {
        String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
        String candidate = null;

        if (a != null && b != null
                && a.type == HomeGridItem.TYPE_SESSION && a.session != null
                && b.type == HomeGridItem.TYPE_SESSION && b.session != null) {
            String shared = extractSharedProjectToken(a.session.cleanTitle(), b.session.cleanTitle());
            if (shared != null) {
                candidate = shared;
            } else {
                String hostA = a.session.resolvedHostName(baseUrl);
                String hostB = b.session.resolvedHostName(baseUrl);
                if (!hostA.isEmpty() && hostA.equalsIgnoreCase(hostB)) {
                    candidate = formatFolderHostTitle(hostA);
                }
            }
        } else if (a != null && a.type == HomeGridItem.TYPE_SESSION && a.session != null) {
            String host = a.session.resolvedHostName(baseUrl);
            if (!host.isEmpty()) candidate = formatFolderHostTitle(host);
        } else if (b != null && b.type == HomeGridItem.TYPE_SESSION && b.session != null) {
            String host = b.session.resolvedHostName(baseUrl);
            if (!host.isEmpty()) candidate = formatFolderHostTitle(host);
        }

        if (candidate == null || candidate.trim().isEmpty()) {
            candidate = "Workspace";
        }

        Set<String> existing = new HashSet<>(BridgePrefs.getFolderNames(this));
        if (!existing.contains(candidate)) {
            return candidate;
        }
        for (int n = 2; n <= 99; n++) {
            String numbered = candidate + " " + n;
            if (!existing.contains(numbered)) {
                return numbered;
            }
        }
        return candidate + " " + (System.currentTimeMillis() % 1000);
    }

    private String extractSharedProjectToken(String titleA, String titleB) {
        if (titleA == null || titleB == null) return null;
        String[] tokensA = titleA.trim().split("[\\s/:|]+");
        String[] tokensB = titleB.trim().split("[\\s/:|]+");
        for (String ta : tokensA) {
            String cleanA = ta.trim();
            if (cleanA.length() < 3) continue;
            String lowerA = cleanA.toLowerCase(Locale.US);
            if ("rex".equals(lowerA) || "shell".equals(lowerA) || "session".equals(lowerA)
                    || "bash".equals(lowerA) || "zsh".equals(lowerA) || "fish".equals(lowerA)) {
                continue;
            }
            for (String tb : tokensB) {
                if (cleanA.equalsIgnoreCase(tb.trim())) {
                    return cleanA;
                }
            }
        }
        return null;
    }

    private String formatFolderHostTitle(String resolvedHost) {
        if (resolvedHost == null || resolvedHost.trim().isEmpty()) return "Workspace";
        String lower = resolvedHost.trim().toLowerCase(Locale.US);
        if ("britton-desktop".equals(lower)) return "Desktop";
        if ("britton-air".equals(lower)) return "Air";
        if ("instantfill-vm".equals(lower)) return "InstantFill";
        return Character.toUpperCase(lower.charAt(0)) + lower.substring(1);
    }

    private boolean isPointInsideView(View v, float rawX, float rawY) {
        if (v == null || v.getVisibility() != View.VISIBLE) return false;
        int[] loc = new int[2];
        v.getLocationOnScreen(loc);
        return rawX >= loc[0] && rawX <= loc[0] + v.getWidth()
                && rawY >= loc[1] && rawY <= loc[1] + v.getHeight();
    }

    private boolean isPointInsideScrollableHView(View childInsideHScroll, float rawX, float rawY) {
        if (childInsideHScroll == null) return false;
        View parent = (childInsideHScroll.getParent() instanceof View)
                ? (View) childInsideHScroll.getParent() : childInsideHScroll;
        if (!isPointInsideView(parent, rawX, rawY)) return false;
        return parent instanceof HorizontalScrollView && parent.canScrollHorizontally(-1);
    }

    private int screenWidthPx() {
        int w = rootLayout.getWidth();
        return w > 0 ? w : getResources().getDisplayMetrics().widthPixels;
    }

    private int screenHeightPx() {
        int h = rootLayout.getHeight();
        return h > 0 ? h : getResources().getDisplayMetrics().heightPixels;
    }

    private void beginInteractiveDrag(int mode, MotionEvent currentEv) {
        dragMode = mode;
        transitionGen++;

        // Cancel any pressed child view cleanly so icons spring back and never misfire clicks
        MotionEvent cancel = MotionEvent.obtain(currentEv);
        cancel.setAction(MotionEvent.ACTION_CANCEL);
        super.dispatchTouchEvent(cancel);
        cancel.recycle();

        int w = screenWidthPx();
        int h = screenHeightPx();

        switch (mode) {
            case DRAG_OPEN_FLEET:
                renderFleetPage(currentSnapshot);
                SpringAnimator.cancel(fleetPage);
                SpringAnimator.cancel(homeCanvas);
                fleetPage.animate().cancel();
                homeCanvas.animate().cancel();
                fleetPage.setScaleX(1f);
                fleetPage.setScaleY(1f);
                fleetPage.setAlpha(1f);
                fleetPage.setTranslationX(w);
                fleetPage.setVisibility(View.VISIBLE);
                break;

            case DRAG_CLOSE_FLEET:
                SpringAnimator.cancel(fleetPage);
                SpringAnimator.cancel(homeCanvas);
                fleetPage.animate().cancel();
                homeCanvas.animate().cancel();
                break;

            case DRAG_OPEN_DRAWER:
                drawerSearch.setText("");
                drawerSearchResultsScroll.setVisibility(View.GONE);
                drawerBrowseChrome.setVisibility(View.VISIBLE);
                drawerAppsFrame.setVisibility(View.VISIBLE);
                drawerScrubBubble.setVisibility(View.GONE);
                rebuildDrawerBrowseUi();
                SpringAnimator.cancel(drawerOverlay);
                SpringAnimator.cancel(homeCanvas);
                drawerOverlay.animate().cancel();
                homeCanvas.animate().cancel();
                resetDrawerTransform();
                drawerOverlay.setTranslationY(h);
                drawerOverlay.setAlpha(0.25f);
                drawerOverlay.setVisibility(View.VISIBLE);
                break;

            case DRAG_OPEN_SPOTLIGHT:
                drawerSearch.setText("");
                drawerSearchResultsScroll.setVisibility(View.GONE);
                drawerBrowseChrome.setVisibility(View.VISIBLE);
                drawerAppsFrame.setVisibility(View.VISIBLE);
                drawerScrubBubble.setVisibility(View.GONE);
                rebuildDrawerBrowseUi();
                SpringAnimator.cancel(drawerOverlay);
                SpringAnimator.cancel(homeCanvas);
                drawerOverlay.animate().cancel();
                homeCanvas.animate().cancel();
                resetDrawerTransform();
                drawerOverlay.setTranslationY(-dp(48));
                drawerOverlay.setAlpha(0f);
                drawerOverlay.setVisibility(View.VISIBLE);
                break;

            case DRAG_CLOSE_DRAWER:
                hideKeyboard(drawerSearch);
                SpringAnimator.cancel(drawerOverlay);
                SpringAnimator.cancel(homeCanvas);
                drawerOverlay.animate().cancel();
                homeCanvas.animate().cancel();
                break;

            default:
                break;
        }
    }

    private void updateInteractiveDrag(float dx, float dy) {
        int w = screenWidthPx();
        int h = screenHeightPx();

        switch (dragMode) {
            case DRAG_OPEN_FLEET: {
                float tx = Math.max(0f, Math.min(w, w + dx));
                float progress = 1f - (tx / Math.max(1f, w));
                fleetPage.setTranslationX(tx);
                homeCanvas.setTranslationX(-dp(48) * progress);
                homeCanvas.setAlpha(1f - (0.65f * progress));
                break;
            }
            case DRAG_CLOSE_FLEET: {
                float tx = Math.max(0f, Math.min(w, dx));
                float progress = tx / Math.max(1f, w);
                fleetPage.setTranslationX(tx);
                homeCanvas.setTranslationX(-dp(48) * (1f - progress));
                homeCanvas.setAlpha(0.35f + (0.65f * progress));
                break;
            }
            case DRAG_OPEN_DRAWER: {
                float ty = Math.max(0f, Math.min(h, h + dy));
                float progress = 1f - (ty / Math.max(1f, h));
                drawerOverlay.setTranslationY(ty);
                drawerOverlay.setAlpha(Math.min(1f, 0.25f + (0.85f * progress)));
                float bgScale = 1f - (0.04f * progress);
                homeCanvas.setScaleX(bgScale);
                homeCanvas.setScaleY(bgScale);
                break;
            }
            case DRAG_OPEN_SPOTLIGHT: {
                float span = Math.max(dp(160), h * 0.30f);
                float progress = Math.max(0f, Math.min(1f, dy / span));
                drawerOverlay.setTranslationY(-dp(48) * (1f - progress));
                drawerOverlay.setAlpha(progress);
                break;
            }
            case DRAG_CLOSE_DRAWER: {
                float ty = Math.max(0f, Math.min(h, dy));
                float progress = ty / Math.max(1f, h);
                drawerOverlay.setTranslationY(ty);
                drawerOverlay.setAlpha(Math.max(0.20f, 1f - (0.65f * progress)));
                float bgScale = 0.96f + (0.04f * progress);
                homeCanvas.setScaleX(bgScale);
                homeCanvas.setScaleY(bgScale);
                break;
            }
            default:
                break;
        }
    }

    private void finishInteractiveDrag(float dx, float dy, float vx, float vy, boolean cancelled) {
        int w = screenWidthPx();
        int h = screenHeightPx();
        final int gen = ++transitionGen;

        switch (dragMode) {
            case DRAG_OPEN_FLEET: {
                float tx = fleetPage.getTranslationX();
                boolean commit = !cancelled && (tx < w * 0.72f || vx < -dp(360));
                if (commit) {
                    Haptics.tick(this);
                    SpringAnimator.animateTranslationX(fleetPage, 0f, vx, SPRING_STIFFNESS, SPRING_DAMPING, null);
                    SpringAnimator.animateTranslationX(homeCanvas, -dp(48), vx * 0.15f, SPRING_STIFFNESS, SPRING_DAMPING, null);
                    homeCanvas.animate().alpha(0.35f).setDuration(180L).start();
                } else {
                    SpringAnimator.animateTranslationX(fleetPage, w, vx, 360f, 0.88f, new Runnable() {
                        @Override
                        public void run() {
                            if (gen == transitionGen) {
                                hideFleetPageReset();
                            }
                        }
                    });
                    SpringAnimator.animateTranslationX(homeCanvas, 0f, 0f, 360f, 0.88f, null);
                    homeCanvas.animate().alpha(1f).setDuration(150L).start();
                }
                break;
            }
            case DRAG_CLOSE_FLEET: {
                float tx = fleetPage.getTranslationX();
                boolean commit = !cancelled && (tx > w * 0.24f || vx > dp(360));
                if (commit) {
                    Haptics.tick(this);
                    SpringAnimator.animateTranslationX(fleetPage, w, vx, 360f, 0.88f, new Runnable() {
                        @Override
                        public void run() {
                            if (gen == transitionGen) {
                                hideFleetPageReset();
                            }
                        }
                    });
                    SpringAnimator.animateTranslationX(homeCanvas, 0f, vx * 0.15f, 360f, 0.88f, null);
                    homeCanvas.animate().alpha(1f).setDuration(160L).start();
                } else {
                    SpringAnimator.animateTranslationX(fleetPage, 0f, vx, SPRING_STIFFNESS, SPRING_DAMPING, null);
                    SpringAnimator.animateTranslationX(homeCanvas, -dp(48), 0f, SPRING_STIFFNESS, SPRING_DAMPING, null);
                    homeCanvas.animate().alpha(0.35f).setDuration(150L).start();
                }
                break;
            }
            case DRAG_OPEN_DRAWER: {
                float ty = drawerOverlay.getTranslationY();
                boolean commit = !cancelled && (ty < h * 0.76f || vy < -dp(400));
                if (commit) {
                    Haptics.tick(this);
                    drawerOverlay.animate().alpha(1f).setDuration(120L).start();
                    SpringAnimator.animateTranslationY(drawerOverlay, 0f, vy, SPRING_STIFFNESS, SPRING_DAMPING, null);
                    SpringAnimator.animateScale(homeCanvas, 0.96f, SPRING_STIFFNESS, 0.88f);
                } else {
                    drawerOverlay.animate().alpha(0f).setDuration(140L).start();
                    SpringAnimator.animateTranslationY(drawerOverlay, h, vy, 360f, 0.88f, new Runnable() {
                        @Override
                        public void run() {
                            if (gen == transitionGen) {
                                hideDrawerReset();
                            }
                        }
                    });
                    SpringAnimator.animateScale(homeCanvas, 1f, 360f, 0.88f);
                }
                break;
            }
            case DRAG_OPEN_SPOTLIGHT: {
                boolean commit = !cancelled && (dy > dp(52) || vy > dp(360));
                if (commit) {
                    Haptics.tick(this);
                    drawerOverlay.animate().alpha(1f).setDuration(140L).start();
                    SpringAnimator.animateTranslationY(drawerOverlay, 0f, vy, SPRING_STIFFNESS, SPRING_DAMPING, new Runnable() {
                        @Override
                        public void run() {
                            if (gen == transitionGen) {
                                focusSearchInput();
                            }
                        }
                    });
                } else {
                    drawerOverlay.animate().alpha(0f).setDuration(120L).start();
                    SpringAnimator.animateTranslationY(drawerOverlay, -dp(48), vy, 360f, 0.88f, new Runnable() {
                        @Override
                        public void run() {
                            if (gen == transitionGen) {
                                hideDrawerReset();
                            }
                        }
                    });
                }
                break;
            }
            case DRAG_CLOSE_DRAWER: {
                float ty = drawerOverlay.getTranslationY();
                boolean commit = !cancelled && (ty > h * 0.22f || vy > dp(400));
                if (commit) {
                    Haptics.tick(this);
                    drawerOverlay.animate().alpha(0f).setDuration(150L).start();
                    SpringAnimator.animateTranslationY(drawerOverlay, h, vy, 360f, 0.88f, new Runnable() {
                        @Override
                        public void run() {
                            if (gen == transitionGen) {
                                hideDrawerReset();
                            }
                        }
                    });
                    SpringAnimator.animateScale(homeCanvas, 1f, 360f, 0.88f);
                } else {
                    drawerOverlay.animate().alpha(1f).setDuration(120L).start();
                    SpringAnimator.animateTranslationY(drawerOverlay, 0f, vy, SPRING_STIFFNESS, SPRING_DAMPING, null);
                    SpringAnimator.animateScale(homeCanvas, 0.96f, SPRING_STIFFNESS, 0.88f);
                }
                break;
            }
            default:
                break;
        }
    }

    private void buildDrawerTools() {
        drawerToolsRow.removeAllViews();
        drawerToolsRow.addView(makeToolPill("+ New Session", R.color.accent_blue, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                closeDrawer();
                showSpawnSheet();
            }
        }));
        drawerToolsRow.addView(makeToolPill("Fleet Space", R.color.m3_tertiary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                closeDrawer();
                openFleetPage();
            }
        }));
        drawerToolsRow.addView(makeToolPill("Clipboard", R.color.text_secondary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                closeDrawer();
                showClipboardMenu();
            }
        }));
        drawerToolsRow.addView(makeToolPill("Live Ports", R.color.status_ok, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                closeDrawer();
                showPortsSheet();
            }
        }));
        drawerToolsRow.addView(makeToolPill("Disown Desk", R.color.text_secondary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.beam(LauncherActivity.this);
                FleetClient.disownAllAsync(LauncherActivity.this);
                closeDrawer();
                showToast("Disowned desktop tiles", false);
            }
        }));
        drawerToolsRow.addView(makeToolPill("Settings", R.color.text_muted, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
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
                Haptics.click(LauncherActivity.this);
                showSpawnSheet();
            }
        }));
        fleetActionsRow.addView(makeToolPill("Clipboard", R.color.text_secondary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                showClipboardMenu();
            }
        }));
        fleetActionsRow.addView(makeToolPill("Disown Desk", R.color.text_secondary, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.beam(LauncherActivity.this);
                FleetClient.disownAllAsync(LauncherActivity.this);
                showToast("Disowned desktop tiles", false);
            }
        }));
        fleetActionsRow.addView(makeToolPill("Refresh", R.color.status_ok, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                fetchOnceAsync();
                showToast("Refreshing fleet…", false);
            }
        }));
        fleetActionsRow.addView(makeToolPill("Settings", R.color.text_muted, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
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
        SpringAnimator.attachPressSpring(tv, 0.94f);
        tv.setOnClickListener(click);
        return tv;
    }

    // -------------------------------------------------------------------------
    // Calm 2-Page Transitions (Page 0 Home <-> Page 1 Fleet Space) & Drawer
    // -------------------------------------------------------------------------

    private void openFleetPage() {
        if (fleetPage.getVisibility() == View.VISIBLE) return;
        transitionGen++;
        Haptics.tick(this);
        renderFleetPage(currentSnapshot);
        int w = screenWidthPx();

        fleetPage.animate().cancel();
        homeCanvas.animate().cancel();
        fleetPage.setScaleX(1f);
        fleetPage.setScaleY(1f);
        fleetPage.setAlpha(1f);
        fleetPage.setTranslationX(w);
        fleetPage.setVisibility(View.VISIBLE);

        SpringAnimator.animateTranslationX(fleetPage, 0f, -dp(240), SPRING_STIFFNESS, SPRING_DAMPING, null);
        SpringAnimator.animateTranslationX(homeCanvas, -dp(48), 0f, SPRING_STIFFNESS, SPRING_DAMPING, null);
        homeCanvas.animate().alpha(0.35f).setDuration(200L).start();
    }

    private void closeFleetPage() {
        if (fleetPage.getVisibility() != View.VISIBLE) return;
        final int gen = ++transitionGen;
        int w = screenWidthPx();

        fleetPage.animate().cancel();
        homeCanvas.animate().cancel();
        homeCanvas.animate().alpha(1f).setDuration(180L).start();
        SpringAnimator.animateTranslationX(homeCanvas, 0f, 0f, 360f, 0.88f, null);
        SpringAnimator.animateTranslationX(fleetPage, w, dp(220), 360f, 0.88f, new Runnable() {
            @Override
            public void run() {
                if (gen == transitionGen) {
                    hideFleetPageReset();
                }
            }
        });
    }

    private void hideFleetPageReset() {
        fleetPage.setVisibility(View.GONE);
        fleetPage.setTranslationX(0f);
        fleetPage.setAlpha(1f);
        fleetPage.setScaleX(1f);
        fleetPage.setScaleY(1f);
        homeCanvas.setTranslationX(0f);
        homeCanvas.setAlpha(1f);
    }

    private void openDrawer(final boolean focusSearch) {
        if (drawerOverlay.getVisibility() == View.VISIBLE) {
            if (focusSearch) focusSearchInput();
            return;
        }
        final int gen = ++transitionGen;
        Haptics.tick(this);
        drawerSearch.setText("");
        drawerSearchResultsScroll.setVisibility(View.GONE);
        drawerBrowseChrome.setVisibility(View.VISIBLE);
        drawerAppsFrame.setVisibility(View.VISIBLE);
        drawerScrubBubble.setVisibility(View.GONE);
        rebuildDrawerBrowseUi();
        resetDrawerTransform();
        drawerOverlay.setVisibility(View.VISIBLE);
        drawerOverlay.setAlpha(0f);
        drawerOverlay.setTranslationY(focusSearch ? -dp(40) : dp(120));
        drawerOverlay.animate().alpha(1f).setDuration(160L).start();
        SpringAnimator.animateScale(homeCanvas, 0.96f, SPRING_STIFFNESS, 0.88f);
        SpringAnimator.animateTranslationY(drawerOverlay, 0f, focusSearch ? dp(160) : -dp(260),
                SPRING_STIFFNESS, SPRING_DAMPING, new Runnable() {
                    @Override
                    public void run() {
                        if (gen == transitionGen && focusSearch) {
                            focusSearchInput();
                        }
                    }
                });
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
        final int gen = ++transitionGen;
        hideKeyboard(drawerSearch);
        drawerOverlay.animate().alpha(0f).setDuration(160L).start();
        SpringAnimator.animateScale(homeCanvas, 1f, 360f, 0.88f);
        SpringAnimator.animateTranslationY(drawerOverlay, dp(110), dp(200), 360f, 0.88f, new Runnable() {
            @Override
            public void run() {
                if (gen == transitionGen) {
                    hideDrawerReset();
                }
            }
        });
    }

    private void hideDrawerReset() {
        drawerOverlay.setVisibility(View.GONE);
        resetDrawerTransform();
        homeCanvas.setScaleX(1f);
        homeCanvas.setScaleY(1f);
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
        if (dot == null) return;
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

    // -------------------------------------------------------------------------
    // Apple-Style Handoff Continuity Pill (At-a-Glance Assist Chip)
    // -------------------------------------------------------------------------

    private boolean isRemoteDesktopHost(FleetModels.SessionInfo s, String baseUrl) {
        if (s == null) return false;
        String slug = s.hostSlug(baseUrl);
        if ("bd".equalsIgnoreCase(slug) || "air".equalsIgnoreCase(slug)) {
            return true;
        }
        String resolved = s.resolvedHostName(baseUrl);
        return "britton-desktop".equalsIgnoreCase(resolved)
                || "britton-air".equalsIgnoreCase(resolved);
    }

    private void updateWhisper(FleetModels.FleetSnapshot snap) {
        if (snap == null) {
            handoffSession = null;
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.status_idle)));
            whisperView.setText("Connecting to Tailscale fleet…");
            whisperView.setTextColor(getColor(R.color.text_muted));
            return;
        }

        // Prioritize Apple-style Handoff Continuity for active/blocked desktop sessions (bd / air)
        FleetModels.SessionInfo desktopBlocked = null;
        FleetModels.SessionInfo desktopWorking = null;
        FleetModels.SessionInfo firstWorking = null;
        int workingCount = 0;

        for (FleetModels.SessionInfo s : snap.sessions) {
            boolean isDesktop = isRemoteDesktopHost(s, snap.activeBaseUrl);
            if (s.needsAttention() && isDesktop && desktopBlocked == null) {
                desktopBlocked = s;
            }
            if ("working".equalsIgnoreCase(s.status)) {
                if (firstWorking == null) firstWorking = s;
                if (isDesktop && desktopWorking == null) desktopWorking = s;
                workingCount++;
            }
        }

        if (desktopBlocked != null) {
            handoffSession = desktopBlocked;
            String slug = desktopBlocked.hostSlug(snap.activeBaseUrl);
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.status_blocked)));
            whisperView.setTextColor(getColor(R.color.status_blocked));
            whisperView.setText("Approve " + desktopBlocked.cleanTitle() + " · " + slug);
            return;
        }

        int blocked = snap.blockedCount();
        if (blocked > 0) {
            FleetModels.SessionInfo top = snap.topBlockedOnly();
            handoffSession = top;
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.status_blocked)));
            whisperView.setTextColor(getColor(R.color.status_blocked));
            if (top != null) {
                String slug = top.hostSlug(snap.activeBaseUrl);
                whisperView.setText(blocked == 1
                        ? ("Approve " + top.cleanTitle() + " · " + slug)
                        : (blocked + " need approval · " + top.cleanTitle()));
            } else {
                whisperView.setText(blocked + " sessions need approval");
            }
            return;
        }

        if (desktopWorking != null) {
            handoffSession = desktopWorking;
            String slug = desktopWorking.hostSlug(snap.activeBaseUrl);
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.m3_primary)));
            whisperView.setTextColor(getColor(R.color.m3_on_secondary_container));
            whisperView.setText("Continue " + desktopWorking.cleanTitle() + " · " + slug);
            return;
        }

        if (workingCount > 0 && firstWorking != null) {
            handoffSession = firstWorking;
            String slug = firstWorking.hostSlug(snap.activeBaseUrl);
            liveDotView.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.accent_blue)));
            whisperView.setTextColor(getColor(R.color.text_secondary));
            whisperView.setText(workingCount == 1
                    ? ("Continue " + firstWorking.cleanTitle() + " · " + slug)
                    : (workingCount + " active · " + firstWorking.cleanTitle()));
            return;
        }

        handoffSession = snap.topAttentionSession();
        int reachableHosts = 0;
        for (FleetModels.HostInfo h : snap.hosts) {
            if (h.reachable) reachableHosts++;
        }
        liveDotView.setBackgroundTintList(ColorStateList.valueOf(
                getColor(sseConnected ? R.color.status_ok : R.color.status_blocked)));
        whisperView.setTextColor(getColor(R.color.text_muted));
        whisperView.setText(reachableHosts + " hosts online · " + snap.sessions.size() + " sessions");
    }

    // -------------------------------------------------------------------------
    // Smart At-a-Glance: Media Controls + Calendar + Desktop Clipboard + Alarm
    // -------------------------------------------------------------------------

    private void refreshAtAGlance() {
        AtAGlanceEngine.fetchAsync(this, new AtAGlanceEngine.Callback() {
            @Override
            public void onGlanceUpdated(AtAGlanceEngine.GlanceSnapshot snapshot) {
                if (isFinishing() || isDestroyed()) return;
                currentGlance = snapshot;
                renderAtAGlance(snapshot);
            }
        });
    }

    private void renderAtAGlance(final AtAGlanceEngine.GlanceSnapshot snap) {
        if (mediaControls == null || glanceSecondaryChip == null) return;

        // 1. Inline Compact Material 3 Media Controls (GONE unless media != null)
        if (snap != null && snap.media != null) {
            mediaControls.setVisibility(View.VISIBLE);
            mediaPlayPauseBtn.setText(snap.media.playing ? "⏸" : "▶");
        } else {
            mediaControls.setVisibility(View.GONE);
        }

        // 2. Secondary Quiet Tonal Pill (Calendar / Desktop Clipboard URL / Next Alarm)
        if (snap != null && snap.clipboardUrl != null && !snap.clipboardUrl.isEmpty()) {
            final String clipUrl = snap.clipboardUrl;
            glanceSecondaryChip.setText("↗ Open link from desktop");
            glanceSecondaryChip.setTextColor(getColor(R.color.m3_primary));
            glanceSecondaryChip.setVisibility(View.VISIBLE);
            glanceSecondaryChip.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(LauncherActivity.this);
                    AtAGlanceEngine.dismissClipboardUrl(clipUrl);
                    WebAppWindowActivity.launch(
                            LauncherActivity.this, extractDomainTitle(clipUrl), clipUrl, glanceSecondaryChip);
                    refreshAtAGlance();
                }
            });
            return;
        }

        if (snap != null && snap.calendarTitle != null && !snap.calendarTitle.isEmpty()) {
            long diffMs = snap.calendarStartMs - System.currentTimeMillis();
            long mins = Math.round(diffMs / 60000.0);
            String rel;
            if (mins <= 1) {
                rel = " now";
            } else if (mins < 60) {
                rel = " in " + mins + "m";
            } else {
                long h = mins / 60;
                long rem = mins % 60;
                rel = rem > 0 ? (" in " + h + "h " + rem + "m") : (" in " + h + "h");
            }
            glanceSecondaryChip.setText("📅 " + snap.calendarTitle + rel);
            glanceSecondaryChip.setTextColor(getColor(R.color.m3_on_secondary_container));
            glanceSecondaryChip.setVisibility(View.VISIBLE);
            glanceSecondaryChip.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(LauncherActivity.this);
                    if (snap.calendarMeetingUrl != null && !snap.calendarMeetingUrl.isEmpty()) {
                        WebAppWindowActivity.launch(
                                LauncherActivity.this,
                                snap.calendarTitle,
                                snap.calendarMeetingUrl,
                                glanceSecondaryChip);
                        return;
                    }
                    try {
                        Uri eventUri = ContentUris.withAppendedId(
                                CalendarContract.Events.CONTENT_URI, snap.calendarEventId);
                        Intent calIntent = new Intent(Intent.ACTION_VIEW, eventUri);
                        calIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                        startActivity(calIntent);
                    } catch (Exception ignored) {
                        showToast("No calendar app available", true);
                    }
                }
            });
            return;
        }

        if (snap != null && snap.nextAlarmMs > 0L) {
            String alarmTime = new SimpleDateFormat("h:mm a", Locale.US).format(new Date(snap.nextAlarmMs));
            glanceSecondaryChip.setText("⏰ " + alarmTime);
            glanceSecondaryChip.setTextColor(getColor(R.color.m3_on_secondary_container));
            glanceSecondaryChip.setVisibility(View.VISIBLE);
            glanceSecondaryChip.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(LauncherActivity.this);
                    try {
                        Intent intent = new Intent(AlarmClock.ACTION_SHOW_ALARMS);
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                        startActivity(intent);
                    } catch (Exception ignored) {
                        showToast("Alarm set for " + alarmTime, false);
                    }
                }
            });
            return;
        }

        glanceSecondaryChip.setVisibility(View.GONE);
        glanceSecondaryChip.setOnClickListener(null);
    }

    private String extractDomainTitle(String url) {
        if (url == null || url.trim().isEmpty()) return "Web App";
        try {
            Uri uri = Uri.parse(url.trim());
            String host = uri.getHost();
            if (host != null && !host.isEmpty()) {
                if (host.startsWith("www.")) host = host.substring(4);
                return host;
            }
        } catch (Exception ignored) {}
        return url.trim();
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
        sessionsByKey.clear();
        for (FleetModels.SessionInfo s : snap.sessions) {
            homeSessions.add(s);
            sessionsByKey.put(s.uniqueKey(), s);
        }

        rebuildHomeItems();
        renderLiveCards(false);
        renderFleetPage(snap);
    }

    // -------------------------------------------------------------------------
    // Expandable Live 2x2 libghostty-vt Mini-Terminal Cards Right on Home
    // -------------------------------------------------------------------------

    private void pruneDeadExpandedSessionKeys() {
        if (currentSnapshot == null || currentSnapshot.sessions.isEmpty()) {
            return;
        }
        Set<String> expandedKeys = BridgePrefs.getExpandedSessionKeys(this);
        if (expandedKeys.isEmpty()) return;
        for (String key : expandedKeys) {
            boolean alive = sessionsByKey.containsKey(key);
            if (!alive && sessionsByKey.isEmpty()) {
                for (FleetModels.SessionInfo s : currentSnapshot.sessions) {
                    if (key.equals(s.uniqueKey())) {
                        alive = true;
                        break;
                    }
                }
            }
            if (!alive) {
                BridgePrefs.removeExpandedSession(this, key);
            }
        }
    }

    private boolean toggleExpandedSessionWithPrune(String key) {
        pruneDeadExpandedSessionKeys();
        return BridgePrefs.toggleExpandedSession(this, key);
    }

    private void renderLiveCards(boolean forceRebuild) {
        pruneDeadExpandedSessionKeys();
        Set<String> expandedKeys = BridgePrefs.getExpandedSessionKeys(this);
        if (expandedKeys.isEmpty() || currentSnapshot == null || sessionsByKey.isEmpty()) {
            detachAllLiveCards();
            liveCardsRow.removeAllViews();
            liveCardsRow.setVisibility(View.GONE);
            lastLiveCardKeys = "";
            return;
        }

        List<FleetModels.SessionInfo> matched = new ArrayList<>(BridgePrefs.MAX_EXPANDED_SESSIONS);
        StringBuilder keySig = new StringBuilder();
        for (String key : expandedKeys) {
            FleetModels.SessionInfo s = sessionsByKey.get(key);
            if (s != null) {
                matched.add(s);
                keySig.append(key).append('|');
                if (matched.size() >= BridgePrefs.MAX_EXPANDED_SESSIONS) break;
            }
        }

        if (matched.isEmpty()) {
            detachAllLiveCards();
            liveCardsRow.removeAllViews();
            liveCardsRow.setVisibility(View.GONE);
            lastLiveCardKeys = "";
            return;
        }

        String sig = keySig.toString();
        if (!forceRebuild && sig.equals(lastLiveCardKeys) && activeLiveCards.size() == matched.size()) {
            // Smooth in-place metadata refresh with zero GhosttyTerminalView flicker
            for (int i = 0; i < matched.size(); i++) {
                FleetModels.SessionInfo s = matched.get(i);
                LiveCardBinding b = activeLiveCards.get(i);
                b.session = s;
                b.titleView.setText(s.cleanTitle());
                applyStatusDotStyle(b.statusDot, s.status);
                b.approveBtn.setVisibility(s.needsAttention() ? View.VISIBLE : View.GONE);
                if (activityResumed && !b.attached) {
                    attachLiveCardBinding(b);
                }
            }
            return;
        }

        detachAllLiveCards();
        liveCardsRow.removeAllViews();
        liveCardsRow.setVisibility(View.VISIBLE);
        lastLiveCardKeys = sig;

        final String baseUrl = currentSnapshot.activeBaseUrl != null ? currentSnapshot.activeBaseUrl : "";
        for (int i = 0; i < matched.size(); i++) {
            FleetModels.SessionInfo s = matched.get(i);
            View card = buildLiveTerminalCard(s, baseUrl, i < matched.size() - 1);
            liveCardsRow.addView(card);
        }
    }

    private View buildLiveTerminalCard(final FleetModels.SessionInfo session,
                                       final String baseUrl,
                                       boolean hasRightSibling) {
        final int cardRadiusPx = dp(24);
        final LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams cardLp = new LinearLayout.LayoutParams(0, dp(168), 1.0f);
        if (hasRightSibling) {
            cardLp.setMarginEnd(dp(10));
        }
        card.setLayoutParams(cardLp);

        int baseSurface = getColor(R.color.m3_surface_container_high);
        int glassFill = (baseSurface & 0x00FFFFFF) | 0xD8000000;
        card.setBackground(LiquidGlass.createGlassDrawable(this, glassFill, 24f, true));
        card.setElevation(dp(6));
        card.setOutlineProvider(new ViewOutlineProvider() {
            @Override
            public void getOutline(View view, Outline outline) {
                outline.setRoundRect(0, 0, view.getWidth(), view.getHeight(), cardRadiusPx);
            }
        });
        card.setClipToOutline(true);

        // Sleek Card Header
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setPadding(dp(12), dp(6), dp(8), dp(6));
        header.setLayoutParams(new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(34)));

        final View statusDot = new View(this);
        LinearLayout.LayoutParams dotLp = new LinearLayout.LayoutParams(dp(7), dp(7));
        dotLp.setMarginEnd(dp(7));
        statusDot.setLayoutParams(dotLp);
        statusDot.setBackgroundResource(R.drawable.bg_dot_circle);
        applyStatusDotStyle(statusDot, session.status);
        header.addView(statusDot);

        final TextView titleView = new TextView(this);
        titleView.setText(session.cleanTitle());
        titleView.setTextColor(getColor(R.color.m3_on_surface));
        titleView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
        titleView.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        titleView.setMaxLines(1);
        titleView.setEllipsize(TextUtils.TruncateAt.END);
        titleView.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        header.addView(titleView);

        TextView hostBadge = new TextView(this);
        hostBadge.setText(session.hostSlug(baseUrl));
        hostBadge.setTextColor(getColor(R.color.m3_on_surface_variant));
        hostBadge.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10f);
        hostBadge.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        hostBadge.setBackgroundResource(R.drawable.bg_host_tag);
        hostBadge.setPadding(dp(5), dp(1), dp(5), dp(1));
        LinearLayout.LayoutParams badgeLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        badgeLp.setMarginStart(dp(4));
        badgeLp.setMarginEnd(dp(4));
        hostBadge.setLayoutParams(badgeLp);
        header.addView(hostBadge);

        // 1-tap Approve button (visible when session is blocked/error)
        ImageButton approveBtn = new ImageButton(this);
        LinearLayout.LayoutParams appLp = new LinearLayout.LayoutParams(dp(26), dp(26));
        appLp.setMarginEnd(dp(4));
        approveBtn.setLayoutParams(appLp);
        approveBtn.setBackgroundResource(R.drawable.bg_pill_approve);
        approveBtn.setImageResource(R.drawable.ic_check);
        approveBtn.setImageTintList(ColorStateList.valueOf(getColor(R.color.status_ok)));
        approveBtn.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        approveBtn.setPadding(dp(5), dp(5), dp(5), dp(5));
        approveBtn.setContentDescription("Approve session");
        approveBtn.setVisibility(session.needsAttention() ? View.VISIBLE : View.GONE);
        SpringAnimator.attachPressSpring(approveBtn, 0.88f);
        header.addView(approveBtn);

        // Collapse (x) button
        ImageButton closeBtn = new ImageButton(this);
        LinearLayout.LayoutParams closeLp = new LinearLayout.LayoutParams(dp(26), dp(26));
        closeBtn.setLayoutParams(closeLp);
        closeBtn.setBackgroundResource(R.drawable.bg_row_ripple);
        closeBtn.setImageResource(R.drawable.ic_close);
        closeBtn.setImageTintList(ColorStateList.valueOf(getColor(R.color.m3_on_surface_variant)));
        closeBtn.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        closeBtn.setPadding(dp(5), dp(5), dp(5), dp(5));
        closeBtn.setContentDescription("Collapse to icon");
        SpringAnimator.attachPressSpring(closeBtn, 0.88f);
        header.addView(closeBtn);

        card.addView(header);

        // Pure matte Material 3 outline hairline
        View divider = new View(this);
        divider.setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1));
        divider.setBackgroundColor(getColor(R.color.m3_outline_variant));
        card.addView(divider);

        // Real embedded libghostty-vt GhosttyTerminalView preview well
        FrameLayout termWell = new FrameLayout(this);
        LinearLayout.LayoutParams wellLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1.0f);
        termWell.setLayoutParams(wellLp);
        termWell.setBackgroundColor(0xD804060A);
        termWell.setPadding(dp(6), dp(4), dp(6), dp(6));

        final GhosttyTerminalView termView = new GhosttyTerminalView(this);
        termView.setPreviewMode(true);
        termView.setClickable(false);
        termView.setFocusable(false);
        termView.setFocusableInTouchMode(false);
        termWell.addView(termView, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        // Transparent overlay ensures clicks & long-presses hit the card reliably
        View tapCatcher = new View(this);
        tapCatcher.setClickable(false);
        tapCatcher.setFocusable(false);
        termWell.addView(tapCatcher, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        card.addView(termWell);

        final RexSessionPool.PooledSession pooled = RexSessionPool.getInstance(this).getOrCreate(
                session.host,
                session.hostId,
                session.id,
                session.blockId,
                session.cleanTitle(),
                session.hostSlug(baseUrl),
                session.resolvedHostName(baseUrl),
                session.status,
                baseUrl
        );

        final RexSessionPool.SessionUiListener listener = new RexSessionPool.SessionUiListener() {
            @Override
            public void onStateChanged(RexSessionPool.PooledSession ps) {
                if (ps != null && ps.status != null) {
                    applyStatusDotStyle(statusDot, ps.status);
                }
                termView.requestRedraw();
            }

            @Override
            public void onFrameAvailable(RexSessionPool.PooledSession ps) {
                termView.requestRedraw();
            }

            @Override
            public void onToast(String message, boolean error) {
                // Silent in compact home preview cards
            }
        };

        final LiveCardBinding binding = new LiveCardBinding(
                session.uniqueKey(), session, pooled, listener, termView, statusDot, titleView, approveBtn);
        activeLiveCards.add(binding);

        if (activityResumed) {
            attachLiveCardBinding(binding);
        }

        approveBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                approveSession(binding.session);
            }
        });

        closeBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.tick(LauncherActivity.this);
                BridgePrefs.removeExpandedSession(LauncherActivity.this, binding.sessionKey);
                renderLiveCards(true);
                rebuildHomeItems();
                showToast("Collapsed " + binding.session.cleanTitle(), false);
            }
        });

        SpringAnimator.attachPressSpring(card, 0.96f);
        card.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                String activeUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : baseUrl;
                SessionWindowActivity.launchFromView(LauncherActivity.this, binding.session, activeUrl, card);
            }
        });
        card.setOnLongClickListener(new View.OnLongClickListener() {
            @Override
            public boolean onLongClick(View v) {
                Haptics.tick(LauncherActivity.this);
                showSessionShortcutMenu(binding.session, card);
                return true;
            }
        });

        return card;
    }

    private void attachLiveCardBinding(LiveCardBinding binding) {
        if (binding == null || binding.attached) return;
        long handle = binding.pooledSession.getNativeHandle();
        if (handle != 0L) {
            binding.terminalView.attachNativeHandle(handle);
        }
        // Passive read-only observer: never calls startConnect(), never sends own_block,
        // never resizes the remote desktop PTY, and never displaces an open SessionWindowActivity.
        binding.pooledSession.attachPreview(binding.uiListener);
        binding.terminalView.requestRedraw();
        binding.attached = true;
    }

    private void detachAllLiveCards() {
        for (LiveCardBinding b : activeLiveCards) {
            if (b == null) continue;
            if (b.attached) {
                b.pooledSession.detachPreview(b.uiListener);
                b.attached = false;
            }
            b.terminalView.release();
        }
        activeLiveCards.clear();
        lastLiveCardKeys = "";
    }

    private void applyStatusDotStyle(View dot, String status) {
        if (dot == null) return;
        int colorRes;
        boolean shouldPulse = false;
        if ("blocked".equalsIgnoreCase(status)) {
            colorRes = R.color.status_blocked;
            shouldPulse = true;
        } else if ("error".equalsIgnoreCase(status)) {
            colorRes = R.color.status_error;
            shouldPulse = true;
        } else if ("working".equalsIgnoreCase(status)) {
            colorRes = R.color.accent_blue;
            shouldPulse = true;
        } else if ("done".equalsIgnoreCase(status)) {
            colorRes = R.color.status_ok;
        } else {
            colorRes = R.color.status_idle;
        }
        dot.setBackgroundTintList(ColorStateList.valueOf(getColor(colorRes)));
        if (shouldPulse) {
            if (dot.getAnimation() == null) {
                startPulseAnimation(dot);
            }
        } else {
            dot.clearAnimation();
        }
    }

    // -------------------------------------------------------------------------
    // Home Grid Composition (Folders + Custom-Ordered Sessions + Pinned Apps)
    // -------------------------------------------------------------------------

    private void rebuildHomeItems() {
        homeItems.clear();

        Map<String, List<String>> folders = BridgePrefs.getFoldersMap(this);
        Set<String> tuckedKeys = new HashSet<>();
        for (Map.Entry<String, List<String>> entry : folders.entrySet()) {
            List<String> keys = entry.getValue();
            if (keys == null || keys.isEmpty()) continue;
            homeItems.add(HomeGridItem.folder(entry.getKey(), keys));
            tuckedKeys.addAll(keys);
        }

        // Order top-level Rex sessions according to BridgePrefs.getSessionOrder
        List<String> savedOrder = BridgePrefs.getSessionOrder(this);
        List<FleetModels.SessionInfo> orderedSessions = new ArrayList<>();
        Set<String> addedSessionKeys = new HashSet<>();

        for (String key : savedOrder) {
            if (tuckedKeys.contains(key)) continue;
            FleetModels.SessionInfo s = sessionsByKey.get(key);
            if (s != null && addedSessionKeys.add(key)) {
                orderedSessions.add(s);
            }
        }
        for (FleetModels.SessionInfo s : homeSessions) {
            String key = s.uniqueKey();
            if (!tuckedKeys.contains(key) && addedSessionKeys.add(key)) {
                orderedSessions.add(s);
            }
        }
        for (FleetModels.SessionInfo s : orderedSessions) {
            homeItems.add(HomeGridItem.session(s));
        }

        // Pinned favorite Android apps not tucked inside a folder
        for (AppCatalog.AppEntry app : pinnedHomeApps) {
            if (!tuckedKeys.contains(app.packageName)) {
                homeItems.add(HomeGridItem.app(app));
            }
        }

        // Standalone Web Apps not tucked inside a folder
        List<BridgePrefs.WebAppItem> webApps = BridgePrefs.getWebApps(this);
        for (BridgePrefs.WebAppItem webApp : webApps) {
            if (webApp != null && !tuckedKeys.contains("webapp:" + webApp.id)) {
                homeItems.add(HomeGridItem.webApp(webApp));
            }
        }

        // 1-Tap Fold App Pairs not tucked inside a folder
        List<BridgePrefs.AppPairItem> appPairs = BridgePrefs.getAppPairs(this);
        for (BridgePrefs.AppPairItem pair : appPairs) {
            if (pair != null && !tuckedKeys.contains("pair:" + pair.id)) {
                homeItems.add(HomeGridItem.appPair(pair));
            }
        }

        // Final "+ New" action icon
        homeItems.add(HomeGridItem.newButton());

        if (sessionGridAdapter != null) {
            sessionGridAdapter.notifyDataSetChanged();
        }
    }

    private List<String> currentTopLevelSessionKeys() {
        List<String> keys = new ArrayList<>();
        for (HomeGridItem item : homeItems) {
            if (item.type == HomeGridItem.TYPE_SESSION && item.session != null) {
                keys.add(item.session.uniqueKey());
            }
        }
        return keys;
    }

    private void moveSessionOrder(String sessionKey, int delta) {
        List<String> keys = currentTopLevelSessionKeys();
        int idx = keys.indexOf(sessionKey);
        int target = idx + delta;
        if (idx < 0 || target < 0 || target >= keys.size()) return;

        String moved = keys.remove(idx);
        keys.add(target, moved);
        BridgePrefs.saveSessionOrder(this, keys);
        Haptics.tick(this);
        rebuildHomeItems();
        showToast(delta < 0 ? "Moved earlier" : "Moved later", false);
    }

    private void movePinnedAppOrder(String packageName, int delta) {
        List<String> pkgs = BridgePrefs.getPinnedHomePackages(this);
        int idx = pkgs.indexOf(packageName);
        int target = idx + delta;
        if (idx < 0 || target < 0 || target >= pkgs.size()) return;

        String moved = pkgs.remove(idx);
        pkgs.add(target, moved);
        BridgePrefs.savePinnedHomePackages(this, pkgs);
        Haptics.tick(this);
        rebuildPinnedHomeApps();
        showToast(delta < 0 ? "Moved earlier" : "Moved later", false);
    }

    private List<Bitmap> buildFolderPreviewBitmaps(List<String> itemKeys) {
        List<Bitmap> previews = new ArrayList<>(4);
        if (itemKeys == null || itemKeys.isEmpty()) return previews;

        String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
        RexSessionPool pool = RexSessionPool.getInstance(this);
        Map<String, BridgePrefs.WebAppItem> webAppsById = indexWebAppsById();
        Map<String, BridgePrefs.AppPairItem> pairsById = indexAppPairsById();

        for (String key : itemKeys) {
            if (previews.size() >= 4) break;
            if (key == null) continue;
            if (key.startsWith("webapp:")) {
                BridgePrefs.WebAppItem w = webAppsById.get(key.substring("webapp:".length()));
                if (w != null) {
                    Bitmap bmp = ThemedIconFactory.createWebAppIcon(this, w.title, w.url);
                    if (bmp != null) previews.add(bmp);
                }
                continue;
            }
            if (key.startsWith("pair:")) {
                BridgePrefs.AppPairItem p = pairsById.get(key.substring("pair:".length()));
                if (p != null) {
                    Bitmap bmp = resolveAppPairBitmap(p);
                    if (bmp != null) previews.add(bmp);
                }
                continue;
            }
            FleetModels.SessionInfo s = sessionsByKey.get(key);
            if (s != null) {
                boolean warmLive = pool.isWarmLive(s.uniqueKey());
                Bitmap bmp = SessionIconFactory.createIcon(
                        this, s.cleanTitle(), s.hostSlug(baseUrl), s.status, warmLive);
                if (bmp != null) previews.add(bmp);
                continue;
            }
            AppCatalog.AppEntry app = appsByPackage.get(key);
            if (app != null) {
                Bitmap bmp = resolveAppIconBitmap(app);
                if (bmp != null) previews.add(bmp);
            }
        }
        return previews;
    }

    private Map<String, BridgePrefs.WebAppItem> indexWebAppsById() {
        Map<String, BridgePrefs.WebAppItem> map = new HashMap<>();
        for (BridgePrefs.WebAppItem w : BridgePrefs.getWebApps(this)) {
            if (w != null && w.id != null) {
                map.put(w.id, w);
            }
        }
        return map;
    }

    private Map<String, BridgePrefs.AppPairItem> indexAppPairsById() {
        Map<String, BridgePrefs.AppPairItem> map = new HashMap<>();
        for (BridgePrefs.AppPairItem p : BridgePrefs.getAppPairs(this)) {
            if (p != null && p.id != null) {
                map.put(p.id, p);
            }
        }
        return map;
    }

    private Bitmap resolveAppIconBitmap(AppCatalog.AppEntry app) {
        if (app == null) return null;
        return ThemedIconFactory.createAppIcon(
                this, app.packageName, app.icon, BridgePrefs.isThemedIconsEnabled(this));
    }

    private void bindAppIcon(ImageView iv, AppCatalog.AppEntry app) {
        if (iv == null || app == null) return;
        Bitmap bmp = resolveAppIconBitmap(app);
        if (bmp != null) {
            iv.setImageBitmap(bmp);
        } else if (app.icon != null) {
            iv.setImageDrawable(app.icon);
        }
    }

    private Bitmap resolveAppPairBitmap(BridgePrefs.AppPairItem pair) {
        if (pair == null) return null;
        boolean themed = BridgePrefs.isThemedIconsEnabled(this);
        AppCatalog.AppEntry left = appsByPackage.get(pair.leftPkg);
        AppCatalog.AppEntry right = appsByPackage.get(pair.rightPkg);
        Bitmap leftBmp = ThemedIconFactory.createAppIcon(
                this, pair.leftPkg, left != null ? left.icon : null, themed);
        Bitmap rightBmp = ThemedIconFactory.createAppIcon(
                this, pair.rightPkg, right != null ? right.icon : null, themed);
        return ThemedIconFactory.createAppPairIcon(this, pair.leftPkg, leftBmp, pair.rightPkg, rightBmp);
    }

    // -------------------------------------------------------------------------
    // Frosted Material You Folder Popover Dialog & Folder Creation
    // -------------------------------------------------------------------------

    private void dismissActivePopover() {
        if (activePopoverDialog != null) {
            try {
                if (activePopoverDialog.isShowing()) {
                    activePopoverDialog.dismiss();
                }
            } catch (Exception ignored) {}
            activePopoverDialog = null;
        }
    }

    private void showFolderDialog(final String folderName) {
        dismissActivePopover();
        final List<String> itemKeys = BridgePrefs.getFolderItems(this, folderName);
        if (itemKeys.isEmpty()) {
            rebuildHomeItems();
            return;
        }

        final Dialog dialog = new Dialog(this, android.R.style.Theme_Translucent_NoTitleBar);
        activePopoverDialog = dialog;
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCanceledOnTouchOutside(true);

        Window win = dialog.getWindow();
        if (win != null) {
            win.setBackgroundDrawable(new ColorDrawable(0x00000000));
            win.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            WindowManager.LayoutParams lp = win.getAttributes();
            lp.dimAmount = 0.42f;
            lp.width = WindowManager.LayoutParams.MATCH_PARENT;
            lp.height = WindowManager.LayoutParams.MATCH_PARENT;
            lp.gravity = Gravity.CENTER;
            win.setAttributes(lp);
        }

        FrameLayout backdrop = new FrameLayout(this);
        backdrop.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        backdrop.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.tick(LauncherActivity.this);
                dialog.dismiss();
            }
        });

        int cardW = Math.min(screenWidthPx() - dp(44), dp(360));
        final LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(20), dp(18), dp(20), dp(20));
        int surface = getColor(R.color.m3_surface_container_high);
        card.setBackground(LiquidGlass.createGlassDrawable(this, surface, 28f, false));
        card.setElevation(dp(8));
        card.setClickable(true);
        FrameLayout.LayoutParams cardLp = new FrameLayout.LayoutParams(
                cardW, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER);
        card.setLayoutParams(cardLp);

        // Header row
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setPadding(dp(4), 0, 0, dp(14));

        LinearLayout titleCol = new LinearLayout(this);
        titleCol.setOrientation(LinearLayout.VERTICAL);
        titleCol.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));

        TextView titleTv = new TextView(this);
        titleTv.setText(folderName);
        titleTv.setTextColor(getColor(R.color.m3_on_surface));
        titleTv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f);
        titleTv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        titleCol.addView(titleTv);

        final TextView subtitleTv = new TextView(this);
        subtitleTv.setText(itemKeys.size() + (itemKeys.size() == 1 ? " item" : " items") + " · long-press to remove");
        subtitleTv.setTextColor(getColor(R.color.m3_on_surface_variant));
        subtitleTv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        subtitleTv.setPadding(0, dp(2), 0, 0);
        titleCol.addView(subtitleTv);
        header.addView(titleCol);

        ImageButton closeBtn = new ImageButton(this);
        closeBtn.setLayoutParams(new LinearLayout.LayoutParams(dp(34), dp(34)));
        closeBtn.setBackgroundResource(R.drawable.bg_icon_circle);
        closeBtn.setImageResource(R.drawable.ic_close);
        closeBtn.setImageTintList(ColorStateList.valueOf(getColor(R.color.m3_on_surface)));
        closeBtn.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
        closeBtn.setPadding(dp(8), dp(8), dp(8), dp(8));
        closeBtn.setContentDescription("Close folder");
        SpringAnimator.attachPressSpring(closeBtn, 0.90f);
        closeBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                dialog.dismiss();
            }
        });
        header.addView(closeBtn);
        card.addView(header);

        // 3-column Frosted Icon Grid
        final GridView grid = new GridView(this);
        grid.setNumColumns(3);
        grid.setHorizontalSpacing(dp(10));
        grid.setVerticalSpacing(dp(16));
        grid.setOverScrollMode(View.OVER_SCROLL_NEVER);
        grid.setVerticalScrollBarEnabled(false);
        grid.setSelector(android.R.color.transparent);
        grid.setClipToPadding(false);

        final List<String> liveKeys = new ArrayList<>(itemKeys);
        final Map<String, BridgePrefs.WebAppItem> folderWebAppsById = indexWebAppsById();
        final Map<String, BridgePrefs.AppPairItem> folderPairsById = indexAppPairsById();
        final BaseAdapter adapter = new BaseAdapter() {
            @Override
            public int getCount() {
                return liveKeys.size();
            }

            @Override
            public Object getItem(int position) {
                return liveKeys.get(position);
            }

            @Override
            public long getItemId(int position) {
                return position;
            }

            @Override
            public View getView(int position, View convertView, ViewGroup parent) {
                final String key = liveKeys.get(position);
                final LinearLayout cell = new LinearLayout(LauncherActivity.this);
                cell.setOrientation(LinearLayout.VERTICAL);
                cell.setGravity(Gravity.CENTER_HORIZONTAL);
                cell.setBackgroundResource(R.drawable.bg_row_ripple);
                cell.setPadding(dp(4), dp(6), dp(4), dp(6));

                final FleetModels.SessionInfo s = sessionsByKey.get(key);
                final AppCatalog.AppEntry app = appsByPackage.get(key);
                final BridgePrefs.WebAppItem webApp = key.startsWith("webapp:")
                        ? folderWebAppsById.get(key.substring("webapp:".length())) : null;
                final BridgePrefs.AppPairItem appPair = key.startsWith("pair:")
                        ? folderPairsById.get(key.substring("pair:".length())) : null;
                final String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";

                if (s != null) {
                    boolean warmLive = RexSessionPool.getInstance(LauncherActivity.this).isWarmLive(s.uniqueKey());
                    ImageView iv = new ImageView(LauncherActivity.this);
                    iv.setLayoutParams(new LinearLayout.LayoutParams(dp(58), dp(58)));
                    iv.setImageBitmap(SessionIconFactory.createIcon(
                            LauncherActivity.this, s.cleanTitle(), s.hostSlug(baseUrl), s.status, warmLive));
                    cell.addView(iv);
                    cell.addView(makeFolderCellLabel(s.cleanTitle()));

                    SpringAnimator.attachPressSpring(cell);
                    cell.setOnClickListener(new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            Haptics.click(LauncherActivity.this);
                            dialog.dismiss();
                            SessionWindowActivity.launchFromView(LauncherActivity.this, s, baseUrl, cell);
                        }
                    });
                } else if (app != null) {
                    ImageView iv = new ImageView(LauncherActivity.this);
                    LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(54), dp(54));
                    ilp.topMargin = dp(2);
                    ilp.bottomMargin = dp(2);
                    iv.setLayoutParams(ilp);
                    bindAppIcon(iv, app);
                    cell.addView(iv);
                    cell.addView(makeFolderCellLabel(app.label));

                    SpringAnimator.attachPressSpring(cell);
                    cell.setOnClickListener(new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            dialog.dismiss();
                            launchAndroidApp(app);
                        }
                    });
                } else if (webApp != null) {
                    ImageView iv = new ImageView(LauncherActivity.this);
                    LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(54), dp(54));
                    ilp.topMargin = dp(2);
                    ilp.bottomMargin = dp(2);
                    iv.setLayoutParams(ilp);
                    iv.setImageBitmap(ThemedIconFactory.createWebAppIcon(
                            LauncherActivity.this, webApp.title, webApp.url));
                    cell.addView(iv);
                    cell.addView(makeFolderCellLabel(webApp.title));

                    SpringAnimator.attachPressSpring(cell);
                    cell.setOnClickListener(new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            Haptics.click(LauncherActivity.this);
                            dialog.dismiss();
                            WebAppWindowActivity.launch(LauncherActivity.this, webApp.title, webApp.url, cell);
                        }
                    });
                } else if (appPair != null) {
                    ImageView iv = new ImageView(LauncherActivity.this);
                    LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(54), dp(54));
                    ilp.topMargin = dp(2);
                    ilp.bottomMargin = dp(2);
                    iv.setLayoutParams(ilp);
                    iv.setImageBitmap(resolveAppPairBitmap(appPair));
                    cell.addView(iv);
                    cell.addView(makeFolderCellLabel(appPair.title));

                    SpringAnimator.attachPressSpring(cell);
                    cell.setOnClickListener(new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            Haptics.click(LauncherActivity.this);
                            dialog.dismiss();
                            AppShortcutsHelper.launchAppPair(
                                    LauncherActivity.this, appPair.leftPkg, appPair.rightPkg);
                        }
                    });
                } else {
                    // Offline/disconnected session placeholder still removable via long-press
                    FrameLayout placeholder = new FrameLayout(LauncherActivity.this);
                    placeholder.setLayoutParams(new LinearLayout.LayoutParams(dp(54), dp(54)));
                    placeholder.setBackgroundResource(R.drawable.bg_icon_circle);
                    ImageView iv = new ImageView(LauncherActivity.this);
                    FrameLayout.LayoutParams ilp = new FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER);
                    iv.setLayoutParams(ilp);
                    iv.setImageResource(R.drawable.ic_terminal);
                    iv.setImageTintList(ColorStateList.valueOf(getColor(R.color.text_muted)));
                    placeholder.addView(iv);
                    cell.addView(placeholder);
                    String fallbackLabel = key.contains("/") ? key.substring(key.indexOf('/') + 1) : key;
                    cell.addView(makeFolderCellLabel(fallbackLabel));
                    SpringAnimator.attachPressSpring(cell);
                    cell.setOnClickListener(new View.OnClickListener() {
                        @Override
                        public void onClick(View v) {
                            Haptics.error(LauncherActivity.this);
                            showToast("Session offline · long-press to remove", false);
                        }
                    });
                }

                cell.setOnLongClickListener(new View.OnLongClickListener() {
                    @Override
                    public boolean onLongClick(View v) {
                        Haptics.tick(LauncherActivity.this);
                        BridgePrefs.removeFromFolder(LauncherActivity.this, folderName, key);
                        liveKeys.remove(key);
                        rebuildHomeItems();
                        showToast("Removed from " + folderName, false);
                        if (liveKeys.isEmpty()) {
                            dialog.dismiss();
                        } else {
                            subtitleTv.setText(liveKeys.size()
                                    + (liveKeys.size() == 1 ? " item" : " items")
                                    + " · long-press to remove");
                            notifyDataSetChanged();
                        }
                        return true;
                    }
                });

                return cell;
            }
        };
        grid.setAdapter(adapter);
        int rows = Math.min(3, Math.max(1, (liveKeys.size() + 2) / 3));
        card.addView(grid, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, dp(rows * 102)));

        backdrop.addView(card);
        dialog.setContentView(backdrop);
        dialog.show();

        // Crisp Apple Spring Popover Entrance
        card.setScaleX(0.84f);
        card.setScaleY(0.84f);
        card.setAlpha(0f);
        card.animate().alpha(1f).setDuration(150L).start();
        SpringAnimator.animateScale(card, 1.0f, SPRING_POP_STIFFNESS, SPRING_POP_DAMPING);
    }

    private TextView makeFolderCellLabel(String text) {
        TextView tv = new TextView(this);
        tv.setText(text);
        tv.setTextColor(getColor(R.color.m3_on_surface));
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        tv.setGravity(Gravity.CENTER);
        tv.setMaxLines(1);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        tv.setPadding(dp(2), dp(6), dp(2), 0);
        return tv;
    }

    private void showFolderOptionsSheet(final String folderName) {
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                "Open Folder",
                "View items inside " + folderName,
                R.drawable.ic_apps,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        showFolderDialog(folderName);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Rename Folder",
                "Change folder label",
                R.drawable.ic_tune,
                R.color.m3_on_surface,
                new Runnable() {
                    @Override
                    public void run() {
                        showFolderNameDialog("Rename Folder", folderName, new FolderNameCallback() {
                            @Override
                            public void onConfirm(String newName) {
                                if (BridgePrefs.renameFolder(LauncherActivity.this, folderName, newName)) {
                                    Haptics.tick(LauncherActivity.this);
                                    rebuildHomeItems();
                                    showToast("Renamed to " + newName, false);
                                }
                            }
                        });
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Dissolve Folder",
                "Return all items to your Home grid",
                R.drawable.ic_close,
                R.color.m3_error,
                new Runnable() {
                    @Override
                    public void run() {
                        if (BridgePrefs.dissolveFolder(LauncherActivity.this, folderName)) {
                            Haptics.tick(LauncherActivity.this);
                            rebuildHomeItems();
                            showToast("Dissolved " + folderName, false);
                        }
                    }
                }));

        M3BottomSheet.showActions(this, folderName, "Frosted Folder", items);
    }

    private void showAddToFolderSheet(final String itemKey, final String itemLabel) {
        List<String> existingFolders = BridgePrefs.getFolderNames(this);
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();

        items.add(new M3BottomSheet.ActionItem(
                "+ Create New Folder",
                "Group " + itemLabel + " into a new frosted folder",
                R.drawable.ic_plus,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        showFolderNameDialog("New Folder", "", new FolderNameCallback() {
                            @Override
                            public void onConfirm(String name) {
                                if (BridgePrefs.addToFolder(LauncherActivity.this, name, itemKey)) {
                                    Haptics.approve(LauncherActivity.this);
                                    rebuildHomeItems();
                                    showToast("Added " + itemLabel + " → " + name, false);
                                }
                            }
                        });
                    }
                }));

        for (final String folderName : existingFolders) {
            int count = BridgePrefs.getFolderItems(this, folderName).size();
            items.add(new M3BottomSheet.ActionItem(
                    folderName,
                    count + (count == 1 ? " item" : " items"),
                    R.drawable.ic_apps,
                    R.color.m3_on_surface,
                    new Runnable() {
                        @Override
                        public void run() {
                            if (BridgePrefs.addToFolder(LauncherActivity.this, folderName, itemKey)) {
                                Haptics.tick(LauncherActivity.this);
                                rebuildHomeItems();
                                showToast("Added " + itemLabel + " → " + folderName, false);
                            }
                        }
                    }));
        }

        M3BottomSheet.showActions(this, "Add to Folder", itemLabel, items);
    }

    private interface FolderNameCallback {
        void onConfirm(String name);
    }

    private void showFolderNameDialog(String title, String initialText, final FolderNameCallback callback) {
        dismissActivePopover();
        final Dialog dialog = new Dialog(this, android.R.style.Theme_Translucent_NoTitleBar);
        activePopoverDialog = dialog;
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCanceledOnTouchOutside(true);

        Window win = dialog.getWindow();
        if (win != null) {
            win.setBackgroundDrawable(new ColorDrawable(0x00000000));
            win.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            win.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
            WindowManager.LayoutParams lp = win.getAttributes();
            lp.dimAmount = 0.45f;
            lp.width = WindowManager.LayoutParams.MATCH_PARENT;
            lp.height = WindowManager.LayoutParams.MATCH_PARENT;
            lp.gravity = Gravity.CENTER;
            win.setAttributes(lp);
        }

        FrameLayout backdrop = new FrameLayout(this);
        backdrop.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        backdrop.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public WindowInsets onApplyWindowInsets(View v, WindowInsets insets) {
                android.graphics.Insets ime = insets.getInsets(WindowInsets.Type.ime());
                v.setPadding(0, 0, 0, ime.bottom);
                return insets;
            }
        });
        backdrop.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                dialog.dismiss();
            }
        });

        int cardW = Math.min(screenWidthPx() - dp(48), dp(340));
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(20), dp(18), dp(20), dp(18));
        int surface = getColor(R.color.m3_surface_container_high);
        card.setBackground(LiquidGlass.createGlassDrawable(this, surface, 26f, false));
        card.setElevation(dp(8));
        card.setClickable(true);
        card.setLayoutParams(new FrameLayout.LayoutParams(
                cardW, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        TextView titleTv = new TextView(this);
        titleTv.setText(title);
        titleTv.setTextColor(getColor(R.color.m3_on_surface));
        titleTv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f);
        titleTv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        card.addView(titleTv);

        final EditText input = new EditText(this);
        input.setHint("Folder name (e.g. Agents, Core)");
        input.setText(initialText != null ? initialText : "");
        input.setSelection(input.getText().length());
        input.setTextColor(getColor(R.color.m3_on_surface));
        input.setHintTextColor(getColor(R.color.text_muted));
        input.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_WORDS);
        input.setSingleLine(true);
        input.setImeOptions(EditorInfo.IME_ACTION_DONE);
        input.setBackgroundResource(R.drawable.bg_search_pill);
        input.setPadding(dp(14), dp(10), dp(14), dp(10));
        LinearLayout.LayoutParams inLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        inLp.topMargin = dp(14);
        inLp.bottomMargin = dp(16);
        input.setLayoutParams(inLp);
        card.addView(input);

        LinearLayout btnRow = new LinearLayout(this);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        btnRow.setGravity(Gravity.END);

        TextView cancelBtn = makeActionPill("Cancel", R.drawable.bg_pill_ghost,
                getColor(R.color.m3_on_surface_variant), new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        Haptics.tick(LauncherActivity.this);
                        dialog.dismiss();
                    }
                });
        btnRow.addView(cancelBtn);

        final Runnable submitAction = new Runnable() {
            @Override
            public void run() {
                String name = input.getText().toString().trim();
                if (name.isEmpty()) {
                    Haptics.error(LauncherActivity.this);
                    showToast("Enter a folder name", true);
                    return;
                }
                hideKeyboard(input);
                dialog.dismiss();
                if (callback != null) {
                    callback.onConfirm(name);
                }
            }
        };

        TextView saveBtn = makeActionPill("Save", R.drawable.bg_pill_filter_active,
                getColor(R.color.m3_primary), new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        submitAction.run();
                    }
                });
        btnRow.addView(saveBtn);
        card.addView(btnRow);

        input.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_DONE
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    submitAction.run();
                    return true;
                }
                return false;
            }
        });

        backdrop.addView(card);
        dialog.setContentView(backdrop);
        dialog.show();

        card.setScaleX(0.88f);
        card.setScaleY(0.88f);
        card.setAlpha(0f);
        card.animate().alpha(1f).setDuration(140L).start();
        SpringAnimator.animateScale(card, 1.0f, SPRING_POP_STIFFNESS, SPRING_POP_DAMPING);
        input.requestFocus();
    }

    // -------------------------------------------------------------------------
    // Kiln Banner & Page 1 Fleet Space Rendering
    // -------------------------------------------------------------------------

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

            SpringAnimator.attachPressSpring(pill, 0.94f);
            pill.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(LauncherActivity.this);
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

            final String pinTitle = !p.process.isEmpty() ? p.process : (":" + p.port);
            TextView pinBtn = new TextView(this);
            pinBtn.setText("Pin Web App");
            pinBtn.setTextColor(getColor(R.color.m3_primary));
            pinBtn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f);
            pinBtn.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            pinBtn.setBackgroundResource(R.drawable.bg_pill_filter);
            pinBtn.setPadding(dp(10), dp(6), dp(10), dp(6));
            LinearLayout.LayoutParams pinLp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            pinLp.setMarginStart(dp(8));
            pinBtn.setLayoutParams(pinLp);
            SpringAnimator.attachPressSpring(pinBtn, 0.92f);
            pinBtn.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    BridgePrefs.addWebApp(LauncherActivity.this, pinTitle, url);
                    Haptics.approve(LauncherActivity.this);
                    rebuildHomeItems();
                    showToast("Pinned " + pinTitle + " to Home", false);
                }
            });
            card.addView(pinBtn);

            SpringAnimator.attachPressSpring(card, 0.97f);
            final String cardTitle = title;
            card.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(LauncherActivity.this);
                    WebAppWindowActivity.launch(LauncherActivity.this, cardTitle, url, v);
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
        SpringAnimator.attachPressSpring(pill, 0.93f);
        pill.setOnClickListener(click);
        return pill;
    }

    // -------------------------------------------------------------------------
    // Material 3 Expressive Bottom Sheets (Zero AlertDialogs!)
    // -------------------------------------------------------------------------

    private void showSessionShortcutMenu(final FleetModels.SessionInfo s, final View anchorView) {
        final String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
        final String key = s.uniqueKey();
        final boolean expanded = BridgePrefs.isSessionExpanded(this, key);
        List<String> topKeys = currentTopLevelSessionKeys();
        int idx = topKeys.indexOf(key);

        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                expanded ? "Collapse to Icon" : "Expand to Live Card",
                expanded
                        ? "Remove live terminal card from Home strip"
                        : "Stream live libghostty-vt output right on Home",
                expanded ? R.drawable.ic_close : R.drawable.ic_terminal,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        boolean nowExpanded = toggleExpandedSessionWithPrune(key);
                        Haptics.tick(LauncherActivity.this);
                        renderLiveCards(true);
                        rebuildHomeItems();
                        showToast(nowExpanded
                                ? ("Live card active: " + s.cleanTitle())
                                : ("Collapsed " + s.cleanTitle()), false);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Open Window",
                "Instant 0ms pooled libghostty session",
                R.drawable.ic_terminal,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        SessionWindowActivity.launchFromView(LauncherActivity.this, s, baseUrl, anchorView);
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

        if (idx > 0) {
            items.add(new M3BottomSheet.ActionItem(
                    "Move Earlier",
                    "Shift earlier in your Home grid",
                    R.drawable.ic_arrow_back,
                    R.color.m3_on_surface,
                    new Runnable() {
                        @Override
                        public void run() {
                            moveSessionOrder(key, -1);
                        }
                    }));
        }
        if (idx >= 0 && idx < topKeys.size() - 1) {
            items.add(new M3BottomSheet.ActionItem(
                    "Move Later",
                    "Shift later in your Home grid",
                    R.drawable.ic_chevron_right,
                    R.color.m3_on_surface,
                    new Runnable() {
                        @Override
                        public void run() {
                            moveSessionOrder(key, +1);
                        }
                    }));
        }

        items.add(new M3BottomSheet.ActionItem(
                "Add to Folder…",
                "Organize into a frosted Material You folder",
                R.drawable.ic_apps,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        showAddToFolderSheet(key, s.cleanTitle());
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

    private void showAppPinSheet(final AppCatalog.AppEntry app, boolean fromHomeGrid) {
        final boolean currentlyPinned = BridgePrefs.isPinnedHomePackage(this, app.packageName);
        final boolean currentlyHidden = BridgePrefs.getHiddenPackages(this).contains(app.packageName);
        List<String> pinnedPkgs = BridgePrefs.getPinnedHomePackages(this);
        int idx = pinnedPkgs.indexOf(app.packageName);

        List<M3BottomSheet.ActionItem> items = new ArrayList<>();

        // 1. Unread Notifications Peek (up to 2 recent + inline Quick Reply)
        List<BadgeNotificationListener.NotifSummary> notifs =
                BadgeNotificationListener.getNotificationsForPackage(app.packageName);
        if (notifs != null && !notifs.isEmpty()) {
            int maxNotifs = Math.min(2, notifs.size());
            for (int i = 0; i < maxNotifs; i++) {
                final BadgeNotificationListener.NotifSummary ns = notifs.get(i);
                if (ns == null) continue;
                String nTitle = (ns.title != null && !ns.title.trim().isEmpty())
                        ? ns.title.trim() : app.label;
                String nBody = (ns.text != null && !ns.text.trim().isEmpty())
                        ? ns.text.trim() : "Unread notification";
                items.add(new M3BottomSheet.ActionItem(
                        "• " + nTitle,
                        nBody,
                        R.drawable.ic_send,
                        R.color.m3_primary,
                        new Runnable() {
                            @Override
                            public void run() {
                                if (ns.contentIntent != null) {
                                    try {
                                        ns.contentIntent.send(
                                                LauncherActivity.this,
                                                0,
                                                null,
                                                null,
                                                null,
                                                null,
                                                BadgeNotificationListener.buildBalAllowedOptions());
                                        return;
                                    } catch (PendingIntent.CanceledException ignored) {
                                    } catch (Exception ignored) {}
                                }
                                launchAndroidApp(app);
                            }
                        }));
                if (ns.replyAction != null && ns.replyRemoteInput != null) {
                    items.add(new M3BottomSheet.ActionItem(
                            "Quick Reply…",
                            "Reply to " + nTitle,
                            R.drawable.ic_send,
                            R.color.status_ok,
                            new Runnable() {
                                @Override
                                public void run() {
                                    showQuickReplyDialog(ns);
                                }
                            }));
                }
            }
        }

        // 2. Real Android App Shortcuts (up to 4)
        List<ShortcutInfo> shortcuts = AppShortcutsHelper.getShortcutsForPackage(this, app.packageName, 4);
        if (shortcuts != null && !shortcuts.isEmpty()) {
            for (final ShortcutInfo sc : shortcuts) {
                if (sc == null) continue;
                CharSequence rawLabel = sc.getShortLabel();
                if (rawLabel == null || rawLabel.length() == 0) rawLabel = sc.getLongLabel();
                String scLabel = rawLabel != null ? rawLabel.toString().trim() : "Shortcut";
                if (scLabel.isEmpty()) scLabel = "Shortcut";
                items.add(new M3BottomSheet.ActionItem(
                        scLabel,
                        "App shortcut",
                        R.drawable.ic_chevron_right,
                        R.color.m3_primary,
                        new Runnable() {
                            @Override
                            public void run() {
                                closeDrawer();
                                BridgePrefs.recordAppLaunch(LauncherActivity.this, app.packageName);
                                if (!AppShortcutsHelper.launchShortcut(LauncherActivity.this, sc, null)) {
                                    launchAndroidApp(app);
                                }
                            }
                        }));
            }
        }

        // 3. Pair Side-by-Side (1-Tap Fold App Pair)
        items.add(new M3BottomSheet.ActionItem(
                "Pair Side-by-Side…",
                "Create a 1-tap Fold App Pair with " + app.label,
                R.drawable.ic_split,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        showCreateAppPairFlow(app);
                    }
                }));

        // 4. Pin / Unpin to Home
        items.add(new M3BottomSheet.ActionItem(
                currentlyPinned ? "Unpin from Home" : "Pin to Home",
                currentlyPinned
                        ? "Remove from your Home grid"
                        : "Show alongside your Rex sessions on Home",
                currentlyPinned ? R.drawable.ic_close : R.drawable.ic_plus,
                currentlyPinned ? R.color.m3_error : R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        boolean pinned = BridgePrefs.togglePinnedHomePackage(LauncherActivity.this, app.packageName);
                        Haptics.tick(LauncherActivity.this);
                        rebuildPinnedHomeApps();
                        showToast(pinned ? ("Pinned " + app.label + " to Home")
                                : ("Unpinned " + app.label), false);
                    }
                }));

        if (fromHomeGrid && currentlyPinned && idx > 0) {
            items.add(new M3BottomSheet.ActionItem(
                    "Move Earlier",
                    "Shift earlier among pinned apps",
                    R.drawable.ic_arrow_back,
                    R.color.m3_on_surface,
                    new Runnable() {
                        @Override
                        public void run() {
                            movePinnedAppOrder(app.packageName, -1);
                        }
                    }));
        }
        if (fromHomeGrid && currentlyPinned && idx >= 0 && idx < pinnedPkgs.size() - 1) {
            items.add(new M3BottomSheet.ActionItem(
                    "Move Later",
                    "Shift later among pinned apps",
                    R.drawable.ic_chevron_right,
                    R.color.m3_on_surface,
                    new Runnable() {
                        @Override
                        public void run() {
                            movePinnedAppOrder(app.packageName, +1);
                        }
                    }));
        }

        // 5. Add to Folder
        items.add(new M3BottomSheet.ActionItem(
                "Add to Folder…",
                "Organize into a Material You folder",
                R.drawable.ic_apps,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        showAddToFolderSheet(app.packageName, app.label);
                    }
                }));

        // 6. Hide / Unhide from Drawer
        items.add(new M3BottomSheet.ActionItem(
                currentlyHidden ? "Show in Drawer" : "Hide from Drawer",
                currentlyHidden
                        ? "Restore to the All Apps grid"
                        : "Hide from App Drawer (still searchable)",
                R.drawable.ic_tune,
                R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        BridgePrefs.setPackageHidden(LauncherActivity.this, app.packageName, !currentlyHidden);
                        Haptics.tick(LauncherActivity.this);
                        rebuildDrawerBrowseUi();
                        showToast(currentlyHidden
                                ? ("Restored " + app.label)
                                : ("Hidden " + app.label + " from Drawer"), false);
                    }
                }));

        // 7. App Info
        items.add(new M3BottomSheet.ActionItem(
                "App Info",
                app.packageName,
                R.drawable.ic_more,
                R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        try {
                            Intent info = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
                            info.setData(Uri.parse("package:" + app.packageName));
                            info.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                            startActivity(info);
                        } catch (Exception ignored) {
                            showToast("Unable to open App Info", true);
                        }
                    }
                }));

        int badgeCount = BadgeNotificationListener.getBadgeCount(app.packageName);
        String subtitle = badgeCount > 0
                ? (badgeCount + (badgeCount == 1 ? " unread notification · " : " unread notifications · ") + app.packageName)
                : app.packageName;
        M3BottomSheet.showActions(this, app.label, subtitle, items);
    }

    private void showQuickReplyDialog(final BadgeNotificationListener.NotifSummary summary) {
        if (summary == null) return;
        dismissActivePopover();
        final Dialog dialog = new Dialog(this, android.R.style.Theme_Translucent_NoTitleBar);
        activePopoverDialog = dialog;
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCanceledOnTouchOutside(true);

        Window win = dialog.getWindow();
        if (win != null) {
            win.setBackgroundDrawable(new ColorDrawable(0x00000000));
            win.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            win.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
            WindowManager.LayoutParams lp = win.getAttributes();
            lp.dimAmount = 0.45f;
            lp.width = WindowManager.LayoutParams.MATCH_PARENT;
            lp.height = WindowManager.LayoutParams.MATCH_PARENT;
            lp.gravity = Gravity.CENTER;
            win.setAttributes(lp);
        }

        FrameLayout backdrop = new FrameLayout(this);
        backdrop.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        backdrop.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public WindowInsets onApplyWindowInsets(View v, WindowInsets insets) {
                android.graphics.Insets ime = insets.getInsets(WindowInsets.Type.ime());
                v.setPadding(0, 0, 0, ime.bottom);
                return insets;
            }
        });
        backdrop.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                dialog.dismiss();
            }
        });

        int cardW = Math.min(screenWidthPx() - dp(48), dp(350));
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(20), dp(18), dp(20), dp(18));
        card.setBackground(LiquidGlass.createGlassDrawable(
                this, getColor(R.color.m3_surface_container_high), 26f, true));
        card.setElevation(dp(8));
        card.setClickable(true);
        card.setLayoutParams(new FrameLayout.LayoutParams(
                cardW, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        TextView titleTv = new TextView(this);
        titleTv.setText("Reply to " + (summary.title != null && !summary.title.isEmpty() ? summary.title : "Message"));
        titleTv.setTextColor(getColor(R.color.m3_on_surface));
        titleTv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f);
        titleTv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        card.addView(titleTv);

        if (summary.text != null && !summary.text.isEmpty()) {
            TextView ctxTv = new TextView(this);
            ctxTv.setText(summary.text);
            ctxTv.setTextColor(getColor(R.color.m3_on_surface_variant));
            ctxTv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
            ctxTv.setMaxLines(2);
            ctxTv.setEllipsize(TextUtils.TruncateAt.END);
            ctxTv.setPadding(0, dp(4), 0, 0);
            card.addView(ctxTv);
        }

        final EditText input = new EditText(this);
        input.setHint("Type reply…");
        input.setTextColor(getColor(R.color.m3_on_surface));
        input.setHintTextColor(getColor(R.color.text_muted));
        input.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f);
        input.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        input.setSingleLine(true);
        input.setImeOptions(EditorInfo.IME_ACTION_SEND);
        input.setBackgroundResource(R.drawable.bg_search_pill);
        input.setPadding(dp(14), dp(10), dp(14), dp(10));
        LinearLayout.LayoutParams inLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        inLp.topMargin = dp(12);
        inLp.bottomMargin = dp(14);
        input.setLayoutParams(inLp);
        card.addView(input);

        LinearLayout btnRow = new LinearLayout(this);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        btnRow.setGravity(Gravity.END);
        btnRow.addView(makeActionPill("Cancel", R.drawable.bg_pill_ghost,
                getColor(R.color.m3_on_surface_variant), new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        Haptics.tick(LauncherActivity.this);
                        dialog.dismiss();
                    }
                }));

        final Runnable sendAction = new Runnable() {
            @Override
            public void run() {
                String text = input.getText().toString().trim();
                if (text.isEmpty()) {
                    Haptics.error(LauncherActivity.this);
                    return;
                }
                hideKeyboard(input);
                dialog.dismiss();
                boolean sent = BadgeNotificationListener.sendQuickReply(LauncherActivity.this, summary, text);
                if (sent) {
                    Haptics.approve(LauncherActivity.this);
                    showToast("Reply sent", false);
                } else {
                    Haptics.error(LauncherActivity.this);
                    showToast("Quick reply unavailable", true);
                }
            }
        };

        btnRow.addView(makeActionPill("Send", R.drawable.bg_m3_chip_active,
                getColor(R.color.m3_on_primary_container), new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        sendAction.run();
                    }
                }));
        card.addView(btnRow);

        input.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_SEND
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    sendAction.run();
                    return true;
                }
                return false;
            }
        });

        backdrop.addView(card);
        dialog.setContentView(backdrop);
        dialog.show();
        input.requestFocus();
    }

    private void showAddMenuSheet() {
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                "New Rex Session",
                "Spawn an agent session on any fleet host",
                R.drawable.ic_terminal,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        showSpawnSheet();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Add Widget",
                "Pin a live Android widget to your Home screen",
                R.drawable.ic_apps,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        if (widgetHost != null) {
                            widgetHost.showWidgetPickerSheet();
                        }
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Pin Web App (URL)",
                "Open any URL as a standalone Recents window",
                R.drawable.ic_globe,
                R.color.status_ok,
                new Runnable() {
                    @Override
                    public void run() {
                        showAddWebAppDialog();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Create Fold App Pair",
                "Launch 2 Android apps side-by-side in 1 tap",
                R.drawable.ic_split,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        showCreateAppPairFlow(null);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Customize Home…",
                "Themed icons, notification badges, hidden apps",
                R.drawable.ic_tune,
                R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        showHomeCustomizeSheet();
                    }
                }));
        M3BottomSheet.showActions(this, "Add to Home", "Sessions, widgets, web apps & Fold pairs", items);
    }

    private void showHomeCustomizeSheet() {
        final boolean themedOn = BridgePrefs.isThemedIconsEnabled(this);
        final boolean notifGranted = BadgeNotificationListener.isNotificationAccessGranted(this);
        final boolean notifConnected = BadgeNotificationListener.isConnected();

        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                "Add Widget",
                (widgetHost != null ? widgetHost.getPinnedWidgetCount() : 0) + " widgets pinned",
                R.drawable.ic_plus,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        if (widgetHost != null) {
                            widgetHost.showWidgetPickerSheet();
                        }
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Add Web App",
                "Pin a standalone URL window to Home",
                R.drawable.ic_globe,
                R.color.status_ok,
                new Runnable() {
                    @Override
                    public void run() {
                        showAddWebAppDialog();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Create App Pair",
                "1-tap side-by-side launch on Pixel Fold",
                R.drawable.ic_split,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        showCreateAppPairFlow(null);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Material You Themed Icons",
                themedOn ? "Enabled · monochrome dynamic tint" : "Off · full-color circular icons",
                R.drawable.ic_tune,
                themedOn ? R.color.m3_primary : R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        boolean next = !themedOn;
                        BridgePrefs.setThemedIconsEnabled(LauncherActivity.this, next);
                        ThemedIconFactory.clearCache();
                        Haptics.tick(LauncherActivity.this);
                        rebuildHomeItems();
                        if (!currentDockApps.isEmpty()) {
                            renderDock(currentDockApps);
                        }
                        rebuildDrawerBrowseUi();
                        showToast(next ? "Material You themed icons enabled" : "Full-color icons enabled", false);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Notification Badges Setup",
                notifConnected
                        ? "Connected · badges, quick reply & media controls active"
                        : (notifGranted ? "Granted · reconnecting listener" : "Tap to enable Notification Access"),
                R.drawable.ic_check,
                notifConnected ? R.color.status_ok : R.color.status_blocked,
                new Runnable() {
                    @Override
                    public void run() {
                        try {
                            Intent intent = new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS);
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                            startActivity(intent);
                        } catch (Exception ignored) {
                            showToast("Open Android Settings → Notification access", false);
                        }
                    }
                }));

        List<String> missingPerms = collectMissingOptionalPermissions();
        if (!missingPerms.isEmpty()) {
            final String[] permArr = missingPerms.toArray(new String[0]);
            items.add(new M3BottomSheet.ActionItem(
                    "Enable Calendar, Contacts & Photos",
                    "Powers At-a-Glance meetings and Spotlight search",
                    R.drawable.ic_search,
                    R.color.m3_primary,
                    new Runnable() {
                        @Override
                        public void run() {
                            requestPermissions(permArr, REQ_OPTIONAL_PERMS);
                        }
                    }));
        }

        Set<String> hidden = BridgePrefs.getHiddenPackages(this);
        if (!hidden.isEmpty()) {
            items.add(new M3BottomSheet.ActionItem(
                    "Hidden Apps (" + hidden.size() + ")",
                    "Manage apps hidden from the App Drawer",
                    R.drawable.ic_apps,
                    R.color.m3_on_surface_variant,
                    new Runnable() {
                        @Override
                        public void run() {
                            showHiddenAppsSheet();
                        }
                    }));
        }

        M3BottomSheet.showActions(this, "Customize Home", "Material You Pixel Fold Launcher", items);
    }

    private List<String> collectMissingOptionalPermissions() {
        List<String> missing = new ArrayList<>();
        if (checkSelfPermission(Manifest.permission.READ_CALENDAR) != PackageManager.PERMISSION_GRANTED) {
            missing.add(Manifest.permission.READ_CALENDAR);
        }
        if (checkSelfPermission(Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) {
            missing.add(Manifest.permission.READ_CONTACTS);
        }
        if (Build.VERSION.SDK_INT >= 33) {
            if (checkSelfPermission(Manifest.permission.READ_MEDIA_IMAGES) != PackageManager.PERMISSION_GRANTED) {
                missing.add(Manifest.permission.READ_MEDIA_IMAGES);
            }
        }
        return missing;
    }

    private void showHiddenAppsSheet() {
        Set<String> hidden = BridgePrefs.getHiddenPackages(this);
        if (hidden.isEmpty()) {
            showToast("No hidden apps", false);
            return;
        }
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        for (final String pkg : hidden) {
            AppCatalog.AppEntry entry = appsByPackage.get(pkg);
            final String label = entry != null ? entry.label : pkg;
            items.add(new M3BottomSheet.ActionItem(
                    "Unhide " + label,
                    pkg,
                    R.drawable.ic_check,
                    R.color.m3_primary,
                    new Runnable() {
                        @Override
                        public void run() {
                            BridgePrefs.setPackageHidden(LauncherActivity.this, pkg, false);
                            Haptics.tick(LauncherActivity.this);
                            rebuildDrawerBrowseUi();
                            showToast("Restored " + label, false);
                        }
                    }));
        }
        M3BottomSheet.showActions(this, "Hidden Apps", "Tap any app to restore it to the Drawer", items);
    }

    private void showAddWebAppDialog() {
        dismissActivePopover();
        final Dialog dialog = new Dialog(this, android.R.style.Theme_Translucent_NoTitleBar);
        activePopoverDialog = dialog;
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCanceledOnTouchOutside(true);

        Window win = dialog.getWindow();
        if (win != null) {
            win.setBackgroundDrawable(new ColorDrawable(0x00000000));
            win.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            win.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE);
            WindowManager.LayoutParams lp = win.getAttributes();
            lp.dimAmount = 0.45f;
            lp.width = WindowManager.LayoutParams.MATCH_PARENT;
            lp.height = WindowManager.LayoutParams.MATCH_PARENT;
            lp.gravity = Gravity.CENTER;
            win.setAttributes(lp);
        }

        FrameLayout backdrop = new FrameLayout(this);
        backdrop.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        backdrop.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public WindowInsets onApplyWindowInsets(View v, WindowInsets insets) {
                android.graphics.Insets ime = insets.getInsets(WindowInsets.Type.ime());
                v.setPadding(0, 0, 0, ime.bottom);
                return insets;
            }
        });
        backdrop.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                dialog.dismiss();
            }
        });

        int cardW = Math.min(screenWidthPx() - dp(48), dp(350));
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(20), dp(18), dp(20), dp(18));
        card.setBackground(LiquidGlass.createGlassDrawable(
                this, getColor(R.color.m3_surface_container_high), 26f, true));
        card.setElevation(dp(8));
        card.setClickable(true);
        card.setLayoutParams(new FrameLayout.LayoutParams(
                cardW, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        TextView titleTv = new TextView(this);
        titleTv.setText("Pin Web App");
        titleTv.setTextColor(getColor(R.color.m3_on_surface));
        titleTv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f);
        titleTv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        card.addView(titleTv);

        final EditText nameInput = new EditText(this);
        nameInput.setHint("Label (e.g. Kiln, Grafana)");
        nameInput.setTextColor(getColor(R.color.m3_on_surface));
        nameInput.setHintTextColor(getColor(R.color.text_muted));
        nameInput.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14.5f);
        nameInput.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_WORDS);
        nameInput.setSingleLine(true);
        nameInput.setImeOptions(EditorInfo.IME_ACTION_NEXT);
        nameInput.setBackgroundResource(R.drawable.bg_search_pill);
        nameInput.setPadding(dp(14), dp(10), dp(14), dp(10));
        LinearLayout.LayoutParams nameLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        nameLp.topMargin = dp(14);
        nameInput.setLayoutParams(nameLp);
        card.addView(nameInput);

        final EditText urlInput = new EditText(this);
        urlInput.setHint("https://…");
        urlInput.setTextColor(getColor(R.color.m3_on_surface));
        urlInput.setHintTextColor(getColor(R.color.text_muted));
        urlInput.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14.5f);
        urlInput.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        urlInput.setSingleLine(true);
        urlInput.setImeOptions(EditorInfo.IME_ACTION_DONE);
        urlInput.setBackgroundResource(R.drawable.bg_search_pill);
        urlInput.setPadding(dp(14), dp(10), dp(14), dp(10));
        LinearLayout.LayoutParams urlLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        urlLp.topMargin = dp(10);
        urlLp.bottomMargin = dp(16);
        urlInput.setLayoutParams(urlLp);
        card.addView(urlInput);

        LinearLayout btnRow = new LinearLayout(this);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        btnRow.setGravity(Gravity.END);
        btnRow.addView(makeActionPill("Cancel", R.drawable.bg_pill_ghost,
                getColor(R.color.m3_on_surface_variant), new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        Haptics.tick(LauncherActivity.this);
                        dialog.dismiss();
                    }
                }));

        final Runnable saveAction = new Runnable() {
            @Override
            public void run() {
                String rawUrl = urlInput.getText().toString().trim();
                if (rawUrl.isEmpty()) {
                    Haptics.error(LauncherActivity.this);
                    showToast("Enter a URL", true);
                    return;
                }
                if (!rawUrl.startsWith("http://") && !rawUrl.startsWith("https://")) {
                    rawUrl = "https://" + rawUrl;
                }
                String label = nameInput.getText().toString().trim();
                if (label.isEmpty()) {
                    label = extractDomainTitle(rawUrl);
                }
                hideKeyboard(urlInput);
                dialog.dismiss();
                BridgePrefs.addWebApp(LauncherActivity.this, label, rawUrl);
                Haptics.approve(LauncherActivity.this);
                rebuildHomeItems();
                showToast("Pinned " + label, false);
            }
        };

        btnRow.addView(makeActionPill("Pin", R.drawable.bg_m3_chip_active,
                getColor(R.color.m3_on_primary_container), new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        saveAction.run();
                    }
                }));
        card.addView(btnRow);

        urlInput.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_DONE
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && event.getAction() == KeyEvent.ACTION_DOWN)) {
                    saveAction.run();
                    return true;
                }
                return false;
            }
        });

        backdrop.addView(card);
        dialog.setContentView(backdrop);
        dialog.show();
        nameInput.requestFocus();
    }

    private void showCreateAppPairFlow(final AppCatalog.AppEntry firstApp) {
        if (allApps == null || allApps.isEmpty()) {
            showToast("Loading installed apps…", false);
            return;
        }
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        for (final AppCatalog.AppEntry candidate : allApps) {
            if (candidate == null) continue;
            if (firstApp != null && candidate.packageName.equals(firstApp.packageName)) continue;
            items.add(new M3BottomSheet.ActionItem(
                    candidate.label,
                    candidate.packageName,
                    R.drawable.ic_apps,
                    R.color.m3_on_surface,
                    new Runnable() {
                        @Override
                        public void run() {
                            if (firstApp == null) {
                                showCreateAppPairFlow(candidate);
                            } else {
                                String pairTitle = firstApp.label + " + " + candidate.label;
                                BridgePrefs.addAppPair(
                                        LauncherActivity.this,
                                        pairTitle,
                                        firstApp.packageName,
                                        candidate.packageName);
                                Haptics.approve(LauncherActivity.this);
                                rebuildHomeItems();
                                showToast("Saved App Pair: " + pairTitle, false);
                            }
                        }
                    }));
        }
        if (firstApp == null) {
            M3BottomSheet.showActions(this, "Create Fold App Pair", "Step 1: Pick the left app", items);
        } else {
            M3BottomSheet.showActions(
                    this,
                    "Pair with " + firstApp.label,
                    "Step 2: Pick the right side-by-side app",
                    items);
        }
    }

    private void showWebAppOptionsSheet(final BridgePrefs.WebAppItem webApp, final View anchor) {
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                "Open Window",
                webApp.url,
                R.drawable.ic_globe,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        WebAppWindowActivity.launch(LauncherActivity.this, webApp.title, webApp.url, anchor);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Open in Browser",
                "Launch in external browser",
                R.drawable.ic_chevron_right,
                R.color.m3_on_surface,
                new Runnable() {
                    @Override
                    public void run() {
                        ChompyLauncher.openUrlInBrowser(LauncherActivity.this, webApp.url);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Copy URL",
                "Copy web app link to clipboard",
                R.drawable.ic_copy,
                R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                        if (cm != null) {
                            cm.setPrimaryClip(ClipData.newPlainText(webApp.title, webApp.url));
                            Haptics.approve(LauncherActivity.this);
                            showToast("Copied URL", false);
                        }
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Add to Folder…",
                "Organize into a Material You folder",
                R.drawable.ic_apps,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        showAddToFolderSheet("webapp:" + webApp.id, webApp.title);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Remove Web App",
                "Unpin from Home screen",
                R.drawable.ic_close,
                R.color.m3_error,
                new Runnable() {
                    @Override
                    public void run() {
                        BridgePrefs.removeWebApp(LauncherActivity.this, webApp.id);
                        Haptics.tick(LauncherActivity.this);
                        rebuildHomeItems();
                        showToast("Removed " + webApp.title, false);
                    }
                }));
        M3BottomSheet.showActions(this, webApp.title, "Standalone Web App", items);
    }

    private void showAppPairOptionsSheet(final BridgePrefs.AppPairItem pair) {
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                "Launch Side-by-Side",
                "Open both apps in split screen",
                R.drawable.ic_split,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        AppShortcutsHelper.launchAppPair(LauncherActivity.this, pair.leftPkg, pair.rightPkg);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Swap Left / Right",
                "Reverse split-screen order",
                R.drawable.ic_tune,
                R.color.m3_on_surface,
                new Runnable() {
                    @Override
                    public void run() {
                        AppCatalog.AppEntry left = appsByPackage.get(pair.rightPkg);
                        AppCatalog.AppEntry right = appsByPackage.get(pair.leftPkg);
                        String newTitle = (left != null ? left.label : pair.rightPkg)
                                + " + " + (right != null ? right.label : pair.leftPkg);
                        BridgePrefs.removeAppPair(LauncherActivity.this, pair.id);
                        BridgePrefs.addAppPair(LauncherActivity.this, newTitle, pair.rightPkg, pair.leftPkg);
                        Haptics.tick(LauncherActivity.this);
                        rebuildHomeItems();
                        showToast("Swapped App Pair", false);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Add to Folder…",
                "Organize into a Material You folder",
                R.drawable.ic_apps,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        showAddToFolderSheet("pair:" + pair.id, pair.title);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Remove App Pair",
                "Unpin from Home screen",
                R.drawable.ic_close,
                R.color.m3_error,
                new Runnable() {
                    @Override
                    public void run() {
                        BridgePrefs.removeAppPair(LauncherActivity.this, pair.id);
                        Haptics.tick(LauncherActivity.this);
                        rebuildHomeItems();
                        showToast("Removed " + pair.title, false);
                    }
                }));
        M3BottomSheet.showActions(this, pair.title, "Fold App Pair", items);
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
                                if (res.ok) Haptics.approve(LauncherActivity.this);
                                else Haptics.error(LauncherActivity.this);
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
                                                Haptics.approve(LauncherActivity.this);
                                                showToast("Pulled " + text.length() + " chars", false);
                                            } else {
                                                showToast("Fleet clipboard is empty", false);
                                            }
                                        } else {
                                            Haptics.error(LauncherActivity.this);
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
                            Haptics.error(LauncherActivity.this);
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
                                        if (res.ok) Haptics.approve(LauncherActivity.this);
                                        else Haptics.error(LauncherActivity.this);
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
                        Haptics.beam(LauncherActivity.this);
                        FleetClient.disownAllAsync(LauncherActivity.this);
                        showToast("Disowned desktop tiles", false);
                    }
                }));

        M3BottomSheet.showActions(this, "Fleet Clipboard & Handoff", "Cross-device sync", items);
    }

    private void approveSession(final FleetModels.SessionInfo s) {
        Haptics.approve(this);
        showToast("Approved " + s.cleanTitle(), false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.sendApprove(LauncherActivity.this, s.host, s.id);
                if (!res.ok) {
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            Haptics.error(LauncherActivity.this);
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
        Haptics.beam(this);
        showToast("Beamed " + s.cleanTitle() + " → desktop", false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.beamSession(LauncherActivity.this, s.host, s.id);
                if (!res.ok) {
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            Haptics.error(LauncherActivity.this);
                            showToast("Beam failed: " + res.message, true);
                        }
                    });
                }
            }
        });
    }

    private void interruptSession(final FleetModels.SessionInfo s) {
        Haptics.error(this);
        showToast("Sent ^C to " + s.cleanTitle(), false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetClient.sendInterrupt(LauncherActivity.this, s.host, s.id);
            }
        });
    }

    private void answerKiln(final FleetModels.KilnDecision d, final String answer) {
        Haptics.approve(this);
        showToast("Answered Kiln: " + answer, false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final FleetModels.ActionResult res = FleetClient.answerKiln(LauncherActivity.this, d.id, answer);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (!res.ok) {
                            Haptics.error(LauncherActivity.this);
                            showToast("Kiln error: " + res.message, true);
                        } else {
                            fetchOnceAsync();
                        }
                    }
                });
            }
        });
    }

    private static final class ScoredApp {
        final AppCatalog.AppEntry app;
        final int score;

        ScoredApp(AppCatalog.AppEntry app, int score) {
            this.app = app;
            this.score = score;
        }
    }

    private void renderSearchResults(final String query) {
        final int gen = ++searchGeneration;
        drawerSearchResults.removeAllViews();
        final String qLower = query.toLowerCase(Locale.US);
        final String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
        final RexSessionPool pool = RexSessionPool.getInstance(this);

        // 1. Calculator / Unit / Hex Card
        final SpotlightEngine.Result calc = SpotlightEngine.evaluateExpression(query);
        if (calc != null) {
            drawerSearchResults.addView(makeSectionLabel("CALCULATOR & CONVERTER"));
            drawerSearchResults.addView(makeCalcSpotlightCard(calc));
        }

        // 2. Quick System Actions (Torch ON/OFF, Wi-Fi, BT, Display, Timer, Notifications)
        List<SpotlightEngine.Result> quickActions = SpotlightEngine.searchQuickActions(query);
        if (quickActions != null && !quickActions.isEmpty()) {
            drawerSearchResults.addView(makeSectionLabel("QUICK ACTIONS"));
            for (final SpotlightEngine.Result qa : quickActions) {
                if (qa == null) continue;
                final boolean isTorch = "toggle_torch".equals(qa.actionId);
                String stateLabel = isTorch ? (SpotlightEngine.isTorchOn() ? "ON" : "OFF") : null;
                drawerSearchResults.addView(makeSpotlightActionRow(
                        qa.title,
                        qa.subtitle,
                        R.drawable.ic_tune,
                        stateLabel,
                        isTorch && SpotlightEngine.isTorchOn(),
                        new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                boolean ok = SpotlightEngine.executeQuickAction(LauncherActivity.this, qa.actionId);
                                if (ok) {
                                    Haptics.approve(LauncherActivity.this);
                                    if (isTorch) {
                                        renderSearchResults(query);
                                    } else {
                                        closeDrawer();
                                    }
                                } else {
                                    Haptics.error(LauncherActivity.this);
                                    showToast("Action unavailable", true);
                                }
                            }
                        }));
            }
        }

        // 3. Contacts (async ContentResolver query inserted in exact section slot)
        final LinearLayout contactsSlot = new LinearLayout(this);
        contactsSlot.setOrientation(LinearLayout.VERTICAL);
        drawerSearchResults.addView(contactsSlot);

        // 4. Recent Screenshots & Files (async MediaStore query inserted in exact section slot)
        final LinearLayout filesSlot = new LinearLayout(this);
        filesSlot.setOrientation(LinearLayout.VERTICAL);
        drawerSearchResults.addView(filesSlot);

        if (query.length() >= 2) {
            FleetClient.runAsync(new Runnable() {
                @Override
                public void run() {
                    final List<SpotlightEngine.Result> contacts =
                            SpotlightEngine.searchContacts(LauncherActivity.this, query, 4);
                    final List<SpotlightEngine.Result> files =
                            SpotlightEngine.searchRecentFiles(LauncherActivity.this, query, 4);
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            if (gen != searchGeneration || isFinishing() || isDestroyed()) return;
                            contactsSlot.removeAllViews();
                            if (contacts != null && !contacts.isEmpty()) {
                                contactsSlot.addView(makeSectionLabel("CONTACTS"));
                                for (final SpotlightEngine.Result c : contacts) {
                                    if (c == null) continue;
                                    contactsSlot.addView(makeContactSpotlightRow(c));
                                }
                            }
                            filesSlot.removeAllViews();
                            if (files != null && !files.isEmpty()) {
                                filesSlot.addView(makeSectionLabel("RECENT SCREENSHOTS & FILES"));
                                for (final SpotlightEngine.Result f : files) {
                                    if (f == null) continue;
                                    filesSlot.addView(makeFileSpotlightRow(f));
                                }
                            }
                        }
                    });
                }
            });
        }

        // 5. Web Apps & Fold App Pairs (fuzzy matched)
        List<BridgePrefs.WebAppItem> matchedWebApps = new ArrayList<>();
        for (BridgePrefs.WebAppItem w : BridgePrefs.getWebApps(this)) {
            if (w == null) continue;
            int score = Math.max(
                    SpotlightEngine.fuzzyScore(query, w.title),
                    SpotlightEngine.fuzzyScore(query, w.url));
            if (score > 0) matchedWebApps.add(w);
        }
        List<BridgePrefs.AppPairItem> matchedPairs = new ArrayList<>();
        for (BridgePrefs.AppPairItem p : BridgePrefs.getAppPairs(this)) {
            if (p == null) continue;
            int score = SpotlightEngine.fuzzyScore(query, p.title);
            if (score > 0) matchedPairs.add(p);
        }
        if (!matchedWebApps.isEmpty() || !matchedPairs.isEmpty()) {
            drawerSearchResults.addView(makeSectionLabel("WEB APPS & APP PAIRS"));
            for (final BridgePrefs.WebAppItem w : matchedWebApps) {
                Bitmap ico = ThemedIconFactory.createWebAppIcon(this, w.title, w.url);
                drawerSearchResults.addView(makeSearchRowBitmap(
                        w.title,
                        w.url,
                        ico,
                        new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                Haptics.click(LauncherActivity.this);
                                closeDrawer();
                                WebAppWindowActivity.launch(LauncherActivity.this, w.title, w.url, v);
                            }
                        }));
            }
            for (final BridgePrefs.AppPairItem p : matchedPairs) {
                Bitmap ico = resolveAppPairBitmap(p);
                drawerSearchResults.addView(makeSearchRowBitmap(
                        p.title,
                        "Fold App Pair",
                        ico,
                        new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                Haptics.click(LauncherActivity.this);
                                closeDrawer();
                                AppShortcutsHelper.launchAppPair(LauncherActivity.this, p.leftPkg, p.rightPkg);
                            }
                        }));
            }
        }

        // 6. Matching Android Apps (fuzzy-ranked; hidden apps still reachable when searched!)
        List<ScoredApp> scoredApps = new ArrayList<>();
        for (AppCatalog.AppEntry app : allApps) {
            int labelScore = SpotlightEngine.fuzzyScore(query, app.label);
            int pkgScore = SpotlightEngine.fuzzyScore(query, app.packageName) / 2;
            int best = Math.max(labelScore, pkgScore);
            if (best > 0) {
                scoredApps.add(new ScoredApp(app, best));
            }
        }
        Collections.sort(scoredApps, new Comparator<ScoredApp>() {
            @Override
            public int compare(ScoredApp a, ScoredApp b) {
                int cmp = Integer.compare(b.score, a.score);
                return cmp != 0 ? cmp : a.app.label.compareToIgnoreCase(b.app.label);
            }
        });
        if (!scoredApps.isEmpty()) {
            drawerSearchResults.addView(makeSectionLabel("APPS"));
            int limit = Math.min(8, scoredApps.size());
            for (int i = 0; i < limit; i++) {
                final AppCatalog.AppEntry app = scoredApps.get(i).app;
                int badge = BadgeNotificationListener.getBadgeCount(app.packageName);
                String sub = badge > 0
                        ? (badge + " unread · " + app.packageName)
                        : app.packageName;
                Bitmap themedBmp = resolveAppIconBitmap(app);
                View row = themedBmp != null
                        ? makeSearchRowBitmap(app.label, sub, themedBmp, new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                closeDrawer();
                                launchAndroidApp(app);
                            }
                        })
                        : makeSearchRowDrawable(app.label, sub, app.icon, new View.OnClickListener() {
                            @Override
                            public void onClick(View v) {
                                closeDrawer();
                                launchAndroidApp(app);
                            }
                        });
                row.setOnLongClickListener(new View.OnLongClickListener() {
                    @Override
                    public boolean onLongClick(View v) {
                        Haptics.tick(LauncherActivity.this);
                        showAppPinSheet(app, false);
                        return true;
                    }
                });
                drawerSearchResults.addView(row);
            }
        }

        // 7. Matching Rex Sessions & Live Ports
        if (currentSnapshot != null) {
            boolean hdr = false;
            int cnt = 0;
            for (final FleetModels.SessionInfo s : currentSnapshot.sessions) {
                String hay = (s.cleanTitle() + " " + s.resolvedHostName(baseUrl) + " "
                        + s.hostSlug(baseUrl) + " " + s.status).toLowerCase(Locale.US);
                if (hay.contains(qLower) || SpotlightEngine.fuzzyScore(query, s.cleanTitle()) > 0) {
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
                                    Haptics.click(LauncherActivity.this);
                                    closeDrawer();
                                    SessionWindowActivity.launchFromView(LauncherActivity.this, s, baseUrl, v);
                                }
                            }));
                    if (++cnt >= 6) break;
                }
            }
        }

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
                    final String portTitle = ":" + p.port + (p.process.isEmpty() ? "" : " · " + p.process);
                    drawerSearchResults.addView(makeSearchRowDrawable(
                            portTitle,
                            url,
                            null,
                            new View.OnClickListener() {
                                @Override
                                public void onClick(View v) {
                                    Haptics.click(LauncherActivity.this);
                                    closeDrawer();
                                    WebAppWindowActivity.launch(LauncherActivity.this, portTitle, url, v);
                                }
                            }));
                    if (++pCnt >= 4) break;
                }
            }
        }

        // Direct Fleet Command fallback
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

    private View makeCalcSpotlightCard(final SpotlightEngine.Result calc) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.HORIZONTAL);
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setBackground(LiquidGlass.createGlassDrawable(
                this, getColor(R.color.m3_primary_container), 20f, false));
        card.setPadding(dp(16), dp(14), dp(14), dp(14));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(6);
        card.setLayoutParams(lp);

        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));

        TextView ans = new TextView(this);
        ans.setText(calc.title);
        ans.setTextColor(getColor(R.color.m3_on_primary_container));
        ans.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f);
        ans.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        ans.setMaxLines(1);
        ans.setEllipsize(TextUtils.TruncateAt.END);
        col.addView(ans);

        if (calc.subtitle != null && !calc.subtitle.isEmpty()) {
            TextView sub = new TextView(this);
            sub.setText(calc.subtitle);
            sub.setTextColor(getColor(R.color.m3_on_primary_container));
            sub.setAlpha(0.8f);
            sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
            sub.setMaxLines(1);
            sub.setEllipsize(TextUtils.TruncateAt.END);
            sub.setPadding(0, dp(2), 0, 0);
            col.addView(sub);
        }
        card.addView(col);

        TextView copyChip = new TextView(this);
        copyChip.setText("Copy");
        copyChip.setTextColor(getColor(R.color.m3_on_primary));
        copyChip.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        copyChip.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        copyChip.setBackground(LiquidGlass.createGlassDrawable(this, getColor(R.color.m3_primary), 999f, false));
        copyChip.setPadding(dp(12), dp(6), dp(12), dp(6));
        card.addView(copyChip);

        SpringAnimator.attachPressSpring(card, 0.97f);
        card.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                String val = (calc.copyValue != null && !calc.copyValue.isEmpty()) ? calc.copyValue : calc.title;
                ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                if (cm != null && val != null) {
                    cm.setPrimaryClip(ClipData.newPlainText("calc", val));
                    Haptics.approve(LauncherActivity.this);
                    showToast("Copied " + val, false);
                }
            }
        });
        return card;
    }

    private View makeSpotlightActionRow(String title, String subtitle, int iconRes,
                                        String trailingPill, boolean trailingActive,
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

        FrameLayout circle = new FrameLayout(this);
        LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(dp(34), dp(34));
        clp.setMarginEnd(dp(12));
        circle.setLayoutParams(clp);
        circle.setBackgroundResource(trailingActive ? R.drawable.bg_icon_circle_accent : R.drawable.bg_icon_circle);

        ImageView iv = new ImageView(this);
        iv.setLayoutParams(new FrameLayout.LayoutParams(dp(17), dp(17), Gravity.CENTER));
        iv.setImageResource(iconRes);
        iv.setImageTintList(ColorStateList.valueOf(
                getColor(trailingActive ? R.color.m3_on_primary_container : R.color.m3_primary)));
        circle.addView(iv);
        row.addView(circle);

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

        if (subtitle != null && !subtitle.isEmpty()) {
            TextView sub = new TextView(this);
            sub.setText(subtitle);
            sub.setTextColor(getColor(R.color.m3_on_surface_variant));
            sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
            sub.setMaxLines(1);
            sub.setEllipsize(TextUtils.TruncateAt.END);
            col.addView(sub);
        }
        row.addView(col);

        if (trailingPill != null && !trailingPill.isEmpty()) {
            TextView badge = new TextView(this);
            badge.setText(trailingPill);
            badge.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
            badge.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            badge.setBackgroundResource(trailingActive ? R.drawable.bg_m3_chip_active : R.drawable.bg_pill_filter);
            badge.setTextColor(getColor(trailingActive ? R.color.m3_on_primary_container : R.color.m3_on_surface_variant));
            badge.setPadding(dp(10), dp(4), dp(10), dp(4));
            row.addView(badge);
        }

        SpringAnimator.attachPressSpring(row, 0.97f);
        row.setOnClickListener(click);
        return row;
    }

    private View makeContactSpotlightRow(final SpotlightEngine.Result contact) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setBackgroundResource(R.drawable.bg_session_group);
        row.setPadding(dp(12), dp(10), dp(12), dp(10));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(6);
        row.setLayoutParams(lp);

        TextView avatar = new TextView(this);
        LinearLayout.LayoutParams avLp = new LinearLayout.LayoutParams(dp(34), dp(34));
        avLp.setMarginEnd(dp(12));
        avatar.setLayoutParams(avLp);
        avatar.setBackgroundResource(R.drawable.bg_icon_circle_accent);
        avatar.setGravity(Gravity.CENTER);
        String initial = (contact.title != null && !contact.title.isEmpty())
                ? contact.title.substring(0, 1).toUpperCase(Locale.US) : "?";
        avatar.setText(initial);
        avatar.setTextColor(getColor(R.color.m3_on_primary_container));
        avatar.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
        avatar.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        row.addView(avatar);

        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));

        TextView t = new TextView(this);
        t.setText(contact.title);
        t.setTextColor(getColor(R.color.m3_on_surface));
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f);
        t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        t.setMaxLines(1);
        t.setEllipsize(TextUtils.TruncateAt.END);
        col.addView(t);

        TextView sub = new TextView(this);
        sub.setText(contact.phoneNumber != null ? contact.phoneNumber : contact.subtitle);
        sub.setTextColor(getColor(R.color.m3_on_surface_variant));
        sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
        sub.setMaxLines(1);
        sub.setEllipsize(TextUtils.TruncateAt.END);
        col.addView(sub);
        row.addView(col);

        TextView smsBtn = new TextView(this);
        smsBtn.setText("SMS");
        smsBtn.setTextColor(getColor(R.color.m3_primary));
        smsBtn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
        smsBtn.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        smsBtn.setBackgroundResource(R.drawable.bg_pill_filter);
        smsBtn.setPadding(dp(11), dp(5), dp(11), dp(5));
        SpringAnimator.attachPressSpring(smsBtn, 0.92f);
        smsBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                closeDrawer();
                if (contact.phoneNumber != null && !contact.phoneNumber.isEmpty()) {
                    try {
                        Intent sms = new Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:" + Uri.encode(contact.phoneNumber)));
                        sms.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                        startActivity(sms);
                    } catch (Exception ignored) {
                        showToast("No messaging app available", true);
                    }
                }
            }
        });
        row.addView(smsBtn);

        SpringAnimator.attachPressSpring(row, 0.97f);
        row.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                closeDrawer();
                if (contact.phoneNumber != null && !contact.phoneNumber.isEmpty()) {
                    try {
                        Intent dial = new Intent(Intent.ACTION_DIAL, Uri.parse("tel:" + Uri.encode(contact.phoneNumber)));
                        dial.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                        startActivity(dial);
                    } catch (Exception ignored) {
                        showToast("No dialer app available", true);
                    }
                }
            }
        });
        return row;
    }

    private View makeFileSpotlightRow(final SpotlightEngine.Result file) {
        return makeSpotlightActionRow(
                file.title,
                file.subtitle,
                R.drawable.ic_clipboard,
                "Open",
                false,
                new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        Haptics.click(LauncherActivity.this);
                        closeDrawer();
                        if (file.contentUri != null) {
                            try {
                                Intent viewIntent = new Intent(Intent.ACTION_VIEW);
                                viewIntent.setDataAndType(
                                        file.contentUri,
                                        file.mimeType != null ? file.mimeType : "image/*");
                                viewIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION
                                        | Intent.FLAG_ACTIVITY_NEW_TASK);
                                startActivity(viewIntent);
                            } catch (Exception ignored) {
                                showToast("Unable to open file", true);
                            }
                        }
                    }
                });
    }

    private void dispatchVoiceCommand(final String query) {
        closeDrawer();
        Haptics.click(this);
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
                        if (res.ok) Haptics.approve(LauncherActivity.this);
                        else Haptics.error(LauncherActivity.this);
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
                final Map<String, String> categories = new HashMap<>(loaded.size());
                PackageManager pm = getPackageManager();
                for (AppCatalog.AppEntry app : loaded) {
                    if (app != null && !categories.containsKey(app.packageName)) {
                        categories.put(app.packageName, classifyAppCategory(pm, app));
                    }
                }
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        allApps = loaded;
                        currentDockApps = dockApps;
                        appsByPackage.clear();
                        appCategoryCache.clear();
                        appCategoryCache.putAll(categories);
                        for (AppCatalog.AppEntry app : loaded) {
                            if (!appsByPackage.containsKey(app.packageName)) {
                                appsByPackage.put(app.packageName, app);
                            }
                        }
                        rebuildDrawerBrowseUi();
                        rebuildPinnedHomeApps();
                        renderDock(dockApps);
                    }
                });
            }
        });
    }

    private String classifyAppCategory(PackageManager pm, AppCatalog.AppEntry app) {
        if (app == null) return CAT_TOOLS;
        int cat = ApplicationInfo.CATEGORY_UNDEFINED;
        try {
            ApplicationInfo ai = pm.getApplicationInfo(app.packageName, 0);
            if (ai != null) {
                cat = ai.category;
            }
        } catch (Exception ignored) {}

        if (cat == ApplicationInfo.CATEGORY_GAME) return CAT_GAMES;
        if (cat == ApplicationInfo.CATEGORY_SOCIAL) return CAT_COMMS;
        if (cat == ApplicationInfo.CATEGORY_AUDIO
                || cat == ApplicationInfo.CATEGORY_VIDEO
                || cat == ApplicationInfo.CATEGORY_IMAGE
                || cat == ApplicationInfo.CATEGORY_NEWS) {
            return CAT_MEDIA;
        }
        if (cat == ApplicationInfo.CATEGORY_PRODUCTIVITY) return CAT_PRODUCTIVITY;
        if (cat == ApplicationInfo.CATEGORY_MAPS || cat == ApplicationInfo.CATEGORY_ACCESSIBILITY) {
            return CAT_TOOLS;
        }

        // Smart package/label fallback when CATEGORY_UNDEFINED
        String hay = (app.packageName + " " + app.label).toLowerCase(Locale.US);
        if (hay.contains("signal") || hay.contains("whatsapp") || hay.contains("telegram")
                || hay.contains("element") || hay.contains("zulip") || hay.contains("slack")
                || hay.contains("discord") || hay.contains("messag") || hay.contains("mms")
                || hay.contains("dialer") || hay.contains("phone") || hay.contains("contact")
                || hay.contains("mail") || hay.contains("chat") || hay.contains("meet")
                || hay.contains("zoom") || hay.contains("teams") || hay.contains("securesms")) {
            return CAT_COMMS;
        }
        if (hay.contains("game") || hay.contains("chess") || hay.contains("lichess")
                || hay.contains("retroarch") || hay.contains("steam") || hay.contains("minecraft")
                || hay.contains("puzzle") || hay.contains("dolphin") || hay.contains("ppsspp")) {
            return CAT_GAMES;
        }
        if (hay.contains("youtube") || hay.contains("spotify") || hay.contains("music")
                || hay.contains("podcast") || hay.contains("gallery") || hay.contains("photo")
                || hay.contains("camera") || hay.contains("vlc") || hay.contains("mpv")
                || hay.contains("plex") || hay.contains("netflix") || hay.contains("twitch")
                || hay.contains("audible") || hay.contains("reddit") || hay.contains("mastodon")
                || hay.contains("bluesky") || hay.contains("browser") || hay.contains("vanadium")
                || hay.contains("chrome") || hay.contains("firefox")) {
            return CAT_MEDIA;
        }
        if (hay.contains("docs") || hay.contains("sheets") || hay.contains("drive")
                || hay.contains("calendar") || hay.contains("note") || hay.contains("obsidian")
                || hay.contains("notion") || hay.contains("todo") || hay.contains("tasks")
                || hay.contains("keep") || hay.contains("office") || hay.contains("pdf")
                || hay.contains("term") || hay.contains("chompy") || hay.contains("rhubarb")
                || hay.contains("github") || hay.contains("code") || hay.contains("editor")
                || hay.contains("calc") || hay.contains("clock") || hay.contains("files")) {
            return CAT_PRODUCTIVITY;
        }
        return CAT_TOOLS;
    }

    private void buildDrawerCategoryChips() {
        if (drawerCategoryRow == null) return;
        drawerCategoryRow.removeAllViews();
        for (final String cat : DRAWER_CATEGORIES) {
            boolean selected = cat.equals(selectedDrawerCategory);
            TextView chip = new TextView(this);
            chip.setText(cat);
            chip.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
            chip.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            chip.setBackgroundResource(selected ? R.drawable.bg_m3_chip_active : R.drawable.bg_pill_filter);
            chip.setTextColor(getColor(selected ? R.color.m3_on_primary_container : R.color.m3_on_surface_variant));
            chip.setPadding(dp(12), dp(6), dp(12), dp(6));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.setMarginEnd(dp(8));
            chip.setLayoutParams(lp);
            SpringAnimator.attachPressSpring(chip, 0.94f);
            chip.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    if (!cat.equals(selectedDrawerCategory)) {
                        Haptics.tick(LauncherActivity.this);
                        selectedDrawerCategory = cat;
                        buildDrawerCategoryChips();
                        rebuildFilteredDrawerApps();
                    }
                }
            });
            drawerCategoryRow.addView(chip);
        }
    }

    private void rebuildDrawerBrowseUi() {
        renderPredictedRow();
        rebuildFilteredDrawerApps();
    }

    private void renderPredictedRow() {
        if (drawerPredictedRow == null) return;
        drawerPredictedRow.removeAllViews();
        Set<String> hidden = BridgePrefs.getHiddenPackages(this);
        List<String> predictedPkgs = BridgePrefs.getTopPredictedPackages(this, 8);
        List<AppCatalog.AppEntry> shown = new ArrayList<>(5);
        for (String pkg : predictedPkgs) {
            if (shown.size() >= 5) break;
            if (hidden.contains(pkg)) continue;
            AppCatalog.AppEntry entry = appsByPackage.get(pkg);
            if (entry != null) {
                shown.add(entry);
            }
        }
        if (shown.isEmpty()) {
            drawerPredictedRow.setVisibility(View.GONE);
            return;
        }
        drawerPredictedRow.setVisibility(View.VISIBLE);
        for (final AppCatalog.AppEntry app : shown) {
            drawerPredictedRow.addView(makePredictedAppItem(app));
        }
        // Keep clean 5-slot symmetry when fewer than 5 predictions exist
        for (int i = shown.size(); i < 5; i++) {
            View spacer = new View(this);
            spacer.setLayoutParams(new LinearLayout.LayoutParams(0, 1, 1.0f));
            drawerPredictedRow.addView(spacer);
        }
    }

    private View makePredictedAppItem(final AppCatalog.AppEntry app) {
        LinearLayout cell = new LinearLayout(this);
        cell.setOrientation(LinearLayout.VERTICAL);
        cell.setGravity(Gravity.CENTER_HORIZONTAL);
        cell.setBackgroundResource(R.drawable.bg_row_ripple);
        cell.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        cell.setPadding(dp(2), dp(4), dp(2), dp(4));

        FrameLayout frame = new FrameLayout(this);
        frame.setLayoutParams(new LinearLayout.LayoutParams(dp(46), dp(46)));

        ImageView iv = new ImageView(this);
        iv.setLayoutParams(new FrameLayout.LayoutParams(dp(42), dp(42), Gravity.CENTER));
        bindAppIcon(iv, app);
        frame.addView(iv);

        View badge = new View(this);
        FrameLayout.LayoutParams blp = new FrameLayout.LayoutParams(dp(9), dp(9), Gravity.TOP | Gravity.END);
        blp.topMargin = dp(1);
        blp.rightMargin = dp(1);
        badge.setLayoutParams(blp);
        badge.setBackgroundResource(R.drawable.bg_dot_circle);
        badge.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.m3_primary)));
        badge.setVisibility(BadgeNotificationListener.getBadgeCount(app.packageName) > 0
                ? View.VISIBLE : View.GONE);
        frame.addView(badge);

        cell.addView(frame);

        TextView tv = new TextView(this);
        tv.setText(app.label);
        tv.setTextColor(getColor(R.color.m3_on_surface_variant));
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10f);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        tv.setGravity(Gravity.CENTER);
        tv.setMaxLines(1);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        tv.setPadding(dp(2), dp(3), dp(2), 0);
        cell.addView(tv);

        SpringAnimator.attachPressSpring(cell);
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
                Haptics.tick(LauncherActivity.this);
                showAppPinSheet(app, false);
                return true;
            }
        });
        return cell;
    }

    private void rebuildFilteredDrawerApps() {
        filteredDrawerApps.clear();
        Set<String> hidden = BridgePrefs.getHiddenPackages(this);
        boolean showAll = CAT_ALL.equals(selectedDrawerCategory);
        for (AppCatalog.AppEntry app : allApps) {
            if (app == null || hidden.contains(app.packageName)) continue;
            if (showAll) {
                filteredDrawerApps.add(app);
            } else {
                String cat = appCategoryCache.get(app.packageName);
                if (selectedDrawerCategory.equals(cat)) {
                    filteredDrawerApps.add(app);
                }
            }
        }
        if (appGridAdapter != null) {
            appGridAdapter.notifyDataSetChanged();
        }
    }

    private void showScrubBubble(char letter, float centerY) {
        if (drawerScrubBubble == null || drawerAppsFrame == null) return;
        drawerScrubBubble.animate().cancel();
        drawerScrubBubble.setText(String.valueOf(letter));
        drawerScrubBubble.setAlpha(1f);
        drawerScrubBubble.setVisibility(View.VISIBLE);
        int bubbleH = drawerScrubBubble.getHeight() > 0 ? drawerScrubBubble.getHeight() : dp(54);
        int maxTop = Math.max(0, drawerAppsFrame.getHeight() - bubbleH);
        float topY = Math.max(0f, Math.min(maxTop, centerY - (bubbleH * 0.5f)));
        drawerScrubBubble.setTranslationY(topY);
    }

    private void hideScrubBubble() {
        if (drawerScrubBubble == null) return;
        drawerScrubBubble.animate()
                .alpha(0f)
                .setDuration(140L)
                .withEndAction(new Runnable() {
                    @Override
                    public void run() {
                        drawerScrubBubble.setVisibility(View.GONE);
                        drawerScrubBubble.setAlpha(1f);
                    }
                })
                .start();
    }

    private void scrollDrawerToLetter(char letter) {
        if (drawerAppsGrid == null || filteredDrawerApps.isEmpty()) return;
        if (letter == '★') {
            drawerAppsGrid.setSelection(0);
            return;
        }
        if (letter == '#') {
            for (int i = 0; i < filteredDrawerApps.size(); i++) {
                String lbl = filteredDrawerApps.get(i).label;
                if (lbl != null && !lbl.isEmpty()) {
                    char first = Character.toUpperCase(lbl.charAt(0));
                    if (first < 'A' || first > 'Z') {
                        drawerAppsGrid.setSelection(i);
                        return;
                    }
                }
            }
            drawerAppsGrid.setSelection(filteredDrawerApps.size() - 1);
            return;
        }
        char target = Character.toUpperCase(letter);
        for (int i = 0; i < filteredDrawerApps.size(); i++) {
            String lbl = filteredDrawerApps.get(i).label;
            if (lbl != null && !lbl.isEmpty()) {
                char first = Character.toUpperCase(lbl.charAt(0));
                if (first >= target && first <= 'Z') {
                    drawerAppsGrid.setSelection(i);
                    return;
                }
            }
        }
        drawerAppsGrid.setSelection(filteredDrawerApps.size() - 1);
    }

    private void rebuildPinnedHomeApps() {
        pinnedHomeApps.clear();
        List<String> pinnedPkgs = BridgePrefs.getPinnedHomePackages(this);
        if (!pinnedPkgs.isEmpty() && !appsByPackage.isEmpty()) {
            for (String pkg : pinnedPkgs) {
                AppCatalog.AppEntry entry = appsByPackage.get(pkg);
                if (entry != null) {
                    pinnedHomeApps.add(entry);
                }
            }
        }
        rebuildHomeItems();
    }

    private void launchAndroidApp(AppCatalog.AppEntry app) {
        if (app == null) return;
        Haptics.click(this);
        BridgePrefs.recordAppLaunch(this, app.packageName);
        if (ChompyLauncher.PKG_CHOMPY.equals(app.packageName)
                || ChompyLauncher.PKG_RHUBARB.equals(app.packageName)) {
            FleetClient.disownAllAsync(LauncherActivity.this);
        }
        app.launch(LauncherActivity.this);
    }

    private void renderDock(List<AppCatalog.AppEntry> dockApps) {
        dockLayout.removeAllViews();
        for (final AppCatalog.AppEntry app : dockApps) {
            dockLayout.addView(makeDockAppItem(app, new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    launchAndroidApp(app);
                }
            }, new View.OnLongClickListener() {
                @Override
                public boolean onLongClick(View v) {
                    Haptics.tick(LauncherActivity.this);
                    showAppPinSheet(app, false);
                    return true;
                }
            }));
        }
        dockLayout.addView(makeDockVectorItem("Apps", R.drawable.ic_apps, new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(LauncherActivity.this);
                openDrawer(false);
            }
        }));
    }

    private View makeDockAppItem(AppCatalog.AppEntry app, View.OnClickListener click,
                                 View.OnLongClickListener longClick) {
        LinearLayout item = new LinearLayout(this);
        item.setOrientation(LinearLayout.VERTICAL);
        item.setGravity(Gravity.CENTER);
        item.setBackgroundResource(R.drawable.bg_row_ripple);
        item.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.0f));
        item.setPadding(dp(4), dp(4), dp(4), dp(2));

        FrameLayout frame = new FrameLayout(this);
        frame.setLayoutParams(new LinearLayout.LayoutParams(dp(46), dp(46)));

        ImageView iv = new ImageView(this);
        iv.setLayoutParams(new FrameLayout.LayoutParams(dp(42), dp(42), Gravity.CENTER));
        bindAppIcon(iv, app);
        frame.addView(iv);

        View badge = new View(this);
        FrameLayout.LayoutParams blp = new FrameLayout.LayoutParams(dp(9), dp(9), Gravity.TOP | Gravity.END);
        blp.topMargin = dp(1);
        blp.rightMargin = dp(1);
        badge.setLayoutParams(blp);
        badge.setBackgroundResource(R.drawable.bg_dot_circle);
        badge.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.m3_primary)));
        badge.setVisibility(BadgeNotificationListener.getBadgeCount(app.packageName) > 0
                ? View.VISIBLE : View.GONE);
        frame.addView(badge);

        item.addView(frame);

        TextView tv = new TextView(this);
        tv.setText(app.label);
        tv.setTextColor(getColor(R.color.text_secondary));
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        tv.setMaxLines(1);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        tv.setPadding(0, dp(4), 0, 0);
        item.addView(tv);

        SpringAnimator.attachPressSpring(item);
        item.setOnClickListener(click);
        item.setOnLongClickListener(longClick);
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

        SpringAnimator.attachPressSpring(item);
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
                                       Drawable icon, View.OnClickListener click) {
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
        SpringAnimator.attachPressSpring(row, 0.97f);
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

    private void hideKeyboard(View v) {
        InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null && v != null) imm.hideSoftInputFromWindow(v.getWindowToken(), 0);
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private GradientDrawable createFolderHoverRingDrawable() {
        int primary = getColor(R.color.m3_primary);
        GradientDrawable d = new GradientDrawable();
        d.setShape(GradientDrawable.RECTANGLE);
        d.setCornerRadius(dp(18));
        d.setColor((primary & 0x00FFFFFF) | 0x33000000);
        d.setStroke(Math.max(2, dp(2)), primary);
        return d;
    }

    private static final class SessionGridViewHolder {
        final LinearLayout cell;
        final FrameLayout iconFrame;
        final ImageView folderRing;
        final ImageView icon;
        final View badge;
        final TextView label;
        HomeGridItem boundItem;
        int boundPosition = -1;

        SessionGridViewHolder(LinearLayout cell, FrameLayout iconFrame, ImageView folderRing,
                              ImageView icon, View badge, TextView label) {
            this.cell = cell;
            this.iconFrame = iconFrame;
            this.folderRing = folderRing;
            this.icon = icon;
            this.badge = badge;
            this.label = label;
        }
    }

    /**
     * Zero-GC recycled adapter rendering frosted Material You folders, custom-ordered
     * Rex session Liquid Glass icons (with warm-live glow indicators from {@link RexSessionPool}),
     * pinned favorite Android apps from {@link BridgePrefs}, plus a subtle "+ New" icon at the end.
     */
    private final class SessionGridAdapter extends BaseAdapter {
        @Override
        public int getCount() {
            return homeItems.size();
        }

        @Override
        public Object getItem(int position) {
            return homeItems.get(position);
        }

        @Override
        public long getItemId(int position) {
            return position;
        }

        @Override
        public View getView(int position, View convertView, ViewGroup parent) {
            final SessionGridViewHolder holder;
            if (convertView != null && convertView.getTag() instanceof SessionGridViewHolder) {
                holder = (SessionGridViewHolder) convertView.getTag();
            } else {
                final LinearLayout cell = new LinearLayout(LauncherActivity.this);
                cell.setOrientation(LinearLayout.VERTICAL);
                cell.setGravity(Gravity.CENTER_HORIZONTAL);
                cell.setBackgroundResource(R.drawable.bg_row_ripple);
                cell.setPadding(dp(4), dp(6), dp(4), dp(6));
                cell.setClipChildren(false);
                cell.setClipToPadding(false);

                FrameLayout iconFrame = new FrameLayout(LauncherActivity.this);
                iconFrame.setLayoutParams(new LinearLayout.LayoutParams(dp(66), dp(66)));
                iconFrame.setClipChildren(false);
                iconFrame.setClipToPadding(false);

                ImageView folderRing = new ImageView(LauncherActivity.this);
                folderRing.setLayoutParams(new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
                folderRing.setImageDrawable(createFolderHoverRingDrawable());
                folderRing.setVisibility(View.GONE);
                iconFrame.addView(folderRing);

                ImageView icon = new ImageView(LauncherActivity.this);
                icon.setLayoutParams(new FrameLayout.LayoutParams(dp(62), dp(62), Gravity.CENTER));
                icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
                iconFrame.addView(icon);

                View badge = new View(LauncherActivity.this);
                FrameLayout.LayoutParams blp = new FrameLayout.LayoutParams(dp(9), dp(9), Gravity.TOP | Gravity.END);
                blp.topMargin = dp(2);
                blp.rightMargin = dp(2);
                badge.setLayoutParams(blp);
                badge.setBackgroundResource(R.drawable.bg_dot_circle);
                badge.setVisibility(View.GONE);
                iconFrame.addView(badge);

                cell.addView(iconFrame);

                TextView label = makeIconLabel("");
                cell.addView(label);

                holder = new SessionGridViewHolder(cell, iconFrame, folderRing, icon, badge, label);
                cell.setTag(holder);

                SpringAnimator.attachPressSpring(cell);
                cell.setOnClickListener(new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        if (draggingHomeItem != null || dragPendingItem != null) return;
                        HomeGridItem bound = holder.boundItem;
                        if (bound == null) return;
                        if (bound.type == HomeGridItem.TYPE_FOLDER && bound.folderName != null) {
                            Haptics.click(LauncherActivity.this);
                            showFolderDialog(bound.folderName);
                        } else if (bound.type == HomeGridItem.TYPE_SESSION && bound.session != null) {
                            Haptics.click(LauncherActivity.this);
                            String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
                            SessionWindowActivity.launchFromView(
                                    LauncherActivity.this, bound.session, baseUrl, holder.cell);
                        } else if (bound.type == HomeGridItem.TYPE_APP && bound.app != null) {
                            launchAndroidApp(bound.app);
                        } else if (bound.type == HomeGridItem.TYPE_WEB_APP && bound.webApp != null) {
                            Haptics.click(LauncherActivity.this);
                            WebAppWindowActivity.launch(
                                    LauncherActivity.this, bound.webApp.title, bound.webApp.url, holder.cell);
                        } else if (bound.type == HomeGridItem.TYPE_APP_PAIR && bound.appPair != null) {
                            Haptics.click(LauncherActivity.this);
                            AppShortcutsHelper.launchAppPair(
                                    LauncherActivity.this, bound.appPair.leftPkg, bound.appPair.rightPkg);
                        } else if (bound.type == HomeGridItem.TYPE_NEW) {
                            Haptics.click(LauncherActivity.this);
                            showAddMenuSheet();
                        }
                    }
                });
                cell.setOnLongClickListener(new View.OnLongClickListener() {
                    @Override
                    public boolean onLongClick(View v) {
                        return armHomeItemLongPress(holder.boundItem, holder.cell);
                    }
                });
            }

            final HomeGridItem item = homeItems.get(position);
            holder.boundItem = item;
            holder.boundPosition = position;

            // 1. Material You Folder
            if (item.type == HomeGridItem.TYPE_FOLDER) {
                setIconLayoutSize(holder.icon, dp(62), 0);
                holder.icon.setBackground(null);
                holder.icon.setImageTintList(null);
                holder.icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
                List<Bitmap> previews = buildFolderPreviewBitmaps(item.folderKeys);
                holder.icon.setImageBitmap(SessionIconFactory.createFolderIcon(LauncherActivity.this, previews));
                holder.badge.setVisibility(View.GONE);
                holder.label.setText(item.folderName);
                holder.label.setTextColor(getColor(R.color.text_primary));
            } else if (item.type == HomeGridItem.TYPE_SESSION && item.session != null) {
                // 2. Active Rex Session Superellipse Icon
                FleetModels.SessionInfo s = item.session;
                String baseUrl = currentSnapshot != null ? currentSnapshot.activeBaseUrl : "";
                String clean = s.cleanTitle();
                String slug = s.hostSlug(baseUrl);
                boolean warmLive = RexSessionPool.getInstance(LauncherActivity.this).isWarmLive(s.uniqueKey());

                setIconLayoutSize(holder.icon, dp(62), 0);
                holder.icon.setBackground(null);
                holder.icon.setImageTintList(null);
                holder.icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
                holder.icon.setImageBitmap(SessionIconFactory.createIcon(
                        LauncherActivity.this, clean, slug, s.status, warmLive));

                boolean expanded = BridgePrefs.isSessionExpanded(LauncherActivity.this, s.uniqueKey());
                if (expanded) {
                    holder.badge.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.m3_primary)));
                    holder.badge.setVisibility(View.VISIBLE);
                } else {
                    holder.badge.setVisibility(View.GONE);
                }

                holder.label.setText(clean);
                holder.label.setTextColor(getColor(R.color.text_primary));
            } else if (item.type == HomeGridItem.TYPE_APP && item.app != null) {
                // 3. Pinned Favorite Android App (Pure Material You Themed Icon + 9dp Badge Dot)
                setIconLayoutSize(holder.icon, dp(58), 0);
                holder.icon.setBackground(null);
                holder.icon.setImageTintList(null);
                holder.icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
                bindAppIcon(holder.icon, item.app);
                int unread = BadgeNotificationListener.getBadgeCount(item.app.packageName);
                if (unread > 0) {
                    holder.badge.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.m3_primary)));
                    holder.badge.setVisibility(View.VISIBLE);
                } else {
                    holder.badge.setVisibility(View.GONE);
                }
                holder.label.setText(item.app.label);
                holder.label.setTextColor(getColor(R.color.text_primary));
            } else if (item.type == HomeGridItem.TYPE_WEB_APP && item.webApp != null) {
                // 4. Standalone Web App
                setIconLayoutSize(holder.icon, dp(58), 0);
                holder.icon.setBackground(null);
                holder.icon.setImageTintList(null);
                holder.icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
                holder.icon.setImageBitmap(ThemedIconFactory.createWebAppIcon(
                        LauncherActivity.this, item.webApp.title, item.webApp.url));
                holder.badge.setVisibility(View.GONE);
                holder.label.setText(item.webApp.title);
                holder.label.setTextColor(getColor(R.color.text_primary));
            } else if (item.type == HomeGridItem.TYPE_APP_PAIR && item.appPair != null) {
                // 5. 1-Tap Fold App Pair
                setIconLayoutSize(holder.icon, dp(58), 0);
                holder.icon.setBackground(null);
                holder.icon.setImageTintList(null);
                holder.icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
                holder.icon.setImageBitmap(resolveAppPairBitmap(item.appPair));
                holder.badge.setVisibility(View.GONE);
                holder.label.setText(item.appPair.title);
                holder.label.setTextColor(getColor(R.color.text_primary));
            } else {
                // 6. Final icon: Material You circular "+ New" action
                setIconLayoutSize(holder.icon, dp(56), dp(16));
                holder.icon.setBackgroundResource(R.drawable.bg_icon_circle);
                holder.icon.setImageResource(R.drawable.ic_plus);
                holder.icon.setImageTintList(ColorStateList.valueOf(getColor(R.color.m3_primary)));
                holder.icon.setScaleType(ImageView.ScaleType.CENTER_INSIDE);
                holder.badge.setVisibility(View.GONE);
                holder.label.setText("New");
                holder.label.setTextColor(getColor(R.color.m3_on_surface_variant));
            }

            // Apply live drag source dim & hovered folder ring cleanly across rebinds
            String key = item.stableKey();
            boolean isDraggedSource = (draggingHomeItem != null && key.equals(draggingHomeItemKey));
            holder.cell.setAlpha(isDraggedSource ? 0.25f : 1.0f);

            boolean showRing = (draggingHomeItem != null && hoverRingActive && key.equals(hoverFolderTargetKey));
            holder.folderRing.setVisibility(showRing ? View.VISIBLE : View.GONE);
            float targetScale = showRing ? 1.07f : 1.0f;
            holder.iconFrame.setScaleX(targetScale);
            holder.iconFrame.setScaleY(targetScale);

            return holder.cell;
        }

        private void setIconLayoutSize(ImageView icon, int sizePx, int paddingPx) {
            ViewGroup.LayoutParams lp = icon.getLayoutParams();
            if (lp != null && (lp.width != sizePx || lp.height != sizePx)) {
                lp.width = sizePx;
                lp.height = sizePx;
                icon.setLayoutParams(lp);
            }
            if (icon.getPaddingLeft() != paddingPx || icon.getPaddingTop() != paddingPx) {
                icon.setPadding(paddingPx, paddingPx, paddingPx, paddingPx);
            }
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
            return filteredDrawerApps.size();
        }

        @Override
        public Object getItem(int position) {
            return filteredDrawerApps.get(position);
        }

        @Override
        public long getItemId(int position) {
            return position;
        }

        @Override
        public View getView(int position, View convertView, ViewGroup parent) {
            final AppCatalog.AppEntry app = filteredDrawerApps.get(position);
            LinearLayout cell;
            ImageView iv;
            View badge;
            TextView tv;
            if (convertView instanceof LinearLayout && convertView.getTag() instanceof View[]) {
                cell = (LinearLayout) convertView;
                View[] h = (View[]) convertView.getTag();
                iv = (ImageView) h[0];
                badge = h[1];
                tv = (TextView) h[2];
            } else {
                cell = new LinearLayout(LauncherActivity.this);
                cell.setOrientation(LinearLayout.VERTICAL);
                cell.setGravity(Gravity.CENTER_HORIZONTAL);
                cell.setBackgroundResource(R.drawable.bg_row_ripple);
                cell.setPadding(dp(4), dp(6), dp(4), dp(6));

                FrameLayout iconFrame = new FrameLayout(LauncherActivity.this);
                iconFrame.setLayoutParams(new LinearLayout.LayoutParams(dp(52), dp(52)));

                iv = new ImageView(LauncherActivity.this);
                iv.setLayoutParams(new FrameLayout.LayoutParams(dp(48), dp(48), Gravity.CENTER));
                iconFrame.addView(iv);

                badge = new View(LauncherActivity.this);
                FrameLayout.LayoutParams blp = new FrameLayout.LayoutParams(dp(9), dp(9), Gravity.TOP | Gravity.END);
                blp.topMargin = dp(1);
                blp.rightMargin = dp(1);
                badge.setLayoutParams(blp);
                badge.setBackgroundResource(R.drawable.bg_dot_circle);
                badge.setBackgroundTintList(ColorStateList.valueOf(getColor(R.color.m3_primary)));
                badge.setVisibility(View.GONE);
                iconFrame.addView(badge);

                cell.addView(iconFrame);

                tv = new TextView(LauncherActivity.this);
                tv.setTextColor(getColor(R.color.text_secondary));
                tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f);
                tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
                tv.setGravity(Gravity.CENTER);
                tv.setMaxLines(1);
                tv.setEllipsize(TextUtils.TruncateAt.END);
                tv.setPadding(0, dp(6), 0, 0);
                cell.addView(tv);

                SpringAnimator.attachPressSpring(cell);
                cell.setTag(new View[] { iv, badge, tv });
            }

            bindAppIcon(iv, app);
            badge.setVisibility(BadgeNotificationListener.getBadgeCount(app.packageName) > 0
                    ? View.VISIBLE : View.GONE);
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
                    Haptics.tick(LauncherActivity.this);
                    showAppPinSheet(app, false);
                    return true;
                }
            });
            return cell;
        }
    }
}
