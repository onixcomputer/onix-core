package ch.onixresearch.rexbridge;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.util.AttributeSet;
import android.util.TypedValue;
import android.view.GestureDetector;
import android.view.HapticFeedbackConstants;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import android.view.View;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.view.inputmethod.InputMethodManager;

import java.nio.charset.StandardCharsets;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Hardware-accelerated Android View backed directly by native libghostty-vt (JNI).
 *
 * Supports:
 * - Bundled CaskaydiaMono Nerd Font (Regular/Bold/Italic/BoldItalic) with monospace fallback
 * - Full 24-bit TrueColor, 256-color palette, bold/italic/underline (single/curly/double)/strikethrough/faint/inverse
 * - Full multi-codepoint UTF-8 grapheme cluster rendering (ZWJ emojis, combining marks, Nerd Font icons)
 * - Procedural pixel-aligned Box-Drawing (U+2500..U+257F) & Block-Elements (U+2580..U+259F) rasterizer
 * - External pooled GhosttyNative handle attach/detach for 0ms instant session switching
 * - Sticky Ctrl/Alt/Shift modifiers + Kitty CSI-u Shift+Enter
 * - Native GHOSTSNP binary snapshot restore + live VT byte streaming
 * - Translucent right-edge scrollbar thumb when scrolled into scrollback
 * - Long-press word/line selection (with drag-extend) + tap-on-URL detection
 * - Pinch-to-zoom font sizing with automatic live grid reflow & resize callback
 */
public final class GhosttyTerminalView extends View {
    public interface Listener {
        void onTerminalResize(int cols, int rows, int cellWidthPx, int cellHeightPx);
        void onTerminalInput(String utf8Bytes);
        default void onTextSelected(String text) {}
        default void onUrlTapped(String url) {}
        default void onModifierConsumed() {}
    }

    private static final Pattern URL_PATTERN = Pattern.compile(
            "(https?://[^\\s<>()\\[\\]\"']+|localhost:[0-9]+[^\\s<>()\\[\\]\"']*)");

    /* Arm weight encoding: 0=none, 1=light, 2=heavy, 3=double.
     * Packed: left | (right << 2) | (up << 4) | (down << 6). */
    private static final int[] BOX_ARMS = new int[128];
    private static final int[] QUADRANT_BITS = {
            4,  // 2596 LL
            8,  // 2597 LR
            1,  // 2598 UL
            13, // 2599 UL|LL|LR
            9,  // 259A UL|LR
            7,  // 259B UL|UR|LL
            11, // 259C UL|UR|LR
            2,  // 259D UR
            6,  // 259E UR|LL
            14  // 259F UR|LL|LR
    };

    static {
        // Basic light/heavy horizontal & vertical
        setBox(0x00, 1, 1, 0, 0); // ─
        setBox(0x01, 2, 2, 0, 0); // ━
        setBox(0x02, 0, 0, 1, 1); // │
        setBox(0x03, 0, 0, 2, 2); // ┃
        // Corners: down-right (0C..0F)
        setBox(0x0C, 0, 1, 0, 1);
        setBox(0x0D, 0, 2, 0, 1);
        setBox(0x0E, 0, 1, 0, 2);
        setBox(0x0F, 0, 2, 0, 2);
        // Corners: down-left (10..13)
        setBox(0x10, 1, 0, 0, 1);
        setBox(0x11, 2, 0, 0, 1);
        setBox(0x12, 1, 0, 0, 2);
        setBox(0x13, 2, 0, 0, 2);
        // Corners: up-right (14..17)
        setBox(0x14, 0, 1, 1, 0);
        setBox(0x15, 0, 2, 1, 0);
        setBox(0x16, 0, 1, 2, 0);
        setBox(0x17, 0, 2, 2, 0);
        // Corners: up-left (18..1B)
        setBox(0x18, 1, 0, 1, 0);
        setBox(0x19, 2, 0, 1, 0);
        setBox(0x1A, 1, 0, 2, 0);
        setBox(0x1B, 2, 0, 2, 0);
        // Vertical + right tees (1C..23)
        setBox(0x1C, 0, 1, 1, 1);
        setBox(0x1D, 0, 2, 1, 1);
        setBox(0x1E, 0, 1, 2, 1);
        setBox(0x1F, 0, 1, 1, 2);
        setBox(0x20, 0, 1, 2, 2);
        setBox(0x21, 0, 2, 2, 1);
        setBox(0x22, 0, 2, 1, 2);
        setBox(0x23, 0, 2, 2, 2);
        // Vertical + left tees (24..2B)
        setBox(0x24, 1, 0, 1, 1);
        setBox(0x25, 2, 0, 1, 1);
        setBox(0x26, 1, 0, 2, 1);
        setBox(0x27, 1, 0, 1, 2);
        setBox(0x28, 1, 0, 2, 2);
        setBox(0x29, 2, 0, 2, 1);
        setBox(0x2A, 2, 0, 1, 2);
        setBox(0x2B, 2, 0, 2, 2);
        // Horizontal + down tees (2C..33)
        setBox(0x2C, 1, 1, 0, 1);
        setBox(0x2D, 2, 1, 0, 1);
        setBox(0x2E, 1, 2, 0, 1);
        setBox(0x2F, 2, 2, 0, 1);
        setBox(0x30, 1, 1, 0, 2);
        setBox(0x31, 2, 1, 0, 2);
        setBox(0x32, 1, 2, 0, 2);
        setBox(0x33, 2, 2, 0, 2);
        // Horizontal + up tees (34..3B)
        setBox(0x34, 1, 1, 1, 0);
        setBox(0x35, 2, 1, 1, 0);
        setBox(0x36, 1, 2, 1, 0);
        setBox(0x37, 2, 2, 1, 0);
        setBox(0x38, 1, 1, 2, 0);
        setBox(0x39, 2, 1, 2, 0);
        setBox(0x3A, 1, 2, 2, 0);
        setBox(0x3B, 2, 2, 2, 0);
        // Crosses (3C..4B)
        setBox(0x3C, 1, 1, 1, 1);
        setBox(0x3D, 2, 1, 1, 1);
        setBox(0x3E, 1, 2, 1, 1);
        setBox(0x3F, 2, 2, 1, 1);
        setBox(0x40, 1, 1, 2, 1);
        setBox(0x41, 1, 1, 1, 2);
        setBox(0x42, 1, 1, 2, 2);
        setBox(0x43, 2, 1, 2, 1);
        setBox(0x44, 1, 2, 2, 1);
        setBox(0x45, 2, 1, 1, 2);
        setBox(0x46, 1, 2, 1, 2);
        setBox(0x47, 2, 2, 2, 1);
        setBox(0x48, 2, 2, 1, 2);
        setBox(0x49, 2, 1, 2, 2);
        setBox(0x4A, 1, 2, 2, 2);
        setBox(0x4B, 2, 2, 2, 2);
        // Double lines & single/double hybrids (50..6C)
        setBox(0x50, 3, 3, 0, 0); // ═
        setBox(0x51, 0, 0, 3, 3); // ║
        setBox(0x52, 0, 3, 0, 1); // ╒
        setBox(0x53, 0, 1, 0, 3); // ╓
        setBox(0x54, 0, 3, 0, 3); // ╔
        setBox(0x55, 3, 0, 0, 1); // ╕
        setBox(0x56, 1, 0, 0, 3); // ╖
        setBox(0x57, 3, 0, 0, 3); // ╗
        setBox(0x58, 0, 3, 1, 0); // ╘
        setBox(0x59, 0, 1, 3, 0); // ╙
        setBox(0x5A, 0, 3, 3, 0); // ╚
        setBox(0x5B, 3, 0, 1, 0); // ╛
        setBox(0x5C, 1, 0, 3, 0); // ╜
        setBox(0x5D, 3, 0, 3, 0); // ╝
        setBox(0x5E, 0, 3, 1, 1); // ╞
        setBox(0x5F, 0, 1, 3, 3); // ╟
        setBox(0x60, 0, 3, 3, 3); // ╠
        setBox(0x61, 3, 0, 1, 1); // ╡
        setBox(0x62, 1, 0, 3, 3); // ╢
        setBox(0x63, 3, 0, 3, 3); // ╣
        setBox(0x64, 3, 3, 0, 1); // ╤
        setBox(0x65, 1, 1, 0, 3); // ╥
        setBox(0x66, 3, 3, 0, 3); // ╦
        setBox(0x67, 3, 3, 1, 0); // ╧
        setBox(0x68, 1, 1, 3, 0); // ╨
        setBox(0x69, 3, 3, 3, 0); // ╩
        setBox(0x6A, 3, 3, 1, 1); // ╪
        setBox(0x6B, 1, 1, 3, 3); // ╫
        setBox(0x6C, 3, 3, 3, 3); // ╬
        // Half lines & light/heavy transitions (74..7F)
        setBox(0x74, 1, 0, 0, 0); // ╴
        setBox(0x75, 0, 0, 1, 0); // ╵
        setBox(0x76, 0, 1, 0, 0); // ╶
        setBox(0x77, 0, 0, 0, 1); // ╷
        setBox(0x78, 2, 0, 0, 0); // ╸
        setBox(0x79, 0, 0, 2, 0); // ╹
        setBox(0x7A, 0, 2, 0, 0); // ╺
        setBox(0x7B, 0, 0, 0, 2); // ╻
        setBox(0x7C, 1, 2, 0, 0); // ╼
        setBox(0x7D, 0, 0, 1, 2); // ╽
        setBox(0x7E, 2, 1, 0, 0); // ╾
        setBox(0x7F, 0, 0, 2, 1); // ╿
    }

    private static void setBox(int off, int l, int r, int u, int d) {
        BOX_ARMS[off] = l | (r << 2) | (u << 4) | (d << 6);
    }

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final Paint bgPaint = new Paint();
    private final Paint boxPaint = new Paint();
    private final Paint boxCurvePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint cursorPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint decoPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint underlineStrokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint selectionPaint = new Paint();
    private final Paint scrollbarPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint handleFillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint handleRimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint handleShadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint loupeShadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint loupeBgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint loupeSheenPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint loupeBorderPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint loupeCaretPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint loupeTextPaint = new Paint(Paint.ANTI_ALIAS_FLAG);

    private final Path decoPath = new Path();
    private final Path boxPath = new Path();
    private final Path handlePath = new Path();
    private final Path loupeClipPath = new Path();
    private final RectF scratchRect = new RectF();
    private final RectF loupeRect = new RectF();

