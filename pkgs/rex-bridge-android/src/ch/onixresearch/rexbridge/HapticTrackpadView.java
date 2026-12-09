package ch.onixresearch.rexbridge;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.os.SystemClock;
import android.util.AttributeSet;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewParent;

/**
 * 120Hz Virtual Haptic Trackpad surface with frosted Liquid Glass styling,
 * precision dot-matrix grid, smooth radial {@code m3_primary} touch glow halo,
 * 14dp cell-step cursor accumulation with crisp haptic detents, quick 1-finger tap,
 * and quick 2-finger Esc tap without multi-touch pointer jump.
 */
public final class HapticTrackpadView extends View {
    public interface Listener {
        void onMove(int dxCols, int dyRows);
        void onTap();
        void onTwoFingerTap();
        void onDismiss();
    }

    private static final float CELL_STEP_DP = 14f;
    private static final float TAP_SLOP_DP = 10f;
    private static final float TWO_FINGER_TAP_SLOP_DP = 14f;
    private static final float TWO_FINGER_DISMISS_DP = 48f;
    private static final long TAP_TIMEOUT_MS = 220L;
    private static final long TWO_FINGER_TAP_TIMEOUT_MS = 260L;
    private static final float CORNER_RADIUS_DP = 22f;
    private static final float DOT_SPACING_DP = 14f;
    private static final String WATERMARK = "TRACKPAD \u00B7 drag cursor \u00B7 2-finger Esc";

    private final Paint surfacePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint sheenPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint rimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint dotPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint haloPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint watermarkPaint = new Paint(Paint.ANTI_ALIAS_FLAG);

    private final RectF surfaceRect = new RectF();
    private final RectF rimRect = new RectF();
    private final Path clipPath = new Path();
    private final Matrix haloMatrix = new Matrix();

    private Listener listener;

    private float density = 2.75f;
    private float cellStepPx;
    private float tapSlopPx;
    private float twoFingerTapSlopPx;
    private float twoFingerDismissPx;
    private float cornerPx;
    private float rimStrokePx;
    private float dotSpacingPx;
    private float dotRadiusPx;
    private float haloRadiusPx;

    private int primaryColor;
    private int onSurfaceVariantColor;
    private RadialGradient haloShader;

    // Gesture & pointer tracking state
    private int activePointerId = MotionEvent.INVALID_POINTER_ID;
    private float lastX;
    private float lastY;
    private float downX;
    private float downY;
    private float accumX;
    private float accumY;
    private long downTimeMs;
    private int maxPointerCount;
    private boolean didEmitMove;
    private boolean exceededTapSlop;

    private int secondPointerId = MotionEvent.INVALID_POINTER_ID;
    private float secondDownX;
    private float secondDownY;
    private boolean twoFingerCandidate;
    private boolean twoFingerDismissed;
    private float twoFingerStartMidY;

    // Smooth radial touch glow animation state
    private boolean touchActive;
    private float glowX;
    private float glowY;
    private float glowAlpha = 0f;
    private long lastGlowNanos = 0L;

    public HapticTrackpadView(Context ctx) {
        super(ctx);
        init(ctx);
    }

    public HapticTrackpadView(Context ctx, AttributeSet attrs) {
        super(ctx, attrs);
        init(ctx);
    }

    public HapticTrackpadView(Context ctx, AttributeSet attrs, int defStyleAttr) {
        super(ctx, attrs, defStyleAttr);
        init(ctx);
    }

