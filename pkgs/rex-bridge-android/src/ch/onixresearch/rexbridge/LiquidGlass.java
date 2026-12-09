package ch.onixresearch.rexbridge;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.ColorFilter;
import android.graphics.LinearGradient;
import android.graphics.Outline;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.RenderEffect;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;

/**
 * Apple Liquid Glass + Material You optical helpers:
 * G2-continuous superellipse squircles, cross-window frosted blur,
 * view-level RenderEffect blur, and top-lit specular glass surfaces.
 */
public final class LiquidGlass {
    public static final float DEFAULT_SQUIRCLE_EXPONENT = 4.6f;
    private static final int SQUIRCLE_SEGMENTS = 128;

    private LiquidGlass() {}

    /**
     * Builds a G2-continuous superellipse (squircle) path with the default exponent (4.6).
     */
    public static Path buildSquirclePath(float left, float top, float right, float bottom) {
        return buildSquirclePath(left, top, right, bottom, DEFAULT_SQUIRCLE_EXPONENT);
    }

    /**
     * Builds a razor-crisp G2-continuous superellipse path sampled at 128 points:
     * |x / rx|^n + |y / ry|^n = 1. Defaults to n = 4.6f if exponent is non-positive.
     */
    public static Path buildSquirclePath(
            float left,
            float top,
            float right,
            float bottom,
            float exponent) {
        Path path = new Path();
        float rx = (right - left) * 0.5f;
        float ry = (bottom - top) * 0.5f;
        if (rx <= 0f || ry <= 0f) {
            return path;
        }
        float n = (Float.isFinite(exponent) && exponent > 0.2f)
                ? exponent
                : DEFAULT_SQUIRCLE_EXPONENT;
        double power = 2.0 / n;
        float cx = left + rx;
        float cy = top + ry;

        for (int i = 0; i < SQUIRCLE_SEGMENTS; i++) {
            double theta = (2.0 * Math.PI * i) / SQUIRCLE_SEGMENTS;
            double cosT = Math.cos(theta);
            double sinT = Math.sin(theta);
            float x = cx + (float) (rx * Math.signum(cosT) * Math.pow(Math.abs(cosT), power));
            float y = cy + (float) (ry * Math.signum(sinT) * Math.pow(Math.abs(sinT), power));
            if (i == 0) {
                path.moveTo(x, y);
            } else {
                path.lineTo(x, y);
            }
        }
        path.close();
        return path;
    }

