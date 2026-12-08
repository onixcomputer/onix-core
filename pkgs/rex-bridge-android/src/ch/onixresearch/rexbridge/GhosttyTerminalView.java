package ch.onixresearch.rexbridge;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.util.AttributeSet;
import android.view.GestureDetector;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import android.view.View;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.view.inputmethod.InputMethodManager;

/**
 * Hardware-accelerated Android View backed directly by native libghostty-vt (JNI).
 *
 * Supports:
 * - Full 24-bit TrueColor, 256-color palette, bold/italic/underline/strikethrough/faint/inverse
 * - Native GHOSTSNP binary snapshot restore + live VT byte streaming
 * - Block/Bar/Underline/Hollow cursor rendering
 * - Smooth vertical touch scrollback (via ghostty_terminal_scroll_viewport)
 * - Pinch-to-zoom font sizing with automatic live grid reflow & resize callback
 * - Direct Android soft-keyboard InputConnection (typing, Backspace, Enter, emojis)
 */
public final class GhosttyTerminalView extends View {
    public interface Listener {
        void onTerminalResize(int cols, int rows, int cellWidthPx, int cellHeightPx);
        void onTerminalInput(String utf8Bytes);
    }

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final Paint bgPaint = new Paint();
    private final Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint cursorPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint decoPaint = new Paint(Paint.ANTI_ALIAS_FLAG);

