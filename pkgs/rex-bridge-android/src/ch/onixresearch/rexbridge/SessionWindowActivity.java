package ch.onixresearch.rexbridge;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.ActivityManager;
import android.app.ActivityOptions;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.Typeface;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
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

/**
 * Standalone native Android app window for an individual Rex session, powered by native
 * libghostty-vt (ARM64 SIMD JNI) and process-wide persistent {@link RexSessionPool}.
 *
 * Features a floating frosted-glass Dynamic Island capsule with inline spring-animated
 * cross-session approval expansion, hero clip-reveal launching, inline morphing 18-bar
 * live voice waveform dictation, direct screenshot/image upload to the agent, sticky
 * Material 3 modifier keys + cursor trackpad, selection copy with handle clearing,
 * tap-to-open URLs, unfolded Pixel 9 Pro Fold session rail + native split-screen, and
 * slide-over Port Mesh preview drawer.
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
    private static final int MAX_UPLOAD_BYTES = 8 * 1024 * 1024;

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    // Views — Dynamic Island Capsule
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

    // Terminal & Accessory Views
    private GhosttyTerminalView ghosttyView;
    private LinearLayout keybarRow;
    private LinearLayout keybar;
    private ImageButton voiceBtn;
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

    // Session identity
    private String host = "";
    private String hostId = "";
    private String sessionId = "";
    private String blockId = "";
    private String title = "Rex Session";
    private String hostSlug = "bd";
    private String resolvedHost = "britton-desktop";
    private String status = "idle";
    private String activeBaseUrl = "";

    // Persistent pool + live state
    private RexSessionPool.PooledSession pooledSession;
    private String lastTaskDescKey = "";
    private String selectedTerminalText = "";
    private FleetModels.SessionInfo currentAttentionOther;
    private String lastExpandedAttentionKey = "";
    private boolean islandExpanded = false;
    private boolean receiverRegistered = false;

    // Inline speech-to-PTY dictation
    private SpeechRecognizer speechRecognizer;
    private boolean voiceListening = false;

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
            toastView.setVisibility(View.GONE);
        }
    };

    private final Runnable hideCopyPillRunnable = new Runnable() {
        @Override
        public void run() {
            hideCopyPill();
        }
    };

    private final BroadcastReceiver fleetUpdateReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            if (isFinishing() || isDestroyed()) return;
            refreshFleetOverlays();
        }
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

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_session_window);

        bindViews();
        styleDynamicIsland(false);
        applyEdgeToEdgeInsets();
        buildKeybar();
        wireControls();
        loadFromIntent(getIntent());
        updateAdaptiveLayout(getResources().getConfiguration());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        detachPoolSession();
        setIntent(intent);
        hideCopyPill();
        lastExpandedAttentionKey = "";
        loadFromIntent(intent);
        attachPoolSession();
        refreshFleetOverlays();
    }

    @Override
    protected void onResume() {
        super.onResume();
        updateAdaptiveLayout(getResources().getConfiguration());
        attachPoolSession();
        registerFleetReceiver();
        refreshFleetOverlays();
    }

    @Override
    protected void onPause() {
        super.onPause();
        unregisterFleetReceiver();
        stopInlineVoice(false);
        detachPoolSession();
    }

    @Override
    protected void onDestroy() {
        mainHandler.removeCallbacksAndMessages(null);
        unregisterFleetReceiver();
        stopInlineVoice(false);
        if (voiceWaveform != null) {
            voiceWaveform.setActive(false);
        }
        if (speechRecognizer != null) {
            try {
                speechRecognizer.destroy();
            } catch (Exception ignored) {}
            speechRecognizer = null;
        }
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
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQ_PICK_IMAGE && resultCode == RESULT_OK && data != null) {
            Uri uri = data.getData();
            if (uri != null) {
                uploadImageUriToSession(uri);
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

        ghosttyView = findViewById(R.id.session_ghostty_view);
        keybarRow = findViewById(R.id.session_keybar_row);
        keybar = findViewById(R.id.session_keybar);
        voiceBtn = findViewById(R.id.session_btn_voice);
        voiceBar = findViewById(R.id.session_voice_bar);
        voiceWaveform = findViewById(R.id.session_voice_waveform);
        voiceText = findViewById(R.id.session_voice_text);
        voiceStopBtn = findViewById(R.id.session_voice_stop);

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

    private void styleDynamicIsland(boolean expanded) {
        if (islandCapsule == null) return;
        int base = getColor(R.color.m3_surface_container_high);
        int fill = (base & 0x00FFFFFF) | 0xE6000000;
        islandCapsule.setBackground(LiquidGlass.createGlassDrawable(this, fill, 26f, true));
        if (islandExpandRow != null) {
            int alertFill = (base & 0x00FFFFFF) | 0xF0000000;
            islandExpandRow.setBackground(LiquidGlass.createGlassDrawable(this, alertFill, 20f, true));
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

    private void updateAdaptiveLayout(Configuration cfg) {
        int sw = cfg != null ? cfg.screenWidthDp : getResources().getConfiguration().screenWidthDp;
        boolean unfolded = sw >= UNFOLDED_DP_THRESHOLD;

        int railVis = unfolded ? View.VISIBLE : View.GONE;
        foldRailScroll.setVisibility(railVis);
        foldRailDivider.setVisibility(railVis);
        if (unfolded) {
            refreshFoldRail(FleetClient.getCachedSnapshot(this));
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
        applyStatusDot(status, false);
        applyTaskDescription(false);
    }

    private String currentSessionKey() {
        return host + "/" + sessionId;
    }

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

        applyStatusDot(status, s.liveDirect);
        applyTaskDescription(s.liveDirect);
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

    private void applyStatusDot(String st, boolean liveStream) {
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

    private void sendToSession(String utf8Data) {
        if (utf8Data == null || utf8Data.isEmpty()) return;
        RexSessionPool.PooledSession s = pooledSession;
        if (s != null) {
            s.sendInput(utf8Data);
            return;
        }
        final String payload = utf8Data;
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                FleetClient.sendRawKeys(SessionWindowActivity.this, host, sessionId, payload);
            }
        });
    }

    private void buildKeybar() {
        keybar.removeAllViews();

        // Sticky Material 3 Modifier Chips (Ctrl / Alt / Shift)
        ctrlChip = addModifierChip("Ctrl", 0);
        altChip = addModifierChip("Alt", 1);
        shiftChip = addModifierChip("Shift", 2);

        // Tactile Cursor Trackpad Pill (drag finger to emit arrow keys!)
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
                ghosttyView.setPendingModifiers(ctrlLatched, altLatched, shiftLatched);
            }
        });
        keybar.addView(chip);
        return chip;
    }

    private void syncModifierVisuals() {
        applyChipVisual(ctrlChip, ctrlLatched);
        applyChipVisual(altChip, altLatched);
        applyChipVisual(shiftChip, shiftLatched);
    }

    private void applyChipVisual(TextView chip, boolean latched) {
        if (chip == null) return;
        chip.setBackgroundResource(latched ? R.drawable.bg_m3_chip_active : R.drawable.bg_key_cap);
        chip.setTextColor(getColor(latched ? R.color.m3_on_primary_container : R.color.m3_on_surface_variant));
    }

    private void clearModifiers() {
        if (!ctrlLatched && !altLatched && !shiftLatched) return;
        ctrlLatched = false;
        altLatched = false;
        shiftLatched = false;
        syncModifierVisuals();
        if (ghosttyView != null) {
            ghosttyView.setPendingModifiers(false, false, false);
        }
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

            @Override
            public boolean onTouch(View v, MotionEvent event) {
                switch (event.getActionMasked()) {
                    case MotionEvent.ACTION_DOWN:
                        anchorX = event.getRawX();
                        anchorY = event.getRawY();
                        moved = false;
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
                            boolean right = dx > 0;
                            anchorX += right ? stepPx : -stepPx;
                            dx = event.getRawX() - anchorX;
                            Haptics.tick(SessionWindowActivity.this);
                            ghosttyView.scrollToBottom();
                            sendToSession(applyModifiersToArrow(right ? 'C' : 'D'));
                        }
                        while (Math.abs(dy) >= stepPx) {
                            moved = true;
                            boolean down = dy > 0;
                            anchorY += down ? stepPx : -stepPx;
                            dy = event.getRawY() - anchorY;
                            Haptics.tick(SessionWindowActivity.this);
                            ghosttyView.scrollToBottom();
                            sendToSession(applyModifiersToArrow(down ? 'B' : 'A'));
                        }
                        return true;
                    case MotionEvent.ACTION_UP:
                    case MotionEvent.ACTION_CANCEL:
                        pad.setBackgroundResource(R.drawable.bg_key_cap);
                        pad.setTextColor(getColor(R.color.m3_primary));
                        SpringAnimator.animateScale(pad, 1.0f, 420f, 0.70f);
                        if (!moved && event.getActionMasked() == MotionEvent.ACTION_UP) {
                            Haptics.click(SessionWindowActivity.this);
                            ghosttyView.scrollToBottom();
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
                if ("y\r".equals(seq)) {
                    Haptics.approve(SessionWindowActivity.this);
                } else {
                    Haptics.tick(SessionWindowActivity.this);
                }
                if ("KBD".equals(seq)) {
                    ghosttyView.requestFocus();
                    InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
                    if (imm != null) {
                        imm.showSoftInput(ghosttyView, InputMethodManager.SHOW_IMPLICIT);
                    }
                    return;
                }
                ghosttyView.scrollToBottom();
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
                sendToSession(out);
            }
        });
        keybar.addView(btn);
    }

    private void wireControls() {
        ghosttyView.setListener(new GhosttyTerminalView.Listener() {
            @Override
            public void onTerminalResize(int cols, int rows, int cellWidthPx, int cellHeightPx) {
                RexSessionPool.PooledSession s = pooledSession;
                if (s != null) {
                    s.sendResize(cols, rows, cellWidthPx, cellHeightPx);
                }
            }

            @Override
            public void onTerminalInput(String utf8Bytes) {
                sendToSession(utf8Bytes);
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
        });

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
                showBanner("Approved ✓", false);
                sendToSession("y\r");
            }
        });

        beamBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.beam(SessionWindowActivity.this);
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
                if (voiceListening) {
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
                if (ghosttyView != null) {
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
    // Inline Morphing Voice Waveform Dictation -> Direct PTY Injection
    // -------------------------------------------------------------------------

    private void startInlineVoice() {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[] { Manifest.permission.RECORD_AUDIO }, REQ_RECORD_AUDIO);
            showBanner("Grant microphone permission for dictation", false);
            return;
        }
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            startActivity(new Intent(this, AssistActivity.class));
            return;
        }

        try {
            if (speechRecognizer == null) {
                speechRecognizer = SpeechRecognizer.createSpeechRecognizer(this);
                speechRecognizer.setRecognitionListener(new RecognitionListener() {
                    @Override
                    public void onReadyForSpeech(Bundle params) {
                        voiceText.setText("Listening…");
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
                                String cleaned = text.trim();
                                ghosttyView.scrollToBottom();
                                sendToSession(cleaned);
                                Haptics.approve(SessionWindowActivity.this);
                                String preview = cleaned.length() > 36
                                        ? (cleaned.substring(0, 36) + "…") : cleaned;
                                showBanner("Dictated → PTY: " + preview, false);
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

            voiceListening = true;
            setVoiceVisualsActive(true);
            speechRecognizer.startListening(intent);
        } catch (Exception e) {
            stopInlineVoice(false);
            startActivity(new Intent(this, AssistActivity.class));
        }
    }

    private void stopInlineVoice(boolean stopRecognizer) {
        boolean wasActive = voiceListening || (voiceBar != null && voiceBar.getVisibility() == View.VISIBLE);
        voiceListening = false;
        if (wasActive) {
            setVoiceVisualsActive(false);
        }
        if (speechRecognizer != null) {
            try {
                if (stopRecognizer) {
                    speechRecognizer.stopListening();
                } else {
                    speechRecognizer.cancel();
                }
            } catch (Exception ignored) {}
        }
    }

    private void setVoiceVisualsActive(boolean active) {
        if (voiceBar == null || keybarRow == null) return;
        if (active) {
            voiceText.setText("Listening…");
            int base = getColor(R.color.m3_surface_container_highest);
            int fill = (base & 0x00FFFFFF) | 0xEB000000;
            voiceBar.setBackground(LiquidGlass.createGlassDrawable(this, fill, 22f, true));
            keybarRow.setVisibility(View.GONE);
            voiceBar.setVisibility(View.VISIBLE);
            voiceBar.setTranslationY(dp(12));
            voiceBar.setAlpha(0f);
            voiceBar.animate().alpha(1f).setDuration(160L).start();
            SpringAnimator.animateTranslationY(voiceBar, 0f, 0f, 400f, 0.74f, null);
            if (voiceWaveform != null) {
                voiceWaveform.setActive(true);
            }
        } else {
            if (voiceWaveform != null) {
                voiceWaveform.setActive(false);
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
    // Attach Screenshot / Image Straight Into Agent
    // -------------------------------------------------------------------------

    private void launchImagePicker() {
        try {
            Intent pick = new Intent(Intent.ACTION_GET_CONTENT);
            pick.setType("image/*");
            pick.addCategory(Intent.CATEGORY_OPENABLE);
            startActivityForResult(Intent.createChooser(pick, "Attach image to " + title), REQ_PICK_IMAGE);
        } catch (Exception e) {
            Haptics.error(this);
            showBanner("Unable to open image picker", true);
        }
    }

    private void uploadImageUriToSession(final Uri uri) {
        showBanner("Uploading image…", false);
        FleetClient.runAsync(new Runnable() {
            @Override
            public void run() {
                final String filename = resolveDisplayName(uri);
                final byte[] bytes;
                try {
                    bytes = readUriBytesBounded(uri, MAX_UPLOAD_BYTES);
                } catch (IllegalArgumentException tooBig) {
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            Haptics.error(SessionWindowActivity.this);
                            showBanner("Image exceeds 8 MB limit", true);
                        }
                    });
                    return;
                } catch (Exception e) {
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
                        SessionWindowActivity.this, host, sessionId, filename, bytes);
                mainHandler.post(new Runnable() {
                    @Override
                    public void run() {
                        if (isFinishing() || isDestroyed()) return;
                        if (res.ok) {
                            Haptics.approve(SessionWindowActivity.this);
                            String remotePath = extractRemotePath(res.json);
                            boolean alreadyInjected = res.json != null && res.json.optBoolean("injected", false);
                            if (!remotePath.isEmpty() && !alreadyInjected) {
                                ghosttyView.scrollToBottom();
                                sendToSession(remotePath + " ");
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
            }
        });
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
            refreshFoldRail(snap);
        }
    }

    private void refreshDynamicIslandAttention(FleetModels.FleetSnapshot snap) {
        currentAttentionOther = null;
        if (snap != null) {
            String selfKey = currentSessionKey();
            for (FleetModels.SessionInfo s : snap.sessions) {
                if (s.needsAttention() && !selfKey.equals(s.uniqueKey())) {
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
        final String baseUrl = snap.activeBaseUrl != null ? snap.activeBaseUrl : activeBaseUrl;
        final RexSessionPool pool = RexSessionPool.getInstance(this);

        for (final FleetModels.SessionInfo s : snap.sessions) {
            final boolean isSelf = selfKey.equals(s.uniqueKey());
            final FrameLayout row = new FrameLayout(this);
            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, dp(52));
            rlp.bottomMargin = dp(4);
            row.setLayoutParams(rlp);
            row.setBackgroundResource(R.drawable.bg_row_ripple);

            if (isSelf) {
                View indicator = new View(this);
                FrameLayout.LayoutParams indLp = new FrameLayout.LayoutParams(dp(3), dp(24));
                indLp.gravity = Gravity.START | Gravity.CENTER_VERTICAL;
                indicator.setLayoutParams(indLp);
                indicator.setBackgroundColor(getColor(R.color.m3_primary));
                row.addView(indicator);
            }

            ImageView iv = new ImageView(this);
            FrameLayout.LayoutParams ilp = new FrameLayout.LayoutParams(dp(42), dp(42));
            ilp.gravity = Gravity.CENTER;
            iv.setLayoutParams(ilp);
            iv.setAlpha(isSelf ? 1.0f : 0.86f);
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
                        SessionWindowActivity.launchFromView(
                                SessionWindowActivity.this, s, baseUrl, row);
                    }
                });
                row.setOnLongClickListener(new View.OnLongClickListener() {
                    @Override
                    public boolean onLongClick(View v) {
                        Haptics.click(SessionWindowActivity.this);
                        SessionWindowActivity.launchSplitAdjacent(SessionWindowActivity.this, s, baseUrl);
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
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
        items.add(new M3BottomSheet.ActionItem(
                "Attach Screenshot / Image",
                "Upload image & inject remote path into agent",
                R.drawable.ic_plus,
                R.color.m3_primary,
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
                        if (pooledSession != null) {
                            pooledSession.forceReconnect();
                        } else {
                            attachPoolSession();
                        }
                    }
                }));
        items.add(new M3BottomSheet.ActionItem(
                "Paste Pixel Clipboard",
                "Bracketed paste straight into PTY",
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
                "Open Split-Screen Session",
                "Launch another session side-by-side",
                R.drawable.ic_split,
                R.color.m3_tertiary,
                new Runnable() {
                    @Override
                    public void run() {
                        showSplitPickerSheet();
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
        List<M3BottomSheet.ActionItem> items = new ArrayList<>();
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
                            SessionWindowActivity.launchSplitAdjacent(SessionWindowActivity.this, s, baseUrl);
                        }
                    }));
        }
        if (items.isEmpty()) {
            showBanner("No other active sessions", false);
            return;
        }
        M3BottomSheet.showActions(this, "Open Side-by-Side", "Launches in native Android Split-Screen", items);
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
            ghosttyView.scrollToBottom();
            RexSessionPool.PooledSession s = pooledSession;
            if (s != null) {
                s.sendPaste(text);
            } else {
                sendToSession(text);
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
