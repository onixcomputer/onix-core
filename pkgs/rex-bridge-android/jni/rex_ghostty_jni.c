#include <jni.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <android/log.h>

#include <ghostty/vt/allocator.h>
#include <ghostty/vt/color.h>
#include <ghostty/vt/formatter.h>
#include <ghostty/vt/kitty_graphics.h>
#include <ghostty/vt/modes.h>
#include <ghostty/vt/point.h>
#include <ghostty/vt/render.h>
#include <ghostty/vt/screen.h>
#include <ghostty/vt/selection.h>
#include <ghostty/vt/sgr.h>
#include <ghostty/vt/snapshot.h>
#include <ghostty/vt/style.h>
#include <ghostty/vt/sys.h>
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

/* Mouse mode bitmask returned by nativeGetMouseMode */
#define MOUSE_TRACK_X10         1
#define MOUSE_TRACK_NORMAL      2
#define MOUSE_TRACK_BUTTON      4
#define MOUSE_TRACK_ANY         8
#define MOUSE_FMT_UTF8          16
#define MOUSE_FMT_SGR           32
#define MOUSE_FMT_URXVT         64
#define MOUSE_FMT_SGR_PIXELS    128

#define KITTY_STORAGE_LIMIT_BYTES (16ULL * 1024ULL * 1024ULL)
#define VT_EXPORT_MAX_BYTES       (64u * 1024u)

static JavaVM* g_jvm = NULL;
static jclass g_ghostty_native_class = NULL;
static jmethodID g_decode_png_mid = NULL;

typedef struct {
    atomic_int refcount;
    pthread_mutex_t lock;
    GhosttyTerminal terminal;
    GhosttyRenderState render_state;
    GhosttyRenderStateRowIterator row_iter;
    GhosttyRenderStateRowCells row_cells;
    GhosttyKittyGraphicsPlacementIterator kitty_iter;
    uint16_t cols;
    uint16_t rows;
    uint32_t cell_w;
    uint32_t cell_h;
    uint32_t default_fg_rgb;
    uint32_t default_bg_rgb;
    uint32_t frame_gen;
} RexGhosttyCtx;

static inline void bump_frame_gen_locked(RexGhosttyCtx* ctx) {
    ctx->frame_gen++;
    if (ctx->frame_gen == 0) {
        ctx->frame_gen = 1;
    }
}

typedef struct {
    jchar* data;
    size_t len;
    size_t cap;
} Utf16Buf;

static bool android_decode_png_cb(
        void* userdata,
        const GhosttyAllocator* allocator,
        const uint8_t* data,
        size_t data_len,
        GhosttySysImage* out) {
    (void)userdata;
    if (!g_jvm || !g_ghostty_native_class || !g_decode_png_mid) return false;
    if (!data || data_len == 0 || data_len > KITTY_STORAGE_LIMIT_BYTES || !out) return false;

    JNIEnv* env = NULL;
    bool attached = false;
    jint envStat = (*g_jvm)->GetEnv(g_jvm, (void**)&env, JNI_VERSION_1_6);
    if (envStat == JNI_EDETACHED) {
        if ((*g_jvm)->AttachCurrentThread(g_jvm, &env, NULL) != JNI_OK || !env) {
            return false;
        }
        attached = true;
    } else if (envStat != JNI_OK || !env) {
        return false;
    }

    bool ok = false;
    jbyteArray pngArr = (*env)->NewByteArray(env, (jsize)data_len);
    jintArray dimsArr = (*env)->NewIntArray(env, 2);
    if (pngArr && dimsArr) {
        (*env)->SetByteArrayRegion(env, pngArr, 0, (jsize)data_len, (const jbyte*)data);
        jbyteArray rgbaArr = (jbyteArray)(*env)->CallStaticObjectMethod(
                env, g_ghostty_native_class, g_decode_png_mid, pngArr, dimsArr);
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env);
        } else if (rgbaArr) {
            jint dims[2] = { 0, 0 };
            (*env)->GetIntArrayRegion(env, dimsArr, 0, 2, dims);
            jsize rgbaLen = (*env)->GetArrayLength(env, rgbaArr);
            if (dims[0] > 0 && dims[1] > 0 && dims[0] <= 4096 && dims[1] <= 4096) {
                uint64_t expected = (uint64_t)(uint32_t)dims[0] * (uint64_t)(uint32_t)dims[1] * 4ULL;
                if (expected <= KITTY_STORAGE_LIMIT_BYTES && (uint64_t)rgbaLen == expected) {
                    uint8_t* buf = ghostty_alloc(allocator, (size_t)rgbaLen);
                    if (buf) {
                        (*env)->GetByteArrayRegion(env, rgbaArr, 0, rgbaLen, (jbyte*)buf);
                        out->width = (uint32_t)dims[0];
                        out->height = (uint32_t)dims[1];
                        out->data = buf;
                        out->data_len = (size_t)rgbaLen;
                        ok = true;
                    }
                }
            }
            (*env)->DeleteLocalRef(env, rgbaArr);
        }
    }
    if (dimsArr) (*env)->DeleteLocalRef(env, dimsArr);
    if (pngArr) (*env)->DeleteLocalRef(env, pngArr);
    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
    }

    if (attached) {
        (*g_jvm)->DetachCurrentThread(g_jvm);
    }
    return ok;
}

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void* reserved) {
    (void)reserved;
    g_jvm = vm;

    JNIEnv* env = NULL;
    if ((*vm)->GetEnv(vm, (void**)&env, JNI_VERSION_1_6) == JNI_OK && env) {
        jclass localCls = (*env)->FindClass(env, "ch/onixresearch/rexbridge/GhosttyNative");
        if (localCls) {
            g_ghostty_native_class = (jclass)(*env)->NewGlobalRef(env, localCls);
            (*env)->DeleteLocalRef(env, localCls);
            if (g_ghostty_native_class) {
                g_decode_png_mid = (*env)->GetStaticMethodID(
                        env, g_ghostty_native_class, "decodePngToRgba", "([B[I)[B");
                if (g_decode_png_mid) {
                    ghostty_sys_set(GHOSTTY_SYS_OPT_DECODE_PNG, (const void*)(uintptr_t)&android_decode_png_cb);
                }
            }
        }
        if ((*env)->ExceptionCheck(env)) {
            (*env)->ExceptionClear(env);
        }
    }
    return JNI_VERSION_1_6;
}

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

