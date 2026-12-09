package ch.onixresearch.rexbridge;

import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.util.LruCache;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/**
 * Generates clean, matte Material You circular icons and circular 2x2 folder icons
 * for Rex sessions, driven by live wallpaper-harmonized Material 3 dynamic color roles.
 */
public final class SessionIconFactory {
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
        String key = "m3c1|" + nightMode + "|" + normTitle + "|" + normHost + "|" + normStatus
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
        float radius = (size * 0.5f) - CIRCLE_INSET;

        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);

        // Pick Material 3 tonal surface + foreground role based on live session state
        int fillColor;
        int glyphColor;
        int hostColor;
        int ringColor = 0;

        if ("error".equals(normStatus)) {
            fillColor = m3ErrorCont;
            glyphColor = m3Error;
            hostColor = withAlpha(m3Error, 0xCC);
            ringColor = m3Error;
        } else if ("blocked".equals(normStatus)) {
            fillColor = blendColor(m3PrimaryCont, 0xFF523808, 0.48f);
            glyphColor = 0xFFFDE68A;
            hostColor = 0xD4FDDF8A;
            ringColor = 0xFFF59E0B;
        } else if ("working".equals(normStatus) || warmLive) {
            fillColor = m3PrimaryCont;
            glyphColor = m3OnPrimaryCont;
            hostColor = withAlpha(m3OnPrimaryCont, 0xC8);
            ringColor = m3Primary;
        } else if ("done".equals(normStatus)) {
            fillColor = m3SecondaryCont;
            glyphColor = m3Primary;
            hostColor = withAlpha(m3OnSurfaceVar, 0xCC);
        } else {
            fillColor = m3SurfaceHighest;
            glyphColor = m3Primary;
            hostColor = withAlpha(m3OnSurfaceVar, 0xC0);
        }

        // Subtle Material 3 elevation shadow beneath matte circular icon
        Paint shadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        shadowPaint.setColor(0x22000000);
        c.drawCircle(cx, cy + 3f, radius, shadowPaint);

        // Pure matte Material You dynamic tonal circle
        Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        fillPaint.setStyle(Paint.Style.FILL);
        fillPaint.setColor(fillColor);
        c.drawCircle(cx, cy, radius, fillPaint);

        // Clean Material 3 status outline ring for active / blocked / error sessions
        if (ringColor != 0) {
            Paint ringPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
            ringPaint.setStyle(Paint.Style.STROKE);
            ringPaint.setStrokeWidth(5f);
            ringPaint.setColor(ringColor);
            c.drawCircle(cx, cy, radius - 2.5f, ringPaint);
        }

        // Crisp Material You 2-letter monogram
        String mono = extractMonogram(normTitle);
        Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        textPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        textPaint.setTextAlign(Paint.Align.CENTER);
        textPaint.setTextSize(mono.length() == 1 ? 66f : 56f);
        textPaint.setLetterSpacing(0.01f);
        Paint.FontMetrics fm = textPaint.getFontMetrics();
        float textY = (size * 0.46f) - ((fm.ascent + fm.descent) * 0.5f);

        textPaint.setColor(glyphColor);
        c.drawText(mono, cx, textY, textPaint);

        // Subtle host slug tucked cleanly below monogram
        Paint hostPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        hostPaint.setColor(hostColor);
        hostPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        hostPaint.setTextAlign(Paint.Align.CENTER);
        hostPaint.setTextSize(20f);
        hostPaint.setLetterSpacing(0.04f);
        String shortHost = normHost.length() > 4 ? normHost.substring(0, 4) : normHost;
        c.drawText(shortHost, cx, size - 36f, hostPaint);

        // Clean flat Material 3 status badge dot on top-right edge
        int dotColor = 0;
        if ("blocked".equals(normStatus)) dotColor = 0xFFF59E0B;
        else if ("error".equals(normStatus)) dotColor = m3Error;
        else if ("working".equals(normStatus) || warmLive) dotColor = m3Primary;
        else if ("done".equals(normStatus)) dotColor = m3Tertiary;

        if (dotColor != 0) {
            float bx = size - 32f;
            float by = 32f;

            Paint cutout = new Paint(Paint.ANTI_ALIAS_FLAG);
            cutout.setColor(m3SurfaceLowest);
            c.drawCircle(bx, by, 14f, cutout);

            Paint dot = new Paint(Paint.ANTI_ALIAS_FLAG);
            dot.setColor(dotColor);
            c.drawCircle(bx, by, 10f, dot);
        }

        CACHE.put(key, bmp);
        return bmp;
    }

    /**
     * Renders a pure Pixel Material You circular folder icon containing up to 4 circular mini-previews.
     */
    public static Bitmap createFolderIcon(Context ctx, List<Bitmap> previews) {
        int m3SurfaceHigh = ctx != null ? ctx.getColor(R.color.m3_surface_container_high) : 0xFF232A38;
        int m3SurfaceHighest = ctx != null ? ctx.getColor(R.color.m3_surface_container_highest) : 0xFF2B3344;
        int m3OutlineVar = ctx != null ? ctx.getColor(R.color.m3_outline_variant) : 0xFF3E4758;
        int nightMode = getNightModeFlags(ctx);

        List<Bitmap> valid = new ArrayList<>(4);
        if (previews != null) {
            for (Bitmap b : previews) {
                if (b != null && !b.isRecycled()) {
                    valid.add(b);
                    if (valid.size() == 4) break;
                }
            }
        }

        StringBuilder keySb = new StringBuilder("m3folder|")
                .append(nightMode).append('|')
                .append(m3SurfaceHigh).append('|')
                .append(m3SurfaceHighest);
        for (Bitmap b : valid) {
            keySb.append('|').append(System.identityHashCode(b)).append(':').append(b.getGenerationId());
        }
        String folderKey = keySb.toString();
        Bitmap cached = CACHE.get(folderKey);
        if (cached != null && !cached.isRecycled()) {
            return cached;
        }

        int size = ICON_SIZE;
        float cx = size * 0.5f;
        float cy = size * 0.5f;
        float radius = (size * 0.5f) - CIRCLE_INSET;

        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);

        // Subtle Material 3 elevation shadow
        Paint shadowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        shadowPaint.setColor(0x22000000);
        c.drawCircle(cx, cy + 3f, radius, shadowPaint);

        // Matte Material You circular folder container
        Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        fillPaint.setStyle(Paint.Style.FILL);
        fillPaint.setColor(m3SurfaceHigh);
        c.drawCircle(cx, cy, radius, fillPaint);

        // Crisp 2x2 mini circular preview grid inside the Pixel folder
        float gridOrigin = 36f;
        float gap = 10f;
        float cellSize = 55f;
        float cellRadius = cellSize * 0.5f;
        Paint bmpPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        Paint slotPlaceholderPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        slotPlaceholderPaint.setColor(m3SurfaceHighest);

        int count = valid.size();
        for (int i = 0; i < 4; i++) {
            int row = i / 2;
            int col = i % 2;
            float x = gridOrigin + col * (cellSize + gap);
            float y = gridOrigin + row * (cellSize + gap);
            float tileCx = x + cellRadius;
            float tileCy = y + cellRadius;

            if (i < count) {
                Path clipCircle = new Path();
                clipCircle.addCircle(tileCx, tileCy, cellRadius, Path.Direction.CW);
                c.save();
                c.clipPath(clipCircle);
                RectF dst = new RectF(x, y, x + cellSize, y + cellSize);
                c.drawBitmap(valid.get(i), null, dst, bmpPaint);
                c.restore();
            } else if (count == 0) {
                c.drawCircle(tileCx, tileCy, cellRadius, slotPlaceholderPaint);
            }
        }

        // Subtle Material 3 outline-variant border
        Paint rimPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        rimPaint.setStyle(Paint.Style.STROKE);
        rimPaint.setStrokeWidth(2f);
        rimPaint.setColor(withAlpha(m3OutlineVar, 0x80));
        c.drawCircle(cx, cy, radius - 1f, rimPaint);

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
