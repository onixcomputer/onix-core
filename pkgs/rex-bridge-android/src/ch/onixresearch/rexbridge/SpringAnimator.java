package ch.onixresearch.rexbridge;

import android.os.Looper;
import android.view.Choreographer;
import android.view.MotionEvent;
import android.view.View;

import java.util.WeakHashMap;

/**
 * True 120Hz Choreographer-driven damped harmonic oscillator with RK4 integration,
 * velocity-preserving spring retargeting, and zero-dependency press physics.
 */
public final class SpringAnimator {
    private static final float DEFAULT_PRESSED_SCALE = 0.94f;
    private static final float PRESS_DOWN_STIFFNESS = 540f;
    private static final float PRESS_DOWN_DAMPING = 0.72f;
    private static final float PRESS_UP_STIFFNESS = 380f;
    private static final float PRESS_UP_DAMPING = 0.62f;

    private static final float MAX_FRAME_DT = 0.032f;
    private static final float MAX_SUBSTEP_DT = 0.004f;
    private static final float INITIAL_FRAME_DT = 1f / 120f;
    private static final int MAX_FRAMES_SAFETY = 900;

    private static final int PROP_SCALE = 0;
    private static final int PROP_TRANSLATION_X = 1;
    private static final int PROP_TRANSLATION_Y = 2;

    private static final WeakHashMap<View, SpringRunner> SCALE_SPRINGS = new WeakHashMap<>();
    private static final WeakHashMap<View, SpringRunner> TX_SPRINGS = new WeakHashMap<>();
    private static final WeakHashMap<View, SpringRunner> TY_SPRINGS = new WeakHashMap<>();

    private SpringAnimator() {}

    public static void animateScale(
            final View v,
            final float targetScale,
            final float stiffness,
            final float dampingRatio) {
        if (v == null) return;
        if (Looper.myLooper() != Looper.getMainLooper()) {
            v.post(() -> animateScale(v, targetScale, stiffness, dampingRatio));
            return;
        }
        startSpring(
                v,
                PROP_SCALE,
                SCALE_SPRINGS,
                v.getScaleX(),
                targetScale,
                0f,
                true,
                stiffness,
                dampingRatio,
                0.0008f,
                0.005f,
                null);
    }

    public static void animateTranslationY(
            final View v,
            final float targetY,
            final float initialVelocityPxPerSec,
            final float stiffness,
            final float dampingRatio,
            final Runnable onEnd) {
        if (v == null) return;
        if (Looper.myLooper() != Looper.getMainLooper()) {
            v.post(() -> animateTranslationY(
                    v, targetY, initialVelocityPxPerSec, stiffness, dampingRatio, onEnd));
            return;
        }
        startSpring(
                v,
                PROP_TRANSLATION_Y,
                TY_SPRINGS,
                v.getTranslationY(),
                targetY,
                initialVelocityPxPerSec,
                initialVelocityPxPerSec == 0f,
                stiffness,
                dampingRatio,
                0.35f,
                4.0f,
                onEnd);
    }

    public static void animateTranslationX(
            final View v,
            final float targetX,
            final float initialVelocityPxPerSec,
            final float stiffness,
            final float dampingRatio,
            final Runnable onEnd) {
        if (v == null) return;
        if (Looper.myLooper() != Looper.getMainLooper()) {
            v.post(() -> animateTranslationX(
                    v, targetX, initialVelocityPxPerSec, stiffness, dampingRatio, onEnd));
            return;
        }
        startSpring(
                v,
                PROP_TRANSLATION_X,
                TX_SPRINGS,
                v.getTranslationX(),
                targetX,
                initialVelocityPxPerSec,
                initialVelocityPxPerSec == 0f,
                stiffness,
                dampingRatio,
                0.35f,
                4.0f,
                onEnd);
    }

    /**
     * Immediately cancels all running spring animations on the given view without
     * snapping to the previous target or invoking onEnd callbacks.
     */
    public static void cancel(final View v) {
        if (v == null) return;
        if (Looper.myLooper() != Looper.getMainLooper()) {
            v.post(() -> cancel(v));
            return;
        }
        cancelFromRegistry(SCALE_SPRINGS, v);
        cancelFromRegistry(TX_SPRINGS, v);
        cancelFromRegistry(TY_SPRINGS, v);
    }