static void apply_kitty_limit(GhosttyTerminal term) {
    if (!term) return;
    uint64_t limit = KITTY_STORAGE_LIMIT_BYTES;
    ghostty_terminal_set(term, GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_STORAGE_LIMIT, &limit);
}

static bool query_mode_locked(GhosttyTerminal term, GhosttyMode mode) {
    if (!term) return false;
    GhosttyTerminalModeConfig cfg;
    cfg.mode = mode;
    cfg.value = false;
    if (ghostty_terminal_get(term, GHOSTTY_TERMINAL_DATA_MODE, &cfg) == GHOSTTY_SUCCESS) {
        return cfg.value;
    }
    return false;
}

static void release_ctx(RexGhosttyCtx* ctx) {
    if (!ctx) return;
    int prev = atomic_fetch_sub_explicit(&ctx->refcount, 1, memory_order_acq_rel);
    if (prev != 1) {
        return;
    }

    atomic_thread_fence(memory_order_acquire);
    pthread_mutex_lock(&ctx->lock);
    if (ctx->kitty_iter) ghostty_kitty_graphics_placement_iterator_free(ctx->kitty_iter);
    if (ctx->row_cells) ghostty_render_state_row_cells_free(ctx->row_cells);
    if (ctx->row_iter) ghostty_render_state_row_iterator_free(ctx->row_iter);
    if (ctx->render_state) ghostty_render_state_free(ctx->render_state);
    if (ctx->terminal) ghostty_terminal_free(ctx->terminal);
    ctx->kitty_iter = NULL;
    ctx->row_cells = NULL;
    ctx->row_iter = NULL;
    ctx->render_state = NULL;
    ctx->terminal = NULL;
    pthread_mutex_unlock(&ctx->lock);

    pthread_mutex_destroy(&ctx->lock);
    free(ctx);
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

    atomic_init(&ctx->refcount, 1);
    pthread_mutex_init(&ctx->lock, NULL);
    ctx->cols = (uint16_t)cols;
    ctx->rows = (uint16_t)rows;
    ctx->cell_w = 18;
    ctx->cell_h = 38;
    ctx->default_fg_rgb = (uint32_t)fgRgb & 0x00FFFFFFu;
    ctx->default_bg_rgb = (uint32_t)bgRgb & 0x00FFFFFFu;
    ctx->frame_gen = 1;

    if (ghostty_terminal_new(NULL, &ctx->terminal, ctx->cols, ctx->rows) != GHOSTTY_SUCCESS) {
        LOGE("ghostty_terminal_new failed");
        pthread_mutex_destroy(&ctx->lock);
        free(ctx);
        return 0;
    }
    apply_default_colors(ctx->terminal, ctx->default_fg_rgb, ctx->default_bg_rgb);
    apply_kitty_limit(ctx->terminal);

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

    if (ghostty_kitty_graphics_placement_iterator_new(NULL, &ctx->kitty_iter) != GHOSTTY_SUCCESS) {
        ctx->kitty_iter = NULL;
    }

    return (jlong)(uintptr_t)ctx;
}

