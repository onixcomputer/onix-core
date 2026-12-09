#include <jni.h>
#include <limits.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <android/log.h>

#include <ghostty/vt/color.h>
#include <ghostty/vt/render.h>
#include <ghostty/vt/screen.h>
#include <ghostty/vt/sgr.h>
#include <ghostty/vt/snapshot.h>
#include <ghostty/vt/style.h>
#include <ghostty/vt/terminal.h>
#include <ghostty/vt/types.h>

#define LOG_TAG "RexGhosttyJNI"
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

/* Style bitmask packed into outCells[i * 4 + 3] */
#define STYLE_BOLD              (1 << 0)
#define STYLE_ITALIC            (1 << 1)
#define STYLE_UNDERLINE         (1 << 2)
#define STYLE_STRIKETHROUGH     (1 << 3)
#define STYLE_FAINT             (1 << 4)
#define STYLE_INVERSE           (1 << 5)
#define STYLE_INVISIBLE         (1 << 6)
#define STYLE_WIDE              (1 << 7)
#define STYLE_SPACER_TAIL       (1 << 8)
#define STYLE_SPACER_HEAD       (1 << 9)
#define STYLE_UNDERLINE_CURLY   (1 << 10)
#define STYLE_UNDERLINE_DOUBLE  (1 << 11)

typedef struct {
    pthread_mutex_t lock;
    GhosttyTerminal terminal;
    GhosttyRenderState render_state;
    GhosttyRenderStateRowIterator row_iter;
    GhosttyRenderStateRowCells row_cells;
    uint16_t cols;
    uint16_t rows;
    uint32_t cell_w;
    uint32_t cell_h;
    uint32_t default_fg_rgb;
    uint32_t default_bg_rgb;
} RexGhosttyCtx;

typedef struct {
    jchar* data;
    size_t len;
    size_t cap;
} Utf16Buf;

static bool utf16_reserve(Utf16Buf* b, size_t extra) {
    if (b->len + extra <= b->cap) return true;
    size_t nextCap = b->cap ? b->cap * 2 : 256;
    while (nextCap < b->len + extra) {
        if (nextCap > (SIZE_MAX / 2)) return false;
        nextCap *= 2;
    }
    jchar* next = (jchar*)realloc(b->data, nextCap * sizeof(jchar));
    if (!next) return false;
    b->data = next;
    b->cap = nextCap;
    return true;
}

static bool utf16_push(Utf16Buf* b, jchar ch) {
    if (!utf16_reserve(b, 1)) return false;
    b->data[b->len++] = ch;
    return true;
}

static bool utf16_push_codepoint(Utf16Buf* b, uint32_t cp) {
    if (cp == 0) return true;
    if (cp <= 0xFFFFu) {
        return utf16_push(b, (jchar)cp);
    }
    if (cp <= 0x10FFFFu) {
        if (!utf16_reserve(b, 2)) return false;
        uint32_t u = cp - 0x10000u;
        b->data[b->len++] = (jchar)(0xD800u + (u >> 10));
        b->data[b->len++] = (jchar)(0xDC00u + (u & 0x3FFu));
        return true;
    }
    return true;
}

static inline int32_t rgb_to_argb(GhosttyColorRgb c) {
    return (int32_t)(0xFF000000u
            | ((uint32_t)c.r << 16)
            | ((uint32_t)c.g << 8)
            | ((uint32_t)c.b));
}

static inline jint clamp_u64_to_jint(uint64_t v) {
    return (v > (uint64_t)INT32_MAX) ? (jint)INT32_MAX : (jint)v;
}

static void apply_default_colors(GhosttyTerminal term, uint32_t fg_rgb, uint32_t bg_rgb) {
    if (!term) return;
    GhosttyColorRgb fg = {
        (uint8_t)((fg_rgb >> 16) & 0xFFu),
        (uint8_t)((fg_rgb >> 8) & 0xFFu),
        (uint8_t)(fg_rgb & 0xFFu)
    };
    GhosttyColorRgb bg = {
        (uint8_t)((bg_rgb >> 16) & 0xFFu),
        (uint8_t)((bg_rgb >> 8) & 0xFFu),
        (uint8_t)(bg_rgb & 0xFFu)
    };
    ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &fg);
    ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &bg);
}