    private static void cancelFromRegistry(WeakHashMap<View, SpringRunner> registry, View v) {
        SpringRunner runner = registry.remove(v);
        if (runner != null) {
            runner.cancel();
        }
    }

    /**
     * Attaches a tactile press spring that scales smoothly to 0.94f on ACTION_DOWN
     * and rebounds to 1.0f on ACTION_UP / ACTION_CANCEL without consuming clicks.
     */
    public static void attachPressSpring(View v) {
        attachPressSpring(v, DEFAULT_PRESSED_SCALE);
    }

    /**
     * Attaches a tactile press spring with a custom pressed scale factor.
     * Always returns false from OnTouchListener so OnClickListener and OnLongClickListener work seamlessly.
     */
    public static void attachPressSpring(View v, float pressedScale) {
        if (v == null) return;
        final float targetPressed = Float.isFinite(pressedScale)
                ? Math.max(0.70f, Math.min(1.0f, pressedScale))
                : DEFAULT_PRESSED_SCALE;
        final float slopPx = 24f * v.getResources().getDisplayMetrics().density;

        v.setOnTouchListener(new View.OnTouchListener() {
            private boolean pressed = false;

            @Override
            public boolean onTouch(View view, MotionEvent event) {
                if (event == null) return false;
                int action = event.getActionMasked();
                if (action == MotionEvent.ACTION_DOWN) {
                    pressed = true;
                    animateScale(view, targetPressed, PRESS_DOWN_STIFFNESS, PRESS_DOWN_DAMPING);
                } else if (action == MotionEvent.ACTION_MOVE) {
                    if (pressed) {
                        float x = event.getX();
                        float y = event.getY();
                        if (x < -slopPx || y < -slopPx
                                || x > view.getWidth() + slopPx
                                || y > view.getHeight() + slopPx) {
                            pressed = false;
                            animateScale(view, 1.0f, PRESS_UP_STIFFNESS, PRESS_UP_DAMPING);
                        }
                    }
                } else if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
                    if (pressed || Math.abs(view.getScaleX() - 1.0f) > 0.002f) {
                        pressed = false;
                        animateScale(view, 1.0f, PRESS_UP_STIFFNESS, PRESS_UP_DAMPING);
                    }
                }
                return false;
            }
        });
    }

    private static void startSpring(
            View v,
            int prop,
            WeakHashMap<View, SpringRunner> registry,
            float currentValue,
            float targetValue,
            float initialVelocity,
            boolean preserveVelocity,
            float stiffness,
            float dampingRatio,
            float posThreshold,
            float velThreshold,
            Runnable onEnd) {
        float k = Float.isFinite(stiffness) && stiffness > 0f ? Math.max(1f, stiffness) : 350f;
        float zeta = Float.isFinite(dampingRatio) && dampingRatio > 0f
                ? Math.max(0.05f, dampingRatio)
                : 0.75f;
        float target = Float.isFinite(targetValue) ? targetValue : currentValue;
        float vel = Float.isFinite(initialVelocity) ? initialVelocity : 0f;

        SpringRunner existing = registry.remove(v);
        if (existing != null) {
            if (preserveVelocity) {
                vel = existing.velocity;
            }
            existing.cancel();
        }

        if (Math.abs(currentValue - target) <= posThreshold && Math.abs(vel) <= velThreshold) {
            applyProperty(v, prop, target);
            if (onEnd != null) {
                onEnd.run();
            }
            return;
        }

        SpringRunner runner = new SpringRunner(
                v,
                prop,
                registry,
                currentValue,
                target,
                vel,
                k,
                zeta,
                posThreshold,
                velThreshold,
                onEnd);
        registry.put(v, runner);
        runner.start();
    }

    private static void applyProperty(View v, int prop, float value) {
        if (prop == PROP_SCALE) {
            v.setScaleX(value);
            v.setScaleY(value);
        } else if (prop == PROP_TRANSLATION_X) {
            v.setTranslationX(value);
        } else if (prop == PROP_TRANSLATION_Y) {
            v.setTranslationY(value);
        }
    }

    private static final class SpringRunner implements Choreographer.FrameCallback {
        private final View view;
        private final int prop;
        private final WeakHashMap<View, SpringRunner> registry;
        private final float target;
        private final float stiffness;
        private final float dampingCoeff;
        private final float posThreshold;
        private final float velThreshold;
        private final Runnable onEnd;

        private float value;
        private float velocity;
        private long lastFrameNanos = 0L;
        private boolean hasBeenAttached;
        private boolean cancelled = false;
        private int frames = 0;

        SpringRunner(
                View view,
                int prop,
                WeakHashMap<View, SpringRunner> registry,
                float startValue,
                float target,
                float initialVelocity,
                float stiffness,
                float dampingRatio,
                float posThreshold,
                float velThreshold,
                Runnable onEnd) {
            this.view = view;
            this.prop = prop;
            this.registry = registry;
            this.value = startValue;
            this.target = target;
            this.velocity = initialVelocity;
            this.stiffness = stiffness;
            this.dampingCoeff = (float) (2.0 * dampingRatio * Math.sqrt(stiffness));
            this.posThreshold = posThreshold;
            this.velThreshold = velThreshold;
            this.onEnd = onEnd;
            this.hasBeenAttached = view.isAttachedToWindow();
        }

        void start() {
            Choreographer.getInstance().postFrameCallback(this);
        }

        void cancel() {
            cancelled = true;
            Choreographer.getInstance().removeFrameCallback(this);
        }

        @Override
        public void doFrame(long frameTimeNanos) {
            if (cancelled) return;

            if (view.isAttachedToWindow()) {
                hasBeenAttached = true;
            } else if (hasBeenAttached || frames > 30) {
                finish(false);
                return;
            }

            float dt;
            if (lastFrameNanos == 0L) {
                dt = INITIAL_FRAME_DT;
            } else {
                dt = (frameTimeNanos - lastFrameNanos) * 1e-9f;
                if (dt < 0.001f) {
                    dt = 0.001f;
                } else if (dt > MAX_FRAME_DT) {
                    dt = MAX_FRAME_DT;
                }
            }
            lastFrameNanos = frameTimeNanos;
            frames++;

            integrateRk4(dt);
            applyProperty(view, prop, value);

            boolean settled = Math.abs(value - target) <= posThreshold
                    && Math.abs(velocity) <= velThreshold;
            if (settled || frames >= MAX_FRAMES_SAFETY) {
                finish(true);
            } else {
                Choreographer.getInstance().postFrameCallback(this);
            }
        }

        private void integrateRk4(float totalDt) {
            float remaining = totalDt;
            while (remaining > 0f) {
                float h = Math.min(remaining, MAX_SUBSTEP_DT);
                float x = value;
                float v = velocity;

                float a1 = accel(x, v);
                float x2 = x + 0.5f * h * v;
                float v2 = v + 0.5f * h * a1;
                float a2 = accel(x2, v2);

                float x3 = x + 0.5f * h * v2;
                float v3 = v + 0.5f * h * a2;
                float a3 = accel(x3, v3);

                float x4 = x + h * v3;
                float v4 = v + h * a3;
                float a4 = accel(x4, v4);

                value = x + (h / 6f) * (v + 2f * v2 + 2f * v3 + v4);
                velocity = v + (h / 6f) * (a1 + 2f * a2 + 2f * a3 + a4);
                remaining -= h;
            }
        }

        private float accel(float x, float v) {
            return -stiffness * (x - target) - dampingCoeff * v;
        }

        private void finish(boolean invokeEnd) {
            cancelled = true;
            if (registry.get(view) == this) {
                registry.remove(view);
            }
            applyProperty(view, prop, target);
            if (invokeEnd && onEnd != null) {
                onEnd.run();
            }
        }
    }
}