JNIEXPORT jboolean JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeRetain(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return JNI_FALSE;

    int cur = atomic_load_explicit(&ctx->refcount, memory_order_relaxed);
    while (cur > 0) {
        if (atomic_compare_exchange_weak_explicit(
                &ctx->refcount, &cur, cur + 1,
                memory_order_acq_rel, memory_order_relaxed)) {
            return JNI_TRUE;
        }
    }
    return JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeRelease(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    release_ctx(ctx);
}

JNIEXPORT void JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeDestroy(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    release_ctx(ctx);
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
    apply_kitty_limit(decoded);
    if (ctx->cols >= 2 && ctx->rows >= 2) {
        ghostty_terminal_resize(decoded, ctx->cols, ctx->rows, ctx->cell_w, ctx->cell_h);
    }
    GhosttyTerminal old = ctx->terminal;
    ctx->terminal = decoded;
    if (ctx->render_state) {
        GhosttyRenderStateDirty full = GHOSTTY_RENDER_STATE_DIRTY_FULL;
        ghostty_render_state_set(ctx->render_state, GHOSTTY_RENDER_STATE_OPTION_DIRTY, &full);
    }
    bump_frame_gen_locked(ctx);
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

JNIEXPORT jboolean JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeIsAppCursorMode(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return JNI_FALSE;

    pthread_mutex_lock(&ctx->lock);
    bool appCursor = query_mode_locked(ctx->terminal, GHOSTTY_MODE_DECCKM);
    pthread_mutex_unlock(&ctx->lock);
    return appCursor ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jint JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeGetMouseMode(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)env;
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return 0;

    jint mask = 0;
    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        if (query_mode_locked(ctx->terminal, GHOSTTY_MODE_X10_MOUSE))        mask |= MOUSE_TRACK_X10;
        if (query_mode_locked(ctx->terminal, GHOSTTY_MODE_NORMAL_MOUSE))     mask |= MOUSE_TRACK_NORMAL;
        if (query_mode_locked(ctx->terminal, GHOSTTY_MODE_BUTTON_MOUSE))     mask |= MOUSE_TRACK_BUTTON;
        if (query_mode_locked(ctx->terminal, GHOSTTY_MODE_ANY_MOUSE))        mask |= MOUSE_TRACK_ANY;
        if (query_mode_locked(ctx->terminal, GHOSTTY_MODE_UTF8_MOUSE))       mask |= MOUSE_FMT_UTF8;
        if (query_mode_locked(ctx->terminal, GHOSTTY_MODE_SGR_MOUSE))        mask |= MOUSE_FMT_SGR;
        if (query_mode_locked(ctx->terminal, GHOSTTY_MODE_URXVT_MOUSE))      mask |= MOUSE_FMT_URXVT;
        if (query_mode_locked(ctx->terminal, GHOSTTY_MODE_SGR_PIXELS_MOUSE)) mask |= MOUSE_FMT_SGR_PIXELS;
    }
    pthread_mutex_unlock(&ctx->lock);
    return mask;
}

/* Populate packed cell tuples (cp, fg, bg, flags) directly into int32_t* cellsOut while ctx->lock is held. */
static void populate_cells_locked(
        RexGhosttyCtx* ctx,
        uint16_t cols, uint16_t rows,
        int32_t defFg, int32_t defBg,
        int32_t* cellsOut,
        jbyte* graphemesOut, jsize graphemesCap,
        jint* metaOut, jsize metaCap) {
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
                    int32_t packedCp = 0;
                    uint32_t gLen = 0;
                    if (ghostty_render_state_row_cells_get(
                            ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_LEN, &gLen) == GHOSTTY_SUCCESS
                            && gLen > 0) {
                        if (gLen == 1) {
                            uint32_t singleCp = 0;
                            if (ghostty_render_state_row_cells_get(
                                    ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, &singleCp) == GHOSTTY_SUCCESS) {
                                packedCp = (int32_t)singleCp;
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
                                    packedCp = (int32_t)(-extraCount);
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
                                            packedCp = (int32_t)(-extraCount);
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
                                        packedCp = (int32_t)buf[0];
                                    }
                                } else {
                                    uint32_t* dyn = (uint32_t*)malloc(gLen * sizeof(uint32_t));
                                    if (dyn) {
                                        if (ghostty_render_state_row_cells_get(
                                                ctx->row_cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, dyn) == GHOSTTY_SUCCESS) {
                                            packedCp = (int32_t)dyn[0];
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

                    int32_t flags = 0;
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
}

/**
 * Shared implementation for nativeRenderFrame and nativeRenderFrameEx.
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
    if (dirty != GHOSTTY_RENDER_STATE_DIRTY_FALSE) {
        bump_frame_gen_locked(ctx);
    }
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
        return -totalCells;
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

    populate_cells_locked(
            ctx, cols, rows, defFg, defBg, (int32_t*)cellsOut,
            graphemesOut, graphemesCap, metaOut, metaCap);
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

/**
 * Zero-copy direct ByteBuffer rendering with per-view frame generation tracking.
 *
 * outMeta (>= 10 ints, 15 ints to include scrollbar + frameGen):
 *   [0] cols, [1] rows, [2] defFg, [3] defBg,
 *   [4] cursorX, [5] cursorY, [6] cursorVisible, [7] cursorStyle, [8] cursorColor, [9] dirty,
 *   [10] scrollbarTotal, [11] scrollbarOffset, [12] scrollbarLen, [13] scrollbarValid,
 *   [14] frameGen
 *
 * Returns:
 *   > 0 : rows * cols written directly into cellsBuf
 *   -1  : unchanged (!forceFull && lastGen != 0 && lastGen == frameGen); outMeta populated, cellsBuf untouched
 *   -2  : cellsBuf too small for outMeta[0] * outMeta[1] cells; caller should grow and retry
 *    0  : invalid handle / empty / error
 */
JNIEXPORT jint JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeRenderDirect(
        JNIEnv* env, jclass clazz, jlong handle,
        jobject cellsBuf, jint maxCells,
        jintArray outMeta,
        jbyteArray outGraphemeUtf8, jintArray outGraphemeMeta,
        jint lastGen, jboolean forceFull) {
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx || !cellsBuf || !outMeta || maxCells <= 0) return 0;

    jsize metaOutCap = (*env)->GetArrayLength(env, outMeta);
    if (metaOutCap < 10) return 0;

    int32_t* cellsPtr = (int32_t*)(*env)->GetDirectBufferAddress(env, cellsBuf);
    jlong bufCapBytes = (*env)->GetDirectBufferCapacity(env, cellsBuf);
    if (!cellsPtr || bufCapBytes < 16) return 0;

    jbyte* graphemesOut = NULL;
    jint* graphemeMetaOut = NULL;
    jsize graphemesCap = 0;
    jsize graphemeMetaCap = 0;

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
    if (dirty != GHOSTTY_RENDER_STATE_DIRTY_FALSE) {
        bump_frame_gen_locked(ctx);
    }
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

    jint meta[15];
    memset(meta, 0, sizeof(meta));
    meta[0] = (jint)cols;
    meta[1] = (jint)rows;
    meta[2] = defFg;
    meta[3] = defBg;
    meta[4] = (jint)cursorX;
    meta[5] = (jint)cursorY;
    meta[6] = (cursorVisible && cursorInVp) ? 1 : 0;
    meta[7] = (jint)cursorStyle;
    meta[8] = curCol;
    meta[9] = (jint)dirty;
    meta[14] = (jint)ctx->frame_gen;

    jsize metaCopyLen = (metaOutCap >= 15) ? 15
            : ((metaOutCap >= 14) ? 14 : ((metaOutCap >= 13) ? 13 : 10));
    if (metaCopyLen >= 13) {
        GhosttyTerminalScrollbar sb;
        memset(&sb, 0, sizeof(sb));
        if (ghostty_terminal_get(ctx->terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &sb) == GHOSTTY_SUCCESS) {
            meta[10] = clamp_u64_to_jint(sb.total);
            meta[11] = clamp_u64_to_jint(sb.offset);
            meta[12] = clamp_u64_to_jint(sb.len);
            meta[13] = 1;
        }
    }

    if (!forceFull && lastGen != 0 && (uint32_t)lastGen == ctx->frame_gen) {
        pthread_mutex_unlock(&ctx->lock);
        (*env)->SetIntArrayRegion(env, outMeta, 0, metaCopyLen, meta);
        return -1;
    }

    int totalCells = (int)cols * (int)rows;
    if (totalCells <= 0) {
        pthread_mutex_unlock(&ctx->lock);
        (*env)->SetIntArrayRegion(env, outMeta, 0, metaCopyLen, meta);
        return 0;
    }

    if (totalCells > maxCells || bufCapBytes < (jlong)totalCells * 16LL) {
        pthread_mutex_unlock(&ctx->lock);
        (*env)->SetIntArrayRegion(env, outMeta, 0, metaCopyLen, meta);
        return -2;
    }

    if (outGraphemeUtf8 && outGraphemeMeta) {
        graphemesCap = (*env)->GetArrayLength(env, outGraphemeUtf8);
        graphemeMetaCap = (*env)->GetArrayLength(env, outGraphemeMeta);
        if (graphemesCap > 0 && graphemeMetaCap >= 2) {
            graphemesOut = (*env)->GetByteArrayElements(env, outGraphemeUtf8, NULL);
            graphemeMetaOut = (*env)->GetIntArrayElements(env, outGraphemeMeta, NULL);
            if (!graphemesOut || !graphemeMetaOut) {
                if (graphemesOut) {
                    (*env)->ReleaseByteArrayElements(env, outGraphemeUtf8, graphemesOut, JNI_ABORT);
                    graphemesOut = NULL;
                }
                if (graphemeMetaOut) {
                    (*env)->ReleaseIntArrayElements(env, outGraphemeMeta, graphemeMetaOut, JNI_ABORT);
                    graphemeMetaOut = NULL;
                }
            }
        }
    }

    populate_cells_locked(
            ctx, cols, rows, defFg, defBg, cellsPtr,
            graphemesOut, graphemesCap, graphemeMetaOut, graphemeMetaCap);
    pthread_mutex_unlock(&ctx->lock);

    if (graphemesOut) {
        (*env)->ReleaseByteArrayElements(env, outGraphemeUtf8, graphemesOut, 0);
    }
    if (graphemeMetaOut) {
        (*env)->ReleaseIntArrayElements(env, outGraphemeMeta, graphemeMetaOut, 0);
    }
    (*env)->SetIntArrayRegion(env, outMeta, 0, metaCopyLen, meta);
    return totalCells;
}

static GhosttyResult format_terminal_range_locked(
        GhosttyTerminal term,
        GhosttyFormatterFormat emitFmt,
        const GhosttySelection* sel,
        uint8_t* buf, size_t cap,
        size_t* outWritten) {
    GhosttyFormatterTerminalOptions opts = GHOSTTY_INIT_SIZED(GhosttyFormatterTerminalOptions);
    opts.emit = emitFmt;
    opts.unwrap = false;
    opts.trim = true;
    opts.extra = GHOSTTY_INIT_SIZED(GhosttyFormatterTerminalExtra);
    opts.extra.screen = GHOSTTY_INIT_SIZED(GhosttyFormatterScreenExtra);
    opts.extra.screen.cursor = (sel == NULL);
    opts.extra.screen.style = (emitFmt == GHOSTTY_FORMATTER_FORMAT_VT);
    opts.selection = sel;

    GhosttyFormatter fmt = NULL;
    GhosttyResult r = ghostty_formatter_terminal_new(NULL, &fmt, term, opts);
    if (r != GHOSTTY_SUCCESS || !fmt) return r;

    *outWritten = 0;
    r = ghostty_formatter_format_buf(fmt, buf, cap, outWritten);
    ghostty_formatter_free(fmt);
    return r;
}

JNIEXPORT jbyteArray JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeFormatViewportVt(
        JNIEnv* env, jclass clazz, jlong handle) {
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx) return NULL;

    uint8_t* outBuf = (uint8_t*)malloc(VT_EXPORT_MAX_BYTES);
    if (!outBuf) return NULL;
    size_t written = 0;
    bool ok = false;

    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        uint16_t cols = 0;
        uint16_t rows = 0;
        size_t totalRows = 0;
        ghostty_terminal_get(ctx->terminal, GHOSTTY_TERMINAL_DATA_COLS, &cols);
        ghostty_terminal_get(ctx->terminal, GHOSTTY_TERMINAL_DATA_ROWS, &rows);
        ghostty_terminal_get(ctx->terminal, GHOSTTY_TERMINAL_DATA_TOTAL_ROWS, &totalRows);

        if (cols > 0 && rows > 0 && totalRows > 0) {
            /* Attempt 1: active screen + compact recent scrollback (up to 80 extra rows) in VT format */
            uint32_t recentWindow = (uint32_t)rows + 80u;
            uint32_t startY = (totalRows > recentWindow) ? (uint32_t)(totalRows - recentWindow) : 0u;
            uint32_t endY = (uint32_t)(totalRows - 1);

            GhosttyPoint pStart;
            memset(&pStart, 0, sizeof(pStart));
            pStart.tag = GHOSTTY_POINT_TAG_SCREEN;
            pStart.value.coordinate.x = 0;
            pStart.value.coordinate.y = startY;

            GhosttyPoint pEnd;
            memset(&pEnd, 0, sizeof(pEnd));
            pEnd.tag = GHOSTTY_POINT_TAG_SCREEN;
            pEnd.value.coordinate.x = (uint16_t)(cols - 1);
            pEnd.value.coordinate.y = endY;

            GhosttyGridRef rStart;
            GhosttyGridRef rEnd;
            if (ghostty_terminal_grid_ref(ctx->terminal, pStart, &rStart) == GHOSTTY_SUCCESS
                    && ghostty_terminal_grid_ref(ctx->terminal, pEnd, &rEnd) == GHOSTTY_SUCCESS) {
                GhosttySelection sel = GHOSTTY_INIT_SIZED(GhosttySelection);
                sel.start = rStart;
                sel.end = rEnd;
                sel.rectangle = false;
                if (format_terminal_range_locked(
                        ctx->terminal, GHOSTTY_FORMATTER_FORMAT_VT, &sel,
                        outBuf, VT_EXPORT_MAX_BYTES, &written) == GHOSTTY_SUCCESS) {
                    ok = true;
                }
            }

            /* Attempt 2: active area only in VT format if recent scrollback exceeded 64KB */
            if (!ok) {
                memset(&pStart, 0, sizeof(pStart));
                pStart.tag = GHOSTTY_POINT_TAG_ACTIVE;
                pStart.value.coordinate.x = 0;
                pStart.value.coordinate.y = 0;

                memset(&pEnd, 0, sizeof(pEnd));
                pEnd.tag = GHOSTTY_POINT_TAG_ACTIVE;
                pEnd.value.coordinate.x = (uint16_t)(cols - 1);
                pEnd.value.coordinate.y = (uint32_t)(rows - 1);

                if (ghostty_terminal_grid_ref(ctx->terminal, pStart, &rStart) == GHOSTTY_SUCCESS
                        && ghostty_terminal_grid_ref(ctx->terminal, pEnd, &rEnd) == GHOSTTY_SUCCESS) {
                    GhosttySelection sel = GHOSTTY_INIT_SIZED(GhosttySelection);
                    sel.start = rStart;
                    sel.end = rEnd;
                    sel.rectangle = false;
                    if (format_terminal_range_locked(
                            ctx->terminal, GHOSTTY_FORMATTER_FORMAT_VT, &sel,
                            outBuf, VT_EXPORT_MAX_BYTES, &written) == GHOSTTY_SUCCESS) {
                        ok = true;
                    } else if (format_terminal_range_locked(
                            ctx->terminal, GHOSTTY_FORMATTER_FORMAT_PLAIN, &sel,
                            outBuf, VT_EXPORT_MAX_BYTES, &written) == GHOSTTY_SUCCESS) {
                        ok = true;
                    }
                }
            }

            /* Attempt 3: un-ranged VT format fallback */
            if (!ok) {
                if (format_terminal_range_locked(
                        ctx->terminal, GHOSTTY_FORMATTER_FORMAT_VT, NULL,
                        outBuf, VT_EXPORT_MAX_BYTES, &written) == GHOSTTY_SUCCESS) {
                    ok = true;
                }
            }
        }
    }
    pthread_mutex_unlock(&ctx->lock);

    jbyteArray result = NULL;
    if (ok && written > 0) {
        if (written > VT_EXPORT_MAX_BYTES) written = VT_EXPORT_MAX_BYTES;
        result = (*env)->NewByteArray(env, (jsize)written);
        if (result) {
            (*env)->SetByteArrayRegion(env, result, 0, (jsize)written, (const jbyte*)outBuf);
        }
    }
    free(outBuf);
    return result;
}

JNIEXPORT jint JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeGetKittyPlacements(
        JNIEnv* env, jclass clazz, jlong handle,
        jintArray outPlacements, jint maxPlacements) {
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx || !outPlacements || maxPlacements <= 0) return 0;

    jsize arrLen = (*env)->GetArrayLength(env, outPlacements);
    int limit = (int)(arrLen / 6);
    if (maxPlacements < limit) limit = (int)maxPlacements;
    if (limit <= 0) return 0;

    jint stackBuf[64 * 6];
    jint* tmpBuf = (limit <= 64) ? stackBuf : (jint*)malloc((size_t)limit * 6u * sizeof(jint));
    if (!tmpBuf) return 0;

    int count = 0;

    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        GhosttyKittyGraphics kg = NULL;
        if (ghostty_terminal_get(ctx->terminal, GHOSTTY_TERMINAL_DATA_KITTY_GRAPHICS, &kg) == GHOSTTY_SUCCESS && kg) {
            uint64_t gen = 0;
            if (ghostty_kitty_graphics_get(kg, GHOSTTY_KITTY_GRAPHICS_DATA_GENERATION, &gen) == GHOSTTY_SUCCESS && gen != 0) {
                if (!ctx->kitty_iter) {
                    if (ghostty_kitty_graphics_placement_iterator_new(NULL, &ctx->kitty_iter) != GHOSTTY_SUCCESS) {
                        ctx->kitty_iter = NULL;
                    }
                }
                if (ctx->kitty_iter
                        && ghostty_kitty_graphics_get(kg, GHOSTTY_KITTY_GRAPHICS_DATA_PLACEMENT_ITERATOR, &ctx->kitty_iter) == GHOSTTY_SUCCESS) {
                    GhosttyKittyPlacementLayer layer = GHOSTTY_KITTY_PLACEMENT_LAYER_ALL;
                    ghostty_kitty_graphics_placement_iterator_set(
                            ctx->kitty_iter, GHOSTTY_KITTY_GRAPHICS_PLACEMENT_ITERATOR_OPTION_LAYER, &layer);

                    while (ghostty_kitty_graphics_placement_next(ctx->kitty_iter) && count < limit) {
                        bool isVirtual = false;
                        if (ghostty_kitty_graphics_placement_get(
                                ctx->kitty_iter, GHOSTTY_KITTY_GRAPHICS_PLACEMENT_DATA_IS_VIRTUAL, &isVirtual) == GHOSTTY_SUCCESS
                                && isVirtual) {
                            continue;
                        }
                        uint32_t imageId = 0;
                        int32_t zIndex = 0;
                        if (ghostty_kitty_graphics_placement_get(
                                ctx->kitty_iter, GHOSTTY_KITTY_GRAPHICS_PLACEMENT_DATA_IMAGE_ID, &imageId) != GHOSTTY_SUCCESS) {
                            continue;
                        }
                        ghostty_kitty_graphics_placement_get(
                                ctx->kitty_iter, GHOSTTY_KITTY_GRAPHICS_PLACEMENT_DATA_Z, &zIndex);

                        GhosttyKittyGraphicsImage img = ghostty_kitty_graphics_image(kg, imageId);
                        if (!img) continue;

                        GhosttyKittyGraphicsPlacementRenderInfo info =
                                GHOSTTY_INIT_SIZED(GhosttyKittyGraphicsPlacementRenderInfo);
                        if (ghostty_kitty_graphics_placement_render_info(
                                ctx->kitty_iter, img, ctx->terminal, &info) != GHOSTTY_SUCCESS
                                || !info.viewport_visible) {
                            continue;
                        }

                        int base = count * 6;
                        tmpBuf[base + 0] = (jint)imageId;
                        tmpBuf[base + 1] = (jint)info.viewport_col;
                        tmpBuf[base + 2] = (jint)info.viewport_row;
                        tmpBuf[base + 3] = (jint)info.grid_cols;
                        tmpBuf[base + 4] = (jint)info.grid_rows;
                        tmpBuf[base + 5] = (jint)zIndex;
                        count++;
                    }
                }
            }
        }
    }
    pthread_mutex_unlock(&ctx->lock);

    if (count > 0) {
        (*env)->SetIntArrayRegion(env, outPlacements, 0, count * 6, tmpBuf);
    }
    if (tmpBuf != stackBuf) {
        free(tmpBuf);
    }
    return count;
}