JNIEXPORT jlong JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeCreate(
        JNIEnv* env, jclass clazz, jint cols, jint rows, jint fgRgb, jint bgRgb) {
    (void)env;
    (void)clazz;
    if (cols < 2) cols = 80;
    if (rows < 2) rows = 24;

    RexGhosttyCtx* ctx = (RexGhosttyCtx*)calloc(1, sizeof(RexGhosttyCtx));
    if (!ctx) return 0;

    pthread_mutex_init(&ctx->lock, NULL);
    ctx->cols = (uint16_t)cols;
    ctx->rows = (uint16_t)rows;
    ctx->cell_w = 18;
    ctx->cell_h = 38;
    ctx->default_fg_rgb = (uint32_t)fgRgb & 0x00FFFFFFu;
    ctx->default_bg_rgb = (uint32_t)bgRgb & 0x00FFFFFFu;

    if (ghostty_terminal_new(NULL, &ctx->terminal, ctx->cols, ctx->rows) != GHOSTTY_SUCCESS) {
        LOGE("ghostty_terminal_new failed");
        pthread_mutex_destroy(&ctx->lock);
        free(ctx);
        return 0;
    }
    apply_default_colors(ctx->terminal, ctx->default_fg_rgb, ctx->default_bg_rgb);

    if (ghostty_render_state_new(NULL, &ctx->render_state) != GHOSTTY_SUCCESS
            || ghostty_render_state_row_iterator_new(NULL, &ctx->row_iter) != GHOSTTY_SUCCESS
            || ghostty_render_state_row_cells_new(NULL, &ctx->row_cells) != GHOSTTY_SUCCESS) {
        LOGE("ghostty_render_state alloc failed");
        if (ctx->row_cells) ghostty_render_state_row_cells_free(ctx->row_cells);
        if (ctx->row_iter) ghostty_render_state_row_iterator_free(ctx->row_iter);
        if (ctx->render_state) ghostty_render_state_free(ctx->render_state);
        ghostty_terminal_free(ctx->terminal);
        pthread_mutex_destroy(&ctx->lock);
        free(ctx);
        return 0;
    }

    return (jlong)(uintptr_t)ctx;
}

JNIEXPORT void JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeDestroy(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return;

    pthread_mutex_lock(&ctx->lock);
    if (ctx->row_cells) ghostty_render_state_row_cells_free(ctx->row_cells);
    if (ctx->row_iter) ghostty_render_state_row_iterator_free(ctx->row_iter);
    if (ctx->render_state) ghostty_render_state_free(ctx->render_state);
    if (ctx->terminal) ghostty_terminal_free(ctx->terminal);
    ctx->row_cells = NULL;
    ctx->row_iter = NULL;
    ctx->render_state = NULL;
    ctx->terminal = NULL;
    pthread_mutex_unlock(&ctx->lock);

    pthread_mutex_destroy(&ctx->lock);
    free(ctx);
}

JNIEXPORT void JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeResize(
        JNIEnv* env, jclass clazz, jlong handle,
        jint cols, jint rows, jint cellW, jint cellH) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return;
    if (cols < 2) cols = 2;
    if (rows < 2) rows = 2;
    if (cellW < 1) cellW = 16;
    if (cellH < 1) cellH = 32;

    pthread_mutex_lock(&ctx->lock);
    ctx->cols = (uint16_t)cols;
    ctx->rows = (uint16_t)rows;
    ctx->cell_w = (uint32_t)cellW;
    ctx->cell_h = (uint32_t)cellH;
    if (ctx->terminal) {
        ghostty_terminal_resize(ctx->terminal, ctx->cols, ctx->rows, ctx->cell_w, ctx->cell_h);
    }
    pthread_mutex_unlock(&ctx->lock);
}

