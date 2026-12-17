package app.atalaya.tv.ui;

import android.content.Context;
import android.text.TextUtils;
import android.view.Gravity;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Atalaya capsule pills and action tiles for overlays, dialogs, and sky screens. */
public final class Pill {
    private Pill() {}

    public static Tile make(Context c, String label, Glyph.Kind glyph) {
        return make(c, label, glyph, false);
    }

    public static Tile make(Context c, String label, Glyph.Kind glyph, boolean compact) {
        Tile t = new Tile(c);
        t.focusStyle(Tile.FocusStyle.SOLID);
        t.setOrientation(LinearLayout.HORIZONTAL);
        t.setGravity(Gravity.CENTER_VERTICAL);
        t.radius(Ui.dp(c, 999));
        t.focusScale(1.07f);
        t.colors(Sky.PANEL_CARD, Sky.PANEL_INK, Sky.PANEL_MUTED);
        t.focusColors(Sky.PANEL_FOCUS_BG, Sky.PANEL_FOCUS_INK, Sky.PANEL_FOCUS_MUTED);
        t.border(0xFFFFFFFF, 0xFFFFFFFF);
        t.chosenColor(Sky.OK);

        int h = compact ? 11 : 24, v = compact ? 8 : 12, g0 = compact ? 9 : 18;
        t.cardPadding(Ui.dp(c, glyph == null ? h : g0), Ui.dp(c, v), Ui.dp(c, h), Ui.dp(c, v));

        if (glyph != null) {
            Glyph g = t.ink(new Glyph(c, glyph));
            int gs = compact ? 16 : 22;
            t.addView(g, new LinearLayout.LayoutParams(Ui.dp(c, gs), Ui.dp(c, gs)));
            t.setTag(app.atalaya.uikit.R.id.pill_icon, g);
        }
        TextView tv = t.ink(Ui.text(c, label, compact ? 14f : 18, Ui.bodySemi(c), Sky.PANEL_INK));
        tv.setSingleLine(true);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        if (glyph != null) lp.leftMargin = Ui.dp(c, compact ? 6 : 10);
        t.addView(tv, lp);
        t.setTag(app.atalaya.uikit.R.id.pill_label, tv);
        return t;
    }

    /** Capsule button drawn directly over SkyView (adapts to light/dark sky). */
    public static Tile makeOnSky(Context c, Sky sky, String label, Glyph.Kind glyph, boolean primary) {
        Tile t = make(c, label, glyph, false);
        if (primary) {
            t.colors(Sky.TOPIC_COMPUTERS, 0xFFFFFFFF, 0xD9FFFFFF);
        } else {
            t.colors(sky.cardStrong, sky.ink, sky.inkMuted);
        }
        t.focusColors(sky.solidFocusBg, sky.solidFocusInk, sky.solidFocusMuted);
        t.border(sky.focusBorder, sky.focusHalo);
        return t;
    }

    /** Vertical Atalaya ActionTile card (icon above label) for the Session options panel. */
    public static Tile actionTile(Context c, String label, Glyph.Kind glyph, int accentTint) {
        Tile t = new Tile(c);
        t.focusStyle(Tile.FocusStyle.SOLID);
        t.setOrientation(LinearLayout.VERTICAL);
        t.setGravity(Gravity.CENTER);
        t.radius(Ui.dp(c, 16));
        t.focusScale(1.06f);
        t.colors(Sky.PANEL_CARD, Sky.PANEL_INK, Sky.PANEL_MUTED);
        t.focusColors(Sky.PANEL_FOCUS_BG, Sky.PANEL_FOCUS_INK, Sky.PANEL_FOCUS_MUTED);
        if (accentTint != 0) t.tint(accentTint, 0.14f);
        t.border(0xFFFFFFFF, 0xFFFFFFFF);
        t.chosenColor(Sky.WARN);
        t.cardPadding(Ui.dp(c, 10), Ui.dp(c, 11), Ui.dp(c, 10), Ui.dp(c, 10));

        Glyph g = t.ink(new Glyph(c, glyph));
        t.addView(g, new LinearLayout.LayoutParams(Ui.dp(c, 24), Ui.dp(c, 24)));
        t.setTag(app.atalaya.uikit.R.id.pill_icon, g);

        TextView tv = t.ink(Ui.text(c, label, 14.5f, Ui.bodySemi(c), Sky.PANEL_INK));
        tv.setSingleLine(true);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        tv.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.topMargin = Ui.dp(c, 6);
        t.addView(tv, lp);
        t.setTag(app.atalaya.uikit.R.id.pill_label, tv);
        return t;
    }

    public static void setLabel(Tile t, String s) {
        Object o = t.getTag(app.atalaya.uikit.R.id.pill_label);
        if (o instanceof TextView) ((TextView) o).setText(s);
    }

    public static void setIcon(Tile t, Glyph.Kind k) {
        Object o = t.getTag(app.atalaya.uikit.R.id.pill_icon);
        if (o instanceof Glyph) ((Glyph) o).setKind(k);
    }

    public static LinearLayout.LayoutParams params(Context c) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.rightMargin = Ui.dp(c, 8);
        return lp;
    }

    public static LinearLayout.LayoutParams compactParams(Context c) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.rightMargin = Ui.dp(c, 4);
        return lp;
    }
}
