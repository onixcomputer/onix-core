package ch.onixresearch.rexbridge;

import android.content.Context;
import android.graphics.Path;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.view.View;
import android.view.Window;

/**
 * Pure Material 3 / Material You surface helper.
 *
 * Provides clean matte M3 tonal container drawables with native elevation outlines
 * and subtle M3 outline-variant hairlines—no glass shaders, blur, or specular glare.
 */
public final class LiquidGlass {
    public static final float DEFAULT_SQUIRCLE_EXPONENT = 4.6f;
    private static final int SQUIRCLE_SEGMENTS = 128;

    private LiquidGlass() {}

    public static Path buildSquirclePath(float left, float top, float right, float bottom) {
        return buildSquirclePath(left, top, right, bottom, DEFAULT_SQUIRCLE_EXPONENT);
    }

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
     * Pure Material 3 dialogs/sheets rely on standard dim scrims rather than window blur.
     */
    public static void applyWindowBlur(Window window, int radiusPx) {
        // Intentionally no-op for pure Material 3 styling.
    }

    /**
     * Clears any RenderEffect blur so surfaces remain crisp matte Material 3.
     */
    public static void applyViewBlur(View v, float radiusPx) {
        if (v != null) {
            try {
                v.setRenderEffect(null);
            } catch (Throwable ignored) {}
        }
    }

    /**
     * Clears any RenderEffect shader so views render as pure Material 3 surfaces.
     */
    public static void applyRefractiveGlassEffect(View v, float cornerDp, float intensity) {
        if (v != null) {
            try {
                v.setRenderEffect(null);
            } catch (Throwable ignored) {}
        }
    }

    /**
     * Creates a clean, solid matte Material 3 tonal surface drawable with rounded corners
     * and an optional subtle 1dp M3 outline-variant border.
     */
    public static Drawable createGlassDrawable(
            Context ctx,
            int fillColor,
            float cornerDp,
            boolean outlineBorder) {
        float density = ctx != null ? ctx.getResources().getDisplayMetrics().density : 2.75f;
        float cornerPx = Math.max(0f, cornerDp) * density;
        int solidFill = (fillColor == 0) ? 0 : (fillColor | 0xFF000000);

        GradientDrawable gd = new GradientDrawable();
        gd.setShape(GradientDrawable.RECTANGLE);
        gd.setCornerRadius(cornerPx);
        gd.setColor(solidFill);
        if (outlineBorder && ctx != null) {
            int strokePx = Math.max(1, Math.round(1.0f * density));
            int outlineColor = (ctx.getColor(R.color.m3_outline_variant) & 0x00FFFFFF) | 0x66000000;
            gd.setStroke(strokePx, outlineColor);
        }
        return gd;
    }
}