JNIEXPORT void JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeWriteVt(
        JNIEnv* env, jclass clazz, jlong handle,
        jbyteArray data, jint offset, jint len) {
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx || !data || len <= 0) return;

    jsize arrLen = (*env)->GetArrayLength(env, data);
    if (offset < 0 || offset >= arrLen) return;
    if (offset + len > arrLen) len = arrLen - offset;

    jbyte* bytes = (*env)->GetByteArrayElements(env, data, NULL);
    if (!bytes) return;

    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        ghostty_terminal_vt_write(ctx->terminal, (const uint8_t*)(bytes + offset), (size_t)len);
    }
    pthread_mutex_unlock(&ctx->lock);

    (*env)->ReleaseByteArrayElements(env, data, bytes, JNI_ABORT);
}

JNIEXPORT jboolean JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeRestoreSnapshot(
        JNIEnv* env, jclass clazz, jlong handle,
        jbyteArray snapshotBytes, jint len) {
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx || !snapshotBytes || len <= 0) return JNI_FALSE;

    jsize arrLen = (*env)->GetArrayLength(env, snapshotBytes);
    if (len > arrLen) len = arrLen;

    jbyte* bytes = (*env)->GetByteArrayElements(env, snapshotBytes, NULL);
    if (!bytes) return JNI_FALSE;

    GhosttySnapshotDecoder dec = NULL;
    GhosttyTerminal decoded = NULL;
    GhosttyResult r = ghostty_snapshot_decoder_new_buf(NULL, &dec, (const uint8_t*)bytes, (size_t)len);
    if (r == GHOSTTY_SUCCESS && dec) {
        r = ghostty_snapshot_decoder_decode(dec, &decoded);
        ghostty_snapshot_decoder_free(dec);
    }

    (*env)->ReleaseByteArrayElements(env, snapshotBytes, bytes, JNI_ABORT);

    if (r != GHOSTTY_SUCCESS || !decoded) {
        __android_log_print(ANDROID_LOG_DEBUG, LOG_TAG, "snapshot decode returned %d (will use VT restore)", (int)r);
        if (decoded) ghostty_terminal_free(decoded);
        return JNI_FALSE;
    }

    pthread_mutex_lock(&ctx->lock);
    apply_default_colors(decoded, ctx->default_fg_rgb, ctx->default_bg_rgb);
    if (ctx->cols >= 2 && ctx->rows >= 2) {
        ghostty_terminal_resize(decoded, ctx->cols, ctx->rows, ctx->cell_w, ctx->cell_h);
    }
    GhosttyTerminal old = ctx->terminal;
    ctx->terminal = decoded;
    if (ctx->render_state) {
        GhosttyRenderStateDirty full = GHOSTTY_RENDER_STATE_DIRTY_FULL;
        ghostty_render_state_set(ctx->render_state, GHOSTTY_RENDER_STATE_OPTION_DIRTY, &full);
    }
    pthread_mutex_unlock(&ctx->lock);

    if (old) ghostty_terminal_free(old);
    return JNI_TRUE;
}

JNIEXPORT void JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeReset(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return;

    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        ghostty_terminal_reset(ctx->terminal);
    }
    pthread_mutex_unlock(&ctx->lock);
}

JNIEXPORT void JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeScrollViewport(
        JNIEnv* env, jclass clazz, jlong handle, jint deltaRows) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx || deltaRows == 0) return;

    GhosttyTerminalScrollViewport sv;
    memset(&sv, 0, sizeof(sv));
    sv.tag = GHOSTTY_SCROLL_VIEWPORT_DELTA;
    sv.value.delta = (intptr_t)deltaRows;

    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        ghostty_terminal_scroll_viewport(ctx->terminal, sv);
    }
    pthread_mutex_unlock(&ctx->lock);
}

JNIEXPORT void JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeScrollToBottom(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return;

    GhosttyTerminalScrollViewport sv;
    memset(&sv, 0, sizeof(sv));
    sv.tag = GHOSTTY_SCROLL_VIEWPORT_BOTTOM;

    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        ghostty_terminal_scroll_viewport(ctx->terminal, sv);
    }
    pthread_mutex_unlock(&ctx->lock);
}

