package ch.onixresearch.rexbridge;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.util.LruCache;

import java.util.Locale;

/**
 * Procedurally crafts jewel-like, anti-aliased OLED squircle Android app icons for Rex sessions.
 *
 * Each icon is shared between the Home screen App Grid and Android Recents (TaskDescription)
 * so every Rex session looks, behaves, and switches like its own native Android app.
 */
public final class SessionIconFactory {
    private static final LruCache<String, Bitmap> CACHE = new LruCache<>(64);

    private SessionIconFactory() {}

    public static Bitmap createIcon(Context ctx, String cleanTitle, String hostSlug, String status) {
        String normTitle = cleanTitle != null ? cleanTitle.trim() : "RX";
        String normHost = hostSlug != null ? hostSlug.trim().toLowerCase(Locale.US) : "bd";
        String normStatus = status != null ? status.trim().toLowerCase(Locale.US) : "idle";
        String key = normTitle + "|" + normHost + "|" + normStatus;

        Bitmap cached = CACHE.get(key);
        if (cached != null && !cached.isRecycled()) {
            return cached;
        }

        int size = 192;
        Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(bmp);

        // Pick subtle host-tinted obsidian palette
        int[] palette = hostGradient(normHost);
        int topColor = palette[0];
        int botColor = palette[1];
        int accent = palette[2];

        float pad = 10f;
        float radius = 44f;
        RectF rect = new RectF(pad, pad, size - pad, size - pad);

        // 1. Base rich OLED squircle gradient
        Paint bgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        bgPaint.setShader(new LinearGradient(
                0f, pad, size * 0.35f, size - pad,
                topColor, botColor, Shader.TileMode.CLAMP));
        c.drawRoundRect(rect, radius, radius, bgPaint);

        // 2. Subtle top-left radial glass sheen
        Paint sheen = new Paint(Paint.ANTI_ALIAS_FLAG);
        sheen.setShader(new LinearGradient(
                pad, pad, pad, size * 0.52f,
                0x20FFFFFF, 0x00FFFFFF, Shader.TileMode.CLAMP));
        c.drawRoundRect(rect, radius, radius, sheen);

        // 3. Crisp glass rim (tinted on blocked/working for instant peripheral glanceability)
        Paint rim = new Paint(Paint.ANTI_ALIAS_FLAG);
        rim.setStyle(Paint.Style.STROKE);
        rim.setStrokeWidth(3.2f);
        if ("blocked".equals(normStatus)) {
            rim.setColor(0xDDF59E0B);
        } else if ("error".equals(normStatus)) {
            rim.setColor(0xDDFB7185);
        } else if ("working".equals(normStatus)) {
            rim.setColor(0xAA38BDF8);
        } else {
            rim.setColor(0x2EFFFFFF);
        }
        c.drawRoundRect(rect, radius, radius, rim);

        // 4. Center crisp 2-letter geometric monogram
        String mono = extractMonogram(normTitle);
        Paint textPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        textPaint.setColor(0xFFF4F7FB);
        textPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        textPaint.setTextAlign(Paint.Align.CENTER);
        textPaint.setTextSize(mono.length() == 1 ? 74f : 64f);
        textPaint.setLetterSpacing(0.02f);
        Paint.FontMetrics fm = textPaint.getFontMetrics();
        float textY = (size * 0.47f) - ((fm.ascent + fm.descent) * 0.5f);
        c.drawText(mono, size * 0.5f, textY, textPaint);

        // 5. Subtle micro host pill / label near bottom edge
        Paint hostPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
        hostPaint.setColor(accent);
        hostPaint.setAlpha(185);
        hostPaint.setTypeface(Typeface.MONOSPACE);
        hostPaint.setTextAlign(Paint.Align.CENTER);
        hostPaint.setTextSize(22f);
        String shortHost = normHost.length() > 4 ? normHost.substring(0, 4) : normHost;
        c.drawText(shortHost, size * 0.5f, size - 26f, hostPaint);

        // 6. Live status dot badge in top-right corner (only for active/attention/done)
        int statusDot = statusDotColor(normStatus);
        if (statusDot != 0) {
            float cx = size - 32f;
            float cy = 32f;

            // Soft glow halo
            Paint glow = new Paint(Paint.ANTI_ALIAS_FLAG);
            glow.setColor((statusDot & 0x00FFFFFF) | 0x48000000);
            c.drawCircle(cx, cy, 19f, glow);

            // Dark cutout ring for clean separation
            Paint ring = new Paint(Paint.ANTI_ALIAS_FLAG);
            ring.setColor(0xFF06090F);
            c.drawCircle(cx, cy, 13.5f, ring);

            // Solid vibrant dot
            Paint dot = new Paint(Paint.ANTI_ALIAS_FLAG);
            dot.setColor(statusDot);
            c.drawCircle(cx, cy, 9.5f, dot);
        }

        CACHE.put(key, bmp);
        return bmp;
    }

    private static int[] hostGradient(String hostSlug) {
        switch (hostSlug) {
            case "bd": // Britton Desktop — Sapphire Obsidian
                return new int[] { 0xFF17253B, 0xFF0A101B, 0xFF7DD3FC };
            case "a3": // Aspen3 — Emerald Obsidian
                return new int[] { 0xFF122B26, 0xFF081412, 0xFF6EE7B7 };
            case "a1": // Aspen1 — Indigo Obsidian
                return new int[] { 0xFF1F1B3A, 0xFF0D0B1A, 0xFFA5B4FC };
            case "a2": // Aspen2 — Plum Obsidian
                return new int[] { 0xFF2B1833, 0xFF120A17, 0xFFD8B4FE };
            case "air": // Britton Air — Warm Titanium
                return new int[] { 0xFF2A241E, 0xFF12100E, 0xFFFDE68A };
            case "if": // InstantFill VM — Warm Amber Obsidian
                return new int[] { 0xFF2E2012, 0xFF140E08, 0xFFFDBA74 };
            default:
                return new int[] { 0xFF1C222D, 0xFF0B0E14, 0xFF94A3B8 };
        }
    }

    private static int statusDotColor(String status) {
        switch (status) {
            case "blocked": return 0xFFF59E0B;
            case "error": return 0xFFFB7185;
            case "working": return 0xFF38BDF8;
            case "done": return 0xFF34D399;
            default: return 0;
        }
    }

    public static String extractMonogram(String title) {
        if (title == null) return "RX";
        String cleaned = title.trim();
        if (cleaned.isEmpty()) return "RX";
        // Split on '-', '_', '/', ' ', '.'
        String[] parts = cleaned.split("[-_/\\s.]+");
        StringBuilder out = new StringBuilder(2);
        for (String p : parts) {
            if (p.isEmpty()) continue;
            // Skip noise prefixes like "session"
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
