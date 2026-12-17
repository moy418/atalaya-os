package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Fonts and Atalaya-styled view helpers. Sizes target Android TV's 960×540 dp canvas. */
public final class Ui {
    private Ui() {}

    private static Typeface display, heading, displayMedium, body, bodyMedium, bodySemi, bodyBold;

    private static Typeface load(Context c, String name) {
        try {
            return Typeface.createFromAsset(c.getAssets(), "fonts/" + name);
        } catch (Exception e) {
            return Typeface.DEFAULT;
        }
    }

    /** Bricolage Grotesque ExtraBold */
    public static Typeface display(Context c) { if (display == null) display = load(c, "bricolage_grotesque_800.ttf"); return display; }
    /** Bricolage Grotesque Bold */
    public static Typeface heading(Context c) { if (heading == null) heading = load(c, "bricolage_grotesque_700.ttf"); return heading; }
    /** Bricolage Grotesque Medium */
    public static Typeface displayMedium(Context c) { if (displayMedium == null) displayMedium = load(c, "bricolage_grotesque_500.ttf"); return displayMedium; }
    /** Inter Tight Regular */
    public static Typeface body(Context c) { if (body == null) body = load(c, "inter_tight_400.ttf"); return body; }
    /** Inter Tight Medium */
    public static Typeface bodyMedium(Context c) { if (bodyMedium == null) bodyMedium = load(c, "inter_tight_500.ttf"); return bodyMedium; }
    /** Inter Tight SemiBold */
    public static Typeface bodySemi(Context c) { if (bodySemi == null) bodySemi = load(c, "inter_tight_600.ttf"); return bodySemi; }
    /** Inter Tight Bold */
    public static Typeface bodyBold(Context c) { if (bodyBold == null) bodyBold = load(c, "inter_tight_700.ttf"); return bodyBold; }