JNIEXPORT jboolean JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeGetScrollbar(
        JNIEnv* env, jclass clazz, jlong handle, jintArray outThree) {
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx || !outThree) return JNI_FALSE;
    if ((*env)->GetArrayLength(env, outThree) < 3) return JNI_FALSE;

    GhosttyTerminalScrollbar sb;
    memset(&sb, 0, sizeof(sb));

    pthread_mutex_lock(&ctx->lock);
    if (!ctx->terminal) {
        pthread_mutex_unlock(&ctx->lock);
        return JNI_FALSE;
    }
    GhosttyResult r = ghostty_terminal_get(ctx->terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &sb);
    pthread_mutex_unlock(&ctx->lock);

    if (r != GHOSTTY_SUCCESS) return JNI_FALSE;

    jint vals[3];
    vals[0] = clamp_u64_to_jint(sb.total);
    vals[1] = clamp_u64_to_jint(sb.offset);
    vals[2] = clamp_u64_to_jint(sb.len);
    (*env)->SetIntArrayRegion(env, outThree, 0, 3, vals);
    return JNI_TRUE;
}

JNIEXPORT jboolean JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeIsMouseTracking(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return JNI_FALSE;

    bool tracking = false;
    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        if (ghostty_terminal_get(ctx->terminal, GHOSTTY_TERMINAL_DATA_MOUSE_TRACKING, &tracking) != GHOSTTY_SUCCESS) {
            tracking = false;
        }
    }
    pthread_mutex_unlock(&ctx->lock);
    return tracking ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeIsAlternateScreen(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return JNI_FALSE;

    GhosttyTerminalScreen screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY;
    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        if (ghostty_terminal_get(ctx->terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &screen) != GHOSTTY_SUCCESS) {
            screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY;
        }
    }
    pthread_mutex_unlock(&ctx->lock);
    return (screen == GHOSTTY_TERMINAL_SCREEN_ALTERNATE) ? JNI_TRUE : JNI_FALSE;
}

/**
 * Shared implementation for nativeRenderFrame and nativeRenderFrameEx.
 *
 * outHeader (>= 10 ints):
 *   [0] cols
 *   [1] rows
 *   [2] defaultFgARGB
 *   [3] defaultBgARGB
 *   [4] cursorX
 *   [5] cursorY
 *   [6] cursorVisible (1 or 0)
 *   [7] cursorStyle (0=bar, 1=block, 2=underline, 3=hollow)
 *   [8] cursorColorARGB
 *   [9] dirty (0=clean, 1=partial, 2=full)
 *
 * outCells (>= cols * rows * 4 ints):
 *   [idx*4 + 0] codepoint (primary Unicode scalar, 0 if empty;
 *               or -(extraIdx + 1) when multi-codepoint grapheme was packed
 *               into outGraphemes/outGraphemeMeta)
 *   [idx*4 + 1] fgARGB
 *   [idx*4 + 2] bgARGB
 *   [idx*4 + 3] styleFlags
 *
 * Optional outGraphemes (byte[]) + outGraphemeMeta (int[], pairs of [byteOffset, byteLen]).
 */