    private Typeface tfRegular = Typeface.MONOSPACE;
    private Typeface tfBold = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD);
    private Typeface tfItalic = Typeface.create(Typeface.MONOSPACE, Typeface.ITALIC);
    private Typeface tfBoldItalic = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD_ITALIC);

    private final int[] renderHeader = new int[10];
    private int[] renderCells = new int[80 * 40 * 4];
    private byte[] graphemeUtf8 = new byte[16384];
    private int[] graphemeMeta = new int[2048];
    private final int[] scrollbarInfo = new int[3];
    private final char[] glyphBuf = new char[2];
    private char[] rowRunBuf = new char[256];

    private long nativeHandle = 0;
    private boolean ownsHandle = false;
    private boolean previewMode = false;
    private Listener listener;

    private float normalFontSizeSp = 12.0f;
    private float fontSizeSp = 12.0f;
    private float cellWidth = 20f;
    private float cellHeight = 40f;
    private float baselineOffset = 30f;
    private int gridCols = 48;
    private int gridRows = 28;
    private int lastRenderedCols = 0;
    private int lastRenderedRows = 0;
    private int defaultFgRgb = 0xE6EDF3;
    private int defaultBgRgb = 0x000000;

    private float scrollAccumPx = 0f;
    private boolean cursorBlinkOn = true;

    private boolean pendingCtrl = false;
    private boolean pendingAlt = false;
    private boolean pendingShift = false;

    private static final int DRAG_NONE = 0;
    private static final int DRAG_START = 1;
    private static final int DRAG_END = 2;

    private boolean hasSelection = false;
    private int activeDragHandle = DRAG_NONE;
    private int selStartCol = 0;
    private int selStartRow = 0;
    private int selEndCol = 0;
    private int selEndRow = 0;
    private float startTipX = 0f;
    private float startTipY = 0f;
    private float endTipX = 0f;
    private float endTipY = 0f;
    private float startHandleCx = 0f;
    private float startHandleCy = 0f;
    private float endHandleCx = 0f;
    private float endHandleCy = 0f;
    private float dragTouchOffsetY = 0f;
    private float loupeTouchX = 0f;
    private float loupeTouchY = 0f;

    private int primaryAccentColor = 0xFFA8C7FA;
    private int selectionHighlightColor = 0x881B3A6B;
    private int scrollbarThumbColor = 0x88A8C7FA;
    private int loupeSurfaceColor = 0xF22B3344;

    private GestureDetector gestureDetector;
    private ScaleGestureDetector scaleDetector;

    private final Runnable cursorBlinkTask = new Runnable() {
        @Override
        public void run() {
            cursorBlinkOn = !cursorBlinkOn;
            postInvalidateOnAnimation();
            mainHandler.postDelayed(this, 650L);
        }
    };

    public GhosttyTerminalView(Context context) {
        super(context);
        init(context);
    }

    public GhosttyTerminalView(Context context, AttributeSet attrs) {
        super(context, attrs);
        init(context);
    }

    public GhosttyTerminalView(Context context, AttributeSet attrs, int defStyleAttr) {
        super(context, attrs, defStyleAttr);
        init(context);
    }

    private static Typeface loadFontOrFallback(Context ctx, String assetPath, Typeface fallback) {
        try {
            Typeface tf = Typeface.createFromAsset(ctx.getAssets(), assetPath);
            if (tf != null) return tf;
        } catch (Throwable ignored) {
            // Fall back cleanly to system monospace if asset missing in standalone harness.
        }
        return fallback;
    }

    private void init(Context ctx) {
        setFocusable(true);
        setFocusableInTouchMode(true);
        setBackgroundColor(0xFF000000);

        tfRegular = loadFontOrFallback(ctx, "fonts/nerd-regular.ttf", Typeface.MONOSPACE);
        tfBold = loadFontOrFallback(ctx, "fonts/nerd-bold.ttf", Typeface.create(tfRegular, Typeface.BOLD));
        tfItalic = loadFontOrFallback(ctx, "fonts/nerd-italic.ttf", Typeface.create(tfRegular, Typeface.ITALIC));
        tfBoldItalic = loadFontOrFallback(ctx, "fonts/nerd-bolditalic.ttf", Typeface.create(tfRegular, Typeface.BOLD_ITALIC));

        try {
            int pc = ctx.getColor(R.color.m3_primary_container);
            selectionHighlightColor = (pc & 0x00FFFFFF) | 0x99000000;
            int prim = ctx.getColor(R.color.m3_primary);
            primaryAccentColor = prim;
            scrollbarThumbColor = (prim & 0x00FFFFFF) | 0x88000000;
            int surf = ctx.getColor(R.color.m3_surface_container_highest);
            loupeSurfaceColor = (surf & 0x00FFFFFF) | 0xF2000000;
        } catch (Throwable ignored) {
            primaryAccentColor = 0xFFA8C7FA;
            selectionHighlightColor = 0x991B3A6B;
            scrollbarThumbColor = 0x88A8C7FA;
            loupeSurfaceColor = 0xF22B3344;
        }

        bgPaint.setStyle(Paint.Style.FILL);
        bgPaint.setAntiAlias(false);

        boxPaint.setStyle(Paint.Style.FILL);
        boxPaint.setAntiAlias(false);

        boxCurvePaint.setStyle(Paint.Style.STROKE);
        boxCurvePaint.setStrokeCap(Paint.Cap.BUTT);
        boxCurvePaint.setStrokeJoin(Paint.Join.ROUND);

        textPaint.setTypeface(tfRegular);
        textPaint.setSubpixelText(true);

        decoPaint.setStyle(Paint.Style.FILL);
        underlineStrokePaint.setStyle(Paint.Style.STROKE);
        underlineStrokePaint.setStrokeCap(Paint.Cap.ROUND);
        underlineStrokePaint.setStrokeJoin(Paint.Join.ROUND);

        cursorPaint.setStyle(Paint.Style.FILL);
        selectionPaint.setStyle(Paint.Style.FILL);
        selectionPaint.setColor(selectionHighlightColor);
        scrollbarPaint.setStyle(Paint.Style.FILL);
        scrollbarPaint.setColor(scrollbarThumbColor);

        handleFillPaint.setStyle(Paint.Style.FILL);
        handleFillPaint.setColor(primaryAccentColor);
        handleRimPaint.setStyle(Paint.Style.STROKE);
        handleRimPaint.setColor(0x55FFFFFF);
        handleRimPaint.setStrokeWidth(dp(1.0f));
        handleShadowPaint.setStyle(Paint.Style.FILL);
        handleShadowPaint.setColor(0x66000000);

        loupeShadowPaint.setStyle(Paint.Style.FILL);
        loupeShadowPaint.setColor(0x70000000);
        loupeBgPaint.setStyle(Paint.Style.FILL);
        loupeBgPaint.setColor(loupeSurfaceColor);
        loupeSheenPaint.setStyle(Paint.Style.FILL);
        loupeSheenPaint.setColor(0x1EFFFFFF);
        loupeBorderPaint.setStyle(Paint.Style.STROKE);
        loupeBorderPaint.setColor(primaryAccentColor);
        loupeBorderPaint.setStrokeWidth(dp(1.5f));
        loupeCaretPaint.setStyle(Paint.Style.FILL);
        loupeCaretPaint.setColor(primaryAccentColor);
        loupeTextPaint.setTypeface(tfRegular);
        loupeTextPaint.setSubpixelText(true);

        recomputeMetrics();

        if (GhosttyNative.isAvailable()) {
            nativeHandle = GhosttyNative.nativeCreate(gridCols, gridRows, defaultFgRgb, defaultBgRgb);
            ownsHandle = (nativeHandle != 0);
        }

        scaleDetector = new ScaleGestureDetector(ctx, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override
            public boolean onScale(ScaleGestureDetector detector) {
                if (previewMode) return false;
                float next = fontSizeSp * detector.getScaleFactor();
                next = Math.max(8.5f, Math.min(22.0f, next));
                if (Math.abs(next - fontSizeSp) > 0.15f) {
                    fontSizeSp = next;
                    normalFontSizeSp = next;
                    recomputeMetrics();
                    recomputeGrid(getWidth(), getHeight(), true);
                    invalidate();
                }
                return true;
            }
        });

        gestureDetector = new GestureDetector(ctx, new GestureDetector.SimpleOnGestureListener() {
            @Override
            public boolean onDown(MotionEvent e) {
                return !previewMode;
            }

            @Override
            public boolean onSingleTapUp(MotionEvent e) {
                if (previewMode) return false;
                if (hasSelection) {
                    clearSelection();
                    return true;
                }
                if (isMouseTrackingActive()) {
                    // Defer to onSingleTapConfirmed vs onDoubleTap so double-tap can open keyboard cleanly.
                    return true;
                }
                String tappedUrl = detectUrlAt(e.getX(), e.getY());
                if (tappedUrl != null && listener != null) {
                    listener.onUrlTapped(tappedUrl);
                    return true;
                }
                showSoftKeyboard();
                return true;
            }

            @Override
            public boolean onSingleTapConfirmed(MotionEvent e) {
                if (previewMode || hasSelection) return false;
                if (isMouseTrackingActive() && listener != null) {
                    int x = xToCol(e.getX()) + 1;
                    int y = yToRow(e.getY()) + 1;
                    Haptics.tick(getContext());
                    listener.onTerminalInput("\u001b[<0;" + x + ";" + y + "M\u001b[<0;" + x + ";" + y + "m");
                    return true;
                }
                return false;
            }

            @Override
            public boolean onDoubleTap(MotionEvent e) {
                if (previewMode) return false;
                if (hasSelection) {
                    clearSelection();
                    return true;
                }
                if (isMouseTrackingActive()) {
                    Haptics.click(getContext());
                    showSoftKeyboard();
                    return true;
                }
                return false;
            }

            @Override
            public void onLongPress(MotionEvent e) {
                if (previewMode) return;
                if (nativeHandle == 0 || lastRenderedCols <= 0 || lastRenderedRows <= 0) return;
                int col = xToCol(e.getX());
                int row = yToRow(e.getY());
                selectWordOrLineAt(col, row);
                if (hasSelection) {
                    activeDragHandle = DRAG_END;
                    dragTouchOffsetY = 0f;
                    loupeTouchX = e.getX();
                    loupeTouchY = e.getY();
                }
                Haptics.click(getContext());
                performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
                emitSelectedText();
            }

            @Override
            public boolean onScroll(MotionEvent e1, MotionEvent e2, float distanceX, float distanceY) {
                if (previewMode) return false;
                if (activeDragHandle != DRAG_NONE) return true;
                if (nativeHandle == 0 || cellHeight <= 0f) return false;
                if (hasSelection) {
                    clearSelection();
                }
                // Dragging finger down (distanceY < 0) scrolls UP into scrollback (negative delta).
                scrollAccumPx += distanceY;
                int rowsDelta = (int) (scrollAccumPx / cellHeight);
                if (rowsDelta != 0) {
                    scrollAccumPx -= rowsDelta * cellHeight;
                    if (isMouseTrackingActive()) {
                        int button = rowsDelta < 0 ? 64 : 65;
                        int steps = Math.min(6, Math.abs(rowsDelta));
                        float tx = (e2 != null) ? e2.getX() : (getWidth() * 0.5f);
                        float ty = (e2 != null) ? e2.getY() : (getHeight() * 0.5f);
                        sendSgrMouseWheel(button, tx, ty, steps);
                    } else if (listener != null && GhosttyNative.nativeIsAlternateScreen(nativeHandle)) {
                        sendAltScreenScroll(rowsDelta < 0, Math.min(5, Math.abs(rowsDelta)));
                    } else {
                        GhosttyNative.nativeScrollViewport(nativeHandle, rowsDelta);
                        postInvalidateOnAnimation();
                    }
                }
                return true;
            }

            @Override
            public boolean onFling(MotionEvent e1, MotionEvent e2, float velocityX, float velocityY) {
                if (previewMode) return false;
                if (activeDragHandle != DRAG_NONE) return true;
                if (nativeHandle == 0 || cellHeight <= 0f) return false;
                if (Math.abs(velocityY) > 600f) {
                    int lines = (int) (-velocityY / (cellHeight * 9f));
                    lines = Math.max(-24, Math.min(24, lines));
                    if (lines != 0) {
                        if (isMouseTrackingActive()) {
                            int button = lines < 0 ? 64 : 65;
                            int steps = Math.min(8, Math.abs(lines));
                            float tx = (e2 != null) ? e2.getX() : (getWidth() * 0.5f);
                            float ty = (e2 != null) ? e2.getY() : (getHeight() * 0.5f);
                            sendSgrMouseWheel(button, tx, ty, steps);
                        } else if (listener != null && GhosttyNative.nativeIsAlternateScreen(nativeHandle)) {
                            sendAltScreenScroll(lines < 0, Math.min(6, Math.abs(lines)));
                        } else {
                            GhosttyNative.nativeScrollViewport(nativeHandle, lines);
                            postInvalidateOnAnimation();
                        }
                    }
                    return true;
                }
                return false;
            }
        });
    }

    private void sendAltScreenScroll(boolean scrollUp, int steps) {
        if (listener == null || steps <= 0) return;
        String seq = scrollUp ? "\u001b[A" : "\u001b[B";
        if (steps == 1) {
            listener.onTerminalInput(seq);
            return;
        }
        StringBuilder sb = new StringBuilder(seq.length() * steps);
        for (int i = 0; i < steps; i++) {
            sb.append(seq);
        }
        listener.onTerminalInput(sb.toString());
    }

    private boolean isMouseTrackingActive() {
        return !previewMode && nativeHandle != 0 && GhosttyNative.nativeIsMouseTracking(nativeHandle);
    }

    private void showSoftKeyboard() {
        requestFocus();
        InputMethodManager imm = (InputMethodManager) getContext().getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null) {
            imm.showSoftInput(GhosttyTerminalView.this, InputMethodManager.SHOW_IMPLICIT);
        }
    }

    private void sendSgrMouseWheel(int button, float xPx, float yPx, int count) {
        if (listener == null || count <= 0) return;
        int x = xToCol(xPx) + 1;
        int y = yToRow(yPx) + 1;
        String seq = "\u001b[<" + button + ";" + x + ";" + y + "M";
        if (count == 1) {
            listener.onTerminalInput(seq);
            return;
        }
        StringBuilder sb = new StringBuilder(seq.length() * count);
        for (int i = 0; i < count; i++) {
            sb.append(seq);
        }
        listener.onTerminalInput(sb.toString());
    }

    public void setListener(Listener listener) {
        this.listener = listener;
    }

    /**
     * Enables compact read-only preview mode (7.5sp, no input/gestures/cursor-blink/resize)
     * for embedding live libghostty-vt mini-terminal cards directly on the Home screen.
     */
    public void setPreviewMode(boolean previewMode) {
        if (this.previewMode == previewMode) return;
        this.previewMode = previewMode;
        if (previewMode) {
            if (ownsHandle && nativeHandle != 0) {
                GhosttyNative.nativeDestroy(nativeHandle);
                nativeHandle = 0;
                ownsHandle = false;
            }
            fontSizeSp = 7.5f;
            setFocusable(false);
            setFocusableInTouchMode(false);
            mainHandler.removeCallbacks(cursorBlinkTask);
            cursorBlinkOn = false;
            clearSelection();
        } else {
            fontSizeSp = normalFontSizeSp;
            setFocusable(true);
            setFocusableInTouchMode(true);
            cursorBlinkOn = true;
            if (isAttachedToWindow()) {
                mainHandler.removeCallbacks(cursorBlinkTask);
                mainHandler.postDelayed(cursorBlinkTask, 650L);
            }
        }
        recomputeMetrics();
        if (!previewMode && getWidth() > 0 && getHeight() > 0) {
            recomputeGrid(getWidth(), getHeight(), true);
        }
        postInvalidateOnAnimation();
    }

    public boolean isPreviewMode() {
        return previewMode;
    }

    /**
     * Attaches an externally owned (pooled) GhosttyNative handle for 0ms instant switching.
     * Destroys any previously self-owned handle to prevent leaks.
     */
    public void attachNativeHandle(long handle) {
        if (ownsHandle && nativeHandle != 0 && nativeHandle != handle) {
            GhosttyNative.nativeDestroy(nativeHandle);
        }
        nativeHandle = handle;
        ownsHandle = false;
        clearSelection();
        if (nativeHandle != 0 && !previewMode) {
            GhosttyNative.nativeResize(nativeHandle, gridCols, gridRows, getCellWidthPx(), getCellHeightPx());
        }
        postInvalidateOnAnimation();
    }

    /**
     * Detaches the currently attached native handle without destroying it if externally owned.
     */
    public void detachNativeHandle() {
        clearSelection();
        if (!ownsHandle) {
            nativeHandle = 0;
            postInvalidateOnAnimation();
        }
    }

    /**
     * Releases any native handle (destroying it if self-owned) and stops cursor timers.
     */
    public void release() {
        clearSelection();
        mainHandler.removeCallbacks(cursorBlinkTask);
        if (ownsHandle && nativeHandle != 0) {
            GhosttyNative.nativeDestroy(nativeHandle);
        }
        nativeHandle = 0;
        ownsHandle = false;
    }

    public long getNativeHandle() {
        return nativeHandle;
    }

    public void requestRedraw() {
        postInvalidateOnAnimation();
    }

    public void setPendingModifiers(boolean ctrl, boolean alt, boolean shift) {
        this.pendingCtrl = ctrl;
        this.pendingAlt = alt;
        this.pendingShift = shift;
    }

    public void clearSelection() {
        if (hasSelection || activeDragHandle != DRAG_NONE) {
            hasSelection = false;
            activeDragHandle = DRAG_NONE;
            dragTouchOffsetY = 0f;
            postInvalidateOnAnimation();
        }
    }

    public int getGridCols() {
        return gridCols;
    }

    public int getGridRows() {
        return gridRows;
    }

    public int getCellWidthPx() {
        return Math.max(1, Math.round(cellWidth));
    }

    public int getCellHeightPx() {
        return Math.max(1, Math.round(cellHeight));
    }

    public boolean isNativeReady() {
        return nativeHandle != 0;
    }

    public void writeVtBytes(byte[] bytes, int offset, int len) {
        if (nativeHandle == 0 || bytes == null || len <= 0) return;
        GhosttyNative.nativeWriteVt(nativeHandle, bytes, offset, len);
        postInvalidateOnAnimation();
    }

    public void writeUtf8(String text) {
        if (text == null || text.isEmpty()) return;
        byte[] b = text.getBytes(StandardCharsets.UTF_8);
        writeVtBytes(b, 0, b.length);
    }

    public boolean restoreSnapshot(byte[] snapshotBytes, int len) {
        if (nativeHandle == 0 || snapshotBytes == null || len <= 0) return false;
        boolean ok = GhosttyNative.nativeRestoreSnapshot(nativeHandle, snapshotBytes, len);
        if (ok) {
            if (!previewMode) {
                GhosttyNative.nativeResize(nativeHandle, gridCols, gridRows, getCellWidthPx(), getCellHeightPx());
            }
            postInvalidateOnAnimation();
        }
        return ok;
    }

    public void resetTerminal() {
        if (nativeHandle == 0) return;
        clearSelection();
        GhosttyNative.nativeReset(nativeHandle);
        postInvalidateOnAnimation();
    }

    public void scrollToBottom() {
        if (nativeHandle == 0) return;
        GhosttyNative.nativeScrollToBottom(nativeHandle);
        postInvalidateOnAnimation();
    }

    public void destroyNative() {
        mainHandler.removeCallbacks(cursorBlinkTask);
        long h = nativeHandle;
        boolean owned = ownsHandle;
        nativeHandle = 0;
        ownsHandle = false;
        if (h != 0 && owned) {
            GhosttyNative.nativeDestroy(h);
        }
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        mainHandler.removeCallbacks(cursorBlinkTask);
        if (!previewMode) {
            mainHandler.postDelayed(cursorBlinkTask, 650L);
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        super.onDetachedFromWindow();
        mainHandler.removeCallbacks(cursorBlinkTask);
        if (previewMode && ownsHandle && nativeHandle != 0) {
            GhosttyNative.nativeDestroy(nativeHandle);
            nativeHandle = 0;
            ownsHandle = false;
        }
    }

    private float dp(float value) {
        return TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP, value, getResources().getDisplayMetrics());
    }

    private void recomputeMetrics() {
        float px = TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_SP, fontSizeSp, getResources().getDisplayMetrics());
        textPaint.setTextSize(px);
        textPaint.setTypeface(tfRegular);
        float w = textPaint.measureText("M");
        if (w < 4f) w = px * 0.6f;
        Paint.FontMetrics fm = textPaint.getFontMetrics();
        float h = (float) Math.ceil(fm.descent - fm.ascent + fm.leading + (previewMode ? 1f : 2f));
        if (h < 6f) h = px * 1.3f;
        cellWidth = w;
        cellHeight = h;
        baselineOffset = -fm.ascent + (previewMode ? 0.5f : 1f);
    }

    private void recomputeGrid(int width, int height, boolean notifyListener) {
        if (previewMode) return;
        int usableW = Math.max(0, width - getPaddingLeft() - getPaddingRight());
        int usableH = Math.max(0, height - getPaddingTop() - getPaddingBottom());
        if (usableW <= 0 || usableH <= 0 || cellWidth <= 0f || cellHeight <= 0f) return;

        int nextCols = Math.max(20, (int) Math.floor(usableW / cellWidth));
        int nextRows = Math.max(6, (int) Math.floor(usableH / cellHeight));
        boolean changed = (nextCols != gridCols || nextRows != gridRows);
        gridCols = nextCols;
        gridRows = nextRows;

        if (nativeHandle != 0) {
            GhosttyNative.nativeResize(nativeHandle, gridCols, gridRows, getCellWidthPx(), getCellHeightPx());
        }
        if (changed && notifyListener && listener != null) {
            listener.onTerminalResize(gridCols, gridRows, getCellWidthPx(), getCellHeightPx());
        }
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        if (!previewMode) {
            recomputeGrid(w, h, true);
        }
        invalidate();
    }

    private void normalizeSelectionOrder() {
        if (selStartRow > selEndRow || (selStartRow == selEndRow && selStartCol > selEndCol)) {
            int tr = selStartRow;
            selStartRow = selEndRow;
            selEndRow = tr;
            int tc = selStartCol;
            selStartCol = selEndCol;
            selEndCol = tc;
        }
    }

    private static float distSq(float x0, float y0, float x1, float y1) {
        float dx = x0 - x1;
        float dy = y0 - y1;
        return dx * dx + dy * dy;
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        if (previewMode) {
            return false;
        }

        int action = event.getActionMasked();
        float ex = event.getX();
        float ey = event.getY();

        if (action == MotionEvent.ACTION_DOWN) {
            scrollAccumPx = 0f;
            if (hasSelection) {
                float hitR = dp(32f);
                float hitRSq = hitR * hitR;
                float dStart = Math.min(
                        distSq(ex, ey, startHandleCx, startHandleCy),
                        distSq(ex, ey, startTipX, startTipY));
                float dEnd = Math.min(
                        distSq(ex, ey, endHandleCx, endHandleCy),
                        distSq(ex, ey, endTipX, endTipY));
                if (dStart <= hitRSq || dEnd <= hitRSq) {
                    normalizeSelectionOrder();
                    activeDragHandle = (dStart <= dEnd) ? DRAG_START : DRAG_END;
                    float anchorMidY = (activeDragHandle == DRAG_START)
                            ? (startTipY - cellHeight * 0.5f)
                            : (endTipY - cellHeight * 0.5f);
                    dragTouchOffsetY = Math.max(0f, Math.min(dp(36f), ey - anchorMidY));
                    loupeTouchX = ex;
                    loupeTouchY = ey;
                    Haptics.tick(getContext());
                    postInvalidateOnAnimation();
                    return true;
                }
            }
        }

        if (activeDragHandle != DRAG_NONE) {
            if (action == MotionEvent.ACTION_MOVE) {
                loupeTouchX = ex;
                loupeTouchY = ey;
                int targetCol = xToCol(ex);
                int targetRow = yToRow(ey - dragTouchOffsetY);
                boolean changed = false;
                if (activeDragHandle == DRAG_START) {
                    if (targetCol != selStartCol || targetRow != selStartRow) {
                        selStartCol = targetCol;
                        selStartRow = targetRow;
                        changed = true;
                        if (selStartRow > selEndRow || (selStartRow == selEndRow && selStartCol > selEndCol)) {
                            normalizeSelectionOrder();
                            activeDragHandle = DRAG_END;
                        }
                    }
                } else {
                    if (targetCol != selEndCol || targetRow != selEndRow) {
                        selEndCol = targetCol;
                        selEndRow = targetRow;
                        changed = true;
                        if (selStartRow > selEndRow || (selStartRow == selEndRow && selStartCol > selEndCol)) {
                            normalizeSelectionOrder();
                            activeDragHandle = DRAG_START;
                        }
                    }
                }
                if (changed) {
                    Haptics.tick(getContext());
                    emitSelectedText();
                }
                postInvalidateOnAnimation();
                return true;
            } else if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
                activeDragHandle = DRAG_NONE;
                dragTouchOffsetY = 0f;
                normalizeSelectionOrder();
                postInvalidateOnAnimation();
                emitSelectedText();
                return true;
            }
        }

        boolean handled = scaleDetector.onTouchEvent(event);
        if (!scaleDetector.isInProgress()) {
            handled = gestureDetector.onTouchEvent(event) || handled;
        }
        return handled || super.onTouchEvent(event);
    }

    private int xToCol(float x) {
        int cols = Math.max(1, lastRenderedCols > 0 ? lastRenderedCols : gridCols);
        int c = (int) Math.floor((x - getPaddingLeft()) / Math.max(1f, cellWidth));
        return Math.max(0, Math.min(cols - 1, c));
    }

    private int yToRow(float y) {
        int rows = Math.max(1, lastRenderedRows > 0 ? lastRenderedRows : gridRows);
        int r = (int) Math.floor((y - getPaddingTop()) / Math.max(1f, cellHeight));
        return Math.max(0, Math.min(rows - 1, r));
    }

    private boolean isCellWordChar(int row, int col) {
        if (row < 0 || row >= lastRenderedRows || col < 0 || col >= lastRenderedCols) return false;
        int idx = (row * lastRenderedCols + col) * 4;
        if (idx + 3 >= renderCells.length) return false;
        int cp = renderCells[idx];
        if (cp < 0) return true; // multi-codepoint grapheme
        if (cp <= 32) return false;
        return !Character.isWhitespace(cp);
    }

    private void selectWordOrLineAt(int col, int row) {
        int cols = lastRenderedCols;
        if (cols <= 0 || row < 0 || row >= lastRenderedRows) return;
        if (isCellWordChar(row, col)) {
            int start = col;
            while (start > 0 && isCellWordChar(row, start - 1)) start--;
            int end = col;
            while (end + 1 < cols && isCellWordChar(row, end + 1)) end++;
            hasSelection = true;
            selStartRow = row;
            selEndRow = row;
            selStartCol = start;
            selEndCol = end;
        } else {
            // Select whole non-empty trimmed line when long-pressing whitespace.
            int first = -1;
            int last = -1;
            for (int c = 0; c < cols; c++) {
                if (isCellWordChar(row, c)) {
                    if (first < 0) first = c;
                    last = c;
                }
            }
            if (first >= 0) {
                hasSelection = true;
                selStartRow = row;
                selEndRow = row;
                selStartCol = first;
                selEndCol = last;
            } else {
                hasSelection = false;
            }
        }
        postInvalidateOnAnimation();
    }

    private void emitSelectedText() {
        if (!hasSelection || nativeHandle == 0 || listener == null) return;
        String text = GhosttyNative.nativeGetViewportText(
                nativeHandle, selStartCol, selStartRow, selEndCol, selEndRow);
        if (text != null) {
            text = text.trim();
            if (!text.isEmpty()) {
                listener.onTextSelected(text);
            }
        }
    }

    private String detectUrlAt(float x, float y) {
        if (lastRenderedCols <= 0 || lastRenderedRows <= 0) return null;
        int col = xToCol(x);
        int row = yToRow(y);
        int rowOff = row * lastRenderedCols;
        if ((rowOff + lastRenderedCols) * 4 > renderCells.length) return null;

        // Build a column-indexed char row so Matcher start/end correspond directly to columns.
        char[] rowChars = new char[lastRenderedCols];
        for (int c = 0; c < lastRenderedCols; c++) {
            int cp = renderCells[(rowOff + c) * 4];
            if (cp > 32 && cp <= 0xFFFF) {
                rowChars[c] = (char) cp;
            } else {
                rowChars[c] = ' ';
            }
        }
        String line = new String(rowChars);
        Matcher m = URL_PATTERN.matcher(line);
        while (m.find()) {
            if (col >= m.start() && col < m.end()) {
                String url = m.group(1);
                if (url == null) continue;
                while (url.length() > 1) {
                    char last = url.charAt(url.length() - 1);
                    if (last == '.' || last == ',' || last == ';' || last == '!' || last == '?') {
                        url = url.substring(0, url.length() - 1);
                    } else {
                        break;
                    }
                }
                if (url.startsWith("localhost:")) {
                    return "http://" + url;
                }
                return url;
            }
        }
        return null;
    }

    @Override
    public boolean onCheckIsTextEditor() {
        return !previewMode;
    }

    private void clearAndNotifyModifiers() {
        if (pendingCtrl || pendingAlt || pendingShift) {
            pendingCtrl = false;
            pendingAlt = false;
            pendingShift = false;
            if (listener != null) {
                listener.onModifierConsumed();
            }
        }
    }

    private static int toCtrlChar(int ch) {
        if (ch >= 'a' && ch <= 'z') return ch - 'a' + 1;
        if (ch >= 'A' && ch <= 'Z') return ch - 'A' + 1;
        switch (ch) {
            case '@':
            case ' ':
                return 0;
            case '[':
                return 27;
            case '\\':
                return 28;
            case ']':
                return 29;
            case '^':
                return 30;
            case '_':
            case '/':
                return 31;
            case '?':
                return 127;
            default:
                return -1;
        }
    }

    private String applyPendingModifiersToCommittedText(String raw) {
        if (raw == null || raw.isEmpty()) return raw;
        if (!pendingCtrl && !pendingAlt && !pendingShift) return raw;

        boolean ctrl = pendingCtrl;
        boolean alt = pendingAlt;
        boolean shift = pendingShift;
        clearAndNotifyModifiers();

        if (shift && !ctrl && !alt && ("\r".equals(raw) || "\n".equals(raw))) {
            return "\u001b[13;2u";
        }

        char first = raw.charAt(0);
        String tail = raw.length() > 1 ? raw.substring(1) : "";
        String head;
        if (ctrl) {
            int mapped = toCtrlChar(first);
            if (mapped >= 0) {
                head = String.valueOf((char) mapped);
            } else {
                head = String.valueOf(first);
            }
            if (alt) head = "\u001b" + head;
        } else if (alt) {
            char c = (shift && first >= 'a' && first <= 'z') ? Character.toUpperCase(first) : first;
            head = "\u001b" + c;
        } else {
            // shift only
            char c = (first >= 'a' && first <= 'z') ? Character.toUpperCase(first) : first;
            head = String.valueOf(c);
        }
        return head + tail;
    }

    @Override
    public InputConnection onCreateInputConnection(EditorInfo outAttrs) {
        if (previewMode) {
            return null;
        }
        outAttrs.inputType = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD;
        outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN | EditorInfo.IME_ACTION_NONE;
        return new BaseInputConnection(this, false) {
            @Override
            public boolean commitText(CharSequence text, int newCursorPosition) {
                if (text != null && text.length() > 0 && listener != null) {
                    clearSelection();
                    scrollToBottom();
                    listener.onTerminalInput(applyPendingModifiersToCommittedText(text.toString()));
                }
                return true;
            }

            @Override
            public boolean deleteSurroundingText(int beforeLength, int afterLength) {
                if (beforeLength > 0 && listener != null) {
                    clearSelection();
                    boolean alt = pendingAlt;
                    clearAndNotifyModifiers();
                    StringBuilder sb = new StringBuilder(beforeLength + (alt ? 1 : 0));
                    if (alt) sb.append('\u001b');
                    for (int i = 0; i < beforeLength; i++) sb.append('\u007f');
                    listener.onTerminalInput(sb.toString());
                }
                return true;
            }

            @Override
            public boolean sendKeyEvent(KeyEvent event) {
                if (event != null && event.getAction() == KeyEvent.ACTION_DOWN) {
                    return handleTerminalKeyDown(event.getKeyCode(), event);
                }
                return super.sendKeyEvent(event);
            }
        };
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (previewMode) {
            return false;
        }
        if (handleTerminalKeyDown(keyCode, event)) {
            return true;
        }
        return super.onKeyDown(keyCode, event);
    }

    private static String csiArrowOrNav(char finalChar, boolean shift, boolean alt, boolean ctrl) {
        int mod = 1 + (shift ? 1 : 0) + (alt ? 2 : 0) + (ctrl ? 4 : 0);
        if (mod > 1) {
            return "\u001b[1;" + mod + finalChar;
        }
        return "\u001b[" + finalChar;
    }

    private boolean handleTerminalKeyDown(int keyCode, KeyEvent event) {
        if (listener == null) return false;
        if (KeyEvent.isModifierKey(keyCode)) return false;

        boolean ctrl = pendingCtrl || event.isCtrlPressed();
        boolean alt = pendingAlt || event.isAltPressed();
        boolean shift = pendingShift || event.isShiftPressed();
        boolean hadSticky = pendingCtrl || pendingAlt || pendingShift;

        String mapped = null;
        switch (keyCode) {
            case KeyEvent.KEYCODE_ENTER:
            case KeyEvent.KEYCODE_NUMPAD_ENTER:
                if (shift && !ctrl && !alt) {
                    mapped = "\u001b[13;2u";
                } else if (alt) {
                    mapped = "\u001b\r";
                } else {
                    mapped = "\r";
                }
                break;
            case KeyEvent.KEYCODE_DEL:
                mapped = alt ? "\u001b\u007f" : "\u007f";
                break;
            case KeyEvent.KEYCODE_FORWARD_DEL:
                mapped = "\u001b[3~";
                break;
            case KeyEvent.KEYCODE_TAB:
                mapped = shift ? "\u001b[Z" : "\t";
                break;
            case KeyEvent.KEYCODE_ESCAPE:
                mapped = "\u001b";
                break;
            case KeyEvent.KEYCODE_DPAD_UP:
                mapped = csiArrowOrNav('A', shift, alt, ctrl);
                break;
            case KeyEvent.KEYCODE_DPAD_DOWN:
                mapped = csiArrowOrNav('B', shift, alt, ctrl);
                break;
            case KeyEvent.KEYCODE_DPAD_RIGHT:
                mapped = csiArrowOrNav('C', shift, alt, ctrl);
                break;
            case KeyEvent.KEYCODE_DPAD_LEFT:
                mapped = csiArrowOrNav('D', shift, alt, ctrl);
                break;
            case KeyEvent.KEYCODE_MOVE_HOME:
                mapped = csiArrowOrNav('H', shift, alt, ctrl);
                break;
            case KeyEvent.KEYCODE_MOVE_END:
                mapped = csiArrowOrNav('F', shift, alt, ctrl);
                break;
            default: {
                int uni = event.getUnicodeChar();
                if (uni == 0 && (ctrl || alt)) {
                    uni = event.getUnicodeChar(0);
                }
                if (uni != 0 && !event.isSystem()) {
                    if (ctrl) {
                        int c = toCtrlChar(uni);
                        if (c >= 0) {
                            mapped = String.valueOf((char) c);
                        } else {
                            mapped = new String(Character.toChars(uni));
                        }
                        if (alt) mapped = "\u001b" + mapped;
                    } else {
                        if (pendingShift && uni >= 'a' && uni <= 'z') {
                            uni = Character.toUpperCase(uni);
                        }
                        mapped = new String(Character.toChars(uni));
                        if (alt) mapped = "\u001b" + mapped;
                    }
                }
                break;
            }
        }
        if (mapped != null) {
            clearSelection();
            if (hadSticky) {
                clearAndNotifyModifiers();
            }
            scrollToBottom();
            listener.onTerminalInput(mapped);
            return true;
        }
        return false;
    }

    @Override
    protected void onDraw(Canvas canvas) {
        if (nativeHandle == 0) {
            canvas.drawColor(0xFF000000);
            return;
        }

        int count = GhosttyNative.nativeRenderFrameEx(
                nativeHandle, renderHeader, renderCells, graphemeUtf8, graphemeMeta);
        if (count < 0) {
            int needed = (-count) * 4;
            if (needed > renderCells.length) {
                renderCells = new int[needed + 512];
            }
            count = GhosttyNative.nativeRenderFrameEx(
                    nativeHandle, renderHeader, renderCells, graphemeUtf8, graphemeMeta);
        }

        int cols = renderHeader[0];
        int rows = renderHeader[1];
        int defBg = renderHeader[3];
        int curX = renderHeader[4];
        int curY = renderHeader[5];
        boolean curVis = renderHeader[6] != 0;
        int curStyle = renderHeader[7];
        int curColor = renderHeader[8];

        lastRenderedCols = cols;
        lastRenderedRows = rows;

        canvas.drawColor(defBg);
        if (cols <= 0 || rows <= 0 || count <= 0) return;

        if (rowRunBuf.length < cols) {
            rowRunBuf = new char[cols + 32];
        }

        float padL = getPaddingLeft();
        float padT = getPaddingTop();
        float cw = cellWidth;
        float ch = cellHeight;
        float viewH = getHeight();

        // In compact Home-screen preview mode, follow the active/bottom output lines cleanly.
        float previewOffsetY = 0f;
        if (previewMode) {
            float usableH = Math.max(1f, viewH - padT - getPaddingBottom());
            int lastActiveRow = curVis ? Math.max(0, Math.min(rows - 1, curY)) : 0;
            for (int r = rows - 1; r > lastActiveRow; r--) {
                int rOff = r * cols;
                boolean nonEmpty = false;
                for (int c = 0; c < cols; c++) {
                    int cp = renderCells[(rOff + c) * 4];
                    if (cp != 0 && cp != ' ') {
                        nonEmpty = true;
                        break;
                    }
                }
                if (nonEmpty) {
                    lastActiveRow = r;
                    break;
                }
            }
            float contentBottom = (lastActiveRow + 1) * ch;
            if (contentBottom > usableH) {
                previewOffsetY = contentBottom - usableH;
            }
        }

        int selMinR = -1, selMaxR = -1, selMinC = 0, selMaxC = 0;
        if (hasSelection && !previewMode) {
            if (selStartRow < selEndRow || (selStartRow == selEndRow && selStartCol <= selEndCol)) {
                selMinR = selStartRow; selMinC = selStartCol;
                selMaxR = selEndRow; selMaxC = selEndCol;
            } else {
                selMinR = selEndRow; selMinC = selEndCol;
                selMaxR = selStartRow; selMaxC = selStartCol;
            }
        }

        int lastStyleBits = -1;

        for (int r = 0; r < rows; r++) {
            float top = padT + r * ch - previewOffsetY;
            float bot = top + ch;
            if (bot < 0f || top > viewH) {
                continue;
            }
            float baseY = top + baselineOffset;
            int rowOff = r * cols;

            // Pass 1: Coalesced background runs for blazing speed
            int c = 0;
            while (c < cols) {
                int bg = renderCells[(rowOff + c) * 4 + 2];
                int runEnd = c + 1;
                while (runEnd < cols && renderCells[(rowOff + runEnd) * 4 + 2] == bg) {
                    runEnd++;
                }
                if (bg != defBg) {
                    bgPaint.setColor(bg);
                    canvas.drawRect(
                            Math.round(padL + c * cw),
                            Math.round(top),
                            Math.round(padL + runEnd * cw),
                            Math.round(bot),
                            bgPaint);
                }
                c = runEnd;
            }

            // Selection overlay for this row (translucent m3_primary_container tint)
            if (hasSelection && !previewMode && r >= selMinR && r <= selMaxR) {
                int sc0 = (r == selMinR) ? Math.max(0, selMinC) : 0;
                int sc1 = (r == selMaxR) ? Math.min(cols - 1, selMaxC) : (cols - 1);
                if (sc0 <= sc1) {
                    canvas.drawRect(
                            padL + sc0 * cw, top,
                            padL + (sc1 + 1) * cw, bot,
                            selectionPaint);
                }
            }

            // Pass 2: Span-batched ASCII runs (5-10x fewer Skia calls with exact cellWidth advance),
            // and exact per-cell placement for Unicode/fallback/Nerd Font glyphs, multi-codepoint
            // graphemes, wide chars & procedural box/block art so fallback fonts never drift off-grid.
            int runLen = 0;
            float runStartX = 0f;
            int runFg = 0;
            int runFontBits = -1;

            for (c = 0; c < cols; c++) {
                int base = (rowOff + c) * 4;
                int cp = renderCells[base];
                int flags = renderCells[base + 3];
                if ((flags & (GhosttyNative.STYLE_SPACER_TAIL
                        | GhosttyNative.STYLE_SPACER_HEAD
                        | GhosttyNative.STYLE_INVISIBLE)) != 0) {
                    if (runLen > 0) {
                        lastStyleBits = applyFontStyle(runFontBits, lastStyleBits);
                        textPaint.setColor(runFg);
                        canvas.drawText(rowRunBuf, 0, runLen, runStartX, baseY, textPaint);
                        runLen = 0;
                    }
                    continue;
                }

                int fg = renderCells[base + 1];
                if ((flags & GhosttyNative.STYLE_FAINT) != 0) {
                    fg = (fg & 0x00FFFFFF) | 0x99000000;
                }
                int fontBits = flags & (GhosttyNative.STYLE_BOLD | GhosttyNative.STYLE_ITALIC);
                float x = padL + c * cw;
                float spanW = (flags & GhosttyNative.STYLE_WIDE) != 0 ? (cw * 2f) : cw;

                // Only batch printable ASCII (0x21..0x7E) guaranteed monospace in CaskaydiaMono & Droid Sans Mono;
                // non-ASCII symbols (Claude/Codex status icons, braille, arrows, Nerd Font, CJK) draw per-cell.
                boolean batchable = (cp > 32 && cp <= 0x7E)
                        && (flags & GhosttyNative.STYLE_WIDE) == 0;

                if (batchable) {
                    if (runLen > 0 && (fg != runFg || fontBits != runFontBits)) {
                        lastStyleBits = applyFontStyle(runFontBits, lastStyleBits);
                        textPaint.setColor(runFg);
                        canvas.drawText(rowRunBuf, 0, runLen, runStartX, baseY, textPaint);
                        runLen = 0;
                    }
                    if (runLen == 0) {
                        runStartX = x;
                        runFg = fg;
                        runFontBits = fontBits;
                    }
                    rowRunBuf[runLen++] = (char) cp;
                } else {
                    if (runLen > 0) {
                        lastStyleBits = applyFontStyle(runFontBits, lastStyleBits);
                        textPaint.setColor(runFg);
                        canvas.drawText(rowRunBuf, 0, runLen, runStartX, baseY, textPaint);
                        runLen = 0;
                    }
                    if (cp < 0) {
                        int gIdx = (-cp) - 1;
                        int metaBase = gIdx * 2;
                        if (metaBase + 1 < graphemeMeta.length) {
                            int gOff = graphemeMeta[metaBase];
                            int gLen = graphemeMeta[metaBase + 1];
                            if (gOff >= 0 && gLen > 0 && gOff + gLen <= graphemeUtf8.length) {
                                lastStyleBits = applyFontStyle(fontBits, lastStyleBits);
                                textPaint.setColor(fg);
                                String cluster = new String(graphemeUtf8, gOff, gLen, StandardCharsets.UTF_8);
                                canvas.drawText(cluster, x, baseY, textPaint);
                            }
                        }
                    } else if (cp >= 0x2500 && cp <= 0x259F) {
                        float xLeft = Math.round(x);
                        float xRight = Math.round(padL + (c + 1) * cw);
                        float yTop = Math.round(top);
                        float yBot = Math.round(bot);
                        if (!drawProceduralBoxOrBlock(canvas, cp, xLeft, yTop, xRight, yBot, fg)) {
                            lastStyleBits = applyFontStyle(fontBits, lastStyleBits);
                            textPaint.setColor(fg);
                            int nChars = Character.toChars(cp, glyphBuf, 0);
                            canvas.drawText(glyphBuf, 0, nChars, x, baseY, textPaint);
                        }
                    } else if (cp > 32) {
                        lastStyleBits = applyFontStyle(fontBits, lastStyleBits);
                        textPaint.setColor(fg);
                        int nChars = Character.toChars(cp, glyphBuf, 0);
                        canvas.drawText(glyphBuf, 0, nChars, x, baseY, textPaint);
                    }
                }

                if ((flags & GhosttyNative.STYLE_UNDERLINE) != 0) {
                    drawUnderline(canvas, x, bot, spanW, ch, fg, flags);
                }
                if ((flags & GhosttyNative.STYLE_STRIKETHROUGH) != 0) {
                    decoPaint.setColor(fg);
                    float mid = top + ch * 0.52f;
                    canvas.drawRect(x, mid, x + spanW, mid + 2f, decoPaint);
                }
            }
            if (runLen > 0) {
                lastStyleBits = applyFontStyle(runFontBits, lastStyleBits);
                textPaint.setColor(runFg);
                canvas.drawText(rowRunBuf, 0, runLen, runStartX, baseY, textPaint);
            }
        }

        if (previewMode) {
            return;
        }

        // Pass 3: Live Ghostty cursor
        if (curVis && cursorBlinkOn && curX >= 0 && curX < cols && curY >= 0 && curY < rows) {
            float cx = padL + curX * cw;
            float cy = padT + curY * ch;
            cursorPaint.setColor((curColor & 0x00FFFFFF) | 0xCC000000);
            if (curStyle == 0) { // Bar
                cursorPaint.setStyle(Paint.Style.FILL);
                canvas.drawRect(cx, cy + 2f, cx + Math.max(3f, cw * 0.16f), cy + ch - 2f, cursorPaint);
            } else if (curStyle == 2) { // Underline
                cursorPaint.setStyle(Paint.Style.FILL);
                canvas.drawRect(cx, cy + ch - 4f, cx + cw, cy + ch, cursorPaint);
            } else if (curStyle == 3) { // Hollow block
                cursorPaint.setStyle(Paint.Style.STROKE);
                cursorPaint.setStrokeWidth(2.5f);
                canvas.drawRect(cx + 1f, cy + 1f, cx + cw - 1f, cy + ch - 1f, cursorPaint);
            } else { // Block
                cursorPaint.setStyle(Paint.Style.FILL);
                canvas.drawRect(cx, cy, cx + cw, cy + ch, cursorPaint);
            }
        }

        // Pass 4: Translucent scrollbar thumb on right edge when scrolled up into scrollback
        if (GhosttyNative.nativeGetScrollbar(nativeHandle, scrollbarInfo)) {
            int total = scrollbarInfo[0];
            int offset = scrollbarInfo[1];
            int len = scrollbarInfo[2];
            if (total > len && len > 0 && (offset + len) < total) {
                float trackH = Math.max(1f, rows * ch);
                float minThumbH = dp(28f);
                float thumbH = Math.max(minThumbH, trackH * ((float) len / (float) total));
                if (thumbH > trackH) thumbH = trackH;
                float denom = (float) Math.max(1, total - len);
                float frac = Math.max(0f, Math.min(1f, (float) offset / denom));
                float thumbTop = padT + frac * (trackH - thumbH);
                float thumbW = dp(4f);
                float marginR = dp(3f);
                float thumbRight = getWidth() - marginR;
                float thumbLeft = thumbRight - thumbW;
                float radius = thumbW * 0.5f;
                scratchRect.set(thumbLeft, thumbTop, thumbRight, thumbTop + thumbH);
                canvas.drawRoundRect(scratchRect, radius, radius, scrollbarPaint);
            }
        }

        // Pass 5: Apple/Material You teardrop selection handles + floating magnifying glass loupe
        if (hasSelection && selMinR >= 0 && selMaxR >= 0) {
            drawSelectionHandles(canvas, padL, padT, cw, ch, cols, rows, selMinR, selMinC, selMaxR, selMaxC);
            if (activeDragHandle != DRAG_NONE) {
                drawMagnifierLoupe(canvas, cols, rows, selMinR, selMinC, selMaxR, selMaxC);
            }
        }
    }

    private void drawSelectionHandles(
            Canvas canvas, float padL, float padT, float cw, float ch,
            int cols, int rows, int selMinR, int selMinC, int selMaxR, int selMaxC) {
        int c0 = Math.max(0, Math.min(cols - 1, selMinC));
        int r0 = Math.max(0, Math.min(rows - 1, selMinR));
        int c1 = Math.max(0, Math.min(cols - 1, selMaxC));
        int r1 = Math.max(0, Math.min(rows - 1, selMaxR));

        float baseR = dp(10f);
        float caretHalfW = dp(1f);

        float ax = padL + c0 * cw;
        float aTop = padT + r0 * ch;
        float ay = aTop + ch;
        float startR = (activeDragHandle == DRAG_START) ? (baseR * 1.12f) : baseR;
        canvas.drawRect(ax - caretHalfW, aTop, ax + caretHalfW, ay, handleFillPaint);
        float drawStartY = Math.min(ay, Math.max(dp(4f), getHeight() - 2f * startR - dp(2f)));
        startTipX = ax;
        startTipY = drawStartY;
        drawTeardropHandle(canvas, ax, drawStartY, startR, true);

        float bx = padL + (c1 + 1) * cw;
        float bTop = padT + r1 * ch;
        float by = bTop + ch;
        float endR = (activeDragHandle == DRAG_END) ? (baseR * 1.12f) : baseR;
        canvas.drawRect(bx - caretHalfW, bTop, bx + caretHalfW, by, handleFillPaint);
        float drawEndY = Math.min(by, Math.max(dp(4f), getHeight() - 2f * endR - dp(2f)));
        endTipX = bx;
        endTipY = drawEndY;
        drawTeardropHandle(canvas, bx, drawEndY, endR, false);
    }

    private void drawTeardropHandle(Canvas canvas, float tipX, float tipY, float r, boolean isStart) {
        float edgePad = dp(2f);
        float viewW = getWidth();
        float bulbCx;
        float bulbCy;

        handlePath.reset();
        if (isStart && (tipX - 2f * r) >= edgePad) {
            // Canonical Material You left teardrop: sharp tip at (tipX, tipY), bulb down-left.
            bulbCx = tipX - r;
            bulbCy = tipY + r;
            handlePath.moveTo(tipX, tipY);
            handlePath.lineTo(tipX, tipY + r);
            scratchRect.set(tipX - 2f * r, tipY, tipX, tipY + 2f * r);
            handlePath.arcTo(scratchRect, 0f, 270f, false);
            handlePath.close();
        } else if (!isStart && (tipX + 2f * r) <= (viewW - edgePad)) {
            // Canonical Material You right teardrop: sharp tip at (tipX, tipY), bulb down-right.
            bulbCx = tipX + r;
            bulbCy = tipY + r;
            handlePath.moveTo(tipX, tipY);
            handlePath.lineTo(tipX + r, tipY);
            scratchRect.set(tipX, tipY, tipX + 2f * r, tipY + 2f * r);
            handlePath.arcTo(scratchRect, 270f, 270f, false);
            handlePath.close();
        } else {
            // Edge-safe symmetric vertical teardrop so handles at col 0 or col N-1 never clip.
            bulbCx = Math.max(r + edgePad, Math.min(viewW - r - edgePad, tipX));
            bulbCy = tipY + r * 1.414f;
            handlePath.moveTo(tipX, tipY);
            scratchRect.set(bulbCx - r, bulbCy - r, bulbCx + r, bulbCy + r);
            handlePath.arcTo(scratchRect, -45f, 270f, false);
            handlePath.close();
        }

        if (isStart) {
            startHandleCx = bulbCx;
            startHandleCy = bulbCy;
        } else {
            endHandleCx = bulbCx;
            endHandleCy = bulbCy;
        }

        // Subtle shadow + crisp m3_primary fill + top specular rim.
        canvas.save();
        canvas.translate(0f, dp(1.5f));
        canvas.drawPath(handlePath, handleShadowPaint);
        canvas.restore();

        canvas.drawPath(handlePath, handleFillPaint);
        canvas.drawPath(handlePath, handleRimPaint);
    }

    private void drawMagnifierLoupe(
            Canvas canvas, int cols, int rows,
            int selMinR, int selMinC, int selMaxR, int selMaxC) {
        int focusRow = (activeDragHandle == DRAG_START) ? selMinR : selMaxR;
        int focusCol = (activeDragHandle == DRAG_START) ? selMinC : selMaxC;
        if (focusRow < 0 || focusRow >= rows || focusCol < 0 || focusCol >= cols) return;

        float loupeW = dp(132f);
        float loupeH = dp(48f);
        float radius = loupeH * 0.5f;
        float margin = dp(8f);
        float viewW = getWidth();
        float viewH = getHeight();

        float left = loupeTouchX - loupeW * 0.5f;
        float maxLeft = Math.max(margin, viewW - loupeW - margin);
        left = Math.max(margin, Math.min(maxLeft, left));

        float top = loupeTouchY - dp(54f) - loupeH;
        if (top < margin) {
            top = Math.min(Math.max(margin, viewH - loupeH - margin), loupeTouchY + dp(44f));
        }

        // Soft ambient elevation shadow
        loupeRect.set(left, top + dp(3f), left + loupeW, top + loupeH + dp(3f));
        canvas.drawRoundRect(loupeRect, radius, radius, loupeShadowPaint);

        // Frosted Material You pill surface
        loupeRect.set(left, top, left + loupeW, top + loupeH);
        canvas.drawRoundRect(loupeRect, radius, radius, loupeBgPaint);

        // Clip interior for subtle top sheen + 1.45x zoomed text snippet + caret
        loupeClipPath.reset();
        loupeClipPath.addRoundRect(loupeRect, radius, radius, Path.Direction.CW);
        canvas.save();
        canvas.clipPath(loupeClipPath);

        // Soft top glass sheen strip
        canvas.drawRect(left, top, left + loupeW, top + loupeH * 0.42f, loupeSheenPaint);

        float zoom = 1.45f;
        float zCw = cellWidth * zoom;
        loupeTextPaint.setTextSize(textPaint.getTextSize() * zoom);
        loupeTextPaint.setTypeface(tfRegular);
        Paint.FontMetrics lfm = loupeTextPaint.getFontMetrics();
        float zBaseY = top + (loupeH - (lfm.descent - lfm.ascent)) * 0.5f - lfm.ascent;
        float caretX = left + loupeW * 0.5f;
        float anchorCol = (activeDragHandle == DRAG_START) ? focusCol : (focusCol + 1);
        int halfSpan = (int) Math.ceil((loupeW * 0.5f) / Math.max(1f, zCw)) + 1;
        int cStart = Math.max(0, focusCol - halfSpan);
        int cEnd = Math.min(cols - 1, focusCol + halfSpan);
        int rowOff = focusRow * cols;

        // Selection highlight strip inside the loupe for focusRow
        if (focusRow >= selMinR && focusRow <= selMaxR) {
            int rowSel0 = (focusRow == selMinR) ? Math.max(0, selMinC) : 0;
            int rowSel1 = (focusRow == selMaxR) ? Math.min(cols - 1, selMaxC) : (cols - 1);
            if (rowSel0 <= rowSel1) {
                float sx0 = caretX + (rowSel0 - anchorCol) * zCw;
                float sx1 = caretX + (rowSel1 + 1 - anchorCol) * zCw;
                canvas.drawRect(sx0, top + dp(7f), sx1, top + loupeH - dp(7f), selectionPaint);
            }
        }

        int loupeLastStyle = -1;
        for (int c = cStart; c <= cEnd; c++) {
            int base = (rowOff + c) * 4;
            if (base + 3 >= renderCells.length) break;
            int cp = renderCells[base];
            int flags = renderCells[base + 3];
            if ((flags & (GhosttyNative.STYLE_SPACER_TAIL
                    | GhosttyNative.STYLE_SPACER_HEAD
                    | GhosttyNative.STYLE_INVISIBLE)) != 0) {
                continue;
            }
            if (cp == 0 || cp == ' ') continue;

            int fg = renderCells[base + 1];
            if ((flags & GhosttyNative.STYLE_FAINT) != 0) {
                fg = (fg & 0x00FFFFFF) | 0x99000000;
            }
            int fontBits = flags & (GhosttyNative.STYLE_BOLD | GhosttyNative.STYLE_ITALIC);
            if (fontBits != loupeLastStyle) {
                if (fontBits == (GhosttyNative.STYLE_BOLD | GhosttyNative.STYLE_ITALIC)) {
                    loupeTextPaint.setTypeface(tfBoldItalic);
                } else if (fontBits == GhosttyNative.STYLE_BOLD) {
                    loupeTextPaint.setTypeface(tfBold);
                } else if (fontBits == GhosttyNative.STYLE_ITALIC) {
                    loupeTextPaint.setTypeface(tfItalic);
                } else {
                    loupeTextPaint.setTypeface(tfRegular);
                }
                loupeLastStyle = fontBits;
            }
            loupeTextPaint.setColor(fg);
            float cellX = caretX + (c - anchorCol) * zCw;

            if (cp < 0) {
                int gIdx = (-cp) - 1;
                int metaBase = gIdx * 2;
                if (metaBase + 1 < graphemeMeta.length) {
                    int gOff = graphemeMeta[metaBase];
                    int gLen = graphemeMeta[metaBase + 1];
                    if (gOff >= 0 && gLen > 0 && gOff + gLen <= graphemeUtf8.length) {
                        String cluster = new String(graphemeUtf8, gOff, gLen, StandardCharsets.UTF_8);
                        canvas.drawText(cluster, cellX, zBaseY, loupeTextPaint);
                    }
                }
            } else {
                int nChars = Character.toChars(cp, glyphBuf, 0);
                canvas.drawText(glyphBuf, 0, nChars, cellX, zBaseY, loupeTextPaint);
            }
        }

        // Crisp vertical caret indicator in m3_primary centered in the loupe
        float caretHalf = dp(1.1f);
        scratchRect.set(caretX - caretHalf, top + dp(8f), caretX + caretHalf, top + loupeH - dp(8f));
        canvas.drawRoundRect(scratchRect, caretHalf, caretHalf, loupeCaretPaint);

        canvas.restore();

        // Crisp m3_primary pill border drawn outside clip so edges stay razor sharp
        canvas.drawRoundRect(loupeRect, radius, radius, loupeBorderPaint);
    }

    private int applyFontStyle(int flags, int lastStyleBits) {
        int fontBits = flags & (GhosttyNative.STYLE_BOLD | GhosttyNative.STYLE_ITALIC);
        if (fontBits != lastStyleBits) {
            if (fontBits == (GhosttyNative.STYLE_BOLD | GhosttyNative.STYLE_ITALIC)) {
                textPaint.setTypeface(tfBoldItalic);
            } else if (fontBits == GhosttyNative.STYLE_BOLD) {
                textPaint.setTypeface(tfBold);
            } else if (fontBits == GhosttyNative.STYLE_ITALIC) {
                textPaint.setTypeface(tfItalic);
            } else {
                textPaint.setTypeface(tfRegular);
            }
        }
        return fontBits;
    }

    private void drawUnderline(Canvas canvas, float x, float bot, float spanW, float ch, int fg, int flags) {
        if ((flags & GhosttyNative.STYLE_UNDERLINE_CURLY) != 0) {
            underlineStrokePaint.setColor(fg);
            underlineStrokePaint.setStrokeWidth(Math.max(1.5f, ch * 0.055f));
            float amp = Math.max(1.6f, ch * 0.065f);
            float midY = bot - amp - 0.8f;
            float halfWave = Math.max(3.5f, cellWidth * 0.35f);
            decoPath.reset();
            decoPath.moveTo(x, midY);
            float curX = x;
            boolean up = true;
            while (curX < x + spanW) {
                float nextX = Math.min(x + spanW, curX + halfWave);
                float ctrlX = (curX + nextX) * 0.5f;
                float ctrlY = up ? (midY - amp) : (midY + amp);
                decoPath.quadTo(ctrlX, ctrlY, nextX, midY);
                curX = nextX;
                up = !up;
            }
            canvas.drawPath(decoPath, underlineStrokePaint);
        } else if ((flags & GhosttyNative.STYLE_UNDERLINE_DOUBLE) != 0) {
            decoPaint.setColor(fg);
            float t = Math.max(1.2f, ch * 0.045f);
            canvas.drawRect(x, bot - t * 3.2f, x + spanW, bot - t * 2.2f, decoPaint);
            canvas.drawRect(x, bot - t * 1.1f, x + spanW, bot - t * 0.1f, decoPaint);
        } else {
            decoPaint.setColor(fg);
            canvas.drawRect(x, bot - 2.5f, x + spanW, bot - 0.5f, decoPaint);
        }
    }

    private boolean drawProceduralBoxOrBlock(
            Canvas canvas, int cp, float x0, float y0, float x1, float y1, int fg) {
        float w = x1 - x0;
        float h = y1 - y0;
        if (w <= 0f || h <= 0f) return false;

        // Block Elements U+2580..U+259F
        if (cp >= 0x2580 && cp <= 0x259F) {
            return drawBlockElement(canvas, cp, x0, y0, x1, y1, w, h, fg);
        }

        // Box Drawing U+2500..U+257F
        int off = cp - 0x2500;
        float lightW = Math.max(1.5f, Math.round(w * 0.11f));
        float heavyW = Math.max(lightW * 2f, Math.round(w * 0.22f));
        float cx = Math.round((x0 + x1) * 0.5f);
        float cy = Math.round((y0 + y1) * 0.5f);

        // Rounded corners: ╭ ╮ ╯ ╰ (U+256D..U+2570)
        if (cp >= 0x256D && cp <= 0x2570) {
            boxCurvePaint.setColor(fg);
            boxCurvePaint.setStrokeWidth(lightW);
            float rad = Math.min(w, h) * 0.5f;
            boxPath.reset();
            if (cp == 0x256D) { // ╭ down + right
                boxPath.moveTo(cx, y1);
                boxPath.lineTo(cx, cy + rad);
                boxPath.quadTo(cx, cy, cx + rad, cy);
                boxPath.lineTo(x1, cy);
            } else if (cp == 0x256E) { // ╮ down + left
                boxPath.moveTo(cx, y1);
                boxPath.lineTo(cx, cy + rad);
                boxPath.quadTo(cx, cy, cx - rad, cy);
                boxPath.lineTo(x0, cy);
            } else if (cp == 0x256F) { // ╯ up + left
                boxPath.moveTo(cx, y0);
                boxPath.lineTo(cx, cy - rad);
                boxPath.quadTo(cx, cy, cx - rad, cy);
                boxPath.lineTo(x0, cy);
            } else { // ╰ up + right
                boxPath.moveTo(cx, y0);
                boxPath.lineTo(cx, cy - rad);
                boxPath.quadTo(cx, cy, cx + rad, cy);
                boxPath.lineTo(x1, cy);
            }
            canvas.drawPath(boxPath, boxCurvePaint);
            return true;
        }

        // Diagonals: ╱ ╲ ╳ (U+2571..U+2573)
        if (cp >= 0x2571 && cp <= 0x2573) {
            boxCurvePaint.setColor(fg);
            boxCurvePaint.setStrokeWidth(lightW);
            if (cp == 0x2571 || cp == 0x2573) {
                canvas.drawLine(x0, y1, x1, y0, boxCurvePaint);
            }
            if (cp == 0x2572 || cp == 0x2573) {
                canvas.drawLine(x0, y0, x1, y1, boxCurvePaint);
            }
            return true;
        }

        // Dashed horizontal & vertical lines (04..0B and 4C..4F)
        if ((off >= 0x04 && off <= 0x0B) || (off >= 0x4C && off <= 0x4F)) {
            boxPaint.setColor(fg);
            boolean heavy = (off & 1) == 1;
            boolean vertical = (off == 0x06 || off == 0x07 || off == 0x0A || off == 0x0B
                    || off == 0x4E || off == 0x4F);
            int count = (off >= 0x4C) ? 2 : (off >= 0x08 ? 4 : 3);
            float t = heavy ? heavyW : lightW;
            float ht = t * 0.5f;
            if (vertical) {
                float step = h / count;
                float dashH = step * 0.62f;
                for (int i = 0; i < count; i++) {
                    float dy = y0 + i * step + (step - dashH) * 0.5f;
                    canvas.drawRect(cx - ht, dy, cx + ht, dy + dashH, boxPaint);
                }
            } else {
                float step = w / count;
                float dashW = step * 0.62f;
                for (int i = 0; i < count; i++) {
                    float dx = x0 + i * step + (step - dashW) * 0.5f;
                    canvas.drawRect(dx, cy - ht, dx + dashW, cy + ht, boxPaint);
                }
            }
            return true;
        }

        int arms = BOX_ARMS[off];
        if (arms == 0) return false;

        int left = arms & 3;
        int right = (arms >> 2) & 3;
        int up = (arms >> 4) & 3;
        int down = (arms >> 6) & 3;

        boxPaint.setColor(fg);
        float halfL = lightW * 0.5f;
        float halfH = heavyW * 0.5f;
        float gap = Math.max(lightW + 0.5f, Math.min(w * 0.24f, h * 0.16f));
        gap = Math.round(gap);

        float vHalfMax = (up == 2 || down == 2) ? halfH : ((up == 1 || down == 1) ? halfL : 0f);
        float hHalfMax = (left == 2 || right == 2) ? halfH : ((left == 1 || right == 1) ? halfL : 0f);

        // Single / heavy horizontal arms
        if (left == 1 || left == 2) {
            float hh = (left == 2) ? halfH : halfL;
            float endX = (up == 3 || down == 3)
                    ? (right == 0 ? (cx - gap + halfL) : cx)
                    : (cx + Math.max(hh, vHalfMax));
            canvas.drawRect(x0, cy - hh, Math.min(x1, endX), cy + hh, boxPaint);
        }
        if (right == 1 || right == 2) {
            float hh = (right == 2) ? halfH : halfL;
            float startX = (up == 3 || down == 3)
                    ? (left == 0 ? (cx + gap - halfL) : cx)
                    : (cx - Math.max(hh, vHalfMax));
            canvas.drawRect(Math.max(x0, startX), cy - hh, x1, cy + hh, boxPaint);
        }

        // Single / heavy vertical arms
        if (up == 1 || up == 2) {
            float vw = (up == 2) ? halfH : halfL;
            float endY = (left == 3 || right == 3)
                    ? (down == 0 ? (cy - gap + halfL) : cy)
                    : (cy + Math.max(vw, hHalfMax));
            canvas.drawRect(cx - vw, y0, cx + vw, Math.min(y1, endY), boxPaint);
        }
        if (down == 1 || down == 2) {
            float vw = (down == 2) ? halfH : halfL;
            float startY = (left == 3 || right == 3)
                    ? (up == 0 ? (cy + gap - halfL) : cy)
                    : (cy - Math.max(vw, hHalfMax));
            canvas.drawRect(cx - vw, Math.max(y0, startY), cx + vw, y1, boxPaint);
        }

        // Double horizontal arms (weight == 3)
        if (left == 3) {
            float topEnd = (up == 3) ? (cx - gap + halfL)
                    : ((right == 0 && down == 3) ? (cx + gap + halfL) : (cx + halfL));
            float botEnd = (down == 3) ? (cx - gap + halfL)
                    : ((right == 0 && up == 3) ? (cx + gap + halfL) : (cx + halfL));
            canvas.drawRect(x0, cy - gap - halfL, topEnd, cy - gap + halfL, boxPaint);
            canvas.drawRect(x0, cy + gap - halfL, botEnd, cy + gap + halfL, boxPaint);
        }
        if (right == 3) {
            float topStart = (up == 3) ? (cx + gap - halfL)
                    : ((left == 0 && down == 3) ? (cx - gap - halfL) : (cx - halfL));
            float botStart = (down == 3) ? (cx + gap - halfL)
                    : ((left == 0 && up == 3) ? (cx - gap - halfL) : (cx - halfL));
            canvas.drawRect(topStart, cy - gap - halfL, x1, cy - gap + halfL, boxPaint);
            canvas.drawRect(botStart, cy + gap - halfL, x1, cy + gap + halfL, boxPaint);
        }

        // Double vertical arms (weight == 3)
        if (up == 3) {
            float leftEnd = (left == 3) ? (cy - gap + halfL)
                    : ((down == 0 && right == 3) ? (cy + gap + halfL) : (cy + halfL));
            float rightEnd = (right == 3) ? (cy - gap + halfL)
                    : ((down == 0 && left == 3) ? (cy + gap + halfL) : (cy + halfL));
            canvas.drawRect(cx - gap - halfL, y0, cx - gap + halfL, leftEnd, boxPaint);
            canvas.drawRect(cx + gap - halfL, y0, cx + gap + halfL, rightEnd, boxPaint);
        }
        if (down == 3) {
            float leftStart = (left == 3) ? (cy + gap - halfL)
                    : ((up == 0 && right == 3) ? (cy - gap - halfL) : (cy - halfL));
            float rightStart = (right == 3) ? (cy + gap - halfL)
                    : ((up == 0 && left == 3) ? (cy - gap - halfL) : (cy - halfL));
            canvas.drawRect(cx - gap - halfL, leftStart, cx - gap + halfL, y1, boxPaint);
            canvas.drawRect(cx + gap - halfL, rightStart, cx + gap + halfL, y1, boxPaint);
        }

        return true;
    }

    private boolean drawBlockElement(
            Canvas canvas, int cp, float x0, float y0, float x1, float y1, float w, float h, int fg) {
        boxPaint.setColor(fg);
        if (cp == 0x2580) { // ▀ upper half
            canvas.drawRect(x0, y0, x1, Math.round(y0 + h * 0.5f), boxPaint);
            return true;
        }
        if (cp >= 0x2581 && cp <= 0x2588) { // ▁..█ lower 1/8..8/8
            int n = cp - 0x2580;
            float top = (n == 8) ? y0 : Math.round(y1 - h * (n / 8f));
            canvas.drawRect(x0, top, x1, y1, boxPaint);
            return true;
        }
        if (cp >= 0x2589 && cp <= 0x258F) { // ▉..▏ left 7/8..1/8
            int n = 0x2590 - cp;
            float right = Math.round(x0 + w * (n / 8f));
            canvas.drawRect(x0, y0, right, y1, boxPaint);
            return true;
        }
        if (cp == 0x2590) { // ▐ right half
            canvas.drawRect(Math.round(x0 + w * 0.5f), y0, x1, y1, boxPaint);
            return true;
        }
        if (cp >= 0x2591 && cp <= 0x2593) { // ░▒▓ light/medium/dark shade
            int baseAlpha = (fg >>> 24) & 0xFF;
            int scale = (cp == 0x2591) ? 64 : (cp == 0x2592 ? 128 : 192);
            int a = (baseAlpha * scale) / 255;
            boxPaint.setColor((fg & 0x00FFFFFF) | (a << 24));
            canvas.drawRect(x0, y0, x1, y1, boxPaint);
            return true;
        }
        if (cp == 0x2594) { // ▔ upper 1/8
            canvas.drawRect(x0, y0, x1, Math.round(y0 + h / 8f), boxPaint);
            return true;
        }
        if (cp == 0x2595) { // ▕ right 1/8
            canvas.drawRect(Math.round(x1 - w / 8f), y0, x1, y1, boxPaint);
            return true;
        }
        if (cp >= 0x2596 && cp <= 0x259F) {
            int bits = QUADRANT_BITS[cp - 0x2596];
            float xm = Math.round(x0 + w * 0.5f);
            float ym = Math.round(y0 + h * 0.5f);
            if ((bits & 1) != 0) canvas.drawRect(x0, y0, xm, ym, boxPaint);
            if ((bits & 2) != 0) canvas.drawRect(xm, y0, x1, ym, boxPaint);
            if ((bits & 4) != 0) canvas.drawRect(x0, ym, xm, y1, boxPaint);
            if ((bits & 8) != 0) canvas.drawRect(xm, ym, x1, y1, boxPaint);
            return true;
        }
        return false;
    }
}
