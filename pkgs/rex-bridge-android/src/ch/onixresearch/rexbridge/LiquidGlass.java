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
import android.graphics.RuntimeShader;
import android.graphics.Shader;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;

import java.util.WeakHashMap;

/**
 * Apple Liquid Glass + Material You optical helpers:
 * G2-continuous superellipse squircles, cross-window frosted blur,
 * view-level RenderEffect blur, and top-lit specular glass surfaces.
 */
public final class LiquidGlass {
    public static final float DEFAULT_SQUIRCLE_EXPONENT = 4.6f;
    private static final int SQUIRCLE_SEGMENTS = 128;

    private static final String REFRACTIVE_GLASS_AGSL =
            "uniform shader content;\n"
            + "uniform float2 size;\n"
            + "uniform float radius;\n"
            + "uniform float intensity;\n"
            + "\n"
            + "float roundedBoxSDF(float2 p, float2 b, float r) {\n"
            + "    float2 q = abs(p) - b + float2(r);\n"
            + "    return length(max(q, float2(0.0))) + min(max(q.x, q.y), 0.0) - r;\n"
            + "}\n"
            + "\n"
            + "half4 main(float2 fragCoord) {\n"
            + "    float2 safeSize = max(size, float2(2.0));\n"
            + "    float2 halfSize = safeSize * 0.5;\n"
            + "    float r = clamp(radius, 0.0, min(halfSize.x, halfSize.y));\n"
            + "    float2 p = fragCoord - halfSize;\n"
            + "    float d = roundedBoxSDF(p, halfSize, r);\n"
            + "    half4 base = content.eval(fragCoord);\n"
            + "    if (d > 1.0 || base.a <= 0.001) {\n"
            + "        return base;\n"
            + "    }\n"
            + "    float minDim = min(safeSize.x, safeSize.y);\n"
            + "    float rimWidth = clamp(minDim * 0.10, 3.0, 14.0);\n"
            + "    float distFromEdge = max(-d, 0.0);\n"
            + "    float edgeFactor = 1.0 - smoothstep(0.0, rimWidth, distFromEdge);\n"
            + "    float2 q = abs(p) - halfSize + float2(r);\n"
            + "    float2 gradSign = float2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);\n"
            + "    float2 grad = (q.x > 0.0 && q.y > 0.0)\n"
            + "        ? normalize(max(q, float2(0.0001))) * gradSign\n"
            + "        : (q.x > q.y ? float2(gradSign.x, 0.0) : float2(0.0, gradSign.y));\n"
            + "    float k = clamp(intensity, 0.0, 1.0);\n"
            + "    half3 rgb = base.rgb;\n"
            + "    if (edgeFactor > 0.001) {\n"
            + "        float lensCurve = edgeFactor * edgeFactor * k;\n"
            + "        float refractPx = lensCurve * min(rimWidth * 0.28, 3.2);\n"
            + "        float chromaPx = lensCurve * 0.85;\n"
            + "        float2 uvBase = clamp(fragCoord - grad * refractPx, float2(0.5), safeSize - float2(0.5));\n"
            + "        float2 uvR = clamp(uvBase - grad * chromaPx, float2(0.5), safeSize - float2(0.5));\n"
            + "        float2 uvB = clamp(uvBase + grad * chromaPx, float2(0.5), safeSize - float2(0.5));\n"
            + "        half4 cG = content.eval(uvBase);\n"
            + "        half4 cR = content.eval(uvR);\n"
            + "        half4 cB = content.eval(uvB);\n"
            + "        half3 refractedRgb = half3(cR.r, cG.g, cB.b);\n"
            + "        rgb = mix(base.rgb, refractedRgb, half(edgeFactor * 0.85));\n"
            + "    }\n"
            + "    float topLight = clamp(dot(grad, normalize(float2(-0.22, -0.975))) * 0.5 + 0.5, 0.0, 1.0);\n"
            + "    float topBand = 1.0 - smoothstep(0.0, safeSize.y * 0.42, fragCoord.y);\n"
            + "    float fresnelRim = pow(edgeFactor, 2.2) * (0.35 + 0.65 * topLight);\n"
            + "    float hairline = (1.0 - smoothstep(0.0, 1.6, distFromEdge)) * (0.45 + 0.55 * topLight);\n"
            + "    half spec = half((fresnelRim * 0.16 + hairline * 0.22 + topBand * 0.045) * k * float(base.a));\n"
            + "    rgb = clamp(rgb + half3(spec), half3(0.0), half3(base.a));\n"
            + "    return half4(rgb, base.a);\n"
            + "}\n";