JNIEXPORT jint JNICALL
Java_ch_onixresearch_rexbridge_GhosttyNative_nativeCopyKittyImageRgba(
        JNIEnv* env, jclass clazz, jlong handle,
        jint imageId, jintArray outDims, jbyteArray outRgba) {
    (void)clazz;
    RexGhosttyCtx* ctx = (RexGhosttyCtx*)(uintptr_t)handle;
    if (!ctx || !outDims) return -1;

    jsize dimsCap = (*env)->GetArrayLength(env, outDims);
    if (dimsCap < 3) return -1;

    jsize rgbaCap = outRgba ? (*env)->GetArrayLength(env, outRgba) : 0;

    jint dims[4] = { 0, 0, 0, 0 };
    uint8_t* copyTmp = NULL;
    size_t copyLen = 0;
    bool haveDims = false;
    bool copied = false;

    pthread_mutex_lock(&ctx->lock);
    if (ctx->terminal) {
        GhosttyKittyGraphics kg = NULL;
        if (ghostty_terminal_get(ctx->terminal, GHOSTTY_TERMINAL_DATA_KITTY_GRAPHICS, &kg) == GHOSTTY_SUCCESS && kg) {
            GhosttyKittyGraphicsImage img = ghostty_kitty_graphics_image(kg, (uint32_t)imageId);
            if (img) {
                uint32_t width = 0;
                uint32_t height = 0;
                GhosttyKittyImageFormat fmt = GHOSTTY_KITTY_IMAGE_FORMAT_RGBA;
                const uint8_t* dataPtr = NULL;
                size_t dataLen = 0;
                uint64_t imgGen = 0;

                if (ghostty_kitty_graphics_image_get(img, GHOSTTY_KITTY_IMAGE_DATA_WIDTH, &width) == GHOSTTY_SUCCESS
                        && ghostty_kitty_graphics_image_get(img, GHOSTTY_KITTY_IMAGE_DATA_HEIGHT, &height) == GHOSTTY_SUCCESS
                        && ghostty_kitty_graphics_image_get(img, GHOSTTY_KITTY_IMAGE_DATA_FORMAT, &fmt) == GHOSTTY_SUCCESS
                        && ghostty_kitty_graphics_image_get(img, GHOSTTY_KITTY_IMAGE_DATA_DATA_LEN, &dataLen) == GHOSTTY_SUCCESS
                        && ghostty_kitty_graphics_image_get(img, GHOSTTY_KITTY_IMAGE_DATA_DATA_PTR, &dataPtr) == GHOSTTY_SUCCESS
                        && dataPtr && dataLen > 0 && width > 0 && height > 0) {
                    ghostty_kitty_graphics_image_get(img, GHOSTTY_KITTY_IMAGE_DATA_GENERATION, &imgGen);

                    /* Map to JNI contract: 0=RGBA, 1=RGB, 2=PNG (convert GRAY/GRAY_ALPHA to RGBA) */
                    jint fmtCode = 0;
                    size_t neededLen = dataLen;
                    if (fmt == GHOSTTY_KITTY_IMAGE_FORMAT_RGBA) {
                        fmtCode = 0;
                    } else if (fmt == GHOSTTY_KITTY_IMAGE_FORMAT_RGB) {
                        fmtCode = 1;
                    } else if (fmt == GHOSTTY_KITTY_IMAGE_FORMAT_PNG) {
                        fmtCode = 2;
                    } else {
                        fmtCode = 0;
                        neededLen = (size_t)width * (size_t)height * 4u;
                    }

                    dims[0] = (jint)width;
                    dims[1] = (jint)height;
                    dims[2] = fmtCode;
                    dims[3] = (jint)(imgGen & 0x7FFFFFFFu);
                    haveDims = true;

                    if (outRgba && neededLen <= (size_t)rgbaCap && neededLen <= (size_t)INT32_MAX) {
                        copyTmp = (uint8_t*)malloc(neededLen);
                        if (copyTmp) {
                            if (fmt == GHOSTTY_KITTY_IMAGE_FORMAT_GRAY) {
                                size_t pxCount = (size_t)width * (size_t)height;
                                for (size_t i = 0; i < pxCount && i < dataLen; i++) {
                                    uint8_t g = dataPtr[i];
                                    copyTmp[i * 4 + 0] = g;
                                    copyTmp[i * 4 + 1] = g;
                                    copyTmp[i * 4 + 2] = g;
                                    copyTmp[i * 4 + 3] = 255;
                                }
                            } else if (fmt == GHOSTTY_KITTY_IMAGE_FORMAT_GRAY_ALPHA) {
                                size_t pxCount = (size_t)width * (size_t)height;
                                for (size_t i = 0; i < pxCount && (i * 2 + 1) < dataLen; i++) {
                                    uint8_t g = dataPtr[i * 2 + 0];
                                    uint8_t a = dataPtr[i * 2 + 1];
                                    copyTmp[i * 4 + 0] = g;
                                    copyTmp[i * 4 + 1] = g;
                                    copyTmp[i * 4 + 2] = g;
                                    copyTmp[i * 4 + 3] = a;
                                }
                            } else {
                                memcpy(copyTmp, dataPtr, dataLen);
                            }
                            copyLen = neededLen;
                            copied = true;
                        }
                    }
                }
            }
        }
    }
    pthread_mutex_unlock(&ctx->lock);

    if (haveDims) {
        jsize writeDims = (dimsCap >= 4) ? 4 : 3;
        (*env)->SetIntArrayRegion(env, outDims, 0, writeDims, dims);
    }

    if (copied && copyTmp) {
        (*env)->SetByteArrayRegion(env, outRgba, 0, (jsize)copyLen, (const jbyte*)copyTmp);
        free(copyTmp);
        return (jint)copyLen;
    }

    free(copyTmp);
    return -1;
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

    ghostty_render_state_update(ctx->render_state, ctx->terminal);
    uint16_t cols = 0;
    uint16_t rows = 0;
    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_COLS, &cols);
    ghostty_render_state_get(ctx->render_state, GHOSTTY_RENDER_STATE_DATA_ROWS, &rows);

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
