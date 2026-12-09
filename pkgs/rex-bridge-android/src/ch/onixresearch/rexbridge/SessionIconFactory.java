package ch.onixresearch.rexbridge;

import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.util.LruCache;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * Generates Apple Liquid Glass + Material You G2-continuous superellipse icons
 * and frosted 2x2 folder icons for Rex sessions, driven by live wallpaper-harmonized
 * Material 3 dynamic color roles.
 */
public final class SessionIconFactory {
    private static final int ICON_SIZE = 192;
    private static final float SQUIRCLE_INSET = 14f;
    private static final float SQUIRCLE_EXPONENT = LiquidGlass.DEFAULT_SQUIRCLE_EXPONENT;
    private static final int CACHE_MAX_KB = 4 * 1024;
    private static final LruCache<String, Bitmap> CACHE = new LruCache<String, Bitmap>(CACHE_MAX_KB) {
        @Override
        protected int sizeOf(String key, Bitmap value) {
            if (value == null) return 1;
            return Math.max(1, value.getAllocationByteCount() / 1024);
        }
    };

    private SessionIconFactory() {}

    public static void clearCache() {
        CACHE.evictAll();
    }

    private static int getNightModeFlags(Context ctx) {
        if (ctx == null || ctx.getResources() == null || ctx.getResources().getConfiguration() == null) {
            return 0;
        }
        return ctx.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK;
    }

    public static Bitmap createIcon(Context ctx, String cleanTitle, String hostSlug, String status) {
        return createIcon(ctx, cleanTitle, hostSlug, status, false);
    }

    public static Bitmap createIcon(
            Context ctx,
            String cleanTitle,
            String hostSlug,
            String status,
            boolean warmLive) {
        String normTitle = cleanTitle != null ? cleanTitle.trim() : "RX";
        String normHost = hostSlug != null ? hostSlug.trim().toLowerCase(Locale.US) : "bd";
        String normStatus = status != null ? status.trim().toLowerCase(Locale.US) : "idle";

        int m3Primary = ctx != null ? ctx.getColor(R.color.m3_primary) : 0xFFA8C7FA;
        int m3PrimaryCont = ctx != null ? ctx.getColor(R.color.m3_primary_container) : 0xFF1B3A6B;
        int m3OnPrimaryCont = ctx != null ? ctx.getColor(R.color.m3_on_primary_container) : 0xFFD3E3FD;
        int m3SecondaryCont = ctx != null ? ctx.getColor(R.color.m3_secondary_container) : 0xFF253244;
        int m3SurfaceHighest = ctx != null ? ctx.getColor(R.color.m3_surface_container_highest) : 0xFF2B3344;
        int m3SurfaceLowest = ctx != null ? ctx.getColor(R.color.m3_surface_container_lowest) : 0xFF06080C;
        int m3OnSurfaceVar = ctx != null ? ctx.getColor(R.color.m3_on_surface_variant) : 0xFFA8B3C4;
        int m3Tertiary = ctx != null ? ctx.getColor(R.color.m3_tertiary) : 0xFF7DD3FC;
        int m3Error = ctx != null ? ctx.getColor(R.color.m3_error) : 0xFFFFB4AB;
        int m3ErrorCont = ctx != null ? ctx.getColor(R.color.m3_error_container) : 0xFF5C1A1B;

        int nightMode = getNightModeFlags(ctx);
        String key = "lgv4|" + nightMode + "|" + normTitle + "|" + normHost + "|" + normStatus
                + "|" + (warmLive ? "1" : "0")
                + "|" + Integer.toHexString(m3Primary)
                + "|" + Integer.toHexString(m3PrimaryCont)
                + "|" + Integer.toHexString(m3OnPrimaryCont)
                + "|" + Integer.toHexString(m3SecondaryCont)
                + "|" + Integer.toHexString(m3SurfaceHighest)
                + "|" + Integer.toHexString(m3SurfaceLowest)
                + "|" + Integer.toHexString(m3Tertiary)
                + "|" + Integer.toHexString(m3Error);

        Bitmap cached = CACHE.get(key);
        if (cached != null && !cached.isRecycled()) {
            return cached;
        }

        int size = ICON_SIZE;
        float cx = size * 0.5f;
        float cy = size * 0.5f;
        float left = SQUIRCLE_INSET;
        float top = SQUIRCLE_INSET;
        float right = size - SQUIRCLE_INSET;
        float bottom = size - SQUIRCLE_INSET;

        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);

