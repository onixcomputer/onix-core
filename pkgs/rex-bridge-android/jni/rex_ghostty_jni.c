#include <jni.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <android/log.h>

#include <ghostty/vt/color.h>
#include <ghostty/vt/render.h>
#include <ghostty/vt/screen.h>
#include <ghostty/vt/snapshot.h>
#include <ghostty/vt/style.h>
#include <ghostty/vt/terminal.h>
#include <ghostty/vt/types.h>

#define LOG_TAG "RexGhosttyJNI"
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

/* Style bitmask packed into outCells[i * 4 + 3] */
#define STYLE_BOLD          (1 << 0)
#define STYLE_ITALIC        (1 << 1)
#define STYLE_UNDERLINE     (1 << 2)
#define STYLE_STRIKETHROUGH (1 << 3)
#define STYLE_FAINT         (1 << 4)
#define STYLE_INVERSE       (1 << 5)
#define STYLE_INVISIBLE     (1 << 6)
#define STYLE_WIDE          (1 << 7)
#define STYLE_SPACER_TAIL   (1 << 8)
#define STYLE_SPACER_HEAD   (1 << 9)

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

static inline int32_t rgb_to_argb(GhosttyColorRgb c) {
    return (int32_t)(0xFF000000u
            | ((uint32_t)c.r << 16)
            | ((uint32_t)c.g << 8)
            | ((uint32_t)c.b));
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
        LOGE("ghostty_snapshot_decoder_decode failed: %d", (int)r);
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

/**
 * Updates GhosttyRenderState from the GhosttyTerminal and packs the entire visible grid
 * into caller-provided int[] buffers with zero JNI allocations per frame.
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
 *   [idx*4 + 0] codepoint (primary Unicode scalar, 0 if empty)
 *   [idx*4 + 1] fgARGB
 *   [idx*4 + 2] bgARGB
 *   [idx*4 + 3] styleFlags
 */
JNIEXPORT jint JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeRenderFrame(
        JNIEnv* env, jclass clazz, jlong handle,
        jintArray outHeader, jintArray outCells) {
    (void)clazz;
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

    if (ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &ctx->row_iter) == GHOSTTY_SUCCESS) {
        int r = 0;
        while (ghostty_render_state_row_iterator_next(ctx->row_iter) && r < rows) {
            bool rowDirty = false;
            ghostty_render_state_row_set(ctx->row_iter, GHOSTTY_RENDER_STATE_ROW_OPTION_DIRTY, &rowDirty);

            if (ghostty_render_state_row_get(ctx->row_iter, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &ctx->row_cells) == GHOSTTY_SUCCESS) {
                int c = 0;
                while (ghostty_render_state_row_cells_next(ctx->row_cells) && c < cols) {
                    int base = (r * cols + c) * 4;
                    uint32_t cp = 0;
                    uint32_t gLen = 0;
                    if (ghostty_render_state_row_cells_get(
                            ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_LEN, &gLen) == GHOSTTY_SUCCESS
                            && gLen > 0) {
                        uint32_t buf[8];
                        if (gLen <= 8) {
                            if (ghostty_render_state_row_cells_get(
                                    ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, buf) == GHOSTTY_SUCCESS) {
                                cp = buf[0];
                            }
                        } else {
                            uint32_t* dyn = (uint32_t*)malloc(gLen * sizeof(uint32_t));
                            if (dyn) {
                                if (ghostty_render_state_row_cells_get(
                                        ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, dyn) == GHOSTTY_SUCCESS) {
                                    cp = dyn[0];
                                }
                                free(dyn);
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
                            if (st.underline != 0) flags |= STYLE_UNDERLINE;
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

                    cellsOut[base + 0] = (jint)cp;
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

    (*env)->ReleaseIntArrayElements(env, outCells, cellsOut, 0);
    (*env)->SetIntArrayRegion(env, outHeader, 0, 10, hdr);
    return totalCells;
}
