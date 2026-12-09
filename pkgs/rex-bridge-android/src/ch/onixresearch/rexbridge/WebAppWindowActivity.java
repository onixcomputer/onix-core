package ch.onixresearch.rexbridge;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.ActivityManager;
import android.app.ActivityOptions;
import android.content.Context;
import android.content.Intent;
import android.content.res.ColorStateList;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.drawable.ClipDrawable;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.LayerDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.ImageButton;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;
import android.window.OnBackInvokedCallback;
import android.window.OnBackInvokedDispatcher;

import java.util.List;
import java.util.Locale;

/**
 * Standalone pure matte Material 3 Web App window with zero-duplicate Android Recents
 * document identity, safe WebView configuration, and 1-tap Pin to Home.
 */
public final class WebAppWindowActivity extends Activity {
    public static final String EXTRA_URL = "url";
    public static final String EXTRA_TITLE = "title";

    private static final String STATE_URL = "state_webapp_url";
    private static final String STATE_TITLE = "state_webapp_title";

    private LinearLayout rootLayout;
    private LinearLayout topBar;
    private ImageButton backBtn;
    private TextView titleView;
    private TextView subtitleView;
    private ImageButton reloadBtn;
    private ImageButton pinBtn;
    private ImageButton browserBtn;
    private ProgressBar progressBar;
    private WebView webView;

    private String currentUrl = "";
    private String currentTitle = "Web App";
    private String lastTaskDescLabel = "";
    private Object backInvokedCallback = null;

    public static void launch(Context ctx, String title, String url, View anchorView) {
        if (ctx == null) return;
        String normalized = normalizeHttpUrl(url);
        if (normalized == null) return;

        String cleanTitle = (title != null && !title.trim().isEmpty())
                ? title.trim()
                : extractDomain(normalized);

        Intent intent = new Intent(ctx, WebAppWindowActivity.class);
        intent.setAction(Intent.ACTION_VIEW);
        intent.setData(Uri.parse("rex://webapp/" + Uri.encode(normalized)));
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT | Intent.FLAG_ACTIVITY_NEW_TASK);
        intent.putExtra(EXTRA_URL, normalized);
        intent.putExtra(EXTRA_TITLE, cleanTitle);