        // Pick Material 3 tonal surface + foreground role based on live session state
        int fillColor;
        int highlightTint;
        int glyphColor;
        int hostColor;
        int ringColor = 0;

        if ("error".equals(normStatus)) {
            fillColor = m3ErrorCont;
            highlightTint = blendColor(m3ErrorCont, m3Error, 0.34f);
            glyphColor = m3Error;
            hostColor = withAlpha(m3Error, 0xCC);
            ringColor = m3Error;
        } else if ("blocked".equals(normStatus)) {
            fillColor = blendColor(m3PrimaryCont, 0xFF523808, 0.48f);
            highlightTint = blendColor(fillColor, 0xFFFDE68A, 0.28f);
            glyphColor = 0xFFFDE68A;
            hostColor = 0xD4FDDF8A;
            ringColor = 0xFFF59E0B;
        } else if ("working".equals(normStatus) || warmLive) {
            fillColor = m3PrimaryCont;
            highlightTint = blendColor(m3PrimaryCont, m3Primary, 0.32f);
            glyphColor = m3OnPrimaryCont;
            hostColor = withAlpha(m3OnPrimaryCont, 0xC4);
            ringColor = m3Primary;
        } else if ("done".equals(normStatus)) {
            fillColor = m3SecondaryCont;
            highlightTint = blendColor(m3SecondaryCont, m3Tertiary, 0.24f);
            glyphColor = m3Primary;
            hostColor = withAlpha(m3OnSurfaceVar, 0xCC);
        } else {
            fillColor = m3SurfaceHighest;
            highlightTint = blendColor(m3SurfaceHighest, m3Primary, 0.16f);
            glyphColor = m3Primary;
            hostColor = withAlpha(m3OnSurfaceVar, 0xB8);
        }

        // Layered ambient elevation shadow beneath G2 squircle
        Path softShadowPath = LiquidGlass.buildSquirclePath(
                left - 2f, top + 5f, right + 2f, bottom + 7f, SQUIRCLE_EXPONENT);
        Paint softShadow = new Paint(Paint.ANTI_ALIAS_FLAG);
        softShadow.setColor(0x1E000000);
        c.drawPath(softShadowPath, softShadow);

        Path contactShadowPath = LiquidGlass.buildSquirclePath(
                left, top + 2.5f, right, bottom + 3.5f, SQUIRCLE_EXPONENT);
        Paint contactShadow = new Paint(Paint.ANTI_ALIAS_FLAG);
        contactShadow.setColor(0x2C000000);
        c.drawPath(contactShadowPath, contactShadow);

        // Primary G2 continuous superellipse filled with layered radial Material You dynamic color
        Path squirclePath = LiquidGlass.buildSquirclePath(
                left, top, right, bottom, SQUIRCLE_EXPONENT);
        int deepBase = blendColor(fillColor, 0xFF000000, 0.24f);
        Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        fillPaint.setShader(new RadialGradient(
                cx - 34f, cy - 46f, 156f,
                new int[] { highlightTint, fillColor, deepBase },
                new float[] { 0f, 0.56f, 1f },
                Shader.TileMode.CLAMP));
        c.drawPath(squirclePath, fillPaint);

        // Soft top-left Liquid Glass specular wash & subtle lower depth inside clipped squircle
        c.save();
        c.clipPath(squirclePath);

        Paint sheenPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        sheenPaint.setShader(new LinearGradient(
                left, top, left + 124f, top + 124f,
                new int[] { 0x2AFFFFFF, 0x0CFFFFFF, 0x00FFFFFF },
                new float[] { 0f, 0.38f, 1f },
                Shader.TileMode.CLAMP));
        c.drawRect(left, top, right, bottom, sheenPaint);