    private final Typeface tfRegular = Typeface.MONOSPACE;
    private final Typeface tfBold = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD);
    private final Typeface tfItalic = Typeface.create(Typeface.MONOSPACE, Typeface.ITALIC);
    private final Typeface tfBoldItalic = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD_ITALIC);

    private final int[] renderHeader = new int[10];
    private int[] renderCells = new int[80 * 40 * 4];
    private final char[] glyphBuf = new char[2];

    private long nativeHandle = 0;
    private Listener listener;

    private float fontSizeSp = 12.0f;
    private float cellWidth = 20f;
    private float cellHeight = 40f;
    private float baselineOffset = 30f;
    private int gridCols = 48;
    private int gridRows = 28;
    private int defaultFgRgb = 0xE6EDF3;
    private int defaultBgRgb = 0x000000;

    private float scrollAccumPx = 0f;
    private boolean cursorBlinkOn = true;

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

    private void init(Context ctx) {
        setFocusable(true);
        setFocusableInTouchMode(true);
        setBackgroundColor(0xFF000000);

        bgPaint.setStyle(Paint.Style.FILL);
        textPaint.setTypeface(tfRegular);
        textPaint.setSubpixelText(true);
        decoPaint.setStyle(Paint.Style.FILL);
        cursorPaint.setStyle(Paint.Style.FILL);

        recomputeMetrics();

        if (GhosttyNative.isAvailable()) {
            nativeHandle = GhosttyNative.nativeCreate(gridCols, gridRows, defaultFgRgb, defaultBgRgb);
        }

        scaleDetector = new ScaleGestureDetector(ctx, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override
            public boolean onScale(ScaleGestureDetector detector) {
                float next = fontSizeSp * detector.getScaleFactor();
                next = Math.max(8.5f, Math.min(22.0f, next));
                if (Math.abs(next - fontSizeSp) > 0.15f) {
                    fontSizeSp = next;
                    recomputeMetrics();
                    recomputeGrid(getWidth(), getHeight(), true);
                    invalidate();
                }
                return true;
            }
        });

        gestureDetector = new GestureDetector(ctx, new GestureDetector.SimpleOnGestureListener() {
            @Override
            public boolean onSingleTapUp(MotionEvent e) {
                requestFocus();
                InputMethodManager imm = (InputMethodManager) getContext().getSystemService(Context.INPUT_METHOD_SERVICE);
                if (imm != null) {
                    imm.showSoftInput(GhosttyTerminalView.this, InputMethodManager.SHOW_IMPLICIT);
                }
                return true;
            }

            @Override
            public boolean onScroll(MotionEvent e1, MotionEvent e2, float distanceX, float distanceY) {
                if (nativeHandle == 0 || cellHeight <= 0f) return false;
                // Dragging finger down (distanceY < 0) scrolls UP into scrollback (negative delta).
                scrollAccumPx += distanceY;
                int rowsDelta = (int) (scrollAccumPx / cellHeight);
                if (rowsDelta != 0) {
                    scrollAccumPx -= rowsDelta * cellHeight;
                    GhosttyNative.nativeScrollViewport(nativeHandle, rowsDelta);
                    postInvalidateOnAnimation();
                }
                return true;
            }

            @Override
            public boolean onFling(MotionEvent e1, MotionEvent e2, float velocityX, float velocityY) {
                if (nativeHandle == 0 || cellHeight <= 0f) return false;
                if (Math.abs(velocityY) > 600f) {
                    int lines = (int) (-velocityY / (cellHeight * 9f));
                    lines = Math.max(-24, Math.min(24, lines));
                    if (lines != 0) {
                        GhosttyNative.nativeScrollViewport(nativeHandle, lines);
                        postInvalidateOnAnimation();
                    }
                    return true;
                }
                return false;
            }
        });
    }

    public void setListener(Listener listener) {
        this.listener = listener;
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
        byte[] b = text.getBytes(java.nio.charset.StandardCharsets.UTF_8);
        writeVtBytes(b, 0, b.length);
    }

    public boolean restoreSnapshot(byte[] snapshotBytes, int len) {
        if (nativeHandle == 0 || snapshotBytes == null || len <= 0) return false;
        boolean ok = GhosttyNative.nativeRestoreSnapshot(nativeHandle, snapshotBytes, len);
        if (ok) {
            GhosttyNative.nativeResize(nativeHandle, gridCols, gridRows, getCellWidthPx(), getCellHeightPx());
            postInvalidateOnAnimation();
        }
        return ok;
    }

    public void resetTerminal() {
        if (nativeHandle == 0) return;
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
        nativeHandle = 0;
        if (h != 0) {
            GhosttyNative.nativeDestroy(h);
        }
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        mainHandler.removeCallbacks(cursorBlinkTask);
        mainHandler.postDelayed(cursorBlinkTask, 650L);
    }

    @Override
    protected void onDetachedFromWindow() {
        super.onDetachedFromWindow();
        mainHandler.removeCallbacks(cursorBlinkTask);
    }

    private void recomputeMetrics() {
        float px = android.util.TypedValue.applyDimension(
                android.util.TypedValue.COMPLEX_UNIT_SP, fontSizeSp, getResources().getDisplayMetrics());
        textPaint.setTextSize(px);
        textPaint.setTypeface(tfRegular);
        float w = textPaint.measureText("M");
        if (w < 4f) w = px * 0.6f;
        Paint.FontMetrics fm = textPaint.getFontMetrics();
        float h = (float) Math.ceil(fm.descent - fm.ascent + fm.leading + 2f);
        if (h < 8f) h = px * 1.35f;
        cellWidth = w;
        cellHeight = h;
        baselineOffset = -fm.ascent + 1f;
    }

    private void recomputeGrid(int width, int height, boolean notifyListener) {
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
        recomputeGrid(w, h, true);
        invalidate();
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        boolean handled = scaleDetector.onTouchEvent(event);
        if (!scaleDetector.isInProgress()) {
            handled = gestureDetector.onTouchEvent(event) || handled;
        }
        return handled || super.onTouchEvent(event);
    }

    @Override
    public boolean onCheckIsTextEditor() {
        return true;
    }

    @Override
    public InputConnection onCreateInputConnection(EditorInfo outAttrs) {
        outAttrs.inputType = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD;
        outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN | EditorInfo.IME_ACTION_NONE;
        return new BaseInputConnection(this, false) {
            @Override
            public boolean commitText(CharSequence text, int newCursorPosition) {
                if (text != null && text.length() > 0 && listener != null) {
                    scrollToBottom();
                    listener.onTerminalInput(text.toString());
                }
                return true;
            }

            @Override
            public boolean deleteSurroundingText(int beforeLength, int afterLength) {
                if (beforeLength > 0 && listener != null) {
                    StringBuilder sb = new StringBuilder(beforeLength);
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
        if (handleTerminalKeyDown(keyCode, event)) {
            return true;
        }
        return super.onKeyDown(keyCode, event);
    }

    private boolean handleTerminalKeyDown(int keyCode, KeyEvent event) {
        if (listener == null) return false;
        String mapped = null;
        switch (keyCode) {
            case KeyEvent.KEYCODE_ENTER:
            case KeyEvent.KEYCODE_NUMPAD_ENTER:
                mapped = "\r";
                break;
            case KeyEvent.KEYCODE_DEL:
                mapped = "\u007f";
                break;
            case KeyEvent.KEYCODE_FORWARD_DEL:
                mapped = "\u001b[3~";
                break;
            case KeyEvent.KEYCODE_TAB:
                mapped = "\t";
                break;
            case KeyEvent.KEYCODE_ESCAPE:
                mapped = "\u001b";
                break;
            case KeyEvent.KEYCODE_DPAD_UP:
                mapped = "\u001b[A";
                break;
            case KeyEvent.KEYCODE_DPAD_DOWN:
                mapped = "\u001b[B";
                break;
            case KeyEvent.KEYCODE_DPAD_RIGHT:
                mapped = "\u001b[C";
                break;
            case KeyEvent.KEYCODE_DPAD_LEFT:
                mapped = "\u001b[D";
                break;
            case KeyEvent.KEYCODE_MOVE_HOME:
                mapped = "\u001b[H";
                break;
            case KeyEvent.KEYCODE_MOVE_END:
                mapped = "\u001b[F";
                break;
            default: {
                int uni = event.getUnicodeChar();
                if (uni != 0 && !event.isSystem()) {
                    if (event.isCtrlPressed() && uni >= 'a' && uni <= 'z') {
                        mapped = String.valueOf((char) (uni - 'a' + 1));
                    } else if (event.isCtrlPressed() && uni >= 'A' && uni <= 'Z') {
                        mapped = String.valueOf((char) (uni - 'A' + 1));
                    } else {
                        mapped = new String(Character.toChars(uni));
                    }
                }
                break;
            }
        }
        if (mapped != null) {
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

        int count = GhosttyNative.nativeRenderFrame(nativeHandle, renderHeader, renderCells);
        if (count < 0) {
            int needed = (-count) * 4;
            if (needed > renderCells.length) {
                renderCells = new int[needed + 512];
            }
            count = GhosttyNative.nativeRenderFrame(nativeHandle, renderHeader, renderCells);
        }

        int cols = renderHeader[0];
        int rows = renderHeader[1];
        int defBg = renderHeader[3];
        int curX = renderHeader[4];
        int curY = renderHeader[5];
        boolean curVis = renderHeader[6] != 0;
        int curStyle = renderHeader[7];
        int curColor = renderHeader[8];

        canvas.drawColor(defBg);
        if (cols <= 0 || rows <= 0 || count <= 0) return;

        float padL = getPaddingLeft();
        float padT = getPaddingTop();
        float cw = cellWidth;
        float ch = cellHeight;

        int lastStyleBits = -1;

        for (int r = 0; r < rows; r++) {
            float top = padT + r * ch;
            float bot = top + ch;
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
                    canvas.drawRect(padL + c * cw, top, padL + runEnd * cw, bot, bgPaint);
                }
                c = runEnd;
            }

            // Pass 2: Crisp glyphs & text decorations
            for (c = 0; c < cols; c++) {
                int base = (rowOff + c) * 4;
                int cp = renderCells[base];
                int flags = renderCells[base + 3];
                if ((flags & (GhosttyNative.STYLE_SPACER_TAIL | GhosttyNative.STYLE_SPACER_HEAD | GhosttyNative.STYLE_INVISIBLE)) != 0) {
                    continue;
                }
                if (cp == 0 || cp == ' ') {
                    if ((flags & (GhosttyNative.STYLE_UNDERLINE | GhosttyNative.STYLE_STRIKETHROUGH)) == 0) {
                        continue;
                    }
                }

                int fg = renderCells[base + 1];
                if ((flags & GhosttyNative.STYLE_FAINT) != 0) {
                    fg = (fg & 0x00FFFFFF) | 0x99000000;
                }

                int fontBits = flags & (GhosttyNative.STYLE_BOLD | GhosttyNative.STYLE_ITALIC);
                if (fontBits != lastStyleBits) {
                    lastStyleBits = fontBits;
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

                float x = padL + c * cw;
                float spanW = (flags & GhosttyNative.STYLE_WIDE) != 0 ? (cw * 2f) : cw;

                if (cp > 32) {
                    textPaint.setColor(fg);
                    int nChars = Character.toChars(cp, glyphBuf, 0);
                    canvas.drawText(glyphBuf, 0, nChars, x, baseY, textPaint);
                }

                if ((flags & GhosttyNative.STYLE_UNDERLINE) != 0) {
                    decoPaint.setColor(fg);
                    canvas.drawRect(x, bot - 2.5f, x + spanW, bot - 0.5f, decoPaint);
                }
                if ((flags & GhosttyNative.STYLE_STRIKETHROUGH) != 0) {
                    decoPaint.setColor(fg);
                    float mid = top + ch * 0.52f;
                    canvas.drawRect(x, mid, x + spanW, mid + 2f, decoPaint);
                }
            }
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
    }
}