        if (anchorView != null && anchorView.getWidth() > 0 && anchorView.getHeight() > 0) {
            try {
                Bundle opts = ActivityOptions.makeClipRevealAnimation(
                        anchorView, 0, 0, anchorView.getWidth(), anchorView.getHeight()).toBundle();
                ctx.startActivity(intent, opts);
                return;
            } catch (Exception ignored) {
                // Fall back to standard launch below
            }
        }
        ctx.startActivity(intent);
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_webapp_window);

        bindViews();
        styleMaterial3Chrome();
        applyEdgeToEdgeInsets();
        configureWebView();
        wireControls();
        registerBackCallback();

        if (savedInstanceState != null) {
            String savedUrl = normalizeHttpUrl(savedInstanceState.getString(STATE_URL));
            String savedTitle = savedInstanceState.getString(STATE_TITLE);
            if (savedUrl != null) {
                currentUrl = savedUrl;
                currentTitle = (savedTitle != null && !savedTitle.trim().isEmpty())
                        ? savedTitle.trim()
                        : extractDomain(savedUrl);
                updateHeaderText(currentTitle, currentUrl);
                updateTaskDescription(currentTitle);
                updatePinButtonState();
                if (webView.restoreState(savedInstanceState) == null) {
                    webView.loadUrl(currentUrl);
                }
                return;
            }
        }

        loadFromIntent(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        loadFromIntent(intent);
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (webView != null) {
            webView.onResume();
        }
        updatePinButtonState();
    }

    @Override
    protected void onPause() {
        if (webView != null) {
            webView.onPause();
        }
        super.onPause();
    }

    @Override
    protected void onSaveInstanceState(Bundle outState) {
        super.onSaveInstanceState(outState);
        if (currentUrl != null && !currentUrl.isEmpty()) {
            outState.putString(STATE_URL, currentUrl);
        }
        if (currentTitle != null && !currentTitle.isEmpty()) {
            outState.putString(STATE_TITLE, currentTitle);
        }
        if (webView != null) {
            webView.saveState(outState);
        }
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        handleBackNavigation();
    }

    @Override
    protected void onDestroy() {
        unregisterBackCallback();
        if (webView != null) {
            try {
                if (webView.getParent() instanceof ViewGroup) {
                    ((ViewGroup) webView.getParent()).removeView(webView);
                }
                webView.setWebChromeClient(null);
                webView.setWebViewClient(new WebViewClient());
                webView.stopLoading();
                webView.loadUrl("about:blank");
                webView.clearHistory();
                webView.removeAllViews();
                webView.destroy();
            } catch (Exception ignored) {
            }
            webView = null;
        }
        super.onDestroy();
    }

    private void bindViews() {
        rootLayout = findViewById(R.id.webapp_root);
        topBar = findViewById(R.id.webapp_top_bar);
        backBtn = findViewById(R.id.webapp_btn_back);
        titleView = findViewById(R.id.webapp_title);
        subtitleView = findViewById(R.id.webapp_subtitle);
        reloadBtn = findViewById(R.id.webapp_btn_reload);
        pinBtn = findViewById(R.id.webapp_btn_pin);
        browserBtn = findViewById(R.id.webapp_btn_browser);
        progressBar = findViewById(R.id.webapp_progress);
        webView = findViewById(R.id.webapp_webview);
    }

    private void styleMaterial3Chrome() {
        // Pure matte Material 3 pill container: solid m3_surface_container, 24dp corners, zero sheen
        GradientDrawable barBg = new GradientDrawable();
        barBg.setShape(GradientDrawable.RECTANGLE);
        barBg.setCornerRadius(dp(24));
        barBg.setColor(getColor(R.color.m3_surface_container));
        topBar.setBackground(barBg);

        // Crisp programmatic Material 3 reload icon
        reloadBtn.setImageBitmap(createReloadIconBitmap(getColor(R.color.m3_on_surface_variant)));

        // Exact 2dp Material 3 horizontal progress track (m3_primary on m3_surface_container_highest)
        ColorDrawable track = new ColorDrawable(getColor(R.color.m3_surface_container_highest));
        ClipDrawable fill = new ClipDrawable(
                new ColorDrawable(getColor(R.color.m3_primary)),
                Gravity.START,
                ClipDrawable.HORIZONTAL);
        LayerDrawable layers = new LayerDrawable(new Drawable[] { track, fill });
        layers.setId(0, android.R.id.background);
        layers.setId(1, android.R.id.progress);
        progressBar.setProgressDrawable(layers);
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

    @SuppressLint("SetJavaScriptEnabled")
    private void configureWebView() {
        webView.setBackgroundColor(getColor(R.color.m3_surface));
        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setBuiltInZoomControls(true);
        settings.setDisplayZoomControls(false);
        settings.setUseWideViewPort(true);
        settings.setLoadWithOverviewMode(true);
        settings.setSupportMultipleWindows(false);
        settings.setJavaScriptCanOpenWindowsAutomatically(false);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        if (Build.VERSION.SDK_INT >= 33) {
            settings.setAlgorithmicDarkeningAllowed(true);
        }

        webView.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri uri = request != null ? request.getUrl() : null;
                if (uri == null) return false;
                String scheme = uri.getScheme() != null
                        ? uri.getScheme().toLowerCase(Locale.US)
                        : "";
                if ("http".equals(scheme) || "https".equals(scheme)) {
                    return false;
                }
                if ("intent".equals(scheme)) {
                    handleIntentSchemeUri(view, uri);
                    return true;
                }
                if ("tel".equals(scheme)
                        || "mailto".equals(scheme)
                        || "sms".equals(scheme)
                        || "smsto".equals(scheme)
                        || "geo".equals(scheme)) {
                    launchExternalUriSafely(uri);
                    return true;
                }
                // Block non-http(s) / unexpected schemes safely
                return true;
            }

            @Override
            public void onPageStarted(WebView view, String url, Bitmap favicon) {
                super.onPageStarted(view, url, favicon);
                String normalized = normalizeHttpUrl(url);
                if (normalized != null) {
                    currentUrl = normalized;
                    updateHeaderText(currentTitle, currentUrl);
                    updatePinButtonState();
                }
                if (progressBar != null) {
                    progressBar.setVisibility(View.VISIBLE);
                    if (progressBar.getProgress() < 12) {
                        progressBar.setProgress(12);
                    }
                }
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                super.onPageFinished(view, url);
                String normalized = normalizeHttpUrl(url);
                if (normalized != null) {
                    currentUrl = normalized;
                    updateHeaderText(currentTitle, currentUrl);
                    updatePinButtonState();
                }
                if (progressBar != null) {
                    progressBar.setProgress(100);
                    progressBar.setVisibility(View.GONE);
                }
            }
        });

        webView.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onReceivedTitle(WebView view, String title) {
                super.onReceivedTitle(view, title);
                if (title != null && !title.trim().isEmpty()) {
                    currentTitle = title.trim();
                    updateHeaderText(currentTitle, currentUrl);
                    updateTaskDescription(currentTitle);
                }
            }

            @Override
            public void onProgressChanged(WebView view, int newProgress) {
                super.onProgressChanged(view, newProgress);
                if (progressBar == null) return;
                if (newProgress <= 0 || newProgress >= 100) {
                    progressBar.setProgress(100);
                    progressBar.setVisibility(View.GONE);
                } else {
                    progressBar.setVisibility(View.VISIBLE);
                    progressBar.setProgress(Math.max(8, newProgress));
                }
            }
        });
    }

    private void wireControls() {
        SpringAnimator.attachPressSpring(backBtn, 0.90f);
        SpringAnimator.attachPressSpring(reloadBtn, 0.90f);
        SpringAnimator.attachPressSpring(pinBtn, 0.90f);
        SpringAnimator.attachPressSpring(browserBtn, 0.90f);

        backBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(WebAppWindowActivity.this);
                handleBackNavigation();
            }
        });
        backBtn.setOnLongClickListener(new View.OnLongClickListener() {
            @Override
            public boolean onLongClick(View v) {
                Haptics.click(WebAppWindowActivity.this);
                finish();
                return true;
            }
        });

        reloadBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(WebAppWindowActivity.this);
                if (webView == null) return;
                if (webView.getUrl() != null && !webView.getUrl().isEmpty()) {
                    webView.reload();
                } else if (currentUrl != null && !currentUrl.isEmpty()) {
                    webView.loadUrl(currentUrl);
                }
            }
        });

        pinBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                if (currentUrl == null || currentUrl.isEmpty()) return;
                String pinTitle = (currentTitle != null && !currentTitle.trim().isEmpty())
                        ? currentTitle.trim()
                        : extractDomain(currentUrl);
                BridgePrefs.addWebApp(WebAppWindowActivity.this, pinTitle, currentUrl);
                Haptics.approve(WebAppWindowActivity.this);
                updatePinButtonState();
                Toast.makeText(
                        WebAppWindowActivity.this,
                        "Pinned \"" + pinTitle + "\" to Home",
                        Toast.LENGTH_SHORT).show();
            }
        });

        browserBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(WebAppWindowActivity.this);
                if (currentUrl != null && !currentUrl.isEmpty()) {
                    ChompyLauncher.openUrlInBrowser(WebAppWindowActivity.this, currentUrl);
                }
            }
        });
    }

    private void loadFromIntent(Intent intent) {
        if (intent == null) {
            finish();
            return;
        }
        String rawUrl = intent.getStringExtra(EXTRA_URL);
        if ((rawUrl == null || rawUrl.trim().isEmpty()) && intent.getData() != null) {
            Uri data = intent.getData();
            String scheme = data.getScheme() != null ? data.getScheme().toLowerCase(Locale.US) : "";
            if ("http".equals(scheme) || "https".equals(scheme)) {
                rawUrl = data.toString();
            } else if ("rex".equals(scheme) && "webapp".equals(data.getHost())) {
                String path = data.getEncodedPath();
                if (path != null && path.length() > 1) {
                    rawUrl = Uri.decode(path.substring(1));
                }
            }
        }

        String normalized = normalizeHttpUrl(rawUrl);
        if (normalized == null) {
            Toast.makeText(this, "Invalid web app URL", Toast.LENGTH_SHORT).show();
            finish();
            return;
        }

        String requestedTitle = intent.getStringExtra(EXTRA_TITLE);
        String resolvedTitle = (requestedTitle != null && !requestedTitle.trim().isEmpty())
                ? requestedTitle.trim()
                : extractDomain(normalized);

        boolean urlChanged = !normalized.equals(currentUrl);
        currentUrl = normalized;
        currentTitle = resolvedTitle;
        updateHeaderText(currentTitle, currentUrl);
        updateTaskDescription(currentTitle);
        updatePinButtonState();

        if (webView != null && (urlChanged || webView.getUrl() == null)) {
            webView.loadUrl(currentUrl);
        }
    }

    private void handleBackNavigation() {
        if (webView != null && webView.canGoBack()) {
            webView.goBack();
        } else {
            finish();
        }
    }

    private void registerBackCallback() {
        if (Build.VERSION.SDK_INT >= 33) {
            OnBackInvokedCallback cb = new OnBackInvokedCallback() {
                @Override
                public void onBackInvoked() {
                    handleBackNavigation();
                }
            };
            backInvokedCallback = cb;
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    OnBackInvokedDispatcher.PRIORITY_DEFAULT,
                    cb);
        }
    }

    private void unregisterBackCallback() {
        if (Build.VERSION.SDK_INT >= 33 && backInvokedCallback instanceof OnBackInvokedCallback) {
            try {
                getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback(
                        (OnBackInvokedCallback) backInvokedCallback);
            } catch (Exception ignored) {
            }
            backInvokedCallback = null;
        }
    }

    private void updateHeaderText(String title, String url) {
        if (titleView != null) {
            titleView.setText(title != null && !title.isEmpty() ? title : "Web App");
        }
        if (subtitleView != null) {
            subtitleView.setText(extractDomain(url));
        }
    }

    private void updatePinButtonState() {
        if (pinBtn == null) return;
        boolean pinned = isCurrentUrlPinned();
        pinBtn.setImageResource(pinned ? R.drawable.ic_check : R.drawable.ic_plus);
        pinBtn.setImageTintList(ColorStateList.valueOf(
                getColor(pinned ? R.color.m3_primary : R.color.m3_on_surface_variant)));
        pinBtn.setContentDescription(pinned ? "Pinned to Home" : "Pin to Home");
    }

    private boolean isCurrentUrlPinned() {
        if (currentUrl == null || currentUrl.isEmpty()) return false;
        String target = stripTrailingSlash(currentUrl);
        try {
            List<BridgePrefs.WebAppItem> items = BridgePrefs.getWebApps(this);
            if (items != null) {
                for (BridgePrefs.WebAppItem item : items) {
                    if (item != null && item.url != null
                            && stripTrailingSlash(item.url).equalsIgnoreCase(target)) {
                        return true;
                    }
                }
            }
        } catch (Exception ignored) {
        }
        return false;
    }

    private void updateTaskDescription(String label) {
        String safeLabel = (label != null && !label.trim().isEmpty()) ? label.trim() : "Web App";
        if (safeLabel.equals(lastTaskDescLabel)) return;
        lastTaskDescLabel = safeLabel;
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                ActivityManager.TaskDescription td = new ActivityManager.TaskDescription.Builder()
                        .setLabel(safeLabel)
                        .setPrimaryColor(getColor(R.color.m3_surface))
                        .build();
                setTaskDescription(td);
            } else {
                applyLegacyTaskDescription(safeLabel);
            }
        } catch (Exception ignored) {
        }
    }

    @SuppressWarnings("deprecation")
    private void applyLegacyTaskDescription(String label) {
        setTaskDescription(new ActivityManager.TaskDescription(label));
    }

    private void handleIntentSchemeUri(WebView view, Uri uri) {
        try {
            Intent parsed = Intent.parseUri(uri.toString(), Intent.URI_INTENT_SCHEME);
            if (parsed == null) return;
            String fallback = normalizeHttpUrl(parsed.getStringExtra("browser_fallback_url"));
            String selfPkg = getPackageName();
            if (selfPkg.equals(parsed.getPackage())) {
                if (fallback != null && view != null) view.loadUrl(fallback);
                return;
            }
            String action = parsed.getAction();
            if (action != null && !Intent.ACTION_VIEW.equals(action)) {
                if (fallback != null && view != null) view.loadUrl(fallback);
                return;
            }
            Uri dataUri = parsed.getData();
            if (dataUri != null && dataUri.getScheme() != null) {
                String dataScheme = dataUri.getScheme().toLowerCase(Locale.US);
                if ("file".equals(dataScheme) || "content".equals(dataScheme)
                        || "javascript".equals(dataScheme) || "data".equals(dataScheme)
                        || "rex-mesh".equals(dataScheme) || "rex".equals(dataScheme)) {
                    if (fallback != null && view != null) view.loadUrl(fallback);
                    return;
                }
            }
            parsed.addCategory(Intent.CATEGORY_BROWSABLE);
            parsed.setComponent(null);
            parsed.setSelector(null);
            // Overwrite all untrusted launchFlags (stripping FLAG_GRANT_* and task-hijack flags)
            parsed.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            android.content.pm.ResolveInfo ri = getPackageManager().resolveActivity(
                    parsed, android.content.pm.PackageManager.MATCH_DEFAULT_ONLY);
            if (ri != null && ri.activityInfo != null && ri.activityInfo.exported
                    && !selfPkg.equals(ri.activityInfo.packageName)) {
                startActivity(parsed);
                return;
            }
            if (fallback != null && view != null) {
                view.loadUrl(fallback);
            }
        } catch (Exception ignored) {
        }
    }

    private void launchExternalUriSafely(Uri uri) {
        try {
            Intent external = new Intent(Intent.ACTION_VIEW, uri);
            external.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(external);
        } catch (Exception ignored) {
        }
    }

    private Bitmap createReloadIconBitmap(int color) {
        int size = Math.max(24, dp(20));
        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);
        float s = size / 24f;

        Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);
        stroke.setStyle(Paint.Style.STROKE);
        stroke.setColor(color);
        stroke.setStrokeWidth(2.0f * s);
        stroke.setStrokeCap(Paint.Cap.ROUND);
        stroke.setStrokeJoin(Paint.Join.ROUND);

        RectF arcBounds = new RectF(4.5f * s, 4.5f * s, 19.5f * s, 19.5f * s);
        c.drawArc(arcBounds, -45f, 295f, false, stroke);

        Path arrow = new Path();
        arrow.moveTo(15.2f * s, 4.3f * s);
        arrow.lineTo(19.6f * s, 4.3f * s);
        arrow.lineTo(19.6f * s, 8.7f * s);
        c.drawPath(arrow, stroke);
        return bmp;
    }

    private static String normalizeHttpUrl(String raw) {
        if (raw == null) return null;
        String trimmed = raw.trim();
        if (trimmed.isEmpty()) return null;
        String lower = trimmed.toLowerCase(Locale.US);
        if (lower.startsWith("http://") || lower.startsWith("https://")) {
            return trimmed;
        }
        // Reject explicit non-http schemes like javascript:, file:, content:, data:
        int colon = trimmed.indexOf(':');
        int slash = trimmed.indexOf('/');
        if (colon > 0 && (slash < 0 || colon < slash)) {
            String maybeScheme = lower.substring(0, colon);
            boolean looksLikeHostPort = !maybeScheme.isEmpty()
                    && (maybeScheme.contains(".") || "localhost".equals(maybeScheme));
            if (!looksLikeHostPort) {
                return null;
            }
        }
        return "https://" + trimmed;
    }

    private static String extractDomain(String url) {
        if (url == null || url.isEmpty()) return "";
        try {
            Uri uri = Uri.parse(url);
            String host = uri.getHost();
            if (host != null && !host.isEmpty()) {
                if (host.startsWith("www.")) {
                    host = host.substring(4);
                }
                int port = uri.getPort();
                if (port > 0 && port != 80 && port != 443) {
                    return host + ":" + port;
                }
                return host;
            }
        } catch (Exception ignored) {
        }
        return url;
    }

    private static String stripTrailingSlash(String url) {
        String s = url.trim();
        while (s.endsWith("/")) {
            s = s.substring(0, s.length() - 1);
        }
        return s;
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
