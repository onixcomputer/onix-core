package ch.onixresearch.rexbridge;

import android.app.Dialog;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Insets;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.text.InputType;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.List;

/**
 * Zero-dependency Material 3 Expressive Modal Bottom Sheet with Liquid Glass
 * window blur, 120Hz spring physics entry/press, and tactile haptics.
 */
public final class M3BottomSheet {
    private static final int SHEET_BLUR_RADIUS_PX = 56;
    private static final float SHEET_ENTRY_STIFFNESS = 340f;
    private static final float SHEET_ENTRY_DAMPING = 0.78f;

    private static final String[] SPAWN_HOSTS = new String[] {
            "britton-desktop", "aspen3", "aspen1", "britton-air", "instantfill-vm"
    };
    private static final String[] SPAWN_AGENTS = new String[] {
            "omp", "claude", "codex", "agy"
    };
    private static final String DEFAULT_CWD = "~/git/onix-core";

    public static final class ActionItem {
        public final String title;
        public final String subtitle; // nullable
        public final int iconRes;     // 0 if none
        public final int tintColorRes; // 0 for default m3_on_surface
        public final Runnable onClick;

        public ActionItem(String title, String subtitle, int iconRes, int tintColorRes, Runnable onClick) {
            this.title = title;
            this.subtitle = subtitle;
            this.iconRes = iconRes;
            this.tintColorRes = tintColorRes;
            this.onClick = onClick;
        }
    }

    public interface SpawnCallback {
        void onSpawn(String host, String agent, String cwd);
    }

    private M3BottomSheet() {}

    public static void showActions(Context ctx, String title, String subtitle, List<ActionItem> items) {
        if (ctx == null) return;

        final Dialog dialog = createBottomDialog(ctx, false);
        LinearLayout sheet = createSheetContainer(ctx, title, subtitle);

        ScrollView scroll = new ScrollView(ctx);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setOverScrollMode(View.OVER_SCROLL_IF_CONTENT_SCROLLS);

        LinearLayout list = new LinearLayout(ctx);
        list.setOrientation(LinearLayout.VERTICAL);

        if (items != null) {
            for (final ActionItem item : items) {
                if (item == null) continue;
                list.addView(buildActionRow(ctx, dialog, item));
            }
        }

        scroll.addView(list, new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT));

        LinearLayout.LayoutParams scrollLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
        scrollLp.topMargin = dp(ctx, 12);
        sheet.addView(scroll, scrollLp);

