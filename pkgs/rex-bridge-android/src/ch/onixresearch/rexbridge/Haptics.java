package ch.onixresearch.rexbridge;

import android.content.Context;
import android.os.Build;
import android.os.VibrationAttributes;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;

/**
 * Crisp Apple/Pixel-grade tactile haptics built on Android 12+ VibratorManager
 * and composed VibrationEffect primitives with safe predefined fallbacks.
 */
public final class Haptics {

    private Haptics() {}

    /** Subtle detent tick for scrubbers, chip focus, and micro-interactions. */
    public static void tick(Context ctx) {
        try {
            Vibrator v = getVibrator(ctx);
            if (v == null) return;
            VibrationEffect effect;
            if (v.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_LOW_TICK)) {
                effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_LOW_TICK, 0.55f)
                        .compose();
            } else if (v.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_TICK)) {
                effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.40f)
                        .compose();
            } else {
                effect = VibrationEffect.createPredefined(VibrationEffect.EFFECT_TICK);
            }
            vibrateTouch(v, effect);
        } catch (Throwable ignored) {
        }
    }

    /** Crisp mechanical click for icon taps, buttons, and sheet selections. */
    public static void click(Context ctx) {
        try {
            Vibrator v = getVibrator(ctx);
            if (v == null) return;
            VibrationEffect effect;
            if (v.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_CLICK)) {
                effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.72f)
                        .compose();
            } else {
                effect = VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK);
            }
            vibrateTouch(v, effect);
        } catch (Throwable ignored) {
        }
    }

    /** Uplifting confirmation cadence (quick rise + crisp click) for approvals. */
    public static void approve(Context ctx) {
        try {
            Vibrator v = getVibrator(ctx);
            if (v == null) return;
            VibrationEffect effect;
            if (v.areAllPrimitivesSupported(
                    VibrationEffect.Composition.PRIMITIVE_QUICK_RISE,
                    VibrationEffect.Composition.PRIMITIVE_CLICK)) {
                effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_QUICK_RISE, 0.55f, 0)
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 0.88f, 42)
                        .compose();
            } else {
                effect = VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK);
            }
            vibrateTouch(v, effect);
        } catch (Throwable ignored) {
        }
    }

    /** Grounded low-frequency thud for beaming content or launching heavy actions. */
    public static void beam(Context ctx) {
        try {
            Vibrator v = getVibrator(ctx);
            if (v == null) return;
            VibrationEffect effect;
            if (v.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_THUD)) {
                effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_THUD, 0.85f)
                        .compose();
            } else {
                effect = VibrationEffect.createPredefined(VibrationEffect.EFFECT_HEAVY_CLICK);
            }
            vibrateTouch(v, effect);
        } catch (Throwable ignored) {
        }
    }

    /** Double crisp tick signaling a validation error or blocked action. */
    public static void error(Context ctx) {
        try {
            Vibrator v = getVibrator(ctx);
            if (v == null) return;
            VibrationEffect effect;
            if (v.areAllPrimitivesSupported(VibrationEffect.Composition.PRIMITIVE_TICK)) {
                effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.72f, 0)
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_TICK, 0.92f, 56)
                        .compose();
            } else {
                effect = VibrationEffect.createPredefined(VibrationEffect.EFFECT_DOUBLE_CLICK);
            }
            vibrateTouch(v, effect);
        } catch (Throwable ignored) {
        }
    }

    private static Vibrator getVibrator(Context ctx) {
        if (ctx == null) return null;
        VibratorManager vm = ctx.getSystemService(VibratorManager.class);
        if (vm == null) return null;
        Vibrator v = vm.getDefaultVibrator();
        if (v == null || !v.hasVibrator()) return null;
        return v;
    }

    private static void vibrateTouch(Vibrator v, VibrationEffect effect) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            VibrationAttributes attrs = new VibrationAttributes.Builder()
                    .setUsage(VibrationAttributes.USAGE_TOUCH)
                    .build();
            v.vibrate(effect, attrs);
        } else {
            v.vibrate(effect);
        }
    }
}