static jint render_frame_impl(
        JNIEnv* env, jlong handle,
        jintArray outHeader, jintArray outCells,
        jbyteArray outGraphemes, jintArray outGraphemeMeta) {
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx || !outHeader || !outCells) return 0;

    jsize headerCap = (*env)->GetArrayLength(env, outHeader);
    jsize cellsCap = (*env)->GetArrayLength(env, outCells);
    if (headerCap < 10) return 0;

    pthread_mutex_lock(&ctx->lock);
    if (!ctx->terminal || !ctx->render_state) {
        pthread_mutex_unlock(&ctx->lock);
        return 0;
    }

    if (ghostty_render_state_update(ctx->render_state, ctx->terminal) != GHOSTTY_SUCCESS) {
        pthread_mutex_unlock(&ctx->lock);
        return 0;
    }

    uint16_t cols = 0;
    uint16_t rows = 0;
    GhosttyRenderStateDirty dirty = GHOSTTY_RENDER_STATE_DIRTY_FALSE;
    bool cursorVisible = false;
    bool cursorInVp = false;
    uint16_t cursorX = 0;
    uint16_t cursorY = 0;
    GhosttyRenderStateCursorVisualStyle cursorStyle = GHOSTTY_RENDER_STATE_CURSOR_VISUAL_STYLE_BLOCK;

    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_COLS, &cols);
    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_ROWS, &rows);
    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_DIRTY, &dirty);
    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_CURSOR_VISIBLE, &cursorVisible);
    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_CURSOR_VIEWPORT_HAS_VALUE, &cursorInVp);
    if (cursorInVp) {
        ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_CURSOR_VIEWPORT_X, &cursorX);
        ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_CURSOR_VIEWPORT_Y, &cursorY);
    }
    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_CURSOR_VISUAL_STYLE, &cursorStyle);

    GhosttyRenderStateColors colors = GHOSTTY_INIT_SIZED(GhosttyRenderStateColors);
    int32_t defFg = (int32_t)(0xFF000000u | ctx->default_fg_rgb);
    int32_t defBg = (int32_t)(0xFF000000u | ctx->default_bg_rgb);
    int32_t curCol = defFg;
    if (ghostty_render_state_colors_get(ctx->render_state, &colors) == GHOSTTY_SUCCESS) {
        defFg = rgb_to_argb(colors.foreground);
        defBg = rgb_to_argb(colors.background);
        curCol = colors.cursor_has_value ? rgb_to_argb(colors.cursor) : defFg;
    }

    jint hdr[10];
    hdr[0] = (jint)cols;
    hdr[1] = (jint)rows;
    hdr[2] = defFg;
    hdr[3] = defBg;
    hdr[4] = (jint)cursorX;
    hdr[5] = (jint)cursorY;
    hdr[6] = (cursorVisible && cursorInVp) ? 1 : 0;
    hdr[7] = (jint)cursorStyle;
    hdr[8] = curCol;
    hdr[9] = (jint)dirty;

    int totalCells = (int)cols * (int)rows;
    if (totalCells <= 0 || cellsCap < totalCells * 4) {
        pthread_mutex_unlock(&ctx->lock);
        (*env)->SetIntArrayRegion(env, outHeader, 0, 10, hdr);
        return -totalCells; /* Negative signals caller to grow outCells buffer */
    }

    jint* cellsOut = (*env)->GetIntArrayElements(env, outCells, NULL);
    if (!cellsOut) {
        pthread_mutex_unlock(&ctx->lock);
        return 0;
    }

    jbyte* graphemesOut = NULL;
    jint* metaOut = NULL;
    jsize graphemesCap = 0;
    jsize metaCap = 0;
    if (outGraphemes && outGraphemeMeta) {
        graphemesCap = (*env)->GetArrayLength(env, outGraphemes);
        metaCap = (*env)->GetArrayLength(env, outGraphemeMeta);
        if (graphemesCap > 0 && metaCap >= 2) {
            graphemesOut = (*env)->GetByteArrayElements(env, outGraphemes, NULL);
            metaOut = (*env)->GetIntArrayElements(env, outGraphemeMeta, NULL);
            if (!graphemesOut || !metaOut) {
                if (graphemesOut) {
                    (*env)->ReleaseByteArrayElements(env, outGraphemes, graphemesOut, JNI_ABORT);
                    graphemesOut = NULL;
                }
                if (metaOut) {
                    (*env)->ReleaseIntArrayElements(env, outGraphemeMeta, metaOut, JNI_ABORT);
                    metaOut = NULL;
                }
            }
        }
    }

    int graphemeBytesUsed = 0;
    int extraCount = 0;

    if (ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &ctx->row_iter) == GHOSTTY_SUCCESS) {
        int r = 0;
        while (ghostty_render_state_row_iterator_next(ctx->row_iter) && r < rows) {
            bool rowDirty = false;
            ghostty_render_state_row_set(ctx->row_iter, GHOSTTY_RENDER_STATE_ROW_OPTION_DIRTY, &rowDirty);

            if (ghostty_render_state_row_get(ctx->row_iter, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &ctx->row_cells) == GHOSTTY_SUCCESS) {
                int c = 0;
                while (ghostty_render_state_row_cells_next(ctx->row_cells) && c < cols) {
                    int base = (r * cols + c) * 4;
                    jint packedCp = 0;
                    uint32_t gLen = 0;
                    if (ghostty_render_state_row_cells_get(
                            ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_LEN, &gLen) == GHOSTTY_SUCCESS
                            && gLen > 0) {
                        if (gLen == 1) {
                            uint32_t singleCp = 0;
                            if (ghostty_render_state_row_cells_get(
                                    ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, &singleCp) == GHOSTTY_SUCCESS) {
                                packedCp = (jint)singleCp;
                            }
                        } else {
                            bool packedExtra = false;
                            if (graphemesOut && metaOut && (extraCount + 1) * 2 <= metaCap) {
                                uint8_t utf8Stack[128];
                                GhosttyBuffer gbuf;
                                gbuf.ptr = utf8Stack;
                                gbuf.cap = sizeof(utf8Stack);
                                gbuf.len = 0;
                                GhosttyResult gr = ghostty_render_state_row_cells_get(
                                        ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &gbuf);
                                if (gr == GHOSTTY_SUCCESS && gbuf.len > 0
                                        && (size_t)graphemeBytesUsed + gbuf.len <= (size_t)graphemesCap) {
                                    memcpy(graphemesOut + graphemeBytesUsed, utf8Stack, gbuf.len);
                                    metaOut[extraCount * 2 + 0] = (jint)graphemeBytesUsed;
                                    metaOut[extraCount * 2 + 1] = (jint)gbuf.len;
                                    graphemeBytesUsed += (int)gbuf.len;
                                    extraCount++;
                                    packedCp = (jint)(-extraCount);
                                    packedExtra = true;
                                } else if (gr == GHOSTTY_OUT_OF_SPACE && gbuf.len > 0
                                        && (size_t)graphemeBytesUsed + gbuf.len <= (size_t)graphemesCap) {
                                    uint8_t* dynUtf8 = (uint8_t*)malloc(gbuf.len);
                                    if (dynUtf8) {
                                        gbuf.ptr = dynUtf8;
                                        gbuf.cap = gbuf.len;
                                        gbuf.len = 0;
                                        if (ghostty_render_state_row_cells_get(
                                                ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &gbuf) == GHOSTTY_SUCCESS
                                                && gbuf.len > 0
                                                && (size_t)graphemeBytesUsed + gbuf.len <= (size_t)graphemesCap) {
                                            memcpy(graphemesOut + graphemeBytesUsed, dynUtf8, gbuf.len);
                                            metaOut[extraCount * 2 + 0] = (jint)graphemeBytesUsed;
                                            metaOut[extraCount * 2 + 1] = (jint)gbuf.len;
                                            graphemeBytesUsed += (int)gbuf.len;
                                            extraCount++;
                                            packedCp = (jint)(-extraCount);
                                            packedExtra = true;
                                        }
                                        free(dynUtf8);
                                    }
                                }
                            }
                            if (!packedExtra) {
                                uint32_t buf[8];
                                if (gLen <= 8) {
                                    if (ghostty_render_state_row_cells_get(
                                            ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, buf) == GHOSTTY_SUCCESS) {
                                        packedCp = (jint)buf[0];
                                    }
                                } else {
                                    uint32_t* dyn = (uint32_t*)malloc(gLen * sizeof(uint32_t));
                                    if (dyn) {
                                        if (ghostty_render_state_row_cells_get(
                                                ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, dyn) == GHOSTTY_SUCCESS) {
                                            packedCp = (jint)dyn[0];
                                        }
                                        free(dyn);
                                    }
                                }
                            }
                        }
                    }

                    int32_t fg = defFg;
                    int32_t bg = defBg;
                    GhosttyColorRgb rgb;
                    if (ghostty_render_state_row_cells_get(
                            ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &rgb) == GHOSTTY_SUCCESS) {
                        fg = rgb_to_argb(rgb);
                    }
                    if (ghostty_render_state_row_cells_get(
                            ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &rgb) == GHOSTTY_SUCCESS) {
                        bg = rgb_to_argb(rgb);
                    }

                    jint flags = 0;
                    bool hasStyling = false;
                    if (ghostty_render_state_row_cells_get(
                            ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_HAS_STYLING, &hasStyling) == GHOSTTY_SUCCESS
                            && hasStyling) {
                        GhosttyStyle st = GHOSTTY_INIT_SIZED(GhosttyStyle);
                        if (ghostty_render_state_row_cells_get(
                                ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &st) == GHOSTTY_SUCCESS) {
                            if (st.bold) flags |= STYLE_BOLD;
                            if (st.italic) flags |= STYLE_ITALIC;
                            if (st.underline != GHOSTTY_SGR_UNDERLINE_NONE) {
                                flags |= STYLE_UNDERLINE;
                                if (st.underline == GHOSTTY_SGR_UNDERLINE_CURLY) {
                                    flags |= STYLE_UNDERLINE_CURLY;
                                } else if (st.underline == GHOSTTY_SGR_UNDERLINE_DOUBLE) {
                                    flags |= STYLE_UNDERLINE_DOUBLE;
                                }
                            }
                            if (st.strikethrough) flags |= STYLE_STRIKETHROUGH;
                            if (st.faint) flags |= STYLE_FAINT;
                            if (st.inverse) {
                                flags |= STYLE_INVERSE;
                                int32_t tmp = fg;
                                fg = bg;
                                bg = tmp;
                            }
                            if (st.invisible) flags |= STYLE_INVISIBLE;
                        }
                    }

                    GhosttyCell rawCell = 0;
                    if (ghostty_render_state_row_cells_get(
                            ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &rawCell) == GHOSTTY_SUCCESS) {
                        GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
                        if (ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_WIDE, &wide) == GHOSTTY_SUCCESS) {
                            if (wide == GHOSTTY_CELL_WIDE_WIDE) flags |= STYLE_WIDE;
                            else if (wide == GHOSTTY_CELL_WIDE_SPACER_TAIL) flags |= STYLE_SPACER_TAIL;
                            else if (wide == GHOSTTY_CELL_WIDE_SPACER_HEAD) flags |= STYLE_SPACER_HEAD;
                        }
                    }

                    cellsOut[base + 0] = packedCp;
                    cellsOut[base + 1] = fg;
                    cellsOut[base + 2] = bg;
                    cellsOut[base + 3] = flags;
                    c++;
                }
                while (c < cols) {
                    int base = (r * cols + c) * 4;
                    cellsOut[base + 0] = 0;
                    cellsOut[base + 1] = defFg;
                    cellsOut[base + 2] = defBg;
                    cellsOut[base + 3] = 0;
                    c++;
                }
            }
            r++;
        }
    }

    GhosttyRenderStateDirty clean = GHOSTTY_RENDER_STATE_DIRTY_FALSE;
    ghostty_render_state_set(ctx->render_state, GHOSTTY_RENDER_STATE_OPTION_DIRTY, &clean);
    pthread_mutex_unlock(&ctx->lock);

    if (graphemesOut) {
        (*env)->ReleaseByteArrayElements(env, outGraphemes, graphemesOut, 0);
    }
    if (metaOut) {
        (*env)->ReleaseIntArrayElements(env, outGraphemeMeta, metaOut, 0);
    }
    (*env)->ReleaseIntArrayElements(env, outCells, cellsOut, 0);
    (*env)->SetIntArrayRegion(env, outHeader, 0, 10, hdr);
    return totalCells;
}