        Paint bottomDepthPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        bottomDepthPaint.setShader(new LinearGradient(
                cx, bottom - 48f, cx, bottom,
                0x00000000, 0x24000000,
                Shader.TileMode.CLAMP));
        c.drawRect(left, bottom - 48f, right, bottom, bottomDepthPaint);

        // Expressive live glowing arc / rim for working / warmLive / blocked / error
        if (ringColor != 0) {
            Path glowPath = LiquidGlass.buildSquirclePath(
                    left + 2.5f, top + 2.5f, right - 2.5f, bottom - 2.5f, SQUIRCLE_EXPONENT);
            Paint outerGlow = new Paint(Paint.ANTI_ALIAS_FLAG);
            outerGlow.setStyle(Paint.Style.STROKE);
            outerGlow.setStrokeWidth(11f);
            outerGlow.setColor(withAlpha(ringColor, 0x3A));
            c.drawPath(glowPath, outerGlow);

            Paint liveRim = new Paint(Paint.ANTI_ALIAS_FLAG);
            liveRim.setStyle(Paint.Style.STROKE);
            liveRim.setStrokeWidth(4.6f);
            int luminousPeak = blendColor(ringColor, 0xFFFFFFFF, 0.36f);
            liveRim.setShader(new LinearGradient(
                    right, top, left, bottom,
                    new int[] { luminousPeak, ringColor, withAlpha(ringColor, 0x8C) },
                    new float[] { 0f, 0.52f, 1f },
                    Shader.TileMode.CLAMP));
            c.drawPath(glowPath, liveRim);
        }

        c.restore();

        // Top-left Liquid Glass specular inner rim sheen
        Path innerRimPath = LiquidGlass.buildSquirclePath(
                left + 1.3f, top + 1.3f, right - 1.3f, bottom - 1.3f, SQUIRCLE_EXPONENT);
        Paint innerRimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        innerRimPaint.setStyle(Paint.Style.STROKE);
        innerRimPaint.setStrokeWidth(2.4f);
        innerRimPaint.setShader(new LinearGradient(
                left, top, right, bottom,
                new int[] { 0x52FFFFFF, 0x1AFFFFFF, 0x0AFFFFFF },
                new float[] { 0f, 0.44f, 1f },
                Shader.TileMode.CLAMP));
        c.drawPath(innerRimPath, innerRimPaint);

        // Crisp Material You geometric 2-letter monogram with subtle optical lift
        String mono = extractMonogram(normTitle);
        Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        textPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        textPaint.setTextAlign(Paint.Align.CENTER);
        textPaint.setTextSize(mono.length() == 1 ? 66f : 56f);
        textPaint.setLetterSpacing(0.01f);
        Paint.FontMetrics fm = textPaint.getFontMetrics();
        float textY = (size * 0.465f) - ((fm.ascent + fm.descent) * 0.5f);

        textPaint.setColor(0x2C000000);
        c.drawText(mono, cx, textY + 2f, textPaint);

        textPaint.setColor(glyphColor);
        c.drawText(mono, cx, textY, textPaint);

        // Subtle host tag tucked cleanly inside bottom curve
        Paint hostPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        hostPaint.setColor(hostColor);
        hostPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        hostPaint.setTextAlign(Paint.Align.CENTER);
        hostPaint.setTextSize(20.5f);
        hostPaint.setLetterSpacing(0.04f);
        String shortHost = normHost.length() > 4 ? normHost.substring(0, 4) : normHost;
        c.drawText(shortHost, cx, size - 34f, hostPaint);

        // Expressive live glowing dot badge on top-right corner
        int dotColor = 0;
        if ("blocked".equals(normStatus)) dotColor = 0xFFF59E0B;
        else if ("error".equals(normStatus)) dotColor = m3Error;
        else if ("working".equals(normStatus) || warmLive) dotColor = m3Primary;
        else if ("done".equals(normStatus)) dotColor = m3Tertiary;

