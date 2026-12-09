package ch.onixresearch.rexbridge;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.os.SystemClock;
import android.util.AttributeSet;
import android.view.Choreographer;
import android.view.View;

/**
 * 18-bar Material You / Apple-style live voice waveform visualizer.
 *
 * Smoothly interpolates at display refresh rate (60/120Hz via Choreographer) toward live
 * SpeechRecognizer RMS dB amplitude (-2..10 dB) with center-weighted organic wave modulation
 * and a gentle idle breath animation when quiet.
 */
public final class VoiceWaveformView extends View {
    private static final int BAR_COUNT = 18;
    private static final float MIN_RMS_DB = -2.0f;
    private static final float MAX_RMS_DB = 10.0f;
    private static final float MIN_BAR_FRACTION = 0.14f;
    private static final long AMPLITUDE_DECAY_DELAY_MS = 380L;

    private final Paint barPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final float[] barWeights = new float[BAR_COUNT];
    private final float[] barPhases = new float[BAR_COUNT];
    private final float[] barHeights = new float[BAR_COUNT];

    private int baseColor;
    private float targetAmplitude = 0f;
    private float smoothedAmplitude = 0f;
    private float animPhase = 0f;
    private long lastFrameNanos = 0L;
    private long lastAmplitudeMs = 0L;
    private boolean active = false;
    private boolean frameScheduled = false;

    private final Choreographer.FrameCallback frameCallback = new Choreographer.FrameCallback() {
        @Override
        public void doFrame(long frameTimeNanos) {
            frameScheduled = false;
            if (!active || !isAttachedToWindow() || getVisibility() != VISIBLE) {
                lastFrameNanos = 0L;
                return;
            }

            float dt;
            if (lastFrameNanos == 0L) {
                dt = 0.016f;
            } else {
                dt = (frameTimeNanos - lastFrameNanos) / 1_000_000_000.0f;
                if (dt < 0.004f) dt = 0.004f;
                else if (dt > 0.05f) dt = 0.05f;
            }
            lastFrameNanos = frameTimeNanos;

            long nowMs = SystemClock.uptimeMillis();
            if (nowMs - lastAmplitudeMs > AMPLITUDE_DECAY_DELAY_MS) {
                targetAmplitude = Math.max(0f, targetAmplitude - dt * 2.4f);
            }

            float ampRate = (targetAmplitude > smoothedAmplitude) ? 20.0f : 9.5f;
            smoothedAmplitude += (targetAmplitude - smoothedAmplitude) * Math.min(1.0f, ampRate * dt);
            animPhase += dt * (3.2f + smoothedAmplitude * 5.2f);

            for (int i = 0; i < BAR_COUNT; i++) {
                float p = barPhases[i];
                float idleWave = 0.5f + 0.5f * (float) Math.sin(animPhase * 0.65f + p);
                float activeWave = 0.5f + 0.5f * (float) Math.sin(animPhase * 1.85f + p * 1.7f);
                float harmonic = 0.5f + 0.5f * (float) Math.cos(animPhase * 1.15f - p * 1.3f);

                float idleLevel = MIN_BAR_FRACTION + 0.12f * idleWave * barWeights[i];
                float speechBoost = smoothedAmplitude * barWeights[i] * (0.58f + 0.28f * activeWave + 0.14f * harmonic);
                float desired = idleLevel + speechBoost;
                if (desired < MIN_BAR_FRACTION) desired = MIN_BAR_FRACTION;
                else if (desired > 1.0f) desired = 1.0f;

                float rate = (desired > barHeights[i]) ? 24.0f : 12.0f;
                barHeights[i] += (desired - barHeights[i]) * Math.min(1.0f, rate * dt);
            }

            invalidate();
            scheduleNextFrame();
        }
    };

    public VoiceWaveformView(Context context) {
        super(context);
        init(context);
    }

    public VoiceWaveformView(Context context, AttributeSet attrs) {
        super(context, attrs);
        init(context);
    }

    public VoiceWaveformView(Context context, AttributeSet attrs, int defStyleAttr) {
        super(context, attrs, defStyleAttr);
        init(context);
    }

