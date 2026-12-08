package ch.onixresearch.rexbridge;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.util.LruCache;

import java.util.Locale;

/**
 * Generates native Google Pixel Material You Themed Circular App Icons for Rex sessions,
 * driven 100% by Android 16's live wallpaper-harmonized Material 3 dynamic color roles.
 */
public final class SessionIconFactory {
    private static final LruCache<String, Bitmap> CACHE = new LruCache<>(96);

    private SessionIconFactory() {}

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

        String key = "m3v2|" + normTitle + "|" + normHost + "|" + normStatus
                + "|" + (warmLive ? "1" : "0")
                + "|" + Integer.toHexString(m3Primary)
                + "|" + Integer.toHexString(m3PrimaryCont)
                + "|" + Integer.toHexString(m3SurfaceHighest);

        Bitmap cached = CACHE.get(key);
        if (cached != null && !cached.isRecycled()) {
            return cached;
        }

        int size = 192;
        float cx = size * 0.5f;
        float cy = size * 0.5f;
        float r = 82f;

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
            fillColor = blendColor(m3PrimaryCont, 0xFF4A3408, 0.42f);
            glyphColor = 0xFFFDE68A;
            hostColor = 0xCCFDDF8A;
            ringColor = 0xFFF59E0B;
        } else if ("working".equals(normStatus) || warmLive) {
            fillColor = m3PrimaryCont;
            glyphColor = m3OnPrimaryCont;
            hostColor = withAlpha(m3OnPrimaryCont, 0xB8);
            ringColor = m3Primary;
        } else if ("done".equals(normStatus)) {
            fillColor = m3SecondaryCont;
            glyphColor = m3Primary;
            hostColor = withAlpha(m3OnSurfaceVar, 0xCC);
        } else {
            fillColor = m3SurfaceHighest;
            glyphColor = m3Primary;
            hostColor = withAlpha(m3OnSurfaceVar, 0xB0);
        }

        // Subtle Material You elevation shadow
        Paint shadow = new Paint(Paint.ANTI_ALIAS_FLAG);
        shadow.setColor(0x2E000000);
        c.drawCircle(cx, cy + 3f, r + 1f, shadow);

        // Primary Material You adaptive circle fill
        Paint circlePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        circlePaint.setColor(fillColor);
        c.drawCircle(cx, cy, r, circlePaint);

        // Expressive M3 active ring for working / warm-live / blocked sessions
        if (ringColor != 0) {
            Paint ring = new Paint(Paint.ANTI_ALIAS_FLAG);
            ring.setStyle(Paint.Style.STROKE);
            ring.setStrokeWidth(5.5f);
            ring.setColor(ringColor);
            c.drawCircle(cx, cy, r - 2.75f, ring);
        }

        // Crisp Material You geometric 2-letter monogram
        String mono = extractMonogram(normTitle);
        Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        textPaint.setColor(glyphColor);
        textPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        textPaint.setTextAlign(Paint.Align.CENTER);
        textPaint.setTextSize(mono.length() == 1 ? 68f : 58f);
        textPaint.setLetterSpacing(0.01f);
        Paint.FontMetrics fm = textPaint.getFontMetrics();
        float textY = (size * 0.46f) - ((fm.ascent + fm.descent) * 0.5f);
        c.drawText(mono, cx, textY, textPaint);

        // Clean micro host tag tucked inside bottom arc
        Paint hostPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        hostPaint.setColor(hostColor);
        hostPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        hostPaint.setTextAlign(Paint.Align.CENTER);
        hostPaint.setTextSize(21f);
        String shortHost = normHost.length() > 4 ? normHost.substring(0, 4) : normHost;
        c.drawText(shortHost, cx, size - 35f, hostPaint);

        // Clean M3 notification dot badge on top-right edge for attention/working/done
        int dotColor = 0;
        if ("blocked".equals(normStatus)) dotColor = 0xFFF59E0B;
        else if ("error".equals(normStatus)) dotColor = m3Error;
        else if ("working".equals(normStatus)) dotColor = m3Primary;
        else if ("done".equals(normStatus)) dotColor = m3Tertiary;

        if (dotColor != 0) {
            float bx = size - 36f;
            float by = 36f;
            Paint cutout = new Paint(Paint.ANTI_ALIAS_FLAG);
            cutout.setColor(m3SurfaceLowest);
            c.drawCircle(bx, by, 16f, cutout);

            Paint dot = new Paint(Paint.ANTI_ALIAS_FLAG);
            dot.setColor(dotColor);
            c.drawCircle(bx, by, 11f, dot);
        }

        CACHE.put(key, bmp);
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