        if (dotColor != 0) {
            float bx = size - 33f;
            float by = 33f;

            Paint halo = new Paint(Paint.ANTI_ALIAS_FLAG);
            halo.setShader(new RadialGradient(
                    bx, by, 21f,
                    new int[] { withAlpha(dotColor, 0x60), withAlpha(dotColor, 0x00) },
                    new float[] { 0.45f, 1f },
                    Shader.TileMode.CLAMP));
            c.drawCircle(bx, by, 21f, halo);

            Paint cutout = new Paint(Paint.ANTI_ALIAS_FLAG);
            cutout.setColor(m3SurfaceLowest);
            c.drawCircle(bx, by, 14.5f, cutout);

            Paint dot = new Paint(Paint.ANTI_ALIAS_FLAG);
            dot.setShader(new RadialGradient(
                    bx - 3f, by - 3f, 12f,
                    new int[] { blendColor(dotColor, 0xFFFFFFFF, 0.35f), dotColor },
                    new float[] { 0f, 1f },
                    Shader.TileMode.CLAMP));
            c.drawCircle(bx, by, 10.5f, dot);

            Paint glint = new Paint(Paint.ANTI_ALIAS_FLAG);
            glint.setColor(0x88FFFFFF);
            c.drawCircle(bx - 3.2f, by - 3.2f, 2.6f, glint);
        }

