package ch.onixresearch.rexbridge;

import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffColorFilter;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.graphics.drawable.Drawable;
import android.net.Uri;
import android.os.Build;
import android.util.LruCache;

import java.util.Locale;

/**
 * Renders pure matte Material 3 / Material You circular icons for Android apps (including API 33+
 * monochrome themed icons), standalone Web Apps, and Fold App Pairs.
 */
public final class ThemedIconFactory {
    private static final int ICON_SIZE = 192;
    private static final float CIRCLE_INSET = 12f;
    private static final int CACHE_MAX_KB = 4 * 1024;

    private static final LruCache<String, Bitmap> CACHE = new LruCache<String, Bitmap>(CACHE_MAX_KB) {
        @Override
        protected int sizeOf(String key, Bitmap value) {
            if (value == null) return 1;
            return Math.max(1, value.getAllocationByteCount() / 1024);
        }
    };

    private ThemedIconFactory() {}

    public static void clearCache() {
        CACHE.evictAll();
    }

    public static Bitmap createAppIcon(
            Context ctx,
            String packageName,
            Drawable rawIcon,
            boolean themed) {
        String normPkg = packageName != null ? packageName.trim() : "";
        int nightMode = getNightModeFlags(ctx);
        int m3Primary = getColorOr(ctx, R.color.m3_primary, 0xFFA8C7FA);
        int m3PrimaryCont = getColorOr(ctx, R.color.m3_primary_container, 0xFF1B3A6B);
        int m3OnPrimaryCont = getColorOr(ctx, R.color.m3_on_primary_container, 0xFFD3E3FD);
        int m3SurfaceHigh = getColorOr(ctx, R.color.m3_surface_container_high, 0xFF212836);
        int m3OnSurfaceVar = getColorOr(ctx, R.color.m3_on_surface_variant, 0xFFA8B3C4);

        boolean hasIcon = rawIcon != null;
        String pkgKey = !normPkg.isEmpty()
                ? normPkg
                : ("anon:" + (hasIcon ? System.identityHashCode(rawIcon) : 0));
        String cacheKey = buildPalettePrefix(nightMode, m3Primary, m3PrimaryCont, m3SurfaceHigh)
                + "|app|" + pkgKey
                + "|" + (themed ? "t1" : "t0")
                + "|" + (hasIcon ? "i1" : "i0");

        Bitmap cached = CACHE.get(cacheKey);
        if (cached != null && !cached.isRecycled()) {
            return cached;
        }

        int size = ICON_SIZE;
        float cx = size * 0.5f;
        float cy = size * 0.5f;
        float radius = (size * 0.5f) - CIRCLE_INSET;
        float diameter = radius * 2f;

        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);

        // Subtle matte Material 3 elevation shadow
        drawMatteShadow(c, cx, cy, radius);

        // Check Android 13+ Material You monochrome layer when themed icons are enabled
        Drawable monochrome = null;
        if (themed && Build.VERSION.SDK_INT >= 33 && rawIcon instanceof AdaptiveIconDrawable) {
            try {
                monochrome = ((AdaptiveIconDrawable) rawIcon).getMonochrome();
            } catch (Throwable ignored) {
                monochrome = null;
            }
        }

