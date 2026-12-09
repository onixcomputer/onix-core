package ch.onixresearch.rexbridge;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.util.Log;

import java.nio.ByteBuffer;

/**
 * Native JNI bridge to libghostty-vt (compiled for arm64-v8a with SIMD via Zig 0.16 + NDK r27).
 */
public final class GhosttyNative {
    private static final String TAG = "GhosttyNative";
    private static volatile boolean loaded = false;

    public static final int STYLE_BOLD             = 1 << 0;
    public static final int STYLE_ITALIC           = 1 << 1;
    public static final int STYLE_UNDERLINE        = 1 << 2;
    public static final int STYLE_STRIKETHROUGH    = 1 << 3;
    public static final int STYLE_FAINT            = 1 << 4;
    public static final int STYLE_INVERSE          = 1 << 5;
    public static final int STYLE_INVISIBLE        = 1 << 6;
    public static final int STYLE_WIDE             = 1 << 7;
    public static final int STYLE_SPACER_TAIL      = 1 << 8;
    public static final int STYLE_SPACER_HEAD      = 1 << 9;
    public static final int STYLE_UNDERLINE_CURLY  = 1 << 10;
    public static final int STYLE_UNDERLINE_DOUBLE = 1 << 11;

    public static final int MOUSE_TRACK_X10        = 1;
    public static final int MOUSE_TRACK_NORMAL     = 2;
    public static final int MOUSE_TRACK_BUTTON     = 4;
    public static final int MOUSE_TRACK_ANY        = 8;
    public static final int MOUSE_FMT_UTF8         = 16;
    public static final int MOUSE_FMT_SGR          = 32;
    public static final int MOUSE_FMT_URXVT        = 64;
    public static final int MOUSE_FMT_SGR_PIXELS   = 128;

    static {
        try {
            System.loadLibrary("rex_ghostty");
            loaded = true;
        } catch (Throwable t) {
            Log.e(TAG, "Failed to load librex_ghostty.so", t);
            loaded = false;
        }
    }

    private GhosttyNative() {}

    public static boolean isAvailable() {
        return loaded;
    }

    /**
     * Called from JNI (GHOSTTY_SYS_OPT_DECODE_PNG) to decode Kitty PNG payloads into RGBA8888 bytes.
     */
    @SuppressWarnings("unused")
    private static byte[] decodePngToRgba(byte[] pngBytes, int[] outDims) {
        if (pngBytes == null || pngBytes.length == 0 || outDims == null || outDims.length < 2) {
            return null;
        }
        Bitmap bmp = null;
        Bitmap argb = null;
        try {
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inPreferredConfig = Bitmap.Config.ARGB_8888;
            opts.inPremultiplied = false;
            bmp = BitmapFactory.decodeByteArray(pngBytes, 0, pngBytes.length, opts);
            if (bmp == null) return null;
            int w = bmp.getWidth();
            int h = bmp.getHeight();
            if (w <= 0 || h <= 0 || w > 4096 || h > 4096) return null;
            if (bmp.getConfig() != Bitmap.Config.ARGB_8888) {
                argb = bmp.copy(Bitmap.Config.ARGB_8888, false);
                if (argb == null) return null;
            } else {
                argb = bmp;
            }
            byte[] rgba = new byte[w * h * 4];
            argb.copyPixelsToBuffer(ByteBuffer.wrap(rgba));
            outDims[0] = w;
            outDims[1] = h;
            return rgba;
        } catch (Throwable t) {
            Log.w(TAG, "Kitty PNG decode failed", t);
            return null;
        } finally {
            if (argb != null && argb != bmp) {
                argb.recycle();
            }
            if (bmp != null) {
                bmp.recycle();
            }
        }
    }

    public static native long nativeCreate(int cols, int rows, int fgRgb, int bgRgb);
    public static native boolean nativeRetain(long handle);
    public static native void nativeRelease(long handle);
    public static native void nativeDestroy(long handle);
    public static native void nativeResize(long handle, int cols, int rows, int cellW, int cellH);
    public static native void nativeWriteVt(long handle, byte[] data, int offset, int len);
    public static native boolean nativeRestoreSnapshot(long handle, byte[] snapshotBytes, int len);
    public static native void nativeReset(long handle);
    public static native void nativeScrollViewport(long handle, int deltaRows);
    public static native void nativeScrollToBottom(long handle);
    public static native int nativeRenderFrame(long handle, int[] outHeader, int[] outCells);
    public static native int nativeRenderFrameEx(
            long handle, int[] outHeader, int[] outCells,
            byte[] outGraphemes, int[] outGraphemeMeta);
    public static native int nativeRenderDirect(
            long handle, ByteBuffer cellsBuf, int maxCells,
            int[] outMeta, byte[] outGraphemeUtf8, int[] outGraphemeMeta,
            int lastGen, boolean forceFull);
    public static native boolean nativeGetScrollbar(long handle, int[] outThree);
    public static native boolean nativeIsMouseTracking(long handle);
    public static native boolean nativeIsAlternateScreen(long handle);
    public static native boolean nativeIsAppCursorMode(long handle);
    public static native int nativeGetMouseMode(long handle);
    public static native byte[] nativeFormatViewportVt(long handle);
    public static native int nativeGetKittyPlacements(long handle, int[] outPlacements, int maxPlacements);
    public static native int nativeCopyKittyImageRgba(long handle, int imageId, int[] outDims, byte[] outRgba);
    public static native String nativeGetViewportText(
            long handle, int startCol, int startRow, int endCol, int endRow);
}