    private void init(Context ctx) {
        density = ctx.getResources().getDisplayMetrics().density;
        cellStepPx = CELL_STEP_DP * density;
        tapSlopPx = TAP_SLOP_DP * density;
        twoFingerTapSlopPx = TWO_FINGER_TAP_SLOP_DP * density;
        twoFingerDismissPx = TWO_FINGER_DISMISS_DP * density;
        cornerPx = CORNER_RADIUS_DP * density;
        rimStrokePx = 0.9f * density;
        dotSpacingPx = DOT_SPACING_DP * density;
        dotRadiusPx = Math.max(1.25f, 1.0f * density);
        haloRadiusPx = 68f * density;

        int surfaceColor = ctx.getColor(R.color.m3_surface_container_high);
        primaryColor = ctx.getColor(R.color.m3_primary);
        onSurfaceVariantColor = ctx.getColor(R.color.m3_on_surface_variant);

        surfacePaint.setStyle(Paint.Style.FILL);
        surfacePaint.setColor(withAlpha(surfaceColor, 0xDD));

        sheenPaint.setStyle(Paint.Style.FILL);

        rimPaint.setStyle(Paint.Style.STROKE);
        rimPaint.setStrokeWidth(rimStrokePx);

        dotPaint.setStyle(Paint.Style.FILL);

        haloShader = new RadialGradient(
                0f, 0f, haloRadiusPx,
                new int[] {
                        withAlpha(primaryColor, 0x5C),
                        withAlpha(primaryColor, 0x24),
                        withAlpha(primaryColor, 0x00)
                },
                new float[] { 0f, 0.48f, 1f },
                Shader.TileMode.CLAMP);
        haloPaint.setStyle(Paint.Style.FILL);
        haloPaint.setShader(haloShader);

        watermarkPaint.setColor(withAlpha(onSurfaceVariantColor, 0x8A));
        watermarkPaint.setTextAlign(Paint.Align.CENTER);
        watermarkPaint.setTextSize(11f * density);
        watermarkPaint.setLetterSpacing(0.06f);
        watermarkPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));

        setClickable(true);
        setFocusable(false);
        setContentDescription("Virtual cursor trackpad");
    }

    public void setListener(Listener listener) {
        this.listener = listener;
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        if (w <= 0 || h <= 0) return;

        surfaceRect.set(0f, 0f, w, h);
        float r = Math.min(cornerPx, Math.min(w, h) * 0.5f);
        clipPath.reset();
        clipPath.addRoundRect(surfaceRect, r, r, Path.Direction.CW);
        float inset = rimStrokePx * 0.5f;
        rimRect.set(inset, inset, w - inset, h - inset);

        sheenPaint.setShader(new LinearGradient(
                0f, 0f, 0f, h,
                new int[] { 0x1EFFFFFF, 0x06FFFFFF, 0x00FFFFFF },
                new float[] { 0f, 0.42f, 1f },
                Shader.TileMode.CLAMP));

        rimPaint.setShader(new LinearGradient(
                0f, 0f, 0f, h,
                new int[] { 0x3EFFFFFF, 0x16FFFFFF, 0x0AFFFFFF },
                new float[] { 0f, 0.48f, 1f },
                Shader.TileMode.CLAMP));
    }

    @Override
    public boolean performClick() {
        return super.performClick();
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        int action = event.getActionMasked();
        switch (action) {
            case MotionEvent.ACTION_DOWN: {
                ViewParent parent = getParent();
                if (parent != null) {
                    parent.requestDisallowInterceptTouchEvent(true);
                }
                activePointerId = event.getPointerId(0);
                downX = event.getX(0);
                downY = event.getY(0);
                lastX = downX;
                lastY = downY;
                accumX = 0f;
                accumY = 0f;
                downTimeMs = SystemClock.uptimeMillis();
                maxPointerCount = 1;
                didEmitMove = false;
                exceededTapSlop = false;
                secondPointerId = MotionEvent.INVALID_POINTER_ID;
                twoFingerCandidate = false;
                twoFingerDismissed = false;

                touchActive = true;
                glowX = downX;
                glowY = downY;
                lastGlowNanos = 0L;
                postInvalidateOnAnimation();
                return true;
            }

            case MotionEvent.ACTION_POINTER_DOWN: {
                int pointerCount = event.getPointerCount();
                if (pointerCount > maxPointerCount) {
                    maxPointerCount = pointerCount;
                }
                int idx = event.getActionIndex();
                int pid = event.getPointerId(idx);
                if (pointerCount == 2 && secondPointerId == MotionEvent.INVALID_POINTER_ID) {
                    secondPointerId = pid;
                    secondDownX = event.getX(idx);
                    secondDownY = event.getY(idx);
                    int primaryIdx = event.findPointerIndex(activePointerId);
                    float p1Y = primaryIdx >= 0 ? event.getY(primaryIdx) : lastY;
                    twoFingerStartMidY = (p1Y + secondDownY) * 0.5f;
                    long elapsed = SystemClock.uptimeMillis() - downTimeMs;
                    twoFingerCandidate = !didEmitMove && !exceededTapSlop && elapsed < TWO_FINGER_TAP_TIMEOUT_MS;
                } else if (pointerCount > 2) {
                    twoFingerCandidate = false;
                }
                // Reset residual sub-cell accumulator so adding a second finger never jerks cursor
                accumX = 0f;
                accumY = 0f;
                return true;
            }

            case MotionEvent.ACTION_MOVE: {
                int primaryIdx = event.findPointerIndex(activePointerId);
                if (primaryIdx < 0) {
                    if (event.getPointerCount() > 0) {
                        activePointerId = event.getPointerId(0);
                        lastX = event.getX(0);
                        lastY = event.getY(0);
                    }
                    return true;
                }

                float curX = event.getX(primaryIdx);
                float curY = event.getY(primaryIdx);
                glowX = curX;
                glowY = curY;

                if (event.getPointerCount() >= 2) {
                    // Track 2-finger tap stability & optional 2-finger swipe-down dismiss
                    int secIdx = event.findPointerIndex(secondPointerId);
                    if (secIdx >= 0) {
                        float secX = event.getX(secIdx);
                        float secY = event.getY(secIdx);
                        glowX = (curX + secX) * 0.5f;
                        glowY = (curY + secY) * 0.5f;

                        if (twoFingerCandidate) {
                            float d1 = hypot(curX - downX, curY - downY);
                            float d2 = hypot(secX - secondDownX, secY - secondDownY);
                            if (d1 > twoFingerTapSlopPx || d2 > twoFingerTapSlopPx) {
                                twoFingerCandidate = false;
                            }
                        }
                        if (!twoFingerDismissed && !didEmitMove) {
                            float midY = (curY + secY) * 0.5f;
                            if (midY - twoFingerStartMidY >= twoFingerDismissPx) {
                                twoFingerDismissed = true;
                                twoFingerCandidate = false;
                                Haptics.tick(getContext());
                                if (listener != null) {
                                    listener.onDismiss();
                                }
                            }
                        }
                    }
                    // Keep lastX/lastY synced so lifting one finger never creates a delta jump
                    lastX = curX;
                    lastY = curY;
                    invalidate();
                    return true;
                }

                // Single-finger cursor tracking (suppressed once a 2-finger gesture was started)
                if (maxPointerCount == 1) {
                    float totalDisp = hypot(curX - downX, curY - downY);
                    if (totalDisp >= tapSlopPx) {
                        exceededTapSlop = true;
                    }

                    float dx = curX - lastX;
                    float dy = curY - lastY;
                    accumX += dx;
                    accumY += dy;

                    int stepX = (int) (accumX / cellStepPx);
                    int stepY = (int) (accumY / cellStepPx);
                    if (stepX != 0 || stepY != 0) {
                        accumX -= stepX * cellStepPx;
                        accumY -= stepY * cellStepPx;
                        didEmitMove = true;
                        Haptics.tick(getContext());
                        if (listener != null) {
                            listener.onMove(stepX, stepY);
                        }
                    }
                }

                lastX = curX;
                lastY = curY;
                invalidate();
                return true;
            }

            case MotionEvent.ACTION_POINTER_UP: {
                int upIdx = event.getActionIndex();
                int upId = event.getPointerId(upIdx);
                if (upId == activePointerId) {
                    // Seamlessly hand off tracking to a remaining pointer without coordinate jump
                    int newIdx = -1;
                    for (int i = 0; i < event.getPointerCount(); i++) {
                        if (i != upIdx) {
                            newIdx = i;
                            break;
                        }
                    }
                    if (newIdx >= 0) {
                        activePointerId = event.getPointerId(newIdx);
                        lastX = event.getX(newIdx);
                        lastY = event.getY(newIdx);
                        glowX = lastX;
                        glowY = lastY;
                    } else {
                        activePointerId = MotionEvent.INVALID_POINTER_ID;
                    }
                }
                if (upId == secondPointerId) {
                    secondPointerId = MotionEvent.INVALID_POINTER_ID;
                }
                accumX = 0f;
                accumY = 0f;
                invalidate();
                return true;
            }

            case MotionEvent.ACTION_UP: {
                long elapsed = SystemClock.uptimeMillis() - downTimeMs;
                int idx = event.findPointerIndex(activePointerId);
                if (idx >= 0 && maxPointerCount == 1) {
                    float upX = event.getX(idx);
                    float upY = event.getY(idx);
                    if (hypot(upX - downX, upY - downY) >= tapSlopPx) {
                        exceededTapSlop = true;
                    }
                }

                if (maxPointerCount == 2 && twoFingerCandidate && !didEmitMove && !twoFingerDismissed
                        && elapsed < TWO_FINGER_TAP_TIMEOUT_MS) {
                    Haptics.tick(getContext());
                    if (listener != null) {
                        listener.onTwoFingerTap();
                    }
                } else if (maxPointerCount == 1 && !didEmitMove && !exceededTapSlop
                        && elapsed < TAP_TIMEOUT_MS) {
                    Haptics.click(getContext());
                    performClick();
                    if (listener != null) {
                        listener.onTap();
                    }
                }

                resetTouchState();
                return true;
            }

            case MotionEvent.ACTION_CANCEL: {
                resetTouchState();
                return true;
            }

            default:
                return super.onTouchEvent(event);
        }
    }

    private void resetTouchState() {
        activePointerId = MotionEvent.INVALID_POINTER_ID;
        secondPointerId = MotionEvent.INVALID_POINTER_ID;
        accumX = 0f;
        accumY = 0f;
        touchActive = false;
        twoFingerCandidate = false;
        twoFingerDismissed = false;
        lastGlowNanos = 0L;
        postInvalidateOnAnimation();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        int w = getWidth();
        int h = getHeight();
        if (w <= 0 || h <= 0) return;

        float r = Math.min(cornerPx, Math.min(w, h) * 0.5f);

        // Step touch glow alpha smoothly at display refresh rate
        long nowNanos = System.nanoTime();
        float dt = lastGlowNanos == 0L ? 0.016f : (nowNanos - lastGlowNanos) / 1_000_000_000f;
        if (dt < 0.002f) dt = 0.002f;
        else if (dt > 0.05f) dt = 0.05f;
        lastGlowNanos = nowNanos;

        float targetGlow = touchActive ? 1f : 0f;
        float rate = touchActive ? 22f : 11f;
        glowAlpha += (targetGlow - glowAlpha) * Math.min(1f, rate * dt);
        if (Math.abs(targetGlow - glowAlpha) < 0.01f) {
            glowAlpha = targetGlow;
        }

        // Frosted glass backdrop
        canvas.drawRoundRect(surfaceRect, r, r, surfacePaint);
        canvas.drawRoundRect(surfaceRect, r, r, sheenPaint);

        // Subtle dot-matrix precision grid (with gentle proximity lift around the active finger)
        float marginX = 14f * density;
        float marginY = 12f * density;
        float usableW = w - marginX * 2f;
        float usableH = h - marginY * 2f;
        if (usableW > dotSpacingPx && usableH > dotSpacingPx) {
            int cols = Math.max(1, (int) Math.floor(usableW / dotSpacingPx));
            int rows = Math.max(1, (int) Math.floor(usableH / dotSpacingPx));
            float startX = (w - cols * dotSpacingPx) * 0.5f;
            float startY = (h - rows * dotSpacingPx) * 0.5f;
            int baseDotRgb = onSurfaceVariantColor & 0x00FFFFFF;
            int primaryRgb = primaryColor & 0x00FFFFFF;
            float influenceSq = haloRadiusPx * haloRadiusPx;

            for (int row = 0; row <= rows; row++) {
                float py = startY + row * dotSpacingPx;
                for (int col = 0; col <= cols; col++) {
                    float px = startX + col * dotSpacingPx;
                    if (glowAlpha > 0.02f) {
                        float ddx = px - glowX;
                        float ddy = py - glowY;
                        float distSq = ddx * ddx + ddy * ddy;
                        if (distSq < influenceSq) {
                            float prox = 1f - (float) Math.sqrt(distSq) / haloRadiusPx;
                            float boost = prox * prox * glowAlpha;
                            int alpha = Math.min(255, Math.round(44f + 148f * boost));
                            dotPaint.setColor((alpha << 24) | primaryRgb);
                            canvas.drawCircle(px, py, dotRadiusPx * (1f + 0.45f * boost), dotPaint);
                            continue;
                        }
                    }
                    dotPaint.setColor((0x2C << 24) | baseDotRgb);
                    canvas.drawCircle(px, py, dotRadiusPx, dotPaint);
                }
            }
        }

        // Smooth radial m3_primary touch glow halo following the finger
        if (glowAlpha > 0.01f) {
            canvas.save();
            canvas.clipPath(clipPath);
            haloMatrix.setTranslate(glowX, glowY);
            haloShader.setLocalMatrix(haloMatrix);
            haloPaint.setAlpha(Math.round(255f * glowAlpha));
            canvas.drawCircle(glowX, glowY, haloRadiusPx, haloPaint);
            canvas.restore();
        }

        // Micro centered watermark (softly recedes while actively dragging)
        int wmAlpha = Math.round((0x8A - 0x42 * glowAlpha));
        watermarkPaint.setColor(withAlpha(onSurfaceVariantColor, Math.max(0x28, wmAlpha)));
        Paint.FontMetrics fm = watermarkPaint.getFontMetrics();
        float textY = (h * 0.5f) - ((fm.ascent + fm.descent) * 0.5f);
        canvas.drawText(WATERMARK, w * 0.5f, textY, watermarkPaint);

        // Top-lit specular hairline rim
        float rimCorner = Math.max(0f, r - rimStrokePx * 0.5f);
        canvas.drawRoundRect(rimRect, rimCorner, rimCorner, rimPaint);

        if (Math.abs(targetGlow - glowAlpha) >= 0.01f) {
            postInvalidateOnAnimation();
        }
    }

    private static float hypot(float dx, float dy) {
        return (float) Math.sqrt(dx * dx + dy * dy);
    }

    private static int withAlpha(int color, int alpha) {
        return (color & 0x00FFFFFF) | ((alpha & 0xFF) << 24);
    }
}
