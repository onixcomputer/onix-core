package ch.onixresearch.rexbridge;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.ActivityManager;
import android.app.ActivityOptions;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.speech.RecognitionListener;
import android.speech.RecognizerIntent;
import android.speech.SpeechRecognizer;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.animation.AlphaAnimation;
import android.view.animation.Animation;
import android.view.inputmethod.InputMethodManager;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Standalone native Android app window for an individual Rex session, powered by native
 * libghostty-vt (ARM64 SIMD JNI) and process-wide persistent {@link RexSessionPool}.
 *
 * Features a floating AGSL refractive Liquid Glass Dynamic Island capsule with non-overlapping
 * alert + toast stacking, true 2-pane unfolded canvas with draggable frosted splitter,
 * hinge-aware Tabletop "Pocket Laptop" cockpit deck, floating contextual semantic smart chips,
 * Tailnet Speaches/Whisper code dictation with seamless on-device fallback, 1-tap camera /
 * whiteboard upload, virtual 120Hz haptic trackpad popover, Mosh-style predictive local echo,
 * unfolded Pixel 9 Pro Fold session rail, and slide-over Port Mesh preview drawer.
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

    private static final int UNFOLDED_DP_THRESHOLD = 580;
    private static final int REQ_RECORD_AUDIO = 301;
    private static final int REQ_PICK_IMAGE = 302;
    private static final int REQ_CAMERA_PERMISSION = 303;
    private static final int REQ_CAPTURE_PHOTO = 304;
    private static final int MAX_UPLOAD_BYTES = 8 * 1024 * 1024;
    private static final int CAMERA_DOWNSCALE_THRESHOLD_BYTES = 6 * 1024 * 1024;

    private static final float SPLIT_MIN_WEIGHT = 0.28f;
    private static final float SPLIT_MAX_WEIGHT = 0.72f;
    private static final float SPLIT_SNAP_CENTER = 0.50f;
    private static final float SPLIT_SNAP_EPSILON = 0.025f;

    // Hinge-aware Tabletop "Pocket Laptop" angle thresholds with 6° hysteresis
    private static final float HINGE_ENTER_MIN_DEG = 72f;
    private static final float HINGE_ENTER_MAX_DEG = 142f;
    private static final float HINGE_EXIT_MIN_DEG = 66f;
    private static final float HINGE_EXIT_MAX_DEG = 148f;

    private static final long SMART_CHIPS_DEBOUNCE_MS = 650L;
    private static final long PREDICTIVE_ECHO_RTT_THRESHOLD_MS = 80L;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    // Views — Dynamic Island Capsule & Top Overlay Stack
    private LinearLayout rootLayout;
    private LinearLayout islandCapsule;
    private LinearLayout islandExpandRow;
    private View statusDot;
    private TextView titleView;
    private TextView subtitleView;
    private TextView toastView;
    private ImageButton backBtn;
    private ImageButton portsBtn;
    private ImageButton approveBtn;
    private ImageButton beamBtn;
    private ImageButton moreBtn;
    private View attentionDot;
    private TextView attentionText;
    private TextView attentionApproveBtn;
    private TextView attentionJumpBtn;

    // Primary & Secondary 2-Pane Terminal Views
    private FrameLayout primaryPaneContainer;
    private GhosttyTerminalView ghosttyView;
    private View splitDivider;
    private View splitHandle;
    private LinearLayout secondaryPaneContainer;
    private LinearLayout secondaryHeader;
    private View secondaryStatusDot;
    private TextView secondaryTitleView;
    private TextView secondarySwapBtn;
    private ImageButton secondaryCloseBtn;
    private GhosttyTerminalView secondaryGhosttyView;

    // Floating Semantic Smart Chips
    private HorizontalScrollView smartChipsScroll;
    private LinearLayout smartChipsRow;
    private final AtomicBoolean smartChipsPending = new AtomicBoolean(false);
    private String lastSmartChipsSignature = "";

    // Tabletop "Pocket Laptop" Deck
    private LinearLayout tabletopDeck;
    private LinearLayout tabletopKeysContainer;
    private HapticTrackpadView tabletopTrackpad;
    private TextView tabletopCtrlBtn;
    private TextView tabletopAltBtn;
    private SensorManager sensorManager;
    private Sensor hingeSensor;
    private boolean hingeListenerRegistered = false;
    private boolean hingeTabletopEngaged = false;
    private boolean manualTabletopOverride = false;
    private boolean manualTabletopActive = false;

    // Virtual Haptic Trackpad Popover
    private FrameLayout trackpadOverlay;
    private HapticTrackpadView trackpadOverlayView;
    private ImageButton trackpadCloseBtn;
    private TextView trackpadTogglePill;

    // Accessory Bar & Voice Views
    private LinearLayout keybarRow;
    private LinearLayout keybar;
    private ImageButton voiceBtn;
    private ImageButton cameraBtn;
    private LinearLayout voiceBar;
    private VoiceWaveformView voiceWaveform;
    private TextView voiceText;
    private TextView voiceStopBtn;

    // Fold rail
    private ScrollView foldRailScroll;
    private View foldRailDivider;
    private LinearLayout foldRail;

    // Floating Selection Copy Pill
    private LinearLayout copyPill;
    private TextView copyPillText;
    private int selectionPane = 0;

    // Slide-over Port Mesh preview drawer
    private View portDrawerDivider;
    private LinearLayout portDrawer;
    private TextView portTitleView;
    private LinearLayout portPillsRow;
    private WebView portWebView;
    private boolean portWebViewInitialized = false;
    private String activePreviewUrl = "";

    // Sticky modifier chips
    private TextView ctrlChip;
    private TextView altChip;
    private TextView shiftChip;
    private boolean ctrlLatched = false;
    private boolean altLatched = false;
    private boolean shiftLatched = false;

    // Primary session identity
    private String host = "";
    private String hostId = "";
    private String sessionId = "";
    private String blockId = "";
    private String title = "Rex Session";
    private String hostSlug = "bd";
    private String resolvedHost = "britton-desktop";
    private String status = "idle";
    private String activeBaseUrl = "";

    // Secondary session identity (2-Pane Unfolded Canvas)
    private String secondaryHost = "";
    private String secondaryHostId = "";
    private String secondarySessionId = "";
    private String secondaryBlockId = "";
    private String secondaryTitle = "Secondary";
    private String secondaryHostSlug = "bd";
    private String secondaryResolvedHost = "britton-desktop";
    private String secondaryStatus = "idle";
    private String secondaryActiveBaseUrl = "";
    private boolean secondaryActive = false;
    private boolean secondaryAttached = false;
    private boolean attemptedSavedSecondaryRestore = false;
    private int focusedPane = 0; // 0 = primary, 1 = secondary
    private float splitPrimaryWeight = 0.50f;
    private boolean splitSnappedCenter = true;

    // Persistent pool + live state
    private RexSessionPool.PooledSession pooledSession;
    private RexSessionPool.PooledSession secondaryPooledSession;
    private String lastTaskDescKey = "";
    private String selectedTerminalText = "";
    private FleetModels.SessionInfo currentAttentionOther;
    private String lastExpandedAttentionKey = "";
    private boolean islandExpanded = false;
    private boolean receiverRegistered = false;

    // Inline speech-to-PTY dictation (Tailnet Speaches/Whisper + Android fallback)
    private SpeachesVoiceClient speachesClient;
    private SpeechRecognizer speechRecognizer;
    private boolean voiceListening = false;
    private boolean usingSpeachesVoice = false;

    // Pending temporary camera capture MediaStore URI
    private Uri pendingCameraCaptureUri = null;
    private String pendingUploadHost = null;
    private String pendingUploadSessionId = null;
    private int pendingUploadPane = 0;

    public static void launch(Context ctx, FleetModels.SessionInfo session, String activeBaseUrl) {
        if (session == null) return;
        FleetClient.disownAllAsync(ctx);
        Intent intent = buildLaunchIntent(ctx, session, activeBaseUrl,
                Intent.FLAG_ACTIVITY_NEW_DOCUMENT | Intent.FLAG_ACTIVITY_NEW_TASK);
        ctx.startActivity(intent);
    }

    public static void launchFromView(Context ctx, FleetModels.SessionInfo session,
                                      String activeBaseUrl, View anchorView) {
        if (session == null) return;
        FleetClient.disownAllAsync(ctx);
        Intent intent = buildLaunchIntent(ctx, session, activeBaseUrl,
                Intent.FLAG_ACTIVITY_NEW_DOCUMENT | Intent.FLAG_ACTIVITY_NEW_TASK);
        if (anchorView != null && anchorView.getWidth() > 0 && anchorView.getHeight() > 0) {
            try {
                Bundle opts = ActivityOptions.makeClipRevealAnimation(
                        anchorView, 0, 0, anchorView.getWidth(), anchorView.getHeight()).toBundle();
                ctx.startActivity(intent, opts);
                return;
            } catch (Exception ignored) {}
        }
        ctx.startActivity(intent);
    }

    public static void launchSplitAdjacent(Context ctx, FleetModels.SessionInfo session, String activeBaseUrl) {
        if (session == null) return;
        FleetClient.disownAllAsync(ctx);
        Intent intent = buildLaunchIntent(ctx, session, activeBaseUrl,
                Intent.FLAG_ACTIVITY_LAUNCH_ADJACENT
                        | Intent.FLAG_ACTIVITY_NEW_DOCUMENT
                        | Intent.FLAG_ACTIVITY_NEW_TASK);
        ctx.startActivity(intent);
    }

    private static Intent buildLaunchIntent(Context ctx, FleetModels.SessionInfo session,
                                            String activeBaseUrl, int flags) {
        String clean = session.cleanTitle();
        String slug = session.hostSlug(activeBaseUrl);
        String resolved = session.resolvedHostName(activeBaseUrl);

        Intent intent = new Intent(ctx, SessionWindowActivity.class);
        intent.setAction(Intent.ACTION_VIEW);
        intent.setData(Uri.parse("rex://session/"
                + Uri.encode(session.host) + "/" + Uri.encode(session.id)));
        intent.addFlags(flags);
        intent.putExtra(EXTRA_HOST, session.host);
        intent.putExtra(EXTRA_HOST_ID, session.hostId);
        intent.putExtra(EXTRA_SESSION_ID, session.id);
        intent.putExtra(EXTRA_BLOCK_ID, session.blockId);
        intent.putExtra(EXTRA_TITLE, clean);
        intent.putExtra(EXTRA_HOST_SLUG, slug);
        intent.putExtra(EXTRA_RESOLVED_HOST, resolved);
        intent.putExtra(EXTRA_STATUS, session.status);
        intent.putExtra(EXTRA_BASE_URL, activeBaseUrl != null ? activeBaseUrl : "");
        return intent;
    }

    private final Runnable clearToastRunnable = new Runnable() {
        @Override
        public void run() {
            if (toastView != null) {
                toastView.setVisibility(View.GONE);
            }
        }
    };

    private final Runnable hideCopyPillRunnable = new Runnable() {
        @Override
        public void run() {
            hideCopyPill();
        }
    };

    private final Runnable refreshSmartChipsRunnable = new Runnable() {
        @Override
        public void run() {
            smartChipsPending.set(false);
            if (isFinishing() || isDestroyed()) return;
            refreshSmartChips();
        }
    };

    private final BroadcastReceiver fleetUpdateReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            if (isFinishing() || isDestroyed()) return;
            refreshFleetOverlays();
        }
    };

    private final SensorEventListener hingeSensorListener = new SensorEventListener() {
        @Override
        public void onSensorChanged(SensorEvent event) {
            if (event == null || event.values == null || event.values.length == 0) return;
            if (isFinishing() || isDestroyed()) return;
            float angle = event.values[0];
            boolean prev = hingeTabletopEngaged;
            if (!isUnfolded()) {
                hingeTabletopEngaged = false;
            } else if (!hingeTabletopEngaged) {
                if (angle >= HINGE_ENTER_MIN_DEG && angle <= HINGE_ENTER_MAX_DEG) {
                    hingeTabletopEngaged = true;
                }
            } else {
                if (angle < HINGE_EXIT_MIN_DEG || angle > HINGE_EXIT_MAX_DEG) {
                    hingeTabletopEngaged = false;
                }
            }
            if (prev != hingeTabletopEngaged) {
                manualTabletopOverride = false;
                updateTabletopDeckVisibility(true);
            }
        }

        @Override
        public void onAccuracyChanged(Sensor sensor, int accuracy) {}
    };

    private final RexSessionPool.SessionUiListener poolListener = new RexSessionPool.SessionUiListener() {
        @Override
        public void onStateChanged(final RexSessionPool.PooledSession s) {
            mainHandler.post(new Runnable() {
                @Override
                public void run() {
                    if (isFinishing() || isDestroyed() || s != pooledSession) return;
                    syncHeaderFromPool(s);
                }
            });
        }

        @Override
        public void onFrameAvailable(RexSessionPool.PooledSession s) {
            if (s != pooledSession || ghosttyView == null) return;
            ghosttyView.requestRedraw();
            if (focusedPane == 0) {
                scheduleSmartChipsRefresh(SMART_CHIPS_DEBOUNCE_MS);
            }
        }

        @Override
        public void onToast(final String message, final boolean error) {
            mainHandler.post(new Runnable() {
                @Override
                public void run() {
                    if (isFinishing() || isDestroyed()) return;
                    showBanner(message, error);
                }
            });
        }
    };

    private final RexSessionPool.SessionUiListener secondaryPoolListener = new RexSessionPool.SessionUiListener() {
        @Override
        public void onStateChanged(final RexSessionPool.PooledSession s) {
            mainHandler.post(new Runnable() {
                @Override
                public void run() {
                    if (isFinishing() || isDestroyed() || s != secondaryPooledSession) return;
                    syncSecondaryHeaderFromPool(s);
                }
            });
        }

        @Override
        public void onFrameAvailable(RexSessionPool.PooledSession s) {
            if (s != secondaryPooledSession || secondaryGhosttyView == null) return;
            secondaryGhosttyView.requestRedraw();
            if (focusedPane == 1) {
                scheduleSmartChipsRefresh(SMART_CHIPS_DEBOUNCE_MS);
            }
        }

        @Override
        public void onToast(final String message, final boolean error) {
            mainHandler.post(new Runnable() {
                @Override
                public void run() {
                    if (isFinishing() || isDestroyed()) return;
                    showBanner(secondaryTitle + ": " + message, error);
                }
            });
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_session_window);

        bindViews();
        styleDynamicIsland(false);
        LiquidGlass.applyRefractiveGlassEffect(islandCapsule, 26f, 0.32f);
        applyEdgeToEdgeInsets();
        buildKeybar();
        buildTabletopKeycaps();
        wireControls();
        initHingeSensor();
        loadFromIntent(getIntent());
        if (savedInstanceState != null) {
            String savedUri = savedInstanceState.getString("pending_camera_uri");
            if (savedUri != null && !savedUri.isEmpty()) {
                pendingCameraCaptureUri = Uri.parse(savedUri);
            }
            pendingUploadHost = savedInstanceState.getString("pending_upload_host");
            pendingUploadSessionId = savedInstanceState.getString("pending_upload_sid");
            pendingUploadPane = savedInstanceState.getInt("pending_upload_pane", 0);
        }
        updateAdaptiveLayout(getResources().getConfiguration());
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        if (pendingCameraCaptureUri != null) {
            outState.putString("pending_camera_uri", pendingCameraCaptureUri.toString());
        }
        if (pendingUploadHost != null) {
            outState.putString("pending_upload_host", pendingUploadHost);
        }
        if (pendingUploadSessionId != null) {
            outState.putString("pending_upload_sid", pendingUploadSessionId);
        }
        outState.putInt("pending_upload_pane", pendingUploadPane);
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        detachPoolSession();
        setIntent(intent);
        hideCopyPill();
        lastExpandedAttentionKey = "";
        lastSmartChipsSignature = "";
        loadFromIntent(intent);
        // Prevent attaching the same session to both panes simultaneously
        if (secondaryActive && currentSessionKey().equals(secondarySessionKey())) {
            closeSecondaryPane(true);
        }
        attachPoolSession();
        refreshFleetOverlays();
        scheduleSmartChipsRefresh(200L);
    }

    @Override
    protected void onResume() {
        super.onResume();
        updateAdaptiveLayout(getResources().getConfiguration());
        attachPoolSession();
        if (isUnfolded()) {
            maybeRestoreSavedSecondaryPane();
            if (secondaryActive && !secondaryAttached) {
                attachSecondaryPoolSession();
            }
        }
        registerHingeSensor();
        registerFleetReceiver();
        refreshFleetOverlays();
        updateTabletopDeckVisibility(false);
        scheduleSmartChipsRefresh(250L);
    }

    @Override
    protected void onPause() {
        super.onPause();
        unregisterHingeSensor();
        unregisterFleetReceiver();
        stopInlineVoice(false);
        detachSecondaryPoolSession();
        detachPoolSession();
    }

    @Override
    protected void onDestroy() {
        mainHandler.removeCallbacksAndMessages(null);
        smartChipsPending.set(false);
        unregisterHingeSensor();
        unregisterFleetReceiver();
        stopInlineVoice(false);
        if (voiceWaveform != null) {
            voiceWaveform.setActive(false);
        }
        if (speachesClient != null) {
            try {
                speachesClient.cancel();
            } catch (Exception ignored) {}
            speachesClient = null;
        }
        if (speechRecognizer != null) {
            try {
                speechRecognizer.destroy();
            } catch (Exception ignored) {}
            speechRecognizer = null;
        }
        if (isFinishing()) {
            deletePendingCaptureUri(pendingCameraCaptureUri);
            pendingCameraCaptureUri = null;
        }
        detachSecondaryPoolSession();
        detachPoolSession();
        if (portWebView != null) {
            try {
                portWebView.stopLoading();
                portWebView.destroy();
            } catch (Exception ignored) {}
        }
        super.onDestroy();
    }

    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        updateAdaptiveLayout(newConfig);
        updateTabletopDeckVisibility(false);
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQ_RECORD_AUDIO) {
            if (grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                startInlineVoice();
            } else {
                Haptics.error(this);
                showBanner("Microphone permission denied", true);
            }
        } else if (requestCode == REQ_CAMERA_PERMISSION) {
            if (grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                launchCameraCapture();
            } else {
                Haptics.error(this);
                showBanner("Camera permission denied", true);
            }
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQ_PICK_IMAGE && resultCode == RESULT_OK && data != null) {
            Uri uri = data.getData();
            String savedHost = pendingUploadHost;
            String savedSid = pendingUploadSessionId;
            int savedPane = pendingUploadPane;
            pendingUploadHost = null;
            pendingUploadSessionId = null;
            pendingUploadPane = 0;
            if (uri != null) {
                uploadImageUriToSession(uri, false, savedHost, savedSid, savedPane);
            }
        } else if (requestCode == REQ_CAPTURE_PHOTO) {
            Uri captured = pendingCameraCaptureUri;
            String savedHost = pendingUploadHost;
            String savedSid = pendingUploadSessionId;
            int savedPane = pendingUploadPane;
            pendingCameraCaptureUri = null;
            pendingUploadHost = null;
            pendingUploadSessionId = null;
            pendingUploadPane = 0;
            if (resultCode == RESULT_OK && captured != null) {
                uploadImageUriToSession(captured, true, savedHost, savedSid, savedPane);
            } else {
                deletePendingCaptureUri(captured);
            }
        }
    }

    private void bindViews() {
        rootLayout = findViewById(R.id.session_root);
        islandCapsule = findViewById(R.id.session_island_capsule);
        islandExpandRow = findViewById(R.id.session_island_expand_row);
        statusDot = findViewById(R.id.session_status_dot);
        titleView = findViewById(R.id.session_title);
        subtitleView = findViewById(R.id.session_subtitle);
        toastView = findViewById(R.id.session_toast);

        backBtn = findViewById(R.id.session_btn_back);
        portsBtn = findViewById(R.id.session_btn_ports);
        approveBtn = findViewById(R.id.session_btn_approve);
        beamBtn = findViewById(R.id.session_btn_beam);
        moreBtn = findViewById(R.id.session_btn_more);

        attentionDot = findViewById(R.id.session_attention_dot);
        attentionText = findViewById(R.id.session_attention_text);
        attentionApproveBtn = findViewById(R.id.session_attention_approve);
        attentionJumpBtn = findViewById(R.id.session_attention_jump);

        primaryPaneContainer = findViewById(R.id.session_primary_pane_container);
        ghosttyView = findViewById(R.id.session_ghostty_view);
        splitDivider = findViewById(R.id.session_split_divider);
        splitHandle = findViewById(R.id.session_split_handle);
        secondaryPaneContainer = findViewById(R.id.session_secondary_pane_container);
        secondaryHeader = findViewById(R.id.session_secondary_header);
        secondaryStatusDot = findViewById(R.id.session_secondary_status_dot);
        secondaryTitleView = findViewById(R.id.session_secondary_title);
        secondarySwapBtn = findViewById(R.id.session_secondary_btn_swap);
        secondaryCloseBtn = findViewById(R.id.session_secondary_btn_close);
        secondaryGhosttyView = findViewById(R.id.session_ghostty_secondary);

        smartChipsScroll = findViewById(R.id.session_smart_chips_scroll);
        smartChipsRow = findViewById(R.id.session_smart_chips_row);

        tabletopDeck = findViewById(R.id.session_tabletop_deck);
        tabletopKeysContainer = findViewById(R.id.session_tabletop_keys);
        tabletopTrackpad = findViewById(R.id.session_tabletop_trackpad);

        trackpadOverlay = findViewById(R.id.session_trackpad_overlay);
        trackpadOverlayView = findViewById(R.id.session_trackpad_view);
        trackpadCloseBtn = findViewById(R.id.session_trackpad_close);

        keybarRow = findViewById(R.id.session_keybar_row);
        keybar = findViewById(R.id.session_keybar);
        voiceBtn = findViewById(R.id.session_btn_voice);
        cameraBtn = findViewById(R.id.session_btn_camera);
        voiceBar = findViewById(R.id.session_voice_bar);
        voiceWaveform = findViewById(R.id.session_voice_waveform);
        voiceText = findViewById(R.id.session_voice_text);
        voiceStopBtn = findViewById(R.id.session_voice_stop);

        if (cameraBtn != null) {
            cameraBtn.setImageBitmap(createCameraIconBitmap(getColor(R.color.m3_on_surface_variant)));
        }

        foldRailScroll = findViewById(R.id.session_fold_rail_scroll);
        foldRailDivider = findViewById(R.id.session_fold_rail_divider);
        foldRail = findViewById(R.id.session_fold_rail);

        copyPill = findViewById(R.id.session_copy_pill);
        copyPillText = findViewById(R.id.session_copy_text);

        portDrawerDivider = findViewById(R.id.session_port_drawer_divider);
        portDrawer = findViewById(R.id.session_port_drawer);
        portTitleView = findViewById(R.id.session_port_title);
        portPillsRow = findViewById(R.id.session_port_pills);
        portWebView = findViewById(R.id.session_port_webview);
    }

    private Bitmap createCameraIconBitmap(int color) {
        int size = Math.max(24, dp(20));
        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);
        Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);
        stroke.setStyle(Paint.Style.STROKE);
        stroke.setColor(color);
        stroke.setStrokeWidth(Math.max(2f, size * 0.085f));
        stroke.setStrokeJoin(Paint.Join.ROUND);
        stroke.setStrokeCap(Paint.Cap.ROUND);

        float pad = size * 0.10f;
        float topY = size * 0.28f;
        float botY = size * 0.86f;
        RectF body = new RectF(pad, topY, size - pad, botY);
        c.drawRoundRect(body, size * 0.14f, size * 0.14f, stroke);

        // Top viewfinder hump
        RectF hump = new RectF(size * 0.34f, size * 0.14f, size * 0.66f, topY + size * 0.02f);
        c.drawRoundRect(hump, size * 0.08f, size * 0.08f, stroke);

        // Center lens ring
        float cx = size * 0.50f;
        float cy = (topY + botY) * 0.50f;
        c.drawCircle(cx, cy, size * 0.16f, stroke);
        return bmp;
    }

    private void styleDynamicIsland(boolean expanded) {
        if (islandCapsule == null) return;
        int base = getColor(R.color.m3_surface_container_high);
        int fill = (base & 0x00FFFFFF) | 0xE6000000;
        islandCapsule.setBackground(LiquidGlass.createGlassDrawable(this, fill, 26f, true));
        if (islandExpandRow != null) {
            int alertFill = (base & 0x00FFFFFF) | 0xF0000000;
            islandExpandRow.setBackground(LiquidGlass.createGlassDrawable(this, alertFill, 20f, true));
        }
        if (trackpadOverlay != null) {
            int padFill = (getColor(R.color.m3_surface_container_highest) & 0x00FFFFFF) | 0xEB000000;
            trackpadOverlay.setBackground(LiquidGlass.createGlassDrawable(this, padFill, 18f, true));
        }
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

    private boolean isUnfolded() {
        return getResources().getConfiguration().screenWidthDp >= UNFOLDED_DP_THRESHOLD;
    }

    private boolean isSecondaryVisible() {
        return secondaryAttached
                && secondaryPaneContainer != null
                && secondaryPaneContainer.getVisibility() == View.VISIBLE;
    }

    private void updateAdaptiveLayout(Configuration cfg) {
        int sw = cfg != null ? cfg.screenWidthDp : getResources().getConfiguration().screenWidthDp;
        boolean unfolded = sw >= UNFOLDED_DP_THRESHOLD;

        int railVis = unfolded ? View.VISIBLE : View.GONE;
        foldRailScroll.setVisibility(railVis);
        foldRailDivider.setVisibility(railVis);
        if (unfolded) {
            refreshFoldRail(FleetClient.getCachedSnapshot(this));
            if (secondaryActive && !secondarySessionId.isEmpty() && !secondaryAttached) {
                attachSecondaryPoolSession();
            }
        } else {
            // Folding back to cover screen cleanly detaches & hides secondary pane while preserving state
            if (secondaryAttached || (secondaryPaneContainer != null
                    && secondaryPaneContainer.getVisibility() == View.VISIBLE)) {
                detachSecondaryPoolSession();
                hideSecondaryPaneViews();
                focusedPane = 0;
                updatePaneFocusVisuals();
            }
            if (hingeTabletopEngaged) {
                hingeTabletopEngaged = false;
                updateTabletopDeckVisibility(false);
            }
        }

        // Adapt Port Mesh preview drawer width cleanly between Fold cover and unfolded inner display
        ViewGroup.LayoutParams lp = portDrawer.getLayoutParams();
        if (lp != null) {
            lp.width = unfolded ? dp(360) : dp(Math.max(260, Math.min(320, sw - 56)));
            portDrawer.setLayoutParams(lp);
        }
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
        subtitleView.setText(resolvedHost + " · connecting…");
        applyStatusDot(statusDot, status, false);
        applyTaskDescription(false);
    }

    private String currentSessionKey() {
        return host + "/" + sessionId;
    }

    private String secondarySessionKey() {
        return secondaryHost + "/" + secondarySessionId;
    }

    private GhosttyTerminalView getFocusedGhosttyView() {
        if (focusedPane == 1 && isSecondaryVisible() && secondaryGhosttyView != null) {
            return secondaryGhosttyView;
        }
        return ghosttyView;
    }

    private RexSessionPool.PooledSession getFocusedPooledSession() {
        if (focusedPane == 1 && isSecondaryVisible() && secondaryPooledSession != null) {
            return secondaryPooledSession;
        }
        return pooledSession;
    }

    private String getFocusedHost() {
        return (focusedPane == 1 && isSecondaryVisible() && !secondaryHost.isEmpty())
                ? secondaryHost : host;
    }

    private String getFocusedSessionId() {
        return (focusedPane == 1 && isSecondaryVisible() && !secondarySessionId.isEmpty())
                ? secondarySessionId : sessionId;
    }

    private String getFocusedTitle() {
        return (focusedPane == 1 && isSecondaryVisible() && !secondaryTitle.isEmpty())
                ? secondaryTitle : title;
    }

    private void setFocusedPane(int pane) {
        int next = (pane == 1 && isSecondaryVisible()) ? 1 : 0;
        boolean changed = (next != focusedPane);
        focusedPane = next;
        updatePaneFocusVisuals();
        syncPendingModifiersToFocusedView();
        if (isSecondaryVisible()) {
            GhosttyTerminalView tv = getFocusedGhosttyView();
            if (tv != null) {
                tv.requestFocus();
            }
        }
        if (changed) {
            lastSmartChipsSignature = "";
            scheduleSmartChipsRefresh(80L);
        }
    }

    private void syncPendingModifiersToFocusedView() {
        if (ghosttyView != null) {
            boolean p0 = (focusedPane == 0);
            ghosttyView.setPendingModifiers(p0 && ctrlLatched, p0 && altLatched, p0 && shiftLatched);
        }
        if (secondaryGhosttyView != null) {
            boolean p1 = (focusedPane == 1 && isSecondaryVisible());
            secondaryGhosttyView.setPendingModifiers(p1 && ctrlLatched, p1 && altLatched, p1 && shiftLatched);
        }
    }

    private void updatePaneFocusVisuals() {
        if (primaryPaneContainer == null) return;
        if (!isSecondaryVisible()) {
            primaryPaneContainer.setBackground(null);
            primaryPaneContainer.setPadding(0, 0, 0, 0);
            return;
        }

        int primaryBorder = getColor(focusedPane == 0 ? R.color.m3_primary : R.color.m3_outline_variant);
        int secondaryBorder = getColor(focusedPane == 1 ? R.color.m3_primary : R.color.m3_outline_variant);
        int strokeActive = Math.max(2, dp(2));
        int strokeIdle = Math.max(1, dp(1));

        primaryPaneContainer.setBackground(createPaneBorderDrawable(
                primaryBorder, focusedPane == 0 ? strokeActive : strokeIdle));
        primaryPaneContainer.setPadding(dp(2), dp(2), dp(2), dp(2));

        if (secondaryPaneContainer != null) {
            secondaryPaneContainer.setBackground(createPaneBorderDrawable(
                    secondaryBorder, focusedPane == 1 ? strokeActive : strokeIdle));
            secondaryPaneContainer.setPadding(dp(2), dp(2), dp(2), dp(2));
        }
        if (secondaryHeader != null) {
            int hdrColor = getColor(focusedPane == 1
                    ? R.color.m3_surface_container_high
                    : R.color.m3_surface_container);
            int hdrFill = (hdrColor & 0x00FFFFFF) | 0xEB000000;
            secondaryHeader.setBackground(LiquidGlass.createGlassDrawable(this, hdrFill, 8f, true));
        }
    }

    private GradientDrawable createPaneBorderDrawable(int strokeColor, int strokePx) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(getColor(R.color.oled_black));
        d.setCornerRadius(dp(6));
        d.setStroke(strokePx, strokeColor);
        return d;
    }

    // -------------------------------------------------------------------------
    // Primary & Secondary Pool Attachment (Strict Detach on Pause/Destroy)
    // -------------------------------------------------------------------------

    private void attachPoolSession() {
        if (sessionId.isEmpty()) return;
        RexSessionPool pool = RexSessionPool.getInstance(this);
        pooledSession = pool.getOrCreate(
                host, hostId, sessionId, blockId, title,
                hostSlug, resolvedHost, status, activeBaseUrl);

        long handle = pooledSession.getNativeHandle();
        if (handle != 0L) {
            ghosttyView.attachNativeHandle(handle);
        } else {
            subtitleView.setText(resolvedHost + " · libghostty unavailable");
        }

        pooledSession.attachUi(
                poolListener,
                ghosttyView.getGridCols(),
                ghosttyView.getGridRows(),
                ghosttyView.getCellWidthPx(),
                ghosttyView.getCellHeightPx());
        syncHeaderFromPool(pooledSession);
        syncPendingModifiersToFocusedView();
    }

    private void detachPoolSession() {
        RexSessionPool.PooledSession s = pooledSession;
        if (s != null) {
            s.detachUi(poolListener);
        }
        if (ghosttyView != null) {
            ghosttyView.detachNativeHandle();
        }
    }

    private void openSecondarySession(FleetModels.SessionInfo s, String baseUrl) {
        if (s == null) return;
        String key = s.uniqueKey();
        if (currentSessionKey().equals(key)) {
            showBanner("Already open in primary pane", false);
            return;
        }
        if (secondaryActive && key.equals(secondarySessionKey()) && isSecondaryVisible()) {
            setFocusedPane(1);
            showBanner("Focused " + s.cleanTitle(), false);
            return;
        }

        detachSecondaryPoolSession();
        secondaryHost = safeStr(s.host, "local");
        secondaryHostId = safeStr(s.hostId, "");
        secondarySessionId = safeStr(s.id, "");
        secondaryBlockId = safeStr(s.blockId, "");
        secondaryTitle = safeStr(s.cleanTitle(), "Secondary");
        secondaryHostSlug = safeStr(s.hostSlug(baseUrl), "bd");
        secondaryResolvedHost = safeStr(s.resolvedHostName(baseUrl), secondaryHost);
        secondaryStatus = safeStr(s.status, "idle");
        secondaryActiveBaseUrl = safeStr(baseUrl, activeBaseUrl);
        secondaryActive = true;

        BridgePrefs.setSplitSecondarySessionKey(this, key);

        if (isUnfolded()) {
            attachSecondaryPoolSession();
            setFocusedPane(1);
            showBanner("Side-by-side: " + secondaryTitle, false);
            refreshFoldRail(FleetClient.getCachedSnapshot(this));
        } else {
            showBanner("Unfold Fold to view " + secondaryTitle + " side-by-side", false);
        }
    }

    private void maybeRestoreSavedSecondaryPane() {
        if (attemptedSavedSecondaryRestore || secondaryActive || !isUnfolded()) return;
        attemptedSavedSecondaryRestore = true;
        String savedKey = BridgePrefs.getSplitSecondarySessionKey(this);
        if (savedKey == null || savedKey.trim().isEmpty()) return;
        if (savedKey.equals(currentSessionKey())) return;

        FleetModels.FleetSnapshot snap = FleetClient.getCachedSnapshot(this);
        if (snap == null || snap.sessions.isEmpty()) return;
        String baseUrl = snap.activeBaseUrl != null ? snap.activeBaseUrl : activeBaseUrl;
        for (FleetModels.SessionInfo s : snap.sessions) {
            if (savedKey.equals(s.uniqueKey())) {
                secondaryHost = safeStr(s.host, "local");
                secondaryHostId = safeStr(s.hostId, "");
                secondarySessionId = safeStr(s.id, "");
                secondaryBlockId = safeStr(s.blockId, "");
                secondaryTitle = safeStr(s.cleanTitle(), "Secondary");
                secondaryHostSlug = safeStr(s.hostSlug(baseUrl), "bd");
                secondaryResolvedHost = safeStr(s.resolvedHostName(baseUrl), secondaryHost);
                secondaryStatus = safeStr(s.status, "idle");
                secondaryActiveBaseUrl = safeStr(baseUrl, activeBaseUrl);
                secondaryActive = true;
                attachSecondaryPoolSession();
                refreshFoldRail(snap);
                break;
            }
        }
    }

    private void attachSecondaryPoolSession() {
        if (secondaryAttached || !secondaryActive || secondarySessionId.isEmpty() || !isUnfolded()) return;
        if (secondaryGhosttyView == null || secondaryPaneContainer == null) return;

        showSecondaryPaneViews();
        RexSessionPool pool = RexSessionPool.getInstance(this);
        secondaryPooledSession = pool.getOrCreate(
                secondaryHost, secondaryHostId, secondarySessionId, secondaryBlockId,
                secondaryTitle, secondaryHostSlug, secondaryResolvedHost,
                secondaryStatus, secondaryActiveBaseUrl);

        long handle = secondaryPooledSession.getNativeHandle();
        if (handle != 0L) {
            secondaryGhosttyView.attachNativeHandle(handle);
        }
        secondaryPooledSession.attachUi(
                secondaryPoolListener,
                secondaryGhosttyView.getGridCols(),
                secondaryGhosttyView.getGridRows(),
                secondaryGhosttyView.getCellWidthPx(),
                secondaryGhosttyView.getCellHeightPx());
        secondaryAttached = true;
        syncSecondaryHeaderFromPool(secondaryPooledSession);
        updatePaneFocusVisuals();
        syncPendingModifiersToFocusedView();
    }

    private void detachSecondaryPoolSession() {
        RexSessionPool.PooledSession s = secondaryPooledSession;
        if (s != null) {
            s.detachUi(secondaryPoolListener);
        }
        if (secondaryGhosttyView != null) {
            secondaryGhosttyView.detachNativeHandle();
        }
        secondaryAttached = false;
    }

    private void showSecondaryPaneViews() {
        if (splitDivider != null) {
            splitDivider.setVisibility(View.VISIBLE);
        }
        if (secondaryPaneContainer != null) {
            secondaryPaneContainer.setVisibility(View.VISIBLE);
        }
        applySplitWeights();
    }

    private void hideSecondaryPaneViews() {
        if (splitDivider != null) {
            splitDivider.setVisibility(View.GONE);
        }
        if (secondaryPaneContainer != null) {
            secondaryPaneContainer.setVisibility(View.GONE);
        }
        if (primaryPaneContainer != null) {
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) primaryPaneContainer.getLayoutParams();
            if (lp != null) {
                lp.weight = 1.0f;
                primaryPaneContainer.setLayoutParams(lp);
            }
        }
    }

    private void applySplitWeights() {
        if (primaryPaneContainer == null || secondaryPaneContainer == null) return;
        float wPrimary = Math.max(SPLIT_MIN_WEIGHT, Math.min(SPLIT_MAX_WEIGHT, splitPrimaryWeight));
        float wSecondary = 1.0f - wPrimary;
        LinearLayout.LayoutParams lp1 = (LinearLayout.LayoutParams) primaryPaneContainer.getLayoutParams();
        LinearLayout.LayoutParams lp2 = (LinearLayout.LayoutParams) secondaryPaneContainer.getLayoutParams();
        if (lp1 != null && lp2 != null) {
            lp1.weight = wPrimary;
            lp2.weight = wSecondary;
            primaryPaneContainer.setLayoutParams(lp1);
            secondaryPaneContainer.setLayoutParams(lp2);
        }
    }

    private void closeSecondaryPane(boolean clearPref) {
        detachSecondaryPoolSession();
        secondaryPooledSession = null;
        secondaryActive = false;
        secondarySessionId = "";
        hideSecondaryPaneViews();
        focusedPane = 0;
        if (clearPref) {
            BridgePrefs.setSplitSecondarySessionKey(this, "");
        }
        updatePaneFocusVisuals();
        syncPendingModifiersToFocusedView();
        refreshFoldRail(FleetClient.getCachedSnapshot(this));
        lastSmartChipsSignature = "";
        scheduleSmartChipsRefresh(120L);
    }

    private void swapPanes() {
        if (!isSecondaryVisible() || secondarySessionId.isEmpty()) return;
        Haptics.click(this);

        detachPoolSession();
        detachSecondaryPoolSession();

        String tHost = host; host = secondaryHost; secondaryHost = tHost;
        String tHostId = hostId; hostId = secondaryHostId; secondaryHostId = tHostId;
        String tSessionId = sessionId; sessionId = secondarySessionId; secondarySessionId = tSessionId;
        String tBlockId = blockId; blockId = secondaryBlockId; secondaryBlockId = tBlockId;
        String tTitle = title; title = secondaryTitle; secondaryTitle = tTitle;
        String tSlug = hostSlug; hostSlug = secondaryHostSlug; secondaryHostSlug = tSlug;
        String tResolved = resolvedHost; resolvedHost = secondaryResolvedHost; secondaryResolvedHost = tResolved;
        String tStatus = status; status = secondaryStatus; secondaryStatus = tStatus;
        String tBase = activeBaseUrl; activeBaseUrl = secondaryActiveBaseUrl; secondaryActiveBaseUrl = tBase;

        titleView.setText(title);
        BridgePrefs.setSplitSecondarySessionKey(this, secondarySessionKey());

        attachPoolSession();
        attachSecondaryPoolSession();
        focusedPane = (focusedPane == 0 ? 1 : 0);
        updatePaneFocusVisuals();
        syncPendingModifiersToFocusedView();
        refreshFoldRail(FleetClient.getCachedSnapshot(this));
        showBanner("Swapped panes ⇄", false);
    }

    private void syncHeaderFromPool(RexSessionPool.PooledSession s) {
        if (s == null) return;
        if (s.blockId != null && !s.blockId.isEmpty()) {
            blockId = s.blockId;
        }
        if (s.title != null && !s.title.isEmpty()) {
            title = s.title;
            titleView.setText(title);
        }
        if (s.status != null && !s.status.isEmpty()) {
            status = s.status;
        }

        String pwd = s.pwd != null ? s.pwd.trim() : "";
        String modeLabel;
        if (s.liveDirect) {
            modeLabel = "live";
        } else if (s.connecting) {
            modeLabel = "connecting…";
        } else if (s.fallbackPeek) {
            modeLabel = "mesh peek";
        } else {
            modeLabel = "ready";
        }

        if (!pwd.isEmpty()) {
            String shortPwd = pwd.replace("/home/brittonr", "~");
            subtitleView.setText(resolvedHost + " · " + shortPwd + (s.liveDirect ? " · live" : ""));
        } else {
            subtitleView.setText(resolvedHost + " · " + modeLabel);
        }

        applyStatusDot(statusDot, status, s.liveDirect);
        applyTaskDescription(s.liveDirect);
    }

    private void syncSecondaryHeaderFromPool(RexSessionPool.PooledSession s) {
        if (s == null || secondaryTitleView == null) return;
        if (s.blockId != null && !s.blockId.isEmpty()) {
            secondaryBlockId = s.blockId;
        }
        if (s.title != null && !s.title.isEmpty()) {
            secondaryTitle = s.title;
        }
        if (s.status != null && !s.status.isEmpty()) {
            secondaryStatus = s.status;
        }
        secondaryTitleView.setText(secondaryTitle + " · " + secondaryHostSlug);
        applyStatusDot(secondaryStatusDot, secondaryStatus, s.liveDirect);
    }

    @SuppressWarnings("deprecation")
    private void applyTaskDescription(boolean warmLive) {
        String descKey = title + "|" + hostSlug + "|" + status + "|" + warmLive;
        if (descKey.equals(lastTaskDescKey)) return;
        lastTaskDescKey = descKey;
        try {
            Bitmap icon = SessionIconFactory.createIcon(this, title, hostSlug, status, warmLive);
            ActivityManager.TaskDescription td = new ActivityManager.TaskDescription(title, icon, 0xFF000000);
            setTaskDescription(td);
        } catch (Exception ignored) {}
    }

    private void applyStatusDot(View dotView, String st, boolean liveStream) {
        if (dotView == null) return;
        int col;
        boolean pulse = false;
        String lower = st == null ? "" : st.toLowerCase(Locale.US);
        if ("blocked".equals(lower)) {
            col = getColor(R.color.status_blocked);
            pulse = true;
        } else if ("error".equals(lower)) {
            col = getColor(R.color.status_error);
        } else if (liveStream) {
            col = getColor(R.color.status_ok);
            pulse = "working".equals(lower);
        } else if ("working".equals(lower)) {
            col = getColor(R.color.accent_blue);
            pulse = true;
        } else {
            col = getColor(R.color.status_idle);
        }

        dotView.setBackgroundTintList(ColorStateList.valueOf(col));
        dotView.clearAnimation();
        if (pulse) {
            AlphaAnimation a = new AlphaAnimation(1.0f, 0.35f);
            a.setDuration(1200L);
            a.setRepeatMode(Animation.REVERSE);
            a.setRepeatCount(Animation.INFINITE);
            dotView.startAnimation(a);
        }
    }

    // -------------------------------------------------------------------------
    // Focused Input Routing + Mosh-Style Predictive Local Echo
    // -------------------------------------------------------------------------

    private void sendFocusedInput(String utf8Data) {
        sendToPane(focusedPane, utf8Data);
    }

    private void sendToPane(int pane, String utf8Data) {
        if (utf8Data == null || utf8Data.isEmpty()) return;
        boolean targetSecondary = (pane == 1 && isSecondaryVisible());
        RexSessionPool.PooledSession s = targetSecondary ? secondaryPooledSession : pooledSession;
        GhosttyTerminalView tv = targetSecondary ? secondaryGhosttyView : ghosttyView;

        if (s != null) {
            if (tv != null) {
                long rtt = s.getLastRttMs();
                if (rtt > PREDICTIVE_ECHO_RTT_THRESHOLD_MS && isPrintablePredictiveText(utf8Data)) {
                    tv.recordPredictiveInput(utf8Data, rtt);
                } else if (shouldClearPredictiveEcho(utf8Data)) {
                    tv.clearPredictiveEcho();
                }
            }
            s.sendInput(utf8Data);
            return;
        }

        final String targetHost = targetSecondary ? secondaryHost : host;
        final String targetSid = targetSecondary ? secondarySessionId : sessionId;
        final String payload = utf8Data;
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetClient.sendRawKeys(SessionWindowActivity.this, targetHost, targetSid, payload);
            }
        });
    }

    private static boolean isPrintablePredictiveText(String text) {
        if (text == null || text.isEmpty() || text.length() > 64) return false;
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c < 0x20 || c > 0x7E) return false;
        }
        return true;
    }

    private static boolean shouldClearPredictiveEcho(String text) {
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c == '\r' || c == '\n' || c == '\u001b' || c == '\u007f' || c == '\b' || c == '\u0003') {
                return true;
            }
        }
        return false;
    }

    // -------------------------------------------------------------------------
    // Hinge-Aware Tabletop "Pocket Laptop" Mode & Cockpit Deck
    // -------------------------------------------------------------------------

    private void initHingeSensor() {
        try {
            sensorManager = (SensorManager) getSystemService(Context.SENSOR_SERVICE);
            if (sensorManager != null && Build.VERSION.SDK_INT >= 30) {
                hingeSensor = sensorManager.getDefaultSensor(Sensor.TYPE_HINGE_ANGLE);
            }
        } catch (Exception ignored) {
            hingeSensor = null;
        }
    }

    private void registerHingeSensor() {
        if (sensorManager == null || hingeSensor == null || hingeListenerRegistered) return;
        try {
            hingeListenerRegistered = sensorManager.registerListener(
                    hingeSensorListener, hingeSensor, SensorManager.SENSOR_DELAY_UI);
        } catch (Exception ignored) {
            hingeListenerRegistered = false;
        }
    }

    private void unregisterHingeSensor() {
        if (sensorManager == null || !hingeListenerRegistered) return;
        try {
            sensorManager.unregisterListener(hingeSensorListener);
        } catch (Exception ignored) {}
        hingeListenerRegistered = false;
    }

    private boolean isTabletopDeckEffective() {
        if (manualTabletopOverride) {
            return manualTabletopActive;
        }
        return isUnfolded() && hingeTabletopEngaged;
    }

    private void toggleManualTabletopDeck() {
        boolean next = !isTabletopDeckEffective();
        manualTabletopOverride = true;
        manualTabletopActive = next;
        updateTabletopDeckVisibility(true);
        showBanner(next ? "Tabletop Pocket Laptop: On" : "Tabletop Pocket Laptop: Off", false);
    }

    private void updateTabletopDeckVisibility(boolean animate) {
        if (tabletopDeck == null) return;
        boolean show = isTabletopDeckEffective();
        boolean currentlyVisible = tabletopDeck.getVisibility() == View.VISIBLE;
        if (show == currentlyVisible) return;

        if (show) {
            hideTrackpadOverlay();
            tabletopDeck.setVisibility(View.VISIBLE);
            if (animate) {
                Haptics.tick(this);
                tabletopDeck.setTranslationY(dp(24));
                tabletopDeck.setAlpha(0f);
                tabletopDeck.animate().alpha(1f).setDuration(180L).start();
                SpringAnimator.animateTranslationY(tabletopDeck, 0f, 0f, 380f, 0.76f, null);
            } else {
                tabletopDeck.setTranslationY(0f);
                tabletopDeck.setAlpha(1f);
            }
        } else {
            tabletopDeck.setVisibility(View.GONE);
            tabletopDeck.setTranslationY(0f);
            tabletopDeck.setAlpha(1f);
        }
    }

    private void buildTabletopKeycaps() {
        if (tabletopKeysContainer == null) return;
        tabletopKeysContainer.removeAllViews();

        // 3x4 ergonomic glass cockpit keycaps (Esc, Tab, Ctrl, Alt / arrows / ^C, Enter, Approve, Voice)
        LinearLayout row1 = createTabletopKeyRow(dp(6));
        row1.addView(createTabletopKeycap("Esc", "\u001b", R.color.m3_on_surface_variant, -1, false));
        row1.addView(createTabletopKeycap("Tab", "\t", R.color.m3_on_surface_variant, -1, false));
        tabletopCtrlBtn = createTabletopKeycap("Ctrl", "MOD_CTRL", R.color.m3_on_surface_variant, 0, false);
        row1.addView(tabletopCtrlBtn);
        tabletopAltBtn = createTabletopKeycap("Alt", "MOD_ALT", R.color.m3_on_surface_variant, 1, true);
        row1.addView(tabletopAltBtn);
        tabletopKeysContainer.addView(row1);

        LinearLayout row2 = createTabletopKeyRow(dp(6));
        row2.addView(createTabletopKeycap("↑", "\u001b[A", R.color.m3_on_surface, -1, false));
        row2.addView(createTabletopKeycap("↓", "\u001b[B", R.color.m3_on_surface, -1, false));
        row2.addView(createTabletopKeycap("←", "\u001b[D", R.color.m3_on_surface, -1, false));
        row2.addView(createTabletopKeycap("→", "\u001b[C", R.color.m3_on_surface, -1, true));
        tabletopKeysContainer.addView(row2);

        LinearLayout row3 = createTabletopKeyRow(0);
        row3.addView(createTabletopKeycap("^C", "\u0003", R.color.m3_error, -1, false));
        row3.addView(createTabletopKeycap("Enter", "\r", R.color.m3_primary, -1, false));
        row3.addView(createTabletopKeycap("✓ Approve", "y\r", R.color.status_ok, -1, false));
        row3.addView(createTabletopKeycap("🎤 Voice", "VOICE", R.color.m3_primary, -1, true));
        tabletopKeysContainer.addView(row3);

        syncModifierVisuals();
    }

    private LinearLayout createTabletopKeyRow(int bottomMarginPx) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f);
        lp.bottomMargin = bottomMarginPx;
        row.setLayoutParams(lp);
        return row;
    }

    private TextView createTabletopKeycap(final String label, final String action,
                                          int colorRes, final int modIndex, boolean lastInRow) {
        TextView btn = new TextView(this);
        btn.setText(label);
        btn.setTextColor(getColor(colorRes));
        btn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
        btn.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        btn.setGravity(Gravity.CENTER);
        btn.setMaxLines(1);
        int fill = (getColor(R.color.m3_surface_container_high) & 0x00FFFFFF) | 0xE6000000;
        btn.setBackground(LiquidGlass.createGlassDrawable(this, fill, 12f, true));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f);
        if (!lastInRow) {
            lp.setMarginEnd(dp(6));
        }
        btn.setLayoutParams(lp);

        SpringAnimator.attachPressSpring(btn, 0.92f);
        btn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (modIndex == 0 || modIndex == 1) {
                    Haptics.tick(SessionWindowActivity.this);
                    if (modIndex == 0) ctrlLatched = !ctrlLatched;
                    else altLatched = !altLatched;
                    syncModifierVisuals();
                    syncPendingModifiersToFocusedView();
                    return;
                }
                if ("VOICE".equals(action)) {
                    Haptics.click(SessionWindowActivity.this);
                    if (voiceListening || (usingSpeachesVoice && speachesClient != null && speachesClient.isRecording())) {
                        stopInlineVoice(true);
                    } else {
                        startInlineVoice();
                    }
                    return;
                }
                dispatchKeySequence(action);
            }
        });
        return btn;
    }

    // -------------------------------------------------------------------------
    // Floating Contextual Semantic Smart Chips (650ms Debounced)
    // -------------------------------------------------------------------------

    private void scheduleSmartChipsRefresh(long delayMs) {
        if (smartChipsScroll == null) return;
        if (smartChipsPending.compareAndSet(false, true)) {
            mainHandler.postDelayed(refreshSmartChipsRunnable, delayMs);
        }
    }

    private void refreshSmartChips() {
        if (smartChipsScroll == null || smartChipsRow == null) return;
        final GhosttyTerminalView activeView = getFocusedGhosttyView();
        if (activeView == null || !activeView.isNativeReady()) {
            smartChipsScroll.setVisibility(View.GONE);
            lastSmartChipsSignature = "";
            return;
        }

        final GhosttyTerminalView.ViewportContext ctx;
        try {
            ctx = activeView.extractViewportContext();
        } catch (Throwable t) {
            smartChipsScroll.setVisibility(View.GONE);
            return;
        }
        if (ctx == null) {
            smartChipsScroll.setVisibility(View.GONE);
            lastSmartChipsSignature = "";
            return;
        }

        final String errLine = ctx.lastErrorLine != null ? ctx.lastErrorLine.trim() : "";
        final Integer primaryPort = (ctx.localhostPorts != null && !ctx.localhostPorts.isEmpty())
                ? ctx.localhostPorts.get(0) : null;
        final String primaryUrl = (ctx.urls != null && !ctx.urls.isEmpty())
                ? ctx.urls.get(0) : "";

        boolean hasContextualSignal = ctx.hasApprovalPrompt
                || primaryPort != null
                || !errLine.isEmpty()
                || !primaryUrl.isEmpty()
                || ctx.hasDiff;

        RexSessionPool.PooledSession activeSession = getFocusedPooledSession();
        boolean hasLiveTerminal = activeSession != null && activeSession.liveDirect;

        if (!hasContextualSignal && !hasLiveTerminal) {
            smartChipsScroll.setVisibility(View.GONE);
            lastSmartChipsSignature = "";
            return;
        }

        String sig = focusedPane + "|" + ctx.hasApprovalPrompt + "|" + primaryPort
                + "|" + errLine.hashCode() + "|" + primaryUrl + "|" + ctx.hasDiff + "|" + hasLiveTerminal;
        if (sig.equals(lastSmartChipsSignature)) {
            return;
        }
        lastSmartChipsSignature = sig;

        smartChipsRow.removeAllViews();

        if (ctx.hasApprovalPrompt) {
            addSmartChip("Approve ✓", R.color.status_ok, R.color.status_ok_soft, new Runnable() {
                @Override
                public void run() {
                    Haptics.approve(SessionWindowActivity.this);
                    activeView.scrollToBottom();
                    sendFocusedInput("y\r");
                    showBanner("Approved ✓", false);
                }
            });
        }

        if (primaryPort != null && primaryPort > 0) {
            final int port = primaryPort;
            addSmartChip("Open :" + port, R.color.status_ok, R.color.m3_surface_container_high, new Runnable() {
                @Override
                public void run() {
                    Haptics.click(SessionWindowActivity.this);
                    openPortInDrawerByNumber(port);
                }
            });
        }

        if (!errLine.isEmpty()) {
            addSmartChip("Copy Error", R.color.m3_error, R.color.m3_error_container, new Runnable() {
                @Override
                public void run() {
                    Haptics.click(SessionWindowActivity.this);
                    ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                    if (cm != null) {
                        cm.setPrimaryClip(ClipData.newPlainText("rex-error", errLine));
                    }
                    showBanner("Copied error line", false);
                }
            });
        }

        if (!primaryUrl.isEmpty()) {
            addSmartChip("Open Link", R.color.m3_primary, R.color.m3_surface_container_high, new Runnable() {
                @Override
                public void run() {
                    handleTappedUrl(primaryUrl);
                }
            });
        }

        // Prompt block navigation chips
        addSmartChip("↑ Turn", R.color.m3_on_surface, R.color.m3_surface_container_high, new Runnable() {
            @Override
            public void run() {
                if (!activeView.jumpPromptBlock(true)) {
                    Haptics.tick(SessionWindowActivity.this);
                    showBanner("Top prompt reached", false);
                }
            }
        });
        addSmartChip("↓ Turn", R.color.m3_on_surface, R.color.m3_surface_container_high, new Runnable() {
            @Override
            public void run() {
                if (!activeView.jumpPromptBlock(false)) {
                    Haptics.tick(SessionWindowActivity.this);
                    activeView.scrollToBottom();
                }
            }
        });

        boolean show = smartChipsRow.getChildCount() > 0;
        if (show && smartChipsScroll.getVisibility() != View.VISIBLE) {
            smartChipsScroll.setVisibility(View.VISIBLE);
            smartChipsScroll.setAlpha(0f);
            smartChipsScroll.animate().alpha(1f).setDuration(150L).start();
        } else if (!show) {
            smartChipsScroll.setVisibility(View.GONE);
        }
    }

    private void addSmartChip(String label, int textColorRes, int bgColorRes, final Runnable onTap) {
        TextView chip = new TextView(this);
        chip.setText(label);
        chip.setTextColor(getColor(textColorRes));
        chip.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
        chip.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        chip.setGravity(Gravity.CENTER);
        chip.setMaxLines(1);
        int bg = (getColor(bgColorRes) & 0x00FFFFFF) | 0xDE000000;
        chip.setBackground(LiquidGlass.createGlassDrawable(this, bg, 16f, true));
        chip.setPadding(dp(10), dp(4), dp(10), dp(4));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(28));
        lp.setMarginEnd(dp(6));
        chip.setLayoutParams(lp);

        SpringAnimator.attachPressSpring(chip, 0.92f);
        chip.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (onTap != null) onTap.run();
            }
        });
        smartChipsRow.addView(chip);
    }

    private void openPortInDrawerByNumber(int port) {
        String localUrl = "http://localhost:" + port;
        String mapped = resolveLocalhostViaPortMesh(localUrl);
        if (mapped != null && !mapped.isEmpty()) {
            openPortDrawer(mapped, ":" + port);
            return;
        }
        FleetModels.FleetSnapshot snap = FleetClient.getCachedSnapshot(this);
        if (snap != null) {
            for (FleetModels.PortEntry p : snap.ports) {
                if (p.port == port) {
                    String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
                    if (url != null && !url.isEmpty()) {
                        String label = ":" + p.port + (p.process.isEmpty() ? "" : " · " + p.process);
                        openPortDrawer(url, label);
                        return;
                    }
                }
            }
        }
        openPortDrawer(localUrl, ":" + port);
    }

    // -------------------------------------------------------------------------
    // Quick-Key Bar, Sticky Modifiers & Virtual Trackpad Popover
    // -------------------------------------------------------------------------

    private void buildKeybar() {
        keybar.removeAllViews();

        // Sticky Material 3 Modifier Chips (Ctrl / Alt / Shift)
        ctrlChip = addModifierChip("Ctrl", 0);
        altChip = addModifierChip("Alt", 1);
        shiftChip = addModifierChip("Shift", 2);

        // Toggle pill for the 136dp Virtual Haptic Trackpad Popover
        trackpadTogglePill = buildTrackpadTogglePill();
        keybar.addView(trackpadTogglePill);

        // Tactile inline Cursor Trackpad Pill (drag finger for quick arrows, long-press for full Trackpad!)
        keybar.addView(buildTrackpadPill());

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

    private TextView buildTrackpadTogglePill() {
        TextView pill = new TextView(this);
        pill.setText("Trackpad");
        pill.setTextColor(getColor(R.color.m3_primary));
        pill.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        pill.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        pill.setGravity(Gravity.CENTER);
        pill.setBackgroundResource(R.drawable.bg_key_cap);
        pill.setPadding(dp(10), dp(6), dp(10), dp(6));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(34));
        lp.setMarginEnd(dp(6));
        pill.setLayoutParams(lp);
        SpringAnimator.attachPressSpring(pill, 0.93f);
        pill.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                toggleTrackpadOverlay();
            }
        });
        return pill;
    }

    private void toggleTrackpadOverlay() {
        if (trackpadOverlay == null) return;
        if (trackpadOverlay.getVisibility() == View.VISIBLE) {
            hideTrackpadOverlay();
        } else {
            showTrackpadOverlay();
        }
    }

    private void showTrackpadOverlay() {
        if (trackpadOverlay == null) return;
        if (trackpadOverlay.getVisibility() == View.VISIBLE) return;
        trackpadOverlay.setVisibility(View.VISIBLE);
        trackpadOverlay.setTranslationY(dp(20));
        trackpadOverlay.setAlpha(0f);
        trackpadOverlay.animate().alpha(1f).setDuration(160L).start();
        SpringAnimator.animateTranslationY(trackpadOverlay, 0f, 0f, 400f, 0.74f, null);
        if (trackpadTogglePill != null) {
            trackpadTogglePill.setBackgroundResource(R.drawable.bg_m3_chip_active);
            trackpadTogglePill.setTextColor(getColor(R.color.m3_on_primary_container));
        }
    }

    private void hideTrackpadOverlay() {
        if (trackpadOverlay == null) return;
        trackpadOverlay.setVisibility(View.GONE);
        trackpadOverlay.setTranslationY(0f);
        trackpadOverlay.setAlpha(1f);
        if (trackpadTogglePill != null) {
            trackpadTogglePill.setBackgroundResource(R.drawable.bg_key_cap);
            trackpadTogglePill.setTextColor(getColor(R.color.m3_primary));
        }
    }

    private TextView addModifierChip(String label, final int modIndex) {
        TextView chip = new TextView(this);
        chip.setText(label);
        chip.setTextColor(getColor(R.color.m3_on_surface_variant));
        chip.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f);
        chip.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        chip.setGravity(Gravity.CENTER);
        chip.setBackgroundResource(R.drawable.bg_key_cap);
        chip.setPadding(dp(11), dp(6), dp(11), dp(6));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(34));
        lp.setMarginEnd(dp(6));
        chip.setLayoutParams(lp);

        SpringAnimator.attachPressSpring(chip, 0.93f);
        chip.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.tick(SessionWindowActivity.this);
                if (modIndex == 0) ctrlLatched = !ctrlLatched;
                else if (modIndex == 1) altLatched = !altLatched;
                else shiftLatched = !shiftLatched;
                syncModifierVisuals();
                syncPendingModifiersToFocusedView();
            }
        });
        chip.setOnLongClickListener(new View.OnLongClickListener() {
            @Override
            public boolean onLongClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                toggleTrackpadOverlay();
                return true;
            }
        });
        keybar.addView(chip);
        return chip;
    }

    private void syncModifierVisuals() {
        applyChipVisual(ctrlChip, ctrlLatched);
        applyChipVisual(altChip, altLatched);
        applyChipVisual(shiftChip, shiftLatched);
        applyTabletopModVisual(tabletopCtrlBtn, ctrlLatched);
        applyTabletopModVisual(tabletopAltBtn, altLatched);
    }

    private void applyChipVisual(TextView chip, boolean latched) {
        if (chip == null) return;
        chip.setBackgroundResource(latched ? R.drawable.bg_m3_chip_active : R.drawable.bg_key_cap);
        chip.setTextColor(getColor(latched ? R.color.m3_on_primary_container : R.color.m3_on_surface_variant));
    }

    private void applyTabletopModVisual(TextView btn, boolean latched) {
        if (btn == null) return;
        int colorRes = latched ? R.color.m3_primary_container : R.color.m3_surface_container_high;
        int fill = (getColor(colorRes) & 0x00FFFFFF) | 0xEB000000;
        btn.setBackground(LiquidGlass.createGlassDrawable(this, fill, 12f, true));
        btn.setTextColor(getColor(latched ? R.color.m3_on_primary_container : R.color.m3_on_surface_variant));
    }

    private void clearModifiers() {
        if (!ctrlLatched && !altLatched && !shiftLatched) return;
        ctrlLatched = false;
        altLatched = false;
        shiftLatched = false;
        syncModifierVisuals();
        syncPendingModifiersToFocusedView();
    }

    @SuppressLint("ClickableViewAccessibility")
    private View buildTrackpadPill() {
        final TextView pad = new TextView(this);
        pad.setText("↔");
        pad.setTextColor(getColor(R.color.m3_primary));
        pad.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f);
        pad.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        pad.setGravity(Gravity.CENTER);
        pad.setBackgroundResource(R.drawable.bg_key_cap);
        pad.setPadding(dp(14), dp(6), dp(14), dp(6));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(dp(48), dp(34));
        lp.setMarginEnd(dp(6));
        pad.setLayoutParams(lp);

        final float stepPx = dp(18);
        pad.setOnTouchListener(new View.OnTouchListener() {
            private float anchorX;
            private float anchorY;
            private boolean moved;
            private boolean longPressed;
            private final Runnable longPressRunnable = new Runnable() {
                @Override
                public void run() {
                    if (!moved) {
                        longPressed = true;
                        Haptics.click(SessionWindowActivity.this);
                        toggleTrackpadOverlay();
                    }
                }
            };

            @Override
            public boolean onTouch(View v, MotionEvent event) {
                switch (event.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        anchorX = event.getRawX();
                        anchorY = event.getRawY();
                        moved = false;
                        longPressed = false;
                        mainHandler.postDelayed(longPressRunnable, 380L);
                        if (v.getParent() != null) {
                            v.getParent().requestDisallowInterceptTouchEvent(true);
                        }
                        pad.setBackgroundResource(R.drawable.bg_m3_chip_active);
                        pad.setTextColor(getColor(R.color.m3_on_primary_container));
                        SpringAnimator.animateScale(pad, 0.94f, 480f, 0.78f);
                        return true;
                    case MotionEvent.ACTION_MOVE:
                        float dx = event.getRawX() - anchorX;
                        float dy = event.getRawY() - anchorY;
                        while (Math.abs(dx) >= stepPx) {
                            moved = true;
                            mainHandler.removeCallbacks(longPressRunnable);
                            boolean right = dx > 0;
                            anchorX += right ? stepPx : -stepPx;
                            dx = event.getRawX() - anchorX;
                            Haptics.tick(SessionWindowActivity.this);
                            GhosttyTerminalView tv = getFocusedGhosttyView();
                            if (tv != null) tv.scrollToBottom();
                            sendFocusedInput(applyModifiersToArrow(right ? 'C' : 'D'));
                        }
                        while (Math.abs(dy) >= stepPx) {
                            moved = true;
                            mainHandler.removeCallbacks(longPressRunnable);
                            boolean down = dy > 0;
                            anchorY += down ? stepPx : -stepPx;
                            dy = event.getRawY() - anchorY;
                            Haptics.tick(SessionWindowActivity.this);
                            GhosttyTerminalView tv = getFocusedGhosttyView();
                            if (tv != null) tv.scrollToBottom();
                            sendFocusedInput(applyModifiersToArrow(down ? 'B' : 'A'));
                        }
                        return true;
                    case MotionEvent.ACTION_UP:
                    case MotionEvent.ACTION_CANCEL:
                        mainHandler.removeCallbacks(longPressRunnable);
                        pad.setBackgroundResource(R.drawable.bg_key_cap);
                        pad.setTextColor(getColor(R.color.m3_primary));
                        SpringAnimator.animateScale(pad, 1.0f, 420f, 0.70f);
                        if (!moved && !longPressed && event.getActionMasked() == MotionEvent.ACTION_UP) {
                            Haptics.click(SessionWindowActivity.this);
                            GhosttyTerminalView tv = getFocusedGhosttyView();
                            if (tv != null) tv.scrollToBottom();
                        }
                        if (v.getParent() != null) {
                            v.getParent().requestDisallowInterceptTouchEvent(false);
                        }
                        return true;
                    default:
                        return false;
                }
            }
        });
        return pad;
    }

    private String applyModifiersToArrow(char dir) {
        int modCode = 1
                + (shiftLatched ? 1 : 0)
                + (altLatched ? 2 : 0)
                + (ctrlLatched ? 4 : 0);
        if (modCode > 1) {
            clearModifiers();
            return "\u001b[1;" + modCode + dir;
        }
        return "\u001b[" + dir;
    }

    private void dispatchKeySequence(String seq) {
        if ("y\r".equals(seq)) {
            Haptics.approve(SessionWindowActivity.this);
        } else {
            Haptics.tick(SessionWindowActivity.this);
        }
        GhosttyTerminalView tv = getFocusedGhosttyView();
        if ("KBD".equals(seq)) {
            if (tv != null) {
                tv.requestFocus();
                InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
                if (imm != null) {
                    imm.showSoftInput(tv, InputMethodManager.SHOW_IMPLICIT);
                }
            }
            return;
        }
        if (tv != null) {
            tv.scrollToBottom();
        }
        String out = seq;
        if ("\r".equals(seq) && shiftLatched) {
            out = "\u001b[13;2u";
            clearModifiers();
        } else if ("\t".equals(seq) && shiftLatched) {
            out = "\u001b[Z";
            clearModifiers();
        } else if (seq.startsWith("\u001b[") && seq.length() == 3
                && (ctrlLatched || altLatched || shiftLatched)) {
            out = applyModifiersToArrow(seq.charAt(2));
        } else if (altLatched && !seq.startsWith("\u001b")) {
            out = "\u001b" + seq;
            clearModifiers();
        }
        sendFocusedInput(out);
    }

    private void addKeyCap(final String label, final String seq, int colorRes) {
        TextView btn = new TextView(this);
        btn.setText(label);
        btn.setTextColor(getColor(colorRes));
        btn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
        btn.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        btn.setGravity(Gravity.CENTER);
        btn.setBackgroundResource(R.drawable.bg_key_cap);
        btn.setPadding(dp(9), dp(5), dp(9), dp(5));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, dp(34));
        lp.setMarginEnd(dp(5));
        btn.setLayoutParams(lp);

        SpringAnimator.attachPressSpring(btn, 0.92f);
        btn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                dispatchKeySequence(seq);
            }
        });
        btn.setOnLongClickListener(new View.OnLongClickListener() {
            @Override
            public boolean onLongClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                toggleTrackpadOverlay();
                return true;
            }
        });
        keybar.addView(btn);
    }

    private GhosttyTerminalView.Listener createTerminalListener(final int paneIndex) {
        return new GhosttyTerminalView.Listener() {
            @Override
            public void onTerminalResize(int cols, int rows, int cellWidthPx, int cellHeightPx) {
                RexSessionPool.PooledSession s = (paneIndex == 1) ? secondaryPooledSession : pooledSession;
                if (s != null) {
                    s.sendResize(cols, rows, cellWidthPx, cellHeightPx);
                }
            }

            @Override
            public void onTerminalInput(String utf8Bytes) {
                if (paneIndex != focusedPane && (paneIndex == 0 || isSecondaryVisible())) {
                    setFocusedPane(paneIndex);
                }
                sendToPane(paneIndex, utf8Bytes);
            }

            @Override
            public void onTextSelected(final String text) {
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (isFinishing() || isDestroyed()) return;
                        if (text == null || text.trim().isEmpty()) {
                            hideCopyPill();
                        } else {
                            selectionPane = paneIndex;
                            showCopyPill(text);
                        }
                    }
                });
            }

            @Override
            public void onUrlTapped(final String url) {
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (isFinishing() || isDestroyed() || url == null || url.trim().isEmpty()) return;
                        handleTappedUrl(url.trim());
                    }
                });
            }

            @Override
            public void onModifierConsumed() {
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        clearModifiers();
                    }
                });
            }
        };
    }

    private HapticTrackpadView.Listener createTrackpadListener(final boolean allowDismissOverlay) {
        return new HapticTrackpadView.Listener() {
            @Override
            public void onMove(int dxCols, int dyRows) {
                GhosttyTerminalView tv = getFocusedGhosttyView();
                if (tv != null) {
                    tv.scrollToBottom();
                    tv.sendTrackpadDelta(dxCols, dyRows, true);
                }
            }

            @Override
            public void onTap() {
                GhosttyTerminalView tv = getFocusedGhosttyView();
                if (tv != null) tv.scrollToBottom();
                sendFocusedInput("\r");
            }

            @Override
            public void onTwoFingerTap() {
                sendFocusedInput("\u001b");
            }

            @Override
            public void onDismiss() {
                if (allowDismissOverlay) {
                    hideTrackpadOverlay();
                }
            }
        };
    }

    @SuppressLint("ClickableViewAccessibility")
    private void wireControls() {
        ghosttyView.setListener(createTerminalListener(0));
        ghosttyView.setOnTouchListener(new View.OnTouchListener() {
            @Override
            public boolean onTouch(View v, MotionEvent event) {
                if (event.getActionMasked() == MotionEvent.ACTION_DOWN && focusedPane != 0) {
                    setFocusedPane(0);
                }
                return false;
            }
        });

        if (secondaryGhosttyView != null) {
            secondaryGhosttyView.setListener(createTerminalListener(1));
            secondaryGhosttyView.setOnTouchListener(new View.OnTouchListener() {
                @Override
                public boolean onTouch(View v, MotionEvent event) {
                    if (event.getActionMasked() == MotionEvent.ACTION_DOWN && focusedPane != 1) {
                        setFocusedPane(1);
                    }
                    return false;
                }
            });
        }

        if (secondaryHeader != null) {
            secondaryHeader.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    if (focusedPane != 1) {
                        Haptics.tick(SessionWindowActivity.this);
                        setFocusedPane(1);
                    }
                }
            });
        }

        if (secondarySwapBtn != null) {
            SpringAnimator.attachPressSpring(secondarySwapBtn, 0.90f);
            secondarySwapBtn.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    swapPanes();
                }
            });
        }

        if (secondaryCloseBtn != null) {
            SpringAnimator.attachPressSpring(secondaryCloseBtn, 0.90f);
            secondaryCloseBtn.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(SessionWindowActivity.this);
                    closeSecondaryPane(true);
                }
            });
        }

        // Draggable 2-pane frosted splitter (0.28f..0.72f with Haptics.tick snap at 0.50f)
        if (splitDivider != null) {
            splitDivider.setOnTouchListener(new View.OnTouchListener() {
                private float startRawX;
                private float startWeight;

                @Override
                public boolean onTouch(View v, MotionEvent event) {
                    switch (event.getActionMasked()) {
                        case MotionEvent.ACTION_DOWN:
                            startRawX = event.getRawX();
                            startWeight = splitPrimaryWeight;
                            if (v.getParent() != null) {
                                v.getParent().requestDisallowInterceptTouchEvent(true);
                            }
                            Haptics.tick(SessionWindowActivity.this);
                            if (splitHandle != null) {
                                splitHandle.setBackgroundTintList(
                                        ColorStateList.valueOf(getColor(R.color.m3_primary)));
                            }
                            return true;
                        case MotionEvent.ACTION_MOVE:
                            int totalW = primaryPaneContainer.getWidth() + secondaryPaneContainer.getWidth();
                            if (totalW > 0) {
                                float dx = event.getRawX() - startRawX;
                                float rawW = startWeight + (dx / (float) totalW);
                                float clamped = Math.max(SPLIT_MIN_WEIGHT, Math.min(SPLIT_MAX_WEIGHT, rawW));
                                if (Math.abs(clamped - SPLIT_SNAP_CENTER) <= SPLIT_SNAP_EPSILON) {
                                    clamped = SPLIT_SNAP_CENTER;
                                    if (!splitSnappedCenter) {
                                        splitSnappedCenter = true;
                                        Haptics.tick(SessionWindowActivity.this);
                                    }
                                } else {
                                    splitSnappedCenter = false;
                                }
                                splitPrimaryWeight = clamped;
                                applySplitWeights();
                            }
                            return true;
                        case MotionEvent.ACTION_UP:
                        case MotionEvent.ACTION_CANCEL:
                            if (v.getParent() != null) {
                                v.getParent().requestDisallowInterceptTouchEvent(false);
                            }
                            if (splitHandle != null) {
                                splitHandle.setBackgroundTintList(
                                        ColorStateList.valueOf(getColor(R.color.m3_outline_variant)));
                            }
                            return true;
                        default:
                            return false;
                    }
                }
            });
        }

        // Wire Virtual Haptic Trackpads (popover + tabletop deck)
        if (trackpadOverlayView != null) {
            trackpadOverlayView.setListener(createTrackpadListener(true));
        }
        if (tabletopTrackpad != null) {
            tabletopTrackpad.setListener(createTrackpadListener(false));
        }
        if (trackpadCloseBtn != null) {
            SpringAnimator.attachPressSpring(trackpadCloseBtn, 0.90f);
            trackpadCloseBtn.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.tick(SessionWindowActivity.this);
                    hideTrackpadOverlay();
                }
            });
        }

        // Long-pressing Quick-Key Bar reveals trackpad popover
        if (keybarRow != null) {
            keybarRow.setOnLongClickListener(new View.OnLongClickListener() {
                @Override
                public boolean onLongClick(View v) {
                    Haptics.click(SessionWindowActivity.this);
                    toggleTrackpadOverlay();
                    return true;
                }
            });
        }

        // Attach Apple-grade press springs to all Dynamic Island controls & pills
        SpringAnimator.attachPressSpring(backBtn, 0.90f);
        SpringAnimator.attachPressSpring(portsBtn, 0.90f);
        SpringAnimator.attachPressSpring(approveBtn, 0.90f);
        SpringAnimator.attachPressSpring(beamBtn, 0.90f);
        SpringAnimator.attachPressSpring(moreBtn, 0.90f);
        SpringAnimator.attachPressSpring(attentionApproveBtn, 0.93f);
        SpringAnimator.attachPressSpring(attentionJumpBtn, 0.93f);
        SpringAnimator.attachPressSpring(copyPill, 0.94f);
        SpringAnimator.attachPressSpring(voiceBtn, 0.90f);
        if (cameraBtn != null) {
            SpringAnimator.attachPressSpring(cameraBtn, 0.90f);
        }
        SpringAnimator.attachPressSpring(voiceStopBtn, 0.93f);

        View portCloseBtn = findViewById(R.id.session_port_btn_close);
        View portExternalBtn = findViewById(R.id.session_port_btn_external);
        SpringAnimator.attachPressSpring(portCloseBtn, 0.90f);
        SpringAnimator.attachPressSpring(portExternalBtn, 0.90f);

        backBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                Intent home = new Intent(Intent.ACTION_MAIN);
                home.addCategory(Intent.CATEGORY_HOME);
                home.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                startActivity(home);
            }
        });

        portsBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                if (portDrawer.getVisibility() == View.VISIBLE) {
                    closePortDrawer();
                } else {
                    openFirstOrPickPort();
                }
            }
        });

        approveBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.approve(SessionWindowActivity.this);
                showBanner(focusedPane == 1 ? ("Approved " + secondaryTitle + " ✓") : "Approved ✓", false);
                sendFocusedInput("y\r");
            }
        });

        beamBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.beam(SessionWindowActivity.this);
                final String targetHost = getFocusedHost();
                final String targetSid = getFocusedSessionId();
                final String targetTitle = getFocusedTitle();
                showBanner("Beamed " + targetTitle + " → desktop", false);
                FleetClient.runAsync(new Runnable() {
                    @Override
                    public void run() {
                        final FleetModels.ActionResult res = FleetClient.beamSession(
                                SessionWindowActivity.this, targetHost, targetSid);
                        if (!res.ok) {
                            mainHandler.post(new Runnable() {
                                @Override
                                public void run() {
                                    Haptics.error(SessionWindowActivity.this);
                                    showBanner("Beam failed: " + res.message, true);
                                }
                            });
                        }
                    }
                });
            }
        });

        moreBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                showMoreMenu();
            }
        });

        voiceBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                if (voiceListening || (usingSpeachesVoice && speachesClient != null && speachesClient.isRecording())) {
                    stopInlineVoice(true);
                } else {
                    startInlineVoice();
                }
            }
        });

        voiceBtn.setOnLongClickListener(new View.OnLongClickListener() {
            @Override
            public boolean onLongClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                stopInlineVoice(false);
                startActivity(new Intent(SessionWindowActivity.this, AssistActivity.class));
                return true;
            }
        });

        if (cameraBtn != null) {
            cameraBtn.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(SessionWindowActivity.this);
                    launchCameraCapture();
                }
            });
            cameraBtn.setOnLongClickListener(new View.OnLongClickListener() {
                @Override
                public boolean onLongClick(View v) {
                    Haptics.click(SessionWindowActivity.this);
                    launchImagePicker();
                    return true;
                }
            });
        }

        voiceStopBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                stopInlineVoice(true);
            }
        });

        copyPill.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                String txt = selectedTerminalText;
                if (txt != null && !txt.isEmpty()) {
                    ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                    if (cm != null) {
                        cm.setPrimaryClip(ClipData.newPlainText("rex-terminal", txt));
                    }
                    showBanner("Copied " + txt.length() + " chars", false);
                }
                if (selectionPane == 1 && secondaryGhosttyView != null) {
                    secondaryGhosttyView.clearSelection();
                } else if (ghosttyView != null) {
                    ghosttyView.clearSelection();
                }
                hideCopyPill();
            }
        });

        attentionApproveBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                final FleetModels.SessionInfo other = currentAttentionOther;
                if (other == null) return;
                Haptics.approve(SessionWindowActivity.this);
                collapseDynamicIsland();
                showBanner("Approved " + other.cleanTitle() + " ✓", false);
                FleetClient.runAsync(new Runnable() {
                    @Override
                    public void run() {
                        final FleetModels.ActionResult res = FleetClient.sendApprove(
                                SessionWindowActivity.this, other.host, other.id);
                        if (!res.ok) {
                            mainHandler.post(new Runnable() {
                                @Override
                                public void run() {
                                    Haptics.error(SessionWindowActivity.this);
                                    showBanner("Approve failed: " + res.message, true);
                                }
                            });
                        }
                    }
                });
            }
        });

        attentionJumpBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                FleetModels.SessionInfo other = currentAttentionOther;
                if (other == null) return;
                Haptics.click(SessionWindowActivity.this);
                FleetModels.FleetSnapshot snap = FleetClient.getCachedSnapshot(SessionWindowActivity.this);
                String baseUrl = snap != null ? snap.activeBaseUrl : activeBaseUrl;
                SessionWindowActivity.launchFromView(
                        SessionWindowActivity.this, other, baseUrl, islandCapsule);
            }
        });

        portCloseBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                closePortDrawer();
            }
        });

        portExternalBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                if (!activePreviewUrl.isEmpty()) {
                    ChompyLauncher.openUrlInBrowser(SessionWindowActivity.this, activePreviewUrl);
                }
            }
        });
    }

    // -------------------------------------------------------------------------
    // Tailnet Speaches/Whisper Code Dictation + Seamless On-Device Fallback
    // -------------------------------------------------------------------------

    private void startInlineVoice() {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[] { Manifest.permission.RECORD_AUDIO }, REQ_RECORD_AUDIO);
            showBanner("Grant microphone permission for dictation", false);
            return;
        }

        if (BridgePrefs.isSpeachesEnabled(this)) {
            startSpeachesVoice();
        } else {
            startAndroidSpeechRecognizer();
        }
    }

    private void startSpeachesVoice() {
        if (speachesClient == null) {
            speachesClient = new SpeachesVoiceClient(this);
        }
        usingSpeachesVoice = true;
        voiceListening = true;
        setVoiceVisualsActive(true, "Listening (Whisper)…");

        final boolean[] fallbackHandled = new boolean[] { false };
        boolean started = speachesClient.start(new SpeachesVoiceClient.Callback() {
            @Override
            public void onAmplitude(float rmsDb) {
                if (isFinishing() || isDestroyed()) return;
                if (voiceWaveform != null && voiceListening) {
                    voiceWaveform.setAmplitude(rmsDb);
                }
            }

            @Override
            public void onTranscribing() {
                if (isFinishing() || isDestroyed()) return;
                voiceListening = false;
                if (voiceWaveform != null) {
                    voiceWaveform.setActive(false);
                }
                if (voiceText != null) {
                    voiceText.setText("Transcribing (Whisper)…");
                }
                if (voiceStopBtn != null) {
                    voiceStopBtn.setText("Cancel");
                }
            }

            @Override
            public void onResult(String transcript) {
                if (isFinishing() || isDestroyed()) return;
                usingSpeachesVoice = false;
                voiceListening = false;
                setVoiceVisualsActive(false, null);
                if (transcript != null && !transcript.trim().isEmpty()) {
                    injectDictatedText(transcript.trim(), "Whisper");
                } else {
                    showBanner("No speech heard", false);
                }
            }

            @Override
            public void onFallbackNeeded(String reason) {
                if (isFinishing() || isDestroyed() || fallbackHandled[0]) return;
                fallbackHandled[0] = true;
                usingSpeachesVoice = false;
                voiceListening = false;
                startAndroidSpeechRecognizer();
            }

            @Override
            public void onError(String message) {
                if (isFinishing() || isDestroyed()) return;
                usingSpeachesVoice = false;
                voiceListening = false;
                setVoiceVisualsActive(false, null);
                Haptics.error(SessionWindowActivity.this);
                showBanner("Whisper error: " + safeStr(message, "failed"), true);
            }
        });

        if (!started && !fallbackHandled[0]) {
            fallbackHandled[0] = true;
            usingSpeachesVoice = false;
            voiceListening = false;
            startAndroidSpeechRecognizer();
        }
    }

    private void startAndroidSpeechRecognizer() {
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            setVoiceVisualsActive(false, null);
            startActivity(new Intent(this, AssistActivity.class));
            return;
        }

        try {
            if (speechRecognizer == null) {
                speechRecognizer = SpeechRecognizer.createSpeechRecognizer(this);
                speechRecognizer.setRecognitionListener(new RecognitionListener() {
                    @Override
                    public void onReadyForSpeech(Bundle params) {
                        voiceText.setText("Listening (On-Device)…");
                    }

                    @Override
                    public void onBeginningOfSpeech() {}

                    @Override
                    public void onRmsChanged(float rmsdB) {
                        if (voiceWaveform != null && voiceListening) {
                            voiceWaveform.setAmplitude(rmsdB);
                        }
                    }

                    @Override
                    public void onBufferReceived(byte[] buffer) {}

                    @Override
                    public void onEndOfSpeech() {
                        voiceText.setText("Processing…");
                    }

                    @Override
                    public void onError(int error) {
                        stopInlineVoice(false);
                        if (error == SpeechRecognizer.ERROR_NO_MATCH
                                || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) {
                            showBanner("No speech heard", false);
                        } else if (error == SpeechRecognizer.ERROR_CLIENT
                                || error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY
                                || error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) {
                            startActivity(new Intent(SessionWindowActivity.this, AssistActivity.class));
                        } else {
                            Haptics.error(SessionWindowActivity.this);
                            showBanner("Dictation error (" + error + ")", true);
                        }
                    }

                    @Override
                    public void onResults(Bundle results) {
                        stopInlineVoice(false);
                        ArrayList<String> matches = results != null
                                ? results.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION) : null;
                        if (matches != null && !matches.isEmpty()) {
                            String text = matches.get(0);
                            if (text != null && !text.trim().isEmpty()) {
                                injectDictatedText(text.trim(), "Dictated");
                            }
                        }
                    }

                    @Override
                    public void onPartialResults(Bundle partialResults) {
                        ArrayList<String> partial = partialResults != null
                                ? partialResults.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION) : null;
                        if (partial != null && !partial.isEmpty()) {
                            String txt = partial.get(0);
                            if (txt != null && !txt.trim().isEmpty()) {
                                String clean = txt.trim();
                                if (clean.length() > 34) {
                                    clean = "…" + clean.substring(clean.length() - 33);
                                }
                                voiceText.setText(clean);
                            }
                        }
                    }

                    @Override
                    public void onEvent(int eventType, Bundle params) {}
                });
            }

            Intent intent = new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
            intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
            intent.putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true);
            intent.putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1);

            usingSpeachesVoice = false;
            voiceListening = true;
            setVoiceVisualsActive(true, "Listening (On-Device)…");
            speechRecognizer.startListening(intent);
        } catch (Exception e) {
            stopInlineVoice(false);
            startActivity(new Intent(this, AssistActivity.class));
        }
    }

    private void injectDictatedText(String cleaned, String sourceLabel) {
        GhosttyTerminalView tv = getFocusedGhosttyView();
        if (tv != null) {
            tv.scrollToBottom();
        }
        sendFocusedInput(cleaned);
        Haptics.approve(SessionWindowActivity.this);
        String preview = cleaned.length() > 34 ? (cleaned.substring(0, 34) + "…") : cleaned;
        showBanner(sourceLabel + " → PTY: " + preview, false);
    }

    private void stopInlineVoice(boolean stopAndCommit) {
        if (usingSpeachesVoice && speachesClient != null) {
            if (stopAndCommit && speachesClient.isRecording()) {
                voiceListening = false;
                if (voiceWaveform != null) {
                    voiceWaveform.setActive(false);
                }
                if (voiceText != null) {
                    voiceText.setText("Transcribing (Whisper)…");
                }
                if (voiceStopBtn != null) {
                    voiceStopBtn.setText("Cancel");
                }
                speachesClient.stopAndTranscribe();
                return;
            }
            speachesClient.cancel();
            usingSpeachesVoice = false;
            voiceListening = false;
            setVoiceVisualsActive(false, null);
            return;
        }

        boolean wasActive = voiceListening || (voiceBar != null && voiceBar.getVisibility() == View.VISIBLE);
        voiceListening = false;
        if (wasActive) {
            setVoiceVisualsActive(false, null);
        }
        if (speechRecognizer != null) {
            try {
                if (stopAndCommit) {
                    speechRecognizer.stopListening();
                } else {
                    speechRecognizer.cancel();
                }
            } catch (Exception ignored) {}
        }
    }

    private void setVoiceVisualsActive(boolean active, String initialLabel) {
        if (voiceBar == null || keybarRow == null) return;
        if (active) {
            voiceText.setText(initialLabel != null ? initialLabel : "Listening…");
            if (voiceStopBtn != null) {
                voiceStopBtn.setText("Stop");
            }
            int base = getColor(R.color.m3_surface_container_highest);
            int fill = (base & 0x00FFFFFF) | 0xEB000000;
            voiceBar.setBackground(LiquidGlass.createGlassDrawable(this, fill, 22f, true));
            keybarRow.setVisibility(View.GONE);
            if (voiceBar.getVisibility() != View.VISIBLE) {
                voiceBar.setVisibility(View.VISIBLE);
                voiceBar.setTranslationY(dp(12));
                voiceBar.setAlpha(0f);
                voiceBar.animate().alpha(1f).setDuration(160L).start();
                SpringAnimator.animateTranslationY(voiceBar, 0f, 0f, 400f, 0.74f, null);
            }
            if (voiceWaveform != null) {
                voiceWaveform.setActive(true);
            }
        } else {
            if (voiceWaveform != null) {
                voiceWaveform.setActive(false);
            }
            if (voiceStopBtn != null) {
                voiceStopBtn.setText("Stop");
            }
            voiceBar.setVisibility(View.GONE);
            keybarRow.setVisibility(View.VISIBLE);
            keybarRow.setTranslationY(dp(8));
            keybarRow.setAlpha(0f);
            keybarRow.animate().alpha(1f).setDuration(150L).start();
            SpringAnimator.animateTranslationY(keybarRow, 0f, 0f, 420f, 0.78f, null);
        }
    }

    // -------------------------------------------------------------------------
    // 1-Tap Camera / Whiteboard Capture + Image Picker -> Focused Session PTY
    // -------------------------------------------------------------------------

    private void launchCameraCapture() {
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[] { Manifest.permission.CAMERA }, REQ_CAMERA_PERMISSION);
            showBanner("Grant camera permission for whiteboard capture", false);
            return;
        }
        deletePendingCaptureUri(pendingCameraCaptureUri);
        pendingCameraCaptureUri = null;

        try {
            ContentValues values = new ContentValues();
            values.put(MediaStore.Images.Media.DISPLAY_NAME,
                    "whiteboard_" + System.currentTimeMillis() + ".jpg");
            values.put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg");
            if (Build.VERSION.SDK_INT >= 29) {
                values.put(MediaStore.Images.Media.RELATIVE_PATH,
                        Environment.DIRECTORY_PICTURES + "/RexBridge");
            }
            Uri captureUri = getContentResolver().insert(
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values);
            if (captureUri == null) {
                Haptics.error(this);
                showBanner("Unable to prepare camera capture", true);
                return;
            }
            pendingCameraCaptureUri = captureUri;
            pendingUploadHost = getFocusedHost();
            pendingUploadSessionId = getFocusedSessionId();
            pendingUploadPane = focusedPane;
            Intent intent = new Intent(MediaStore.ACTION_IMAGE_CAPTURE);
            intent.putExtra(MediaStore.EXTRA_OUTPUT, captureUri);
            intent.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_READ_URI_PERMISSION);
            startActivityForResult(intent, REQ_CAPTURE_PHOTO);
        } catch (Exception e) {
            deletePendingCaptureUri(pendingCameraCaptureUri);
            pendingCameraCaptureUri = null;
            pendingUploadHost = null;
            pendingUploadSessionId = null;
            pendingUploadPane = 0;
            Haptics.error(this);
            showBanner("Camera unavailable", true);
        }
    }

    private void deletePendingCaptureUri(Uri uri) {
        if (uri == null) return;
        try {
            getContentResolver().delete(uri, null, null);
        } catch (Exception ignored) {}
    }

    private void launchImagePicker() {
        try {
            pendingUploadHost = getFocusedHost();
            pendingUploadSessionId = getFocusedSessionId();
            pendingUploadPane = focusedPane;
            Intent pick = new Intent(Intent.ACTION_GET_CONTENT);
            pick.setType("image/*");
            pick.addCategory(Intent.CATEGORY_OPENABLE);
            startActivityForResult(Intent.createChooser(pick, "Attach image to " + getFocusedTitle()), REQ_PICK_IMAGE);
        } catch (Exception e) {
            pendingUploadHost = null;
            pendingUploadSessionId = null;
            pendingUploadPane = 0;
            Haptics.error(this);
            showBanner("Unable to open image picker", true);
        }
    }

    private void uploadImageUriToSession(
            final Uri uri,
            final boolean deleteTempMediaStoreRow,
            final String explicitHost,
            final String explicitSid,
            final int explicitPane) {
        final String targetHost = (explicitHost != null && !explicitHost.isEmpty())
                ? explicitHost : getFocusedHost();
        final String targetSid = (explicitSid != null && !explicitSid.isEmpty())
                ? explicitSid : getFocusedSessionId();
        final int targetPane = (explicitSid != null && !explicitSid.isEmpty())
                ? explicitPane : focusedPane;
        showBanner(deleteTempMediaStoreRow ? "Processing whiteboard photo…" : "Uploading image…", false);

        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                try {
                    final String filename = deleteTempMediaStoreRow
                            ? ("whiteboard_" + (System.currentTimeMillis() % 100000L) + ".jpg")
                            : resolveDisplayName(uri);
                    final byte[] bytes;
                    try {
                        bytes = deleteTempMediaStoreRow
                                ? readCameraJpegWithDownscale(uri)
                                : readUriBytesBounded(uri, MAX_UPLOAD_BYTES);
                    } catch (IllegalArgumentException tooBig) {
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                Haptics.error(SessionWindowActivity.this);
                                showBanner("Image exceeds 8 MB limit", true);
                            }
                        });
                        return;
                    } catch (Throwable e) {
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                Haptics.error(SessionWindowActivity.this);
                                showBanner("Could not read image", true);
                            }
                        });
                        return;
                    }

                    if (bytes == null || bytes.length == 0) {
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                Haptics.error(SessionWindowActivity.this);
                                showBanner("Selected image was empty", true);
                            }
                        });
                        return;
                    }

                    final FleetModels.ActionResult res = FleetClient.uploadFile(
                            SessionWindowActivity.this, targetHost, targetSid, filename, bytes);
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            if (isFinishing() || isDestroyed()) return;
                            if (res.ok) {
                                Haptics.approve(SessionWindowActivity.this);
                                String remotePath = extractRemotePath(res.json);
                                boolean alreadyInjected = res.json != null && res.json.optBoolean("injected", false);
                                GhosttyTerminalView tv = (targetPane == 1 && isSecondaryVisible())
                                        ? secondaryGhosttyView : ghosttyView;
                                if (!remotePath.isEmpty() && !alreadyInjected) {
                                    if (tv != null) tv.scrollToBottom();
                                    sendToPane(targetPane, remotePath + " ");
                                    showBanner("Attached → " + remotePath, false);
                                } else if (!remotePath.isEmpty()) {
                                    showBanner("Attached " + filename + " → " + remotePath, false);
                                } else {
                                    showBanner("Uploaded " + filename + " ✓", false);
                                }
                            } else {
                                Haptics.error(SessionWindowActivity.this);
                                showBanner("Upload failed: " + res.message, true);
                            }
                        }
                    });
                } finally {
                    if (deleteTempMediaStoreRow) {
                        deletePendingCaptureUri(uri);
                    }
                }
            }
        });
    }

    private byte[] readCameraJpegWithDownscale(Uri uri) throws Exception {
        // First check raw size; if <= 6 MB, send crisp original JPEG directly
        try {
            byte[] raw = readUriBytesBounded(uri, CAMERA_DOWNSCALE_THRESHOLD_BYTES);
            if (raw != null && raw.length > 0) {
                return raw;
            }
        } catch (IllegalArgumentException overSixMb) {
            // Downscale via BitmapFactory when captured JPEG exceeds 6 MB
        }

        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        try (InputStream is = getContentResolver().openInputStream(uri)) {
            if (is == null) return null;
            BitmapFactory.decodeStream(is, null, bounds);
        }

        int srcW = bounds.outWidth;
        int srcH = bounds.outHeight;
        if (srcW <= 0 || srcH <= 0) {
            return readUriBytesBounded(uri, MAX_UPLOAD_BYTES);
        }

        int sampleSize = 1;
        int maxDim = 2048;
        while ((srcW / (sampleSize * 2)) >= maxDim || (srcH / (sampleSize * 2)) >= maxDim) {
            sampleSize *= 2;
        }
        if (sampleSize < 2) {
            sampleSize = 2;
        }

        BitmapFactory.Options decodeOpts = new BitmapFactory.Options();
        decodeOpts.inSampleSize = sampleSize;
        Bitmap bmp = null;
        try (InputStream is = getContentResolver().openInputStream(uri)) {
            if (is == null) return null;
            bmp = BitmapFactory.decodeStream(is, null, decodeOpts);
        }
        if (bmp == null) {
            return readUriBytesBounded(uri, MAX_UPLOAD_BYTES);
        }
        try {
            int quality = 85;
            while (quality >= 55) {
                ByteArrayOutputStream out = new ByteArrayOutputStream();
                bmp.compress(Bitmap.CompressFormat.JPEG, quality, out);
                byte[] encoded = out.toByteArray();
                if (encoded.length <= MAX_UPLOAD_BYTES) {
                    return encoded;
                }
                quality -= 15;
            }
            throw new IllegalArgumentException("exceeds limit");
        } finally {
            bmp.recycle();
        }
    }

    private String resolveDisplayName(Uri uri) {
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

    // -------------------------------------------------------------------------
    // Selection Copy Pill & Tap-to-Open URL
    // -------------------------------------------------------------------------

    private void showCopyPill(String text) {
        selectedTerminalText = text;
        copyPillText.setText("Copy (" + text.length() + ")");
        if (copyPill.getVisibility() != View.VISIBLE) {
            copyPill.setVisibility(View.VISIBLE);
            copyPill.setScaleX(0.88f);
            copyPill.setScaleY(0.88f);
            SpringAnimator.animateScale(copyPill, 1.0f, 420f, 0.72f);
        }
        mainHandler.removeCallbacks(hideCopyPillRunnable);
        mainHandler.postDelayed(hideCopyPillRunnable, 8000L);
    }

    private void hideCopyPill() {
        selectedTerminalText = "";
        copyPill.setVisibility(View.GONE);
        mainHandler.removeCallbacks(hideCopyPillRunnable);
    }

    private void handleTappedUrl(String rawUrl) {
        String url = rawUrl;
        if (url.startsWith("localhost:") || url.startsWith("127.0.0.1:")) {
            url = "http://" + url;
        }
        // Rewrite localhost:<port> through live Port Mesh if available
        if (url.startsWith("http://localhost:") || url.startsWith("http://127.0.0.1:")) {
            String mapped = resolveLocalhostViaPortMesh(url);
            if (mapped != null) {
                url = mapped;
            }
        }
        Haptics.tick(this);
        if (isUnfolded() && (url.startsWith("https://") || url.startsWith("http://"))) {
            openPortDrawer(url, url);
        } else {
            ChompyLauncher.openUrlInBrowser(this, url);
        }
    }

    private String resolveLocalhostViaPortMesh(String localUrl) {
        try {
            Uri uri = Uri.parse(localUrl);
            int port = uri.getPort();
            if (port <= 0) return null;
            FleetModels.FleetSnapshot snap = FleetClient.getCachedSnapshot(this);
            if (snap == null) return null;
            for (FleetModels.PortEntry p : snap.ports) {
                if (p.port == port) {
                    String base = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
                    if (base != null && !base.isEmpty()) {
                        String path = uri.getEncodedPath();
                        String query = uri.getEncodedQuery();
                        StringBuilder out = new StringBuilder(base);
                        if (path != null && !path.isEmpty() && !"/".equals(path)) {
                            if (base.endsWith("/") && path.startsWith("/")) {
                                out.append(path.substring(1));
                            } else {
                                out.append(path);
                            }
                        }
                        if (query != null && !query.isEmpty()) {
                            out.append('?').append(query);
                        }
                        return out.toString();
                    }
                }
            }
        } catch (Exception ignored) {}
        return null;
    }

    // -------------------------------------------------------------------------
    // Dynamic Island Expansion, Fold Session Rail & Port Mesh Drawer
    // -------------------------------------------------------------------------

    private void registerFleetReceiver() {
        if (receiverRegistered) return;
        IntentFilter filter = new IntentFilter(FleetMonitorService.ACTION_BROADCAST_UPDATE);
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(fleetUpdateReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(fleetUpdateReceiver, filter);
        }
        receiverRegistered = true;
    }

    private void unregisterFleetReceiver() {
        if (!receiverRegistered) return;
        try {
            unregisterReceiver(fleetUpdateReceiver);
        } catch (Exception ignored) {}
        receiverRegistered = false;
    }

    private void refreshFleetOverlays() {
        FleetModels.FleetSnapshot snap = FleetClient.getCachedSnapshot(this);
        refreshDynamicIslandAttention(snap);
        refreshPortsState(snap);
        if (isUnfolded()) {
            maybeRestoreSavedSecondaryPane();
            refreshFoldRail(snap);
        }
    }

    private void refreshDynamicIslandAttention(FleetModels.FleetSnapshot snap) {
        currentAttentionOther = null;
        if (snap != null) {
            String selfKey = currentSessionKey();
            String secKey = isSecondaryVisible() ? secondarySessionKey() : "";
            for (FleetModels.SessionInfo s : snap.sessions) {
                String k = s.uniqueKey();
                if (s.needsAttention() && !selfKey.equals(k) && !secKey.equals(k)) {
                    currentAttentionOther = s;
                    break;
                }
            }
        }
        if (currentAttentionOther == null) {
            if (islandExpanded) {
                collapseDynamicIsland();
            }
            lastExpandedAttentionKey = "";
            return;
        }

        boolean isError = "error".equalsIgnoreCase(currentAttentionOther.status);
        attentionDot.setBackgroundTintList(ColorStateList.valueOf(
                getColor(isError ? R.color.status_error : R.color.status_blocked)));
        attentionText.setText(currentAttentionOther.cleanTitle()
                + (isError ? " · error" : " · needs approval"));
        attentionApproveBtn.setVisibility(isError ? View.GONE : View.VISIBLE);

        String attentionKey = currentAttentionOther.uniqueKey() + "|" + currentAttentionOther.status;
        if (!islandExpanded) {
            expandDynamicIsland();
            lastExpandedAttentionKey = attentionKey;
        } else if (!attentionKey.equals(lastExpandedAttentionKey)) {
            lastExpandedAttentionKey = attentionKey;
            islandCapsule.setScaleX(0.98f);
            islandCapsule.setScaleY(0.97f);
            SpringAnimator.animateScale(islandCapsule, 1.0f, 380f, 0.72f);
            Haptics.tick(this);
        }
    }

    private void expandDynamicIsland() {
        islandExpanded = true;
        styleDynamicIsland(true);
        SpringAnimator.cancel(islandExpandRow);
        islandExpandRow.animate().cancel();
        islandExpandRow.setVisibility(View.VISIBLE);
        islandExpandRow.setTranslationY(-dp(12));
        islandExpandRow.setAlpha(0f);
        islandExpandRow.animate().alpha(1f).setDuration(180L).start();
        SpringAnimator.animateTranslationY(islandExpandRow, 0f, 0f, 380f, 0.72f, null);

        islandCapsule.setScaleX(0.97f);
        islandCapsule.setScaleY(0.96f);
        SpringAnimator.animateScale(islandCapsule, 1.0f, 360f, 0.70f);

        attentionDot.clearAnimation();
        AlphaAnimation pulse = new AlphaAnimation(1.0f, 0.35f);
        pulse.setDuration(900L);
        pulse.setRepeatMode(Animation.REVERSE);
        pulse.setRepeatCount(Animation.INFINITE);
        attentionDot.startAnimation(pulse);
        Haptics.tick(this);
    }

    private void collapseDynamicIsland() {
        islandExpanded = false;
        attentionDot.clearAnimation();
        SpringAnimator.cancel(islandExpandRow);
        islandExpandRow.animate().cancel();
        islandExpandRow.animate().alpha(0f).setDuration(130L).start();
        SpringAnimator.animateTranslationY(islandExpandRow, -dp(12), 0f, 440f, 0.85f, new Runnable() {
            @Override
            public void run() {
                if (!islandExpanded && islandExpandRow != null) {
                    islandExpandRow.setVisibility(View.GONE);
                    islandExpandRow.setTranslationY(0f);
                    islandExpandRow.setAlpha(1f);
                    styleDynamicIsland(false);
                }
            }
        });
    }

    private void refreshFoldRail(FleetModels.FleetSnapshot snap) {
        foldRail.removeAllViews();
        if (snap == null || snap.sessions.isEmpty()) return;

        final String selfKey = currentSessionKey();
        final String secKey = isSecondaryVisible() ? secondarySessionKey() : "";
        final String baseUrl = snap.activeBaseUrl != null ? snap.activeBaseUrl : activeBaseUrl;
        final RexSessionPool pool = RexSessionPool.getInstance(this);

        for (final FleetModels.SessionInfo s : snap.sessions) {
            final boolean isSelf = selfKey.equals(s.uniqueKey());
            final boolean isSecondary = !secKey.isEmpty() && secKey.equals(s.uniqueKey());
            final FrameLayout row = new FrameLayout(this);
            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, dp(52));
            rlp.bottomMargin = dp(4);
            row.setLayoutParams(rlp);
            row.setBackgroundResource(R.drawable.bg_row_ripple);

            if (isSelf || isSecondary) {
                View indicator = new View(this);
                FrameLayout.LayoutParams indLp = new FrameLayout.LayoutParams(dp(3), dp(isSelf ? 24 : 16));
                indLp.gravity = Gravity.START | Gravity.CENTER_VERTICAL;
                indicator.setLayoutParams(indLp);
                indicator.setBackgroundColor(getColor(isSelf ? R.color.m3_primary : R.color.m3_tertiary));
                row.addView(indicator);
            }

            ImageView iv = new ImageView(this);
            FrameLayout.LayoutParams ilp = new FrameLayout.LayoutParams(dp(42), dp(42));
            ilp.gravity = Gravity.CENTER;
            iv.setLayoutParams(ilp);
            iv.setAlpha((isSelf || isSecondary) ? 1.0f : 0.86f);
            boolean warm = pool.isWarmLive(s.uniqueKey());
            iv.setImageBitmap(SessionIconFactory.createIcon(
                    this, s.cleanTitle(), s.hostSlug(baseUrl), s.status, warm));
            row.addView(iv);

            if (!isSelf) {
                SpringAnimator.attachPressSpring(row, 0.92f);
                row.setOnClickListener(new View.OnClickListener() {
                    @Override
                    public void onClick(View v) {
                        Haptics.click(SessionWindowActivity.this);
                        if (isSecondary) {
                            setFocusedPane(1);
                            showBanner("Focused " + s.cleanTitle(), false);
                        } else {
                            SessionWindowActivity.launchFromView(
                                    SessionWindowActivity.this, s, baseUrl, row);
                        }
                    }
                });
                row.setOnLongClickListener(new View.OnLongClickListener() {
                    @Override
                    public boolean onLongClick(View v) {
                        Haptics.click(SessionWindowActivity.this);
                        // Open side-by-side right inside the 2-Pane Unfolded Canvas!
                        openSecondarySession(s, baseUrl);
                        return true;
                    }
                });
            }
            foldRail.addView(row);
        }

        // Subtle '+' spawn shortcut at bottom of the rail
        FrameLayout addWrap = new FrameLayout(this);
        LinearLayout.LayoutParams alp = new LinearLayout.LayoutParams(dp(40), dp(40));
        alp.topMargin = dp(6);
        addWrap.setLayoutParams(alp);
        addWrap.setBackgroundResource(R.drawable.bg_icon_circle);

        ImageView plus = new ImageView(this);
        FrameLayout.LayoutParams plp = new FrameLayout.LayoutParams(dp(18), dp(18));
        plp.gravity = Gravity.CENTER;
        plus.setLayoutParams(plp);
        plus.setImageResource(R.drawable.ic_plus);
        plus.setImageTintList(ColorStateList.valueOf(getColor(R.color.m3_on_surface_variant)));
        addWrap.addView(plus);
        SpringAnimator.attachPressSpring(addWrap, 0.90f);
        addWrap.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(SessionWindowActivity.this);
                showSpawnSheet();
            }
        });
        foldRail.addView(addWrap);
    }

    private void refreshPortsState(FleetModels.FleetSnapshot snap) {
        boolean hasPorts = snap != null && !snap.ports.isEmpty();
        portsBtn.setVisibility(hasPorts ? View.VISIBLE : View.GONE);
        if (portDrawer.getVisibility() == View.VISIBLE) {
            renderPortPills(snap);
        }
    }

    private void renderPortPills(FleetModels.FleetSnapshot snap) {
        portPillsRow.removeAllViews();
        if (snap == null || snap.ports.isEmpty()) return;
        for (final FleetModels.PortEntry p : snap.ports) {
            final String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
            if (url == null || url.isEmpty()) continue;
            final String label = ":" + p.port + (p.process.isEmpty() ? "" : " " + p.process);
            boolean active = url.equals(activePreviewUrl);

            TextView pill = new TextView(this);
            pill.setText(label);
            pill.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
            pill.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            pill.setBackgroundResource(active ? R.drawable.bg_m3_chip_active : R.drawable.bg_pill_filter);
            pill.setTextColor(getColor(active ? R.color.m3_on_primary_container : R.color.m3_on_surface_variant));
            pill.setPadding(dp(10), dp(5), dp(10), dp(5));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.setMarginEnd(dp(6));
            pill.setLayoutParams(lp);
            SpringAnimator.attachPressSpring(pill, 0.93f);
            pill.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.tick(SessionWindowActivity.this);
                    openPortDrawer(url, label);
                }
            });
            portPillsRow.addView(pill);
        }
    }

    private void openFirstOrPickPort() {
        FleetModels.FleetSnapshot snap = FleetClient.getCachedSnapshot(this);
        if (snap == null || snap.ports.isEmpty()) {
            showBanner("No live dev ports", false);
            return;
        }
        if (!activePreviewUrl.isEmpty()) {
            openPortDrawer(activePreviewUrl, portTitleView.getText().toString());
            return;
        }
        for (FleetModels.PortEntry p : snap.ports) {
            String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
            if (url != null && !url.isEmpty()) {
                String label = ":" + p.port + (p.process.isEmpty() ? "" : " · " + p.process);
                openPortDrawer(url, label);
                return;
            }
        }
        showBanner("No live dev ports", false);
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void openPortDrawer(String url, String label) {
        if (!portWebViewInitialized) {
            portWebViewInitialized = true;
            WebSettings settings = portWebView.getSettings();
            settings.setJavaScriptEnabled(true);
            settings.setDomStorageEnabled(true);
            settings.setLoadWithOverviewMode(true);
            settings.setUseWideViewPort(true);
            portWebView.setWebViewClient(new WebViewClient() {
                @Override
                public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                    return false;
                }
            });
        }
        activePreviewUrl = url;
        portTitleView.setText(label != null && !label.isEmpty() ? label : url);
        portDrawerDivider.setVisibility(View.VISIBLE);
        portDrawer.setVisibility(View.VISIBLE);
        renderPortPills(FleetClient.getCachedSnapshot(this));
        portWebView.loadUrl(url);
    }

    private void closePortDrawer() {
        portDrawer.setVisibility(View.GONE);
        portDrawerDivider.setVisibility(View.GONE);
    }

    // -------------------------------------------------------------------------
    // Material 3 Expressive Bottom Sheets (Zero AlertDialogs!)
    // -------------------------------------------------------------------------

    private void showMoreMenu() {
        final boolean speachesOn = BridgePrefs.isSpeachesEnabled(this);
        final boolean tabletopOn = isTabletopDeckEffective();

        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                "Side-by-Side Pane…",
                isUnfolded()
                        ? (isSecondaryVisible()
                                ? ("Active: " + secondaryTitle + " · pick or replace")
                                : "Open a second live terminal right beside this one")
                        : "Launch another session in Android Split-Screen",
                R.drawable.ic_split,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        showSplitPickerSheet();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Tabletop Deck",
                "Pocket Laptop keycaps + trackpad · " + (tabletopOn ? "On" : "Off"),
                R.drawable.ic_tune,
                tabletopOn ? R.color.status_ok : R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        toggleManualTabletopDeck();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                speachesOn ? "Voice Engine: Whisper (Tailnet)" : "Voice Engine: On-Device",
                speachesOn
                        ? (BridgePrefs.getSpeachesUrl(SessionWindowActivity.this) + " · tap to switch")
                        : "Android SpeechRecognizer · tap to switch to Whisper",
                R.drawable.ic_mic,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        boolean next = !BridgePrefs.isSpeachesEnabled(SessionWindowActivity.this);
                        BridgePrefs.setSpeachesEnabled(SessionWindowActivity.this, next);
                        Haptics.tick(SessionWindowActivity.this);
                        showBanner(next ? "Voice: Whisper (Tailnet)" : "Voice: On-Device", false);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Capture Photo / Whiteboard",
                "Snap photo, auto-downscale & inject remote path",
                R.drawable.ic_plus,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        launchCameraCapture();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Attach Screenshot / Image",
                "Pick gallery image & inject remote path into agent",
                R.drawable.ic_plus,
                R.color.m3_on_surface,
                new Runnable() {
                    @Override
                    public void run() {
                        launchImagePicker();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Reconnect live libghostty",
                "Refresh direct wss:// terminal stream",
                R.drawable.ic_terminal,
                R.color.m3_primary,
                new Runnable() {
                    @Override
                    public void run() {
                        RexSessionPool.PooledSession target = getFocusedPooledSession();
                        if (target != null) {
                            target.forceReconnect();
                        } else {
                            attachPoolSession();
                        }
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Paste Pixel Clipboard",
                "Bracketed paste straight into focused PTY",
                R.drawable.ic_clipboard,
                R.color.m3_on_surface,
                new Runnable() {
                    @Override
                    public void run() {
                        pasteClipboardToPty();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Live Ports Preview",
                "Inspect :3000 / :5173 beside terminal",
                R.drawable.ic_globe,
                R.color.status_ok,
                new Runnable() {
                    @Override
                    public void run() {
                        showLivePortsSheet();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Pull Fleet Clipboard → Pixel",
                "Copy shared fleet clipboard to Android",
                R.drawable.ic_clipboard,
                R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        pullClipboard();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Push Pixel Clipboard → Fleet",
                "Share Android clipboard across hosts",
                R.drawable.ic_send,
                R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        pushClipboard();
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Open in Chompy",
                "Hand off pane to Chompy client",
                R.drawable.ic_beam,
                R.color.m3_on_surface_variant,
                new Runnable() {
                    @Override
                    public void run() {
                        ChompyLauncher.openPane(SessionWindowActivity.this, hostId, sessionId, blockId);
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Close Session Window",
                "Disconnect pooled stream & remove Recents task",
                R.drawable.ic_close,
                R.color.m3_error,
                new Runnable() {
                    @Override
                    public void run() {
                        closeSessionWindow();
                    }
                }));

        M3BottomSheet.showActions(this, title, resolvedHost + " · " + status, items);
    }

    private void showLivePortsSheet() {
        FleetModels.FleetSnapshot snap = FleetClient.getCachedSnapshot(this);
        if (snap == null || snap.ports.isEmpty()) {
            showBanner("No live dev ports", false);
            return;
        }
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        for (final FleetModels.PortEntry p : snap.ports) {
            final String url = !p.tailnetUrl.isEmpty() ? p.tailnetUrl : p.pathUrl;
            if (url == null || url.isEmpty()) continue;
            String slug = FleetModels.canonicalHostSlug(p.host, false, snap.activeBaseUrl);
            final String label = ":" + p.port + (p.process.isEmpty() ? "" : " · " + p.process);
            items.add(new M3BottomSheet.ActionItem(
                    label,
                    (slug != null ? slug : p.host) + " · " + url,
                    R.drawable.ic_globe,
                    R.color.status_ok,
                    new Runnable() {
                        @Override
                        public void run() {
                            openPortDrawer(url, label);
                        }
                    }));
        }
        if (items.isEmpty()) {
            showBanner("No live dev ports", false);
            return;
        }
        M3BottomSheet.showActions(this, "Live Port Mesh", "Opens in slide-over preview drawer", items);
    }

    private void showSplitPickerSheet() {
        FleetModels.FleetSnapshot snap = FleetClient.getCachedSnapshot(this);
        if (snap == null || snap.sessions.isEmpty()) {
            showBanner("No other active sessions", false);
            return;
        }
        final String selfKey = currentSessionKey();
        final String baseUrl = snap.activeBaseUrl != null ? snap.activeBaseUrl : activeBaseUrl;
        final boolean useInAppCanvas = isUnfolded();
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();

        if (isSecondaryVisible()) {
            items.add(new M3BottomSheet.ActionItem(
                    "Close Secondary Pane",
                    "Return to full-width " + title,
                    R.drawable.ic_close,
                    R.color.m3_error,
                    new Runnable() {
                        @Override
                        public void run() {
                            closeSecondaryPane(true);
                        }
                    }));
        }

        for (final FleetModels.SessionInfo s : snap.sessions) {
            if (selfKey.equals(s.uniqueKey())) continue;
            items.add(new M3BottomSheet.ActionItem(
                    s.cleanTitle(),
                    s.resolvedHostName(baseUrl) + " · " + s.status,
                    R.drawable.ic_split,
                    R.color.m3_primary,
                    new Runnable() {
                        @Override
                        public void run() {
                            if (useInAppCanvas) {
                                openSecondarySession(s, baseUrl);
                            } else {
                                SessionWindowActivity.launchSplitAdjacent(SessionWindowActivity.this, s, baseUrl);
                            }
                        }
                    }));
        }
        if (items.isEmpty()) {
            showBanner("No other active sessions", false);
            return;
        }
        M3BottomSheet.showActions(
                this,
                "Side-by-Side Pane",
                useInAppCanvas
                        ? "Opens live beside primary terminal (drag divider to resize)"
                        : "Launches in native Android Split-Screen",
                items);
    }

    private void showSpawnSheet() {
        M3BottomSheet.showSpawnSheet(this, new M3BottomSheet.SpawnCallback() {
            @Override
            public void onSpawn(final String targetHost, final String agent, final String cwd) {
                showBanner("Spawning " + agent + " on " + targetHost + "…", false);
                FleetClient.runAsync(new Runnable() {
                    @Override
                    public void run() {
                        final FleetModels.ActionResult res = FleetClient.spawnSession(
                                SessionWindowActivity.this,
                                targetHost,
                                agent,
                                (cwd == null || cwd.trim().isEmpty()) ? "~" : cwd.trim(),
                                "",
                                "");
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                if (res.ok) {
                                    Haptics.approve(SessionWindowActivity.this);
                                } else {
                                    Haptics.error(SessionWindowActivity.this);
                                }
                                showBanner(res.ok ? ("Spawned " + agent) : ("Spawn failed: " + res.message), !res.ok);
                            }
                        });
                    }
                });
            }
        });
    }

    private void closeSessionWindow() {
        detachSecondaryPoolSession();
        secondaryPooledSession = null;
        RexSessionPool.PooledSession s = pooledSession;
        pooledSession = null;
        if (ghosttyView != null) {
            ghosttyView.detachNativeHandle();
        }
        if (s != null) {
            s.detachUi(poolListener);
            s.closeAndDestroy();
        } else if (!sessionId.isEmpty()) {
            RexSessionPool.getInstance(this).closeSession(currentSessionKey());
        }
        finishAndRemoveTask();
    }

    private void pasteClipboardToPty() {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm == null || !cm.hasPrimaryClip() || cm.getPrimaryClip() == null
                || cm.getPrimaryClip().getItemCount() == 0) {
            Haptics.error(this);
            showBanner("Pixel clipboard empty", true);
            return;
        }
        CharSequence cs = cm.getPrimaryClip().getItemAt(0).coerceToText(this);
        if (cs != null && cs.length() > 0) {
            String text = cs.toString();
            GhosttyTerminalView tv = getFocusedGhosttyView();
            if (tv != null) {
                tv.scrollToBottom();
            }
            RexSessionPool.PooledSession s = getFocusedPooledSession();
            if (s != null) {
                s.sendPaste(text);
            } else {
                sendFocusedInput(text);
            }
            Haptics.tick(this);
            showBanner("Pasted " + text.length() + " chars", false);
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
                                Haptics.approve(SessionWindowActivity.this);
                                showBanner("Pulled " + txt.length() + " chars", false);
                            } else {
                                showBanner("Fleet clipboard empty", false);
                            }
                        } else {
                            Haptics.error(SessionWindowActivity.this);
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
            Haptics.error(this);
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
                        if (res.ok) {
                            Haptics.approve(SessionWindowActivity.this);
                        } else {
                            Haptics.error(SessionWindowActivity.this);
                        }
                        showBanner(res.ok ? ("Pushed " + payload.length() + " chars")
                                : ("Push failed: " + res.message), !res.ok);
                    }
                });
            }
        });
    }

    private void showBanner(String msg, boolean err) {
        if (toastView == null) return;
        toastView.setText(msg);
        int bgColor = getColor(err ? R.color.m3_error_container : R.color.m3_primary_container);
        toastView.setBackground(LiquidGlass.createGlassDrawable(
                this, (bgColor & 0x00FFFFFF) | 0xEB000000, 18f, true));
        toastView.setTextColor(getColor(err ? R.color.m3_error : R.color.m3_on_primary_container));
        if (toastView.getVisibility() != View.VISIBLE) {
            toastView.setVisibility(View.VISIBLE);
            toastView.setScaleX(0.92f);
            toastView.setScaleY(0.92f);
            SpringAnimator.animateScale(toastView, 1.0f, 420f, 0.72f);
        }
        mainHandler.removeCallbacks(clearToastRunnable);
        mainHandler.postDelayed(clearToastRunnable, 2200L);
    }

    private static String safeStr(String v, String fallback) {
        return (v != null && !v.trim().isEmpty()) ? v.trim() : fallback;
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