        if (monochrome != null) {
            Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
            bgPaint.setStyle(Paint.Style.FILL);
            bgPaint.setColor(m3PrimaryCont);
            c.drawCircle(cx, cy, radius, bgPaint);

            Drawable glyph = cloneDrawable(monochrome);
            boolean cloned = (glyph != monochrome);
            Rect prevBounds = cloned ? null : monochrome.copyBounds();
            try {
                glyph.setColorFilter(new PorterDuffColorFilter(m3OnPrimaryCont, PorterDuff.Mode.SRC_IN));
                // Adaptive layers have extra inset around the masked viewport; scale so the
                // visible monochrome icon fills 72% of the circle diameter cleanly.
                float extraScale = 1f + 2f * AdaptiveIconDrawable.getExtraInsetFraction();
                float monoBox = diameter * 0.72f * extraScale;
                int left = Math.round(cx - monoBox * 0.5f);
                int top = Math.round(cy - monoBox * 0.5f);
                int right = Math.round(cx + monoBox * 0.5f);
                int bottom = Math.round(cy + monoBox * 0.5f);

                Path circleClip = new Path();
                circleClip.addCircle(cx, cy, radius, Path.Direction.CW);
                c.save();
                c.clipPath(circleClip);
                glyph.setBounds(left, top, right, bottom);
                glyph.draw(c);
                c.restore();
            } finally {
                if (!cloned) {
                    monochrome.clearColorFilter();
                    if (prevBounds != null) {
                        monochrome.setBounds(prevBounds);
                    }
                }
            }
        } else {
            Paint surfacePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
            surfacePaint.setStyle(Paint.Style.FILL);
            surfacePaint.setColor(m3SurfaceHigh);
            c.drawCircle(cx, cy, radius, surfacePaint);

            Path circleClip = new Path();
            circleClip.addCircle(cx, cy, radius, Path.Direction.CW);
            c.save();
            c.clipPath(circleClip);

            if (rawIcon instanceof AdaptiveIconDrawable) {
                AdaptiveIconDrawable adaptive = (AdaptiveIconDrawable) rawIcon;
                float extraScale = 1f + 2f * AdaptiveIconDrawable.getExtraInsetFraction();
                float layerRadius = radius * extraScale;
                int left = Math.round(cx - layerRadius);
                int top = Math.round(cy - layerRadius);
                int right = Math.round(cx + layerRadius);
                int bottom = Math.round(cy + layerRadius);

                drawLayerSafely(c, adaptive.getBackground(), left, top, right, bottom);
                drawLayerSafely(c, adaptive.getForeground(), left, top, right, bottom);
            } else if (rawIcon != null) {
                float maxBox = diameter * 0.74f;
                int iw = rawIcon.getIntrinsicWidth();
                int ih = rawIcon.getIntrinsicHeight();
                float drawW = maxBox;
                float drawH = maxBox;
                if (iw > 0 && ih > 0) {
                    float aspect = (float) iw / (float) ih;
                    if (aspect >= 1f) {
                        drawH = maxBox / aspect;
                    } else {
                        drawW = maxBox * aspect;
                    }
                }
                int left = Math.round(cx - drawW * 0.5f);
                int top = Math.round(cy - drawH * 0.5f);
                int right = Math.round(cx + drawW * 0.5f);
                int bottom = Math.round(cy + drawH * 0.5f);
                drawLayerSafely(c, rawIcon, left, top, right, bottom);
            } else {
                String mono = extractMonogram(normPkg, "AP");
                drawCenteredMonogram(c, mono, cx, cy, 54f, m3OnSurfaceVar);
            }

            c.restore();
        }