    /**
     * Safely applies Android 12+ cross-window frosted blur behind and beneath a translucent window.
     */
    public static void applyWindowBlur(Window window, int radiusPx) {
        if (window == null) return;
        try {
            WindowManager wm = window.getWindowManager();
            if (wm == null && window.getContext() != null) {
                wm = window.getContext().getSystemService(WindowManager.class);
            }
            if (wm == null || !wm.isCrossWindowBlurEnabled()) {
                return;
            }
            int clamped = Math.max(0, radiusPx);
            WindowManager.LayoutParams lp = window.getAttributes();
            if (clamped > 0) {
                window.addFlags(WindowManager.LayoutParams.FLAG_BLUR_BEHIND);
                lp.setBlurBehindRadius(clamped);
                window.setAttributes(lp);
                window.setBackgroundBlurRadius(clamped);
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_BLUR_BEHIND);
                lp.setBlurBehindRadius(0);
                window.setAttributes(lp);
                window.setBackgroundBlurRadius(0);
            }
        } catch (Throwable ignored) {
        }
    }

    /**
     * Safely applies (or clears when radiusPx <= 0) an Android 12+ hardware RenderEffect blur on a View.
     */
    public static void applyViewBlur(View v, float radiusPx) {
        if (v == null) return;
        try {
            if (!Float.isFinite(radiusPx) || radiusPx <= 0.01f) {
                v.setRenderEffect(null);
            } else {
                v.setRenderEffect(
                        RenderEffect.createBlurEffect(radiusPx, radiusPx, Shader.TileMode.CLAMP));
            }
        } catch (Throwable ignored) {
        }
    }

    /**
     * Creates a frosted Liquid Glass surface drawable with subtle top-lit ambient frost
     * and an optional 0.85dp vertical specular highlight hairline (#38FFFFFF top -> #08FFFFFF bottom).
     */
    public static Drawable createGlassDrawable(
            Context ctx,
            int fillColor,
            float cornerDp,
            boolean specularRim) {
        float density = ctx != null ? ctx.getResources().getDisplayMetrics().density : 2.75f;
        float cornerPx = Math.max(0f, cornerDp) * density;
        float rimStrokePx = 0.85f * density;
        int frostedFill = modulateFrostedFill(fillColor);
        return new LiquidGlassDrawable(frostedFill, cornerPx, rimStrokePx, specularRim);
    }

    private static int modulateFrostedFill(int fillColor) {
        if (fillColor == 0) {
            return 0;
        }
        int alpha = Color.alpha(fillColor);
        if (alpha == 0xFF) {
            return (fillColor & 0x00FFFFFF) | 0xD9000000;
        }
        return fillColor;
    }

    /**
     * Hardware-friendly frosted glass drawable extending GradientDrawable so View outlines,
     * elevation shadows, and ripple masks work natively with zero deprecated overrides.
     */
    private static final class LiquidGlassDrawable extends GradientDrawable {
        private final float requestedCornerPx;
        private final float rimStrokePx;
        private final boolean specularRim;
        private final int baseFillAlpha;

        private final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint sheenPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint rimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);

        private final RectF fillRect = new RectF();
        private final RectF rimRect = new RectF();

        private float effectiveCornerPx;
        private int lastShaderTop = Integer.MIN_VALUE;
        private int lastShaderBottom = Integer.MIN_VALUE;

        LiquidGlassDrawable(int fillColor, float cornerPx, float rimStrokePx, boolean specularRim) {
            super();
            setShape(RECTANGLE);
            setColor(Color.TRANSPARENT);
            this.requestedCornerPx = cornerPx;
            this.rimStrokePx = rimStrokePx;
            this.specularRim = specularRim;
            this.baseFillAlpha = Color.alpha(fillColor);

            fillPaint.setStyle(Paint.Style.FILL);
            fillPaint.setColor(fillColor);

            sheenPaint.setStyle(Paint.Style.FILL);

            rimPaint.setStyle(Paint.Style.STROKE);
            rimPaint.setStrokeWidth(rimStrokePx);
        }

        @Override
        protected void onBoundsChange(Rect r) {
            super.onBoundsChange(r);
            if (r == null || r.isEmpty()) return;

            fillRect.set(r);
            float halfMin = Math.min(fillRect.width(), fillRect.height()) * 0.5f;
            effectiveCornerPx = Math.min(requestedCornerPx, halfMin);
            setCornerRadius(effectiveCornerPx);

            float inset = rimStrokePx * 0.5f;
            rimRect.set(r.left + inset, r.top + inset, r.right - inset, r.bottom - inset);

            if (r.top != lastShaderTop || r.bottom != lastShaderBottom) {
                lastShaderTop = r.top;
                lastShaderBottom = r.bottom;
                sheenPaint.setShader(new LinearGradient(
                        0f, r.top,
                        0f, r.bottom,
                        new int[] { 0x1AFFFFFF, 0x05FFFFFF, 0x00FFFFFF },
                        new float[] { 0f, 0.42f, 1f },
                        Shader.TileMode.CLAMP));
                if (specularRim) {
                    rimPaint.setShader(new LinearGradient(
                            0f, r.top,
                            0f, r.bottom,
                            new int[] { 0x38FFFFFF, 0x14FFFFFF, 0x08FFFFFF },
                            new float[] { 0f, 0.45f, 1f },
                            Shader.TileMode.CLAMP));
                }
            }
        }

        @Override
        public void getOutline(Outline outline) {
            Rect bounds = getBounds();
            if (bounds == null || bounds.isEmpty()) {
                outline.setEmpty();
                return;
            }
            outline.setRoundRect(bounds, effectiveCornerPx);
            outline.setAlpha(Math.max(0f, Math.min(1f, fillPaint.getAlpha() / 255f)));
        }

        @Override
        public void draw(Canvas canvas) {
            if (fillRect.isEmpty()) return;

            if (Color.alpha(fillPaint.getColor()) > 0) {
                canvas.drawRoundRect(fillRect, effectiveCornerPx, effectiveCornerPx, fillPaint);
            }
            canvas.drawRoundRect(fillRect, effectiveCornerPx, effectiveCornerPx, sheenPaint);

            if (specularRim) {
                float rimCorner = Math.max(0f, effectiveCornerPx - rimStrokePx * 0.5f);
                canvas.drawRoundRect(rimRect, rimCorner, rimCorner, rimPaint);
            }
        }

        @Override
        public void setAlpha(int alpha) {
            super.setAlpha(alpha);
            int clamped = Math.max(0, Math.min(255, alpha));
            fillPaint.setAlpha((baseFillAlpha * clamped) / 255);
            sheenPaint.setAlpha(clamped);
            rimPaint.setAlpha(clamped);
            invalidateSelf();
        }

        @Override
        public void setColorFilter(ColorFilter colorFilter) {
            super.setColorFilter(colorFilter);
            fillPaint.setColorFilter(colorFilter);
            invalidateSelf();
        }
    }
}