        CACHE.put(key, bmp);
        return bmp;
    }

    /**
     * Renders a frosted Material You G2-continuous superellipse folder icon
     * containing a crisp 2x2 grid of up to 4 mini-previews.
     */
    public static Bitmap createFolderIcon(Context ctx, List<Bitmap> previews) {
        int m3Primary = ctx != null ? ctx.getColor(R.color.m3_primary) : 0xFFA8C7FA;
        int m3PrimaryCont = ctx != null ? ctx.getColor(R.color.m3_primary_container) : 0xFF1B3A6B;
        int m3SurfaceHighest = ctx != null ? ctx.getColor(R.color.m3_surface_container_highest) : 0xFF2B3344;
        int nightMode = getNightModeFlags(ctx);

        // Collect up to 4 valid preview bitmaps up front so we can build a deterministic cache key
        List<Bitmap> valid = new ArrayList<>(4);
        if (previews != null) {
            for (Bitmap preview : previews) {
                if (preview != null && !preview.isRecycled()) {
                    valid.add(preview);
                    if (valid.size() == 4) break;
                }
            }
        }

        StringBuilder keyBuilder = new StringBuilder(96);
        keyBuilder.append("fldv1|").append(nightMode)
                .append('|').append(Integer.toHexString(m3Primary))
                .append('|').append(Integer.toHexString(m3PrimaryCont))
                .append('|').append(Integer.toHexString(m3SurfaceHighest))
                .append('|').append(valid.size());
        for (int i = 0; i < valid.size(); i++) {
            Bitmap b = valid.get(i);
            keyBuilder.append('|')
                    .append(System.identityHashCode(b))
                    .append(':')
                    .append(b.getGenerationId());
        }
        String folderKey = keyBuilder.toString();
        Bitmap cached = CACHE.get(folderKey);
        if (cached != null && !cached.isRecycled()) {
            return cached;
        }

        int size = ICON_SIZE;
        float cx = size * 0.5f;
        float cy = size * 0.5f;
        float left = SQUIRCLE_INSET;
        float top = SQUIRCLE_INSET;
        float right = size - SQUIRCLE_INSET;
        float bottom = size - SQUIRCLE_INSET;

        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);

        // Ambient elevation shadow
        Path shadowPath = LiquidGlass.buildSquirclePath(
                left - 1.5f, top + 4f, right + 1.5f, bottom + 6f, SQUIRCLE_EXPONENT);
        Paint shadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        shadowPaint.setColor(0x26000000);
        c.drawPath(shadowPath, shadowPaint);

        // Frosted translucent Material You radial glass backdrop
        Path squirclePath = LiquidGlass.buildSquirclePath(
                left, top, right, bottom, SQUIRCLE_EXPONENT);
        int glassTop = withAlpha(blendColor(m3SurfaceHighest, m3Primary, 0.24f), 0xD4);
        int glassMid = withAlpha(blendColor(m3SurfaceHighest, m3PrimaryCont, 0.30f), 0xCA);
        int glassDeep = withAlpha(blendColor(m3SurfaceHighest, 0xFF000000, 0.22f), 0xD6);

        Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        fillPaint.setShader(new RadialGradient(
                cx - 32f, cy - 42f, 158f,
                new int[] { glassTop, glassMid, glassDeep },
                new float[] { 0f, 0.55f, 1f },
                Shader.TileMode.CLAMP));
        c.drawPath(squirclePath, fillPaint);

        // Subtle frosted top sheen clipped to folder squircle
        c.save();
        c.clipPath(squirclePath);
        Paint sheenPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        sheenPaint.setShader(new LinearGradient(
                left, top, right, bottom,
                new int[] { 0x2CFFFFFF, 0x0AFFFFFF, 0x00FFFFFF },
                new float[] { 0f, 0.42f, 1f },
                Shader.TileMode.CLAMP));
        c.drawRect(left, top, right, bottom, sheenPaint);
        c.restore();

        // Crisp 2x2 mini-preview grid inside the folder
        float gridOrigin = 31f;
        float gap = 10f;
        float cellSize = 60f;
        Paint bmpPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        Paint slotPlaceholderPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        slotPlaceholderPaint.setColor(0x20FFFFFF);
        Paint tileRimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        tileRimPaint.setStyle(Paint.Style.STROKE);
        tileRimPaint.setStrokeWidth(1.25f);
        tileRimPaint.setColor(0x28FFFFFF);

        int count = valid.size();
        for (int i = 0; i < 4; i++) {
            int row = i / 2;
            int col = i % 2;
            float x = gridOrigin + col * (cellSize + gap);
            float y = gridOrigin + row * (cellSize + gap);
            Path cellPath = LiquidGlass.buildSquirclePath(
                    x, y, x + cellSize, y + cellSize, SQUIRCLE_EXPONENT);

            if (i < count) {
                c.save();
                c.clipPath(cellPath);
                RectF dst = new RectF(x, y, x + cellSize, y + cellSize);
                c.drawBitmap(valid.get(i), null, dst, bmpPaint);
                c.restore();
                c.drawPath(cellPath, tileRimPaint);
            } else if (count == 0) {
                c.drawPath(cellPath, slotPlaceholderPaint);
                c.drawPath(cellPath, tileRimPaint);
            }
        }

        // Top-lit Liquid Glass specular rim around folder
        Path rimPath = LiquidGlass.buildSquirclePath(
                left + 1.4f, top + 1.4f, right - 1.4f, bottom - 1.4f, SQUIRCLE_EXPONENT);
        Paint rimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        rimPaint.setStyle(Paint.Style.STROKE);
        rimPaint.setStrokeWidth(2.6f);
        rimPaint.setShader(new LinearGradient(
                left, top, right, bottom,
                new int[] { 0x58FFFFFF, 0x1EFFFFFF, 0x0EFFFFFF },
                new float[] { 0f, 0.45f, 1f },
                Shader.TileMode.CLAMP));
        c.drawPath(rimPath, rimPaint);

        CACHE.put(folderKey, bmp);
        return bmp;
    }

    private static int blendColor(int base, int overlay, float ratio) {
        float inv = 1f - ratio;
        int r = Math.round(Color.red(base) * inv + Color.red(overlay) * ratio);
        int g = Math.round(Color.green(base) * inv + Color.green(overlay) * ratio);
        int b = Math.round(Color.blue(base) * inv + Color.blue(overlay) * ratio);
        return Color.argb(0xFF, Math.max(0, Math.min(255, r)),
                Math.max(0, Math.min(255, g)), Math.max(0, Math.min(255, b)));
    }

    private static int withAlpha(int color, int alpha) {
        return (color & 0x00FFFFFF) | ((alpha & 0xFF) << 24);
    }

    public static String extractMonogram(String title) {
        if (title == null) return "RX";
        String cleaned = title.trim();
        if (cleaned.isEmpty()) return "RX";
        String[] parts = cleaned.split("[-_/\\s.]+");
        StringBuilder out = new StringBuilder(2);
        for (String p : parts) {
            if (p.isEmpty()) continue;
            if ("session".equalsIgnoreCase(p) && parts.length > 1) continue;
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
        return out.length() > 0 ? out.toString() : "RX";
    }
}