        presentSheet(ctx, dialog, sheet);
    }

    public static void showSpawnSheet(Context ctx, final SpawnCallback callback) {
        if (ctx == null) return;

        final Dialog dialog = createBottomDialog(ctx, true);
        LinearLayout sheet = createSheetContainer(
                ctx,
                "New Rex Session",
                "Launch an agent session on any fleet host");

        ScrollView scroll = new ScrollView(ctx);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setOverScrollMode(View.OVER_SCROLL_IF_CONTENT_SCROLLS);

        LinearLayout body = new LinearLayout(ctx);
        body.setOrientation(LinearLayout.VERTICAL);

        final int[] selectedHost = new int[] { 0 };
        final int[] selectedAgent = new int[] { 0 };

        // 1. Host capsule chip strip
        body.addView(buildSectionLabel(ctx, "HOST", dp(ctx, 14)));
        body.addView(buildChipStrip(ctx, SPAWN_HOSTS, selectedHost));

        // 2. Agent capsule chip strip
        body.addView(buildSectionLabel(ctx, "AGENT", dp(ctx, 16)));
        body.addView(buildChipStrip(ctx, SPAWN_AGENTS, selectedAgent));

        // 3. Working directory input pill
        body.addView(buildSectionLabel(ctx, "WORKING DIRECTORY", dp(ctx, 16)));
        final EditText cwdInput = new EditText(ctx);
        cwdInput.setBackgroundResource(R.drawable.bg_search_pill);
        cwdInput.setText(DEFAULT_CWD);
        cwdInput.setHint("Working directory (e.g. ~/git/onix-core)");
        cwdInput.setTextColor(ctx.getColor(R.color.m3_on_surface));
        cwdInput.setHintTextColor(ctx.getColor(R.color.m3_on_surface_variant));
        cwdInput.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14.5f);
        cwdInput.setTypeface(Typeface.MONOSPACE);
        cwdInput.setSingleLine(true);
        cwdInput.setInputType(InputType.TYPE_CLASS_TEXT
                | InputType.TYPE_TEXT_VARIATION_URI
                | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        cwdInput.setImeOptions(EditorInfo.IME_ACTION_DONE);
        cwdInput.setPadding(dp(ctx, 18), dp(ctx, 12), dp(ctx, 18), dp(ctx, 12));
        cwdInput.setMinimumHeight(dp(ctx, 48));
        if (cwdInput.getText() != null) {
            cwdInput.setSelection(cwdInput.getText().length());
        }
        LinearLayout.LayoutParams cwdLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
        body.addView(cwdInput, cwdLp);

        final Runnable submitAction = new Runnable() {
            @Override
            public void run() {
                Haptics.click(ctx);
                String host = SPAWN_HOSTS[selectedHost[0]];
                String agent = SPAWN_AGENTS[selectedAgent[0]];
                CharSequence raw = cwdInput.getText();
                String trimmed = raw != null ? raw.toString().trim() : "";
                String cwd = trimmed.isEmpty() ? "~" : trimmed;
                dialog.dismiss();
                if (callback != null) {
                    callback.onSpawn(host, agent, cwd);
                }
            }
        };

        cwdInput.setOnEditorActionListener(new TextView.OnEditorActionListener() {
            @Override
            public boolean onEditorAction(TextView v, int actionId, KeyEvent event) {
                if (actionId == EditorInfo.IME_ACTION_DONE
                        || (event != null && event.getKeyCode() == KeyEvent.KEYCODE_ENTER
                        && event.getAction() == KeyEvent.ACTION_UP)) {
                    submitAction.run();
                    return true;
                }
                return false;
            }
        });

        // 4. Full-width Material 3 primary pill button
        TextView spawnBtn = new TextView(ctx);
        spawnBtn.setText("Spawn Session");
        spawnBtn.setGravity(Gravity.CENTER);
        spawnBtn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f);
        spawnBtn.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        spawnBtn.setTextColor(ctx.getColor(R.color.m3_on_primary));
        spawnBtn.setBackground(createPrimaryPillDrawable(ctx));
        spawnBtn.setClickable(true);
        spawnBtn.setFocusable(true);
        SpringAnimator.attachPressSpring(spawnBtn, 0.95f);
        spawnBtn.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                submitAction.run();
            }
        });

        LinearLayout.LayoutParams btnLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(ctx, 50));
        btnLp.topMargin = dp(ctx, 20);
        body.addView(spawnBtn, btnLp);

        scroll.addView(body, new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT));

        sheet.addView(scroll, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT));

        presentSheet(ctx, dialog, sheet);
    }

    private static Dialog createBottomDialog(Context ctx, boolean withImeInput) {
        Dialog dialog = new Dialog(ctx, R.style.Theme_RexBridge_Dialog);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setCancelable(true);
        dialog.setCanceledOnTouchOutside(true);

        Window w = dialog.getWindow();
        if (w != null) {
            w.setGravity(Gravity.BOTTOM);
            w.setBackgroundDrawable(new ColorDrawable(0x00000000));
            w.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND);
            WindowManager.LayoutParams lp = w.getAttributes();
            lp.dimAmount = 0.48f;
            lp.width = WindowManager.LayoutParams.MATCH_PARENT;
            lp.height = WindowManager.LayoutParams.WRAP_CONTENT;
            lp.gravity = Gravity.BOTTOM;
            w.setAttributes(lp);
            LiquidGlass.applyWindowBlur(w, SHEET_BLUR_RADIUS_PX);
            if (withImeInput) {
                w.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_HIDDEN
                        | WindowManager.LayoutParams.SOFT_INPUT_ADJUST_PAN);
            } else {
                w.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_HIDDEN);
            }
        }
        return dialog;
    }

    private static LinearLayout createSheetContainer(Context ctx, String title, String subtitle) {
        LinearLayout sheet = new LinearLayout(ctx);
        sheet.setOrientation(LinearLayout.VERTICAL);
        sheet.setBackgroundResource(R.drawable.bg_m3_sheet);
        sheet.setElevation(dp(ctx, 12));

        final int padH = dp(ctx, 20);
        final int padTop = dp(ctx, 12);
        final int padBottom = dp(ctx, 18);
        sheet.setPadding(padH, padTop, padH, padBottom);

        sheet.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public WindowInsets onApplyWindowInsets(View v, WindowInsets insets) {
                int mask = WindowInsets.Type.navigationBars()
                        | WindowInsets.Type.ime()
                        | WindowInsets.Type.displayCutout();
                Insets bars = insets.getInsets(mask);
                v.setPadding(
                        padH + bars.left,
                        padTop,
                        padH + bars.right,
                        padBottom + bars.bottom);
                return insets;
            }
        });

        // Centered 36dp x 4dp rounded drag handle
        View handle = new View(ctx);
        GradientDrawable handleBg = new GradientDrawable();
        handleBg.setShape(GradientDrawable.RECTANGLE);
        handleBg.setCornerRadius(dp(ctx, 999));
        handleBg.setColor(ctx.getColor(R.color.m3_outline_variant));
        handle.setBackground(handleBg);
        LinearLayout.LayoutParams handleLp = new LinearLayout.LayoutParams(dp(ctx, 36), dp(ctx, 4));
        handleLp.gravity = Gravity.CENTER_HORIZONTAL;
        handleLp.bottomMargin = dp(ctx, 16);
        sheet.addView(handle, handleLp);

        // Title
        if (title != null && !title.trim().isEmpty()) {
            TextView titleView = new TextView(ctx);
            titleView.setText(title);
            titleView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f);
            titleView.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            titleView.setTextColor(ctx.getColor(R.color.m3_on_surface));
            titleView.setMaxLines(2);
            titleView.setEllipsize(TextUtils.TruncateAt.END);
            sheet.addView(titleView, new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT));
        }

        // Optional subtitle
        if (subtitle != null && !subtitle.trim().isEmpty()) {
            TextView subView = new TextView(ctx);
            subView.setText(subtitle);
            subView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
            subView.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
            subView.setTextColor(ctx.getColor(R.color.m3_on_surface_variant));
            subView.setMaxLines(2);
            subView.setEllipsize(TextUtils.TruncateAt.END);
            LinearLayout.LayoutParams subLp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT);
            subLp.topMargin = dp(ctx, 3);
            sheet.addView(subView, subLp);
        }

        return sheet;
    }

    private static View buildActionRow(final Context ctx, final Dialog dialog, final ActionItem item) {
        LinearLayout row = new LinearLayout(ctx);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(dp(ctx, 54));
        row.setBackgroundResource(R.drawable.bg_row_ripple);
        row.setPadding(dp(ctx, 8), dp(ctx, 8), dp(ctx, 8), dp(ctx, 8));
        row.setClickable(true);
        row.setFocusable(true);
        SpringAnimator.attachPressSpring(row, 0.96f);

        int resolvedTint = item.tintColorRes != 0
                ? ctx.getColor(item.tintColorRes)
                : ctx.getColor(R.color.m3_on_surface);

        if (item.iconRes != 0) {
            FrameLayout iconPill = new FrameLayout(ctx);
            iconPill.setBackgroundResource(R.drawable.bg_icon_circle);
            LinearLayout.LayoutParams pillLp = new LinearLayout.LayoutParams(dp(ctx, 38), dp(ctx, 38));
            pillLp.rightMargin = dp(ctx, 14);

            ImageView iv = new ImageView(ctx);
            iv.setImageResource(item.iconRes);
            iv.setScaleType(ImageView.ScaleType.FIT_CENTER);
            iv.setImageTintList(ColorStateList.valueOf(resolvedTint));
            FrameLayout.LayoutParams ivLp = new FrameLayout.LayoutParams(dp(ctx, 20), dp(ctx, 20));
            ivLp.gravity = Gravity.CENTER;
            iconPill.addView(iv, ivLp);

            row.addView(iconPill, pillLp);
        }

        LinearLayout textCol = new LinearLayout(ctx);
        textCol.setOrientation(LinearLayout.VERTICAL);

        TextView titleView = new TextView(ctx);
        titleView.setText(item.title != null ? item.title : "");
        titleView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f);
        titleView.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        titleView.setTextColor(resolvedTint);
        titleView.setMaxLines(1);
        titleView.setEllipsize(TextUtils.TruncateAt.END);
        textCol.addView(titleView, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT));

        if (item.subtitle != null && !item.subtitle.trim().isEmpty()) {
            TextView subView = new TextView(ctx);
            subView.setText(item.subtitle);
            subView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
            subView.setTypeface(Typeface.create("sans-serif", Typeface.NORMAL));
            subView.setTextColor(ctx.getColor(R.color.m3_on_surface_variant));
            subView.setMaxLines(2);
            subView.setEllipsize(TextUtils.TruncateAt.END);
            LinearLayout.LayoutParams subLp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT);
            subLp.topMargin = dp(ctx, 2);
            textCol.addView(subView, subLp);
        }

        LinearLayout.LayoutParams colLp = new LinearLayout.LayoutParams(
                0,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                1f);
        row.addView(textCol, colLp);

        row.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                Haptics.click(ctx);
                dialog.dismiss();
                if (item.onClick != null) {
                    item.onClick.run();
                }
            }
        });

        LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
        rowLp.bottomMargin = dp(ctx, 2);
        row.setLayoutParams(rowLp);
        return row;
    }

    private static TextView buildSectionLabel(Context ctx, String label, int topMarginPx) {
        TextView tv = new TextView(ctx);
        tv.setText(label);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
        tv.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        tv.setLetterSpacing(0.08f);
        tv.setTextColor(ctx.getColor(R.color.m3_on_surface_variant));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = topMarginPx;
        lp.bottomMargin = dp(ctx, 8);
        tv.setLayoutParams(lp);
        return tv;
    }

    private static HorizontalScrollView buildChipStrip(
            final Context ctx,
            final String[] options,
            final int[] selectedIndex) {
        HorizontalScrollView hsv = new HorizontalScrollView(ctx);
        hsv.setHorizontalScrollBarEnabled(false);
        hsv.setOverScrollMode(View.OVER_SCROLL_IF_CONTENT_SCROLLS);

        LinearLayout row = new LinearLayout(ctx);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);

        final TextView[] chips = new TextView[options.length];
        for (int i = 0; i < options.length; i++) {
            final int idx = i;
            TextView chip = new TextView(ctx);
            chip.setText(options[i]);
            chip.setGravity(Gravity.CENTER);
            chip.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f);
            chip.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
            chip.setPadding(dp(ctx, 16), 0, dp(ctx, 16), 0);
            chip.setSingleLine(true);
            chip.setClickable(true);
            chip.setFocusable(true);
            applyChipStyle(ctx, chip, i == selectedIndex[0]);
            SpringAnimator.attachPressSpring(chip, 0.93f);

            chip.setOnClickListener(new View.OnClickListener() {
                @Override
                public void onClick(View v) {
                    Haptics.click(ctx);
                    selectedIndex[0] = idx;
                    for (int j = 0; j < chips.length; j++) {
                        applyChipStyle(ctx, chips[j], j == idx);
                    }
                }
            });

            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    dp(ctx, 38));
            if (i < options.length - 1) {
                lp.rightMargin = dp(ctx, 8);
            }
            chips[i] = chip;
            row.addView(chip, lp);
        }

        hsv.addView(row, new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT));
        hsv.setLayoutParams(new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT));
        return hsv;
    }

    private static void applyChipStyle(Context ctx, TextView chip, boolean active) {
        if (active) {
            chip.setBackgroundResource(R.drawable.bg_m3_chip_active);
            chip.setTextColor(ctx.getColor(R.color.m3_on_primary_container));
        } else {
            chip.setBackgroundResource(R.drawable.bg_pill_filter);
            chip.setTextColor(ctx.getColor(R.color.m3_on_surface_variant));
        }
    }

    private static RippleDrawable createPrimaryPillDrawable(Context ctx) {
        GradientDrawable fill = new GradientDrawable();
        fill.setShape(GradientDrawable.RECTANGLE);
        fill.setCornerRadius(dp(ctx, 999));
        fill.setColor(ctx.getColor(R.color.m3_primary));
        return new RippleDrawable(
                ColorStateList.valueOf(ctx.getColor(R.color.ripple_light)),
                fill,
                null);
    }

    private static void presentSheet(Context ctx, Dialog dialog, View sheet) {
        dialog.setContentView(sheet);
        Window w = dialog.getWindow();
        if (w != null) {
            w.getDecorView().setPadding(0, 0, 0, 0);
            w.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            w.setGravity(Gravity.BOTTOM);
            WindowManager.LayoutParams lp = w.getAttributes();
            lp.dimAmount = 0.48f;
            w.setAttributes(lp);
            LiquidGlass.applyWindowBlur(w, SHEET_BLUR_RADIUS_PX);
        }

        sheet.setTranslationY(dp(ctx, 180));
        dialog.show();
        sheet.requestApplyInsets();
        SpringAnimator.animateTranslationY(
                sheet,
                0f,
                -dp(ctx, 260),
                SHEET_ENTRY_STIFFNESS,
                SHEET_ENTRY_DAMPING,
                null);
    }

    private static int dp(Context ctx, int value) {
        return Math.round(value * ctx.getResources().getDisplayMetrics().density);
    }
}
