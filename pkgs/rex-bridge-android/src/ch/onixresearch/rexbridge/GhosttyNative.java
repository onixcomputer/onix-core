package ch.onixresearch.rexbridge;

import android.util.Log;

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

    public static native long nativeCreate(int cols, int rows, int fgRgb, int bgRgb);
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
    public static native boolean nativeGetScrollbar(long handle, int[] outThree);
    public static native boolean nativeIsMouseTracking(long handle);
    public static native boolean nativeIsAlternateScreen(long handle);
    public static native String nativeGetViewportText(
            long handle, int startCol, int startRow, int endCol, int endRow);
}