    private static final WeakHashMap<View, RefractiveGlassController> REFRACTIVE_CONTROLLERS =
            new WeakHashMap<>();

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
     * Applies an Android 13+ (API 33+) AGSL RuntimeShader refractive Liquid Glass bezel effect
     * (curved Fresnel rim refraction, micro chromatic dispersion along the outer ~10% bezel, and
     * top-lit glass specular highlight) while leaving interior text and icons 100% razor-sharp.
     * Clears the effect cleanly when intensity <= 0, and silently falls back on older APIs or
     * unsupported GPUs.
     */
    public static void applyRefractiveGlassEffect(View v, float cornerDp, float intensity) {
        if (v == null) return;
        try {
            if (!Float.isFinite(intensity) || intensity <= 0f) {
                RefractiveGlassController existing;
                synchronized (REFRACTIVE_CONTROLLERS) {
                    existing = REFRACTIVE_CONTROLLERS.remove(v);
                }
                if (existing != null) {
                    v.removeOnLayoutChangeListener(existing);
                }
                v.setRenderEffect(null);
                return;
            }

            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                return;
            }

            float density = v.getResources() != null
                    ? v.getResources().getDisplayMetrics().density
                    : 2.75f;
            float cornerPx = Math.max(0f, Float.isFinite(cornerDp) ? cornerDp : 0f) * density;
            float clampedIntensity = Math.max(0f, Math.min(1f, intensity));

            RefractiveGlassController controller;
            boolean addedListener = false;
            synchronized (REFRACTIVE_CONTROLLERS) {
                controller = REFRACTIVE_CONTROLLERS.get(v);
                if (controller == null) {
                    controller = new RefractiveGlassController(cornerPx, clampedIntensity);
                    REFRACTIVE_CONTROLLERS.put(v, controller);
                    addedListener = true;
                } else {
                    controller.updateParams(cornerPx, clampedIntensity);
                }
            }

            if (addedListener) {
                v.addOnLayoutChangeListener(controller);
            }
            controller.applyIfSized(v);
        } catch (Throwable ignored) {
            try {
                v.setRenderEffect(null);
            } catch (Throwable ignored2) {
            }
        }
    }

    private static final class RefractiveGlassController implements View.OnLayoutChangeListener {
        private final RuntimeShader shader;
        private float cornerPx;
        private float intensity;
        private int lastWidth = -1;
        private int lastHeight = -1;
        private float lastRadius = -1f;
        private float lastIntensity = -1f;

        RefractiveGlassController(float cornerPx, float intensity) {
            this.shader = new RuntimeShader(REFRACTIVE_GLASS_AGSL);
            this.cornerPx = cornerPx;
            this.intensity = intensity;
        }

        void updateParams(float cornerPx, float intensity) {
            this.cornerPx = cornerPx;
            this.intensity = intensity;
        }

        void applyIfSized(View v) {
            int w = v.getWidth();
            int h = v.getHeight();
            if (w <= 0 || h <= 0) return;

            float effectiveRadius = Math.min(cornerPx, Math.min(w, h) * 0.5f);
            if (w == lastWidth
                    && h == lastHeight
                    && Math.abs(effectiveRadius - lastRadius) < 0.05f
                    && Math.abs(intensity - lastIntensity) < 0.001f) {
                return;
            }

            lastWidth = w;
            lastHeight = h;
            lastRadius = effectiveRadius;
            lastIntensity = intensity;

            try {
                shader.setFloatUniform("size", (float) w, (float) h);
                shader.setFloatUniform("radius", effectiveRadius);
                shader.setFloatUniform("intensity", intensity);
                v.setRenderEffect(RenderEffect.createRuntimeShaderEffect(shader, "content"));
            } catch (Throwable ignored) {
                try {
                    v.setRenderEffect(null);
                } catch (Throwable ignored2) {
                }
            }
        }

        @Override
        public void onLayoutChange(
                View v,
                int left,
                int top,
                int right,
                int bottom,
                int oldLeft,
                int oldTop,
                int oldRight,
                int oldBottom) {
            applyIfSized(v);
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