    private void init(Context context) {
        baseColor = context.getColor(R.color.m3_primary);
        barPaint.setStyle(Paint.Style.FILL);
        barPaint.setColor(baseColor);

        float center = (BAR_COUNT - 1) * 0.5f;
        for (int i = 0; i < BAR_COUNT; i++) {
            float dist = (i - center) / Math.max(1f, center); // -1..1
            // Smooth raised-cosine + Gaussian taper: center bars fullest, edge bars elegant
            float weight = 0.34f + 0.66f * (float) Math.exp(-2.15 * dist * dist);
            barWeights[i] = weight;
            barPhases[i] = i * 0.58f + (i % 3) * 0.37f;
            barHeights[i] = MIN_BAR_FRACTION;
        }
    }

    /**
     * Feed live microphone RMS amplitude in dB (SpeechRecognizer.onRmsChanged typically -2..10 dB).
     */
    public void setAmplitude(float rmsDb) {
        float norm = (rmsDb - MIN_RMS_DB) / (MAX_RMS_DB - MIN_RMS_DB);
        if (norm < 0f) norm = 0f;
        else if (norm > 1f) norm = 1f;
        // Gentle perceptual curve so conversational speech feels responsive and organic
        targetAmplitude = (float) Math.pow(norm, 0.82);
        lastAmplitudeMs = SystemClock.uptimeMillis();
        if (!active && getVisibility() == VISIBLE && isAttachedToWindow()) {
            setActive(true);
        }
    }

    /**
     * Explicitly enable/disable the 60/120Hz Choreographer animation loop.
     */
    public void setActive(boolean running) {
        if (this.active == running) return;
        this.active = running;
        if (running) {
            lastFrameNanos = 0L;
            if (isAttachedToWindow() && getVisibility() == VISIBLE) {
                scheduleNextFrame();
            }
        } else {
            cancelFrame();
            targetAmplitude = 0f;
            smoothedAmplitude = 0f;
            for (int i = 0; i < BAR_COUNT; i++) {
                barHeights[i] = MIN_BAR_FRACTION;
            }
            invalidate();
        }
    }

    private void scheduleNextFrame() {
        if (frameScheduled) return;
        frameScheduled = true;
        Choreographer.getInstance().postFrameCallback(frameCallback);
    }

    private void cancelFrame() {
        if (!frameScheduled) return;
        frameScheduled = false;
        Choreographer.getInstance().removeFrameCallback(frameCallback);
        lastFrameNanos = 0L;
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        if (active && getVisibility() == VISIBLE) {
            scheduleNextFrame();
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        cancelFrame();
        super.onDetachedFromWindow();
    }

    @Override
    protected void onVisibilityChanged(View changedView, int visibility) {
        super.onVisibilityChanged(changedView, visibility);
        if (visibility == VISIBLE && active && isAttachedToWindow()) {
            scheduleNextFrame();
        } else if (visibility != VISIBLE) {
            cancelFrame();
        }
    }

    @Override
    protected void onDraw(Canvas canvas) {
        int padL = getPaddingLeft();
        int padR = getPaddingRight();
        int padT = getPaddingTop();
        int padB = getPaddingBottom();

        int availW = getWidth() - padL - padR;
        int availH = getHeight() - padT - padB;
        if (availW <= 0 || availH <= 0) return;

        float slotW = availW / (float) BAR_COUNT;
        float barW = Math.max(2f, slotW * 0.54f);
        float radius = barW * 0.5f;
        float centerY = padT + availH * 0.5f;
        float minH = Math.max(barW, availH * MIN_BAR_FRACTION);

        int baseRgb = baseColor & 0x00FFFFFF;
        for (int i = 0; i < BAR_COUNT; i++) {
            float frac = barHeights[i];
            float h = Math.max(minH, availH * frac);
            float cx = padL + slotW * (i + 0.5f);
            float left = cx - radius;
            float right = cx + radius;
            float top = centerY - h * 0.5f;
            float bottom = centerY + h * 0.5f;

            // Subtle Apple-style luminance lift as bars rise
            int alpha = Math.min(255, Math.round(150f + 105f * frac));
            barPaint.setColor((alpha << 24) | baseRgb);
            canvas.drawRoundRect(left, top, right, bottom, radius, radius, barPaint);
        }
    }
}