        CACHE.put(cacheKey, bmp);
        return bmp;
    }

    public static Bitmap createWebAppIcon(Context ctx, String title, String url) {
        String normTitle = title != null ? title.trim() : "";
        String normUrl = url != null ? url.trim() : "";
        String domain = extractDomain(normUrl);

        int nightMode = getNightModeFlags(ctx);
        int m3Primary = getColorOr(ctx, R.color.m3_primary, 0xFFA8C7FA);
        int m3PrimaryCont = getColorOr(ctx, R.color.m3_primary_container, 0xFF1B3A6B);
        int m3SurfaceHigh = getColorOr(ctx, R.color.m3_surface_container_high, 0xFF212836);
        int m3SecondaryCont = getColorOr(ctx, R.color.m3_secondary_container, 0xFF253244);
        int m3OnSecondaryCont = getColorOr(ctx, R.color.m3_on_secondary_container, 0xFFD3E3FD);
        int m3TertiaryCont = getTertiaryContainerColor(ctx, m3SecondaryCont);
        int m3OnTertiaryCont = getOnTertiaryContainerColor(ctx);

        String cacheKey = buildPalettePrefix(nightMode, m3Primary, m3PrimaryCont, m3SurfaceHigh)
                + "|web|" + Integer.toHexString(m3SecondaryCont)
                + "|" + Integer.toHexString(m3TertiaryCont)
                + "|" + normTitle + "|" + domain;

        Bitmap cached = CACHE.get(cacheKey);
        if (cached != null && !cached.isRecycled()) {
            return cached;
        }

        int size = ICON_SIZE;
        float cx = size * 0.5f;
        float cy = size * 0.5f;
        float radius = (size * 0.5f) - CIRCLE_INSET;

        boolean useTertiary = (Math.abs((domain.isEmpty() ? normTitle : domain).hashCode()) & 1) == 1;
        int fillColor = useTertiary ? m3TertiaryCont : m3SecondaryCont;
        int glyphColor = useTertiary ? m3OnTertiaryCont : m3OnSecondaryCont;

        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);

        drawMatteShadow(c, cx, cy, radius);

        Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        fillPaint.setStyle(Paint.Style.FILL);
        fillPaint.setColor(fillColor);
        c.drawCircle(cx, cy, radius, fillPaint);

        String labelSource = !normTitle.isEmpty() ? normTitle : domain;
        String mono = extractMonogram(labelSource, "WB");
        drawCenteredMonogram(c, mono, cx, size * 0.45f, mono.length() == 1 ? 64f : 54f, glyphColor);

        // Minimal matte globe / link indicator at bottom
        float gx = cx;
        float gy = size - 40f;
        float gr = 9.5f;
        Paint globePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        globePaint.setStyle(Paint.Style.STROKE);
        globePaint.setStrokeWidth(2.4f);
        globePaint.setColor(withAlpha(glyphColor, 0xC8));
        c.drawCircle(gx, gy, gr, globePaint);
        c.drawLine(gx - gr, gy, gx + gr, gy, globePaint);
        RectF meridian = new RectF(gx - gr * 0.48f, gy - gr, gx + gr * 0.48f, gy + gr);
        c.drawOval(meridian, globePaint);

        CACHE.put(cacheKey, bmp);
        return bmp;
    }

    public static Bitmap createAppPairIcon(
            Context ctx,
            String leftPkg,
            Bitmap leftIcon,
            String rightPkg,
            Bitmap rightIcon) {
        String normLeft = leftPkg != null ? leftPkg.trim() : "";
        String normRight = rightPkg != null ? rightPkg.trim() : "";

        int nightMode = getNightModeFlags(ctx);
        int m3Primary = getColorOr(ctx, R.color.m3_primary, 0xFFA8C7FA);
        int m3PrimaryCont = getColorOr(ctx, R.color.m3_primary_container, 0xFF1B3A6B);
        int m3OnPrimaryCont = getColorOr(ctx, R.color.m3_on_primary_container, 0xFFD3E3FD);
        int m3SurfaceHigh = getColorOr(ctx, R.color.m3_surface_container_high, 0xFF212836);
        int m3OutlineVar = getColorOr(ctx, R.color.m3_outline_variant, 0xFF30394A);

        boolean hasLeft = leftIcon != null && !leftIcon.isRecycled();
        boolean hasRight = rightIcon != null && !rightIcon.isRecycled();
        String cacheKey = buildPalettePrefix(nightMode, m3Primary, m3PrimaryCont, m3SurfaceHigh)
                + "|pair|" + normLeft + "|" + normRight
                + "|" + (hasLeft ? (System.identityHashCode(leftIcon) + ":" + leftIcon.getGenerationId()) : "0")
                + "|" + (hasRight ? (System.identityHashCode(rightIcon) + ":" + rightIcon.getGenerationId()) : "0");

        Bitmap cached = CACHE.get(cacheKey);
        if (cached != null && !cached.isRecycled()) {
            return cached;
        }

        int size = ICON_SIZE;
        float cx = size * 0.5f;
        float cy = size * 0.5f;
        float radius = (size * 0.5f) - CIRCLE_INSET;

        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);

        drawMatteShadow(c, cx, cy, radius);

        Paint containerPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        containerPaint.setStyle(Paint.Style.FILL);
        containerPaint.setColor(m3SurfaceHigh);
        c.drawCircle(cx, cy, radius, containerPaint);

        float miniRadius = 39f;
        float leftCx = 69f;
        float leftCy = 70f;
        float rightCx = 123f;
        float rightCy = 122f;

        Paint bmpPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);

        // Top-left mini app badge
        drawMiniCircleBadge(
                c, leftIcon, normLeft, leftCx, leftCy, miniRadius,
                m3PrimaryCont, m3OnPrimaryCont, bmpPaint);

        // Matte surface cutout separating the two Fold pair apps cleanly
        Paint cutoutPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        cutoutPaint.setStyle(Paint.Style.FILL);
        cutoutPaint.setColor(m3SurfaceHigh);
        c.drawCircle(rightCx, rightCy, miniRadius + 5.5f, cutoutPaint);

        // Bottom-right mini app badge
        drawMiniCircleBadge(
                c, rightIcon, normRight, rightCx, rightCy, miniRadius,
                m3PrimaryCont, m3OnPrimaryCont, bmpPaint);

        // Subtle Material 3 outline-variant outer stroke
        Paint borderPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        borderPaint.setStyle(Paint.Style.STROKE);
        borderPaint.setStrokeWidth(2f);
        borderPaint.setColor(withAlpha(m3OutlineVar, 0x80));
        c.drawCircle(cx, cy, radius - 1f, borderPaint);

        CACHE.put(cacheKey, bmp);
        return bmp;
    }

    // -------------------------------------------------------------------------
    // Helpers
    // -------------------------------------------------------------------------

    private static void drawMiniCircleBadge(
            Canvas c,
            Bitmap icon,
            String fallbackPkg,
            float cx,
            float cy,
            float r,
            int fallbackFill,
            int fallbackFg,
            Paint bmpPaint) {
        if (icon != null && !icon.isRecycled()) {
            Path clip = new Path();
            clip.addCircle(cx, cy, r, Path.Direction.CW);
            c.save();
            c.clipPath(clip);
            RectF dst = new RectF(cx - r, cy - r, cx + r, cy + r);
            c.drawBitmap(icon, null, dst, bmpPaint);
            c.restore();
        } else {
            Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
            fill.setColor(fallbackFill);
            c.drawCircle(cx, cy, r, fill);
            String mono = extractMonogram(shortPackageName(fallbackPkg), "AP");
            drawCenteredMonogram(c, mono, cx, cy, 28f, fallbackFg);
        }
    }

    private static void drawMatteShadow(Canvas c, float cx, float cy, float radius) {
        Paint shadow = new Paint(Paint.ANTI_ALIAS_FLAG);
        shadow.setColor(0x22000000);
        c.drawCircle(cx, cy + 3f, radius, shadow);
    }

    private static void drawLayerSafely(Canvas c, Drawable layer, int left, int top, int right, int bottom) {
        if (layer == null) return;
        Drawable target = cloneDrawable(layer);
        boolean cloned = (target != layer);
        Rect prev = cloned ? null : layer.copyBounds();
        try {
            target.setBounds(left, top, right, bottom);
            target.draw(c);
        } catch (Throwable ignored) {
        } finally {
            if (!cloned && prev != null) {
                layer.setBounds(prev);
            }
        }
    }

    private static Drawable cloneDrawable(Drawable source) {
        Drawable.ConstantState cs = source.getConstantState();
        if (cs != null) {
            try {
                return cs.newDrawable().mutate();
            } catch (Throwable ignored) {}
        }
        return source;
    }

    private static void drawCenteredMonogram(
            Canvas c,
            String text,
            float cx,
            float cy,
            float textSize,
            int color) {
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        paint.setTextAlign(Paint.Align.CENTER);
        paint.setTextSize(textSize);
        paint.setLetterSpacing(0.01f);
        paint.setColor(color);
        Paint.FontMetrics fm = paint.getFontMetrics();
        float baseline = cy - ((fm.ascent + fm.descent) * 0.5f);
        c.drawText(text, cx, baseline, paint);
    }

    private static String buildPalettePrefix(
            int nightMode,
            int m3Primary,
            int m3PrimaryCont,
            int m3SurfaceHigh) {
        return "m3i1|" + nightMode
                + "|" + Integer.toHexString(m3Primary)
                + "|" + Integer.toHexString(m3PrimaryCont)
                + "|" + Integer.toHexString(m3SurfaceHigh);
    }

    private static int getNightModeFlags(Context ctx) {
        if (ctx == null || ctx.getResources() == null || ctx.getResources().getConfiguration() == null) {
            return 0;
        }
        return ctx.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK;
    }

    private static int getColorOr(Context ctx, int resId, int fallback) {
        if (ctx == null) return fallback;
        try {
            return ctx.getColor(resId);
        } catch (Throwable ignored) {
            return fallback;
        }
    }

    private static int getTertiaryContainerColor(Context ctx, int m3SecondaryCont) {
        if (ctx != null && Build.VERSION.SDK_INT >= 34) {
            try {
                return ctx.getColor(android.R.color.system_tertiary_container_dark);
            } catch (Throwable ignored) {}
        }
        int m3Tertiary = getColorOr(ctx, R.color.m3_tertiary, 0xFF7DD3FC);
        return blendColor(m3SecondaryCont, m3Tertiary, 0.22f);
    }

    private static int getOnTertiaryContainerColor(Context ctx) {
        if (ctx != null && Build.VERSION.SDK_INT >= 34) {
            try {
                return ctx.getColor(android.R.color.system_on_tertiary_container_dark);
            } catch (Throwable ignored) {}
        }
        return getColorOr(ctx, R.color.m3_tertiary, 0xFF7DD3FC);
    }

    private static int blendColor(int base, int overlay, float ratio) {
        float inv = 1f - ratio;
        int r = Math.round(Color.red(base) * inv + Color.red(overlay) * ratio);
        int g = Math.round(Color.green(base) * inv + Color.green(overlay) * ratio);
        int b = Math.round(Color.blue(base) * inv + Color.blue(overlay) * ratio);
        return Color.argb(0xFF, clamp255(r), clamp255(g), clamp255(b));
    }

    private static int clamp255(int v) {
        return Math.max(0, Math.min(255, v));
    }

    private static int withAlpha(int color, int alpha) {
        return (color & 0x00FFFFFF) | ((alpha & 0xFF) << 24);
    }

    private static String extractDomain(String url) {
        if (url == null || url.isEmpty()) return "";
        try {
            Uri uri = Uri.parse(url);
            String host = uri.getHost();
            if (host == null || host.isEmpty()) {
                uri = Uri.parse("https://" + url);
                host = uri.getHost();
            }
            if (host == null) return "";
            String lower = host.trim().toLowerCase(Locale.US);
            if (lower.startsWith("www.")) {
                lower = lower.substring(4);
            }
            return lower;
        } catch (Throwable ignored) {
            return "";
        }
    }

    private static String shortPackageName(String pkg) {
        if (pkg == null || pkg.isEmpty()) return "";
        int lastDot = pkg.lastIndexOf('.');
        return (lastDot >= 0 && lastDot + 1 < pkg.length()) ? pkg.substring(lastDot + 1) : pkg;
    }

    private static String extractMonogram(String raw, String fallback) {
        if (raw == null) return fallback;
        String cleaned = raw.trim();
        if (cleaned.isEmpty()) return fallback;
        String[] parts = cleaned.split("[-_/\\s.]+");
        StringBuilder out = new StringBuilder(2);
        for (String p : parts) {
            if (p.isEmpty()) continue;
            char ch = p.charAt(0);
            if (Character.isLetterOrDigit(ch)) {
                out.append(Character.toUpperCase(ch));
                if (out.length() == 2) return out.toString();
            }
        }
        if (out.length() == 1 && cleaned.length() >= 2) {
            for (int i = 1; i < cleaned.length(); i++) {
                char ch = cleaned.charAt(i);
                if (Character.isLetterOrDigit(ch)) {
                    out.append(Character.toUpperCase(ch));
                    break;
                }
            }
        }
        return out.length() > 0 ? out.toString() : fallback;
    }
}