    public static int dp(Context c, float v) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, c.getResources().getDisplayMetrics()));
    }

    public static TextView text(Context c, CharSequence s, float sp, Typeface tf, int color) {
        TextView t = new TextView(c);
        t.setText(s);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        t.setTypeface(tf);
        t.setTextColor(color);
        t.setIncludeFontPadding(false);
        t.setGravity(Gravity.START);
        return t;
    }

    public static TextView display(Context c, CharSequence s, float sp, int color) {
        TextView t = text(c, s, sp, display(c), color);
        t.setLetterSpacing(-0.02f);
        t.setLineSpacing(0, 0.95f);
        return t;
    }

    public static TextView heading(Context c, CharSequence s, float sp, int color) {
        TextView t = text(c, s, sp, heading(c), color);
        t.setLetterSpacing(-0.01f);
        return t;
    }

    public static TextView body(Context c, CharSequence s, float sp, int color) {
        TextView t = text(c, s, sp, body(c), color);
        t.setLineSpacing(0, 1.12f);
        return t;
    }

    /** Condensed Bricolage Grotesque title matching Atalaya's .fontWidth(.condensed) look. */
    public static TextView condensedTitle(Context c, CharSequence s, float sp, int color) {
        TextView t = text(c, s, sp, heading(c), color);
        t.setTextScaleX(0.93f);
        t.setLetterSpacing(-0.02f);
        t.setLineSpacing(0, 0.98f);
        return t;
    }

    /** Compressed tabular Bricolage Grotesque number matching Atalaya's BigNumber. */
    public static TextView bigNumber(Context c, CharSequence s, float sp, int color) {
        TextView t = text(c, s, sp, displayMedium(c), color);
        t.setTextScaleX(0.88f);
        t.setLetterSpacing(-0.02f);
        t.setFontFeatureSettings("tnum");
        return t;
    }

    /** Rounded square icon tile with top-light / bottom-shade gradient and white glyph, like Atalaya's IconTile. */
    public static FrameLayout iconTile(Context c, Glyph.Kind kind, int topicColor, int sizeDp) {
        int px = dp(c, sizeDp);
        FrameLayout box = new FrameLayout(c);
        box.setLayoutParams(new LinearLayout.LayoutParams(px, px));
        GradientDrawable bg = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{
                Sky.mix(topicColor, 0xFFFFFFFF, 0.16f),
                Sky.mix(topicColor, 0xFF000000, 0.10f)
        });
        bg.setCornerRadius(dp(c, sizeDp * 0.28f));
        box.setBackground(bg);

        Glyph g = new Glyph(c, kind);
        g.setColor(0xFFFFFFFF);
        int gp = dp(c, sizeDp * 0.56f);
        box.addView(g, new FrameLayout.LayoutParams(gp, gp, Gravity.CENTER));
        return box;
    }

    /** Small uppercase header with a topic icon tile and optional trailing label, matching Atalaya's Eyebrow. */
    public static LinearLayout eyebrow(Context c, String label, Glyph.Kind icon, int topicColor, int textColor, String trailing) {
        LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        if (icon != null) {
            row.addView(iconTile(c, icon, topicColor, 20));
        }
        TextView tv = text(c, label.toUpperCase(java.util.Locale.ROOT), 12, bodyBold(c), textColor);
        tv.setLetterSpacing(0.08f);
        tv.setSingleLine(true);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams ll = (trailing != null && !trailing.isEmpty())
                ? new LinearLayout.LayoutParams(0, -2, 1)
                : new LinearLayout.LayoutParams(-2, -2);
        if (icon != null) ll.leftMargin = dp(c, 8);
        row.addView(tv, ll);
        if (trailing != null && !trailing.isEmpty()) {
            TextView tr = text(c, trailing, 13, bodyMedium(c), textColor);
            tr.setSingleLine(true);
            LinearLayout.LayoutParams tl = new LinearLayout.LayoutParams(-2, -2);
            tl.leftMargin = dp(c, 8);
            row.addView(tr, tl);
        }
        return row;
    }

    /** Capsule status chip matching Atalaya's StatusChip ("EN LÍNEA", "EMPAREJADA", "LINUX", etc.). */
    public static LinearLayout statusChip(Context c, String text, int bgColor, int textColor, int dotColorOrZero, Glyph.Kind iconOrNull) {
        LinearLayout chip = new LinearLayout(c);
        chip.setOrientation(LinearLayout.HORIZONTAL);
        chip.setGravity(Gravity.CENTER_VERTICAL);
        chip.setPadding(dp(c, 9), dp(c, 4), dp(c, 9), dp(c, 4));
        chip.setBackground(flatCardBg(c, bgColor, 999));

        if (dotColorOrZero != 0) {
            View dot = new View(c);
            GradientDrawable db = new GradientDrawable();
            db.setShape(GradientDrawable.OVAL);
            db.setColor(dotColorOrZero);
            dot.setBackground(db);
            LinearLayout.LayoutParams dl = new LinearLayout.LayoutParams(dp(c, 6), dp(c, 6));
            dl.rightMargin = dp(c, 5);
            chip.addView(dot, dl);
        } else if (iconOrNull != null) {
            Glyph g = new Glyph(c, iconOrNull);
            g.setColor(textColor);
            LinearLayout.LayoutParams gl = new LinearLayout.LayoutParams(dp(c, 12), dp(c, 12));
            gl.rightMargin = dp(c, 5);
            chip.addView(g, gl);
        }

        TextView tv = text(c, text.toUpperCase(java.util.Locale.ROOT), 11.5f, bodyBold(c), textColor);
        tv.setLetterSpacing(0.04f);
        tv.setSingleLine(true);
        chip.addView(tv);
        return chip;
    }

    /** Flat solid/translucent card background with no blur. */
    public static GradientDrawable flatCardBg(Context c, int bgColor, float radiusDp) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(bgColor);
        g.setCornerRadius(dp(c, radiusDp));
        return g;
    }

    /** Flat tinted card background blending a topic/status tint over the base card color. */
    public static GradientDrawable flatCardBg(Context c, int bgColor, int tintColor, float tintAlpha, float radiusDp) {
        return flatCardBg(c, Sky.mix(bgColor, tintColor, tintAlpha), radiusDp);
    }
}