JNIEXPORT jint JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeRenderFrame(
        JNIEnv* env, jclass clazz, jlong handle,
        jintArray outHeader, jintArray outCells) {
    (void)clazz;
    return render_frame_impl(env, handle, outHeader, outCells, NULL, NULL);
}

JNIEXPORT jint JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeRenderFrameEx(
        JNIEnv* env, jclass clazz, jlong handle,
        jintArray outHeader, jintArray outCells,
        jbyteArray outGraphemes, jintArray outGraphemeMeta) {
    (void)clazz;
    return render_frame_impl(env, handle, outHeader, outCells, outGraphemes, outGraphemeMeta);
}

JNIEXPORT jstring JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeGetViewportText(
        JNIEnv* env, jclass clazz, jlong handle,
        jint startCol, jint startRow, jint endCol, jint endRow) {
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    jchar emptyCh = 0;
    if (!ctx) return (*env)->NewString(env, &emptyCh, 0);

    Utf16Buf out = { NULL, 0, 0 };

    pthread_mutex_lock(&ctx->lock);
    if (!ctx->terminal || !ctx->render_state) {
        pthread_mutex_unlock(&ctx->lock);
        return (*env)->NewString(env, &emptyCh, 0);
    }

    uint16_t cols = 0;
    uint16_t rows = 0;
    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_COLS, &cols);
    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_ROWS, &rows);
    if (cols == 0 || rows == 0) {
        ghostty_render_state_update(ctx->render_state, ctx->terminal);
        ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_COLS, &cols);
        ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_ROWS, &rows);
    }

    if (cols == 0 || rows == 0) {
        pthread_mutex_unlock(&ctx->lock);
        return (*env)->NewString(env, &emptyCh, 0);
    }

    int r0 = (int)startRow;
    int c0 = (int)startCol;
    int r1 = (int)endRow;
    int c1 = (int)endCol;
    if (r0 > r1 || (r0 == r1 && c0 > c1)) {
        int tr = r0; r0 = r1; r1 = tr;
        int tc = c0; c0 = c1; c1 = tc;
    }
    if (r0 < 0) r0 = 0;
    if (r1 >= (int)rows) r1 = (int)rows - 1;
    if (c0 < 0) c0 = 0;
    if (c0 >= (int)cols) c0 = (int)cols - 1;
    if (c1 < 0) c1 = 0;
    if (c1 >= (int)cols) c1 = (int)cols - 1;

    if (r0 <= r1
            && ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &ctx->row_iter) == GHOSTTY_SUCCESS) {
        int r = 0;
        while (ghostty_render_state_row_iterator_next(ctx->row_iter) && r <= r1) {
            if (r >= r0) {
                int colStart = (r == r0) ? c0 : 0;
                int colEnd = (r == r1) ? c1 : ((int)cols - 1);
                size_t rowBeginIdx = out.len;

                if (ghostty_render_state_row_get(ctx->row_iter, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &ctx->row_cells) == GHOSTTY_SUCCESS) {
                    int c = 0;
                    while (ghostty_render_state_row_cells_next(ctx->row_cells) && c <= colEnd) {
                        if (c >= colStart) {
                            bool skipCell = false;
                            GhosttyCell rawCell = 0;
                            if (ghostty_render_state_row_cells_get(
                                    ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &rawCell) == GHOSTTY_SUCCESS) {
                                GhosttyCellWide wide = GHOSTTY_CELL_WIDE_NARROW;
                                if (ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_WIDE, &wide) == GHOSTTY_SUCCESS) {
                                    if (wide == GHOSTTY_CELL_WIDE_SPACER_TAIL || wide == GHOSTTY_CELL_WIDE_SPACER_HEAD) {
                                        skipCell = true;
                                    }
                                }
                            }
                            if (!skipCell) {
                                uint32_t gLen = 0;
                                if (ghostty_render_state_row_cells_get(
                                        ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_LEN, &gLen) == GHOSTTY_SUCCESS
                                        && gLen > 0) {
                                    uint32_t stackCps[16];
                                    if (gLen <= 16) {
                                        if (ghostty_render_state_row_cells_get(
                                                ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, stackCps) == GHOSTTY_SUCCESS) {
                                            for (uint32_t k = 0; k < gLen; k++) {
                                                utf16_push_codepoint(&out, stackCps[k]);
                                            }
                                        }
                                    } else {
                                        uint32_t* dynCps = (uint32_t*)malloc(gLen * sizeof(uint32_t));
                                        if (dynCps) {
                                            if (ghostty_render_state_row_cells_get(
                                                    ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, dynCps) == GHOSTTY_SUCCESS) {
                                                for (uint32_t k = 0; k < gLen; k++) {
                                                    utf16_push_codepoint(&out, dynCps[k]);
                                                }
                                            }
                                            free(dynCps);
                                        }
                                    }
                                } else {
                                    utf16_push(&out, (jchar)' ');
                                }
                            }
                        }
                        c++;
                    }
                }

                /* Trim trailing spaces from this row slice */
                while (out.len > rowBeginIdx && out.data[out.len - 1] == (jchar)' ') {
                    out.len--;
                }
                if (r < r1) {
                    utf16_push(&out, (jchar)'\n');
                }
            }
            r++;
        }
    }

    pthread_mutex_unlock(&ctx->lock);

    jstring result = (*env)->NewString(env, out.data ? out.data : &emptyCh, (jsize)out.len);
    free(out.data);
    return result;
}
