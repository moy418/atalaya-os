package app.atalaya.tv.ui;

import android.content.Context;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;

/** A 3×4 Atalaya card grid number pad for D-pad navigation: 1-9, then [left] 0 [right]. */
public final class NumPad extends LinearLayout {
    public interface Listener {
        void onDigit(char d);
        void onLeft();
        void onRight();
    }

    private Tile first;
    private final Tile[] leftCol = new Tile[4];
    private final Tile[] bottomRow = new Tile[3];
    private final Tile[] allKeys = new Tile[12];
    private final boolean[] isAction = new boolean[12];

    public NumPad(Context c, String left, Glyph.Kind leftGlyph, String right, Glyph.Kind rightGlyph, Listener l) {
        this(c, Sky.now(), left, leftGlyph, right, rightGlyph, l);
    }

    public NumPad(Context c, Sky sky, String left, Glyph.Kind leftGlyph, String right, Glyph.Kind rightGlyph, Listener l) {
        super(c);
        setOrientation(VERTICAL);
        setClipChildren(false);
        setClipToPadding(false);
        String keys = "123456789L0R";
        for (int r = 0; r < 4; r++) {
            LinearLayout row = new LinearLayout(c);
            row.setClipChildren(false);
            row.setClipToPadding(false);
            for (int k = 0; k < 3; k++) {
                int idx = r * 3 + k;
                char ch = keys.charAt(idx);
                boolean action = (ch == 'L' || ch == 'R');
                Tile t = key(c, sky, ch, left, leftGlyph, right, rightGlyph, action);
                t.setId(View.generateViewId());
                if (ch == 'L') t.onClick(l::onLeft);
                else if (ch == 'R') t.onClick(l::onRight);
                else t.onClick(() -> l.onDigit(ch));
                if (first == null) first = t;
                if (k == 0) leftCol[r] = t;
                if (r == 3) bottomRow[k] = t;
                allKeys[idx] = t;
                isAction[idx] = action;
                LayoutParams lp = new LayoutParams(Ui.dp(c, 104), Ui.dp(c, 66));
                lp.rightMargin = k < 2 ? Ui.dp(c, 4) : 0;
                lp.bottomMargin = r < 3 ? Ui.dp(c, 4) : 0;
                row.addView(t, lp);
            }
            addView(row);
        }
    }

    private static Tile key(Context c, Sky sky, char ch, String left, Glyph.Kind lg, String right, Glyph.Kind rg, boolean action) {
        Tile t = new Tile(c);
        t.focusStyle(Tile.FocusStyle.SOLID);
        t.setGravity(Gravity.CENTER);
        t.radius(Ui.dp(c, 16));
        t.focusScale(1.07f);
        t.colors(action ? sky.cardStrong : sky.card, sky.ink, sky.inkMuted);
        t.focusColors(sky.solidFocusBg, sky.solidFocusInk, sky.solidFocusMuted);
        t.border(sky.focusBorder, sky.focusHalo);
        t.cardPadding(Ui.dp(c, 4), Ui.dp(c, 4), Ui.dp(c, 4), Ui.dp(c, 4));

        Glyph.Kind g = ch == 'L' ? lg : ch == 'R' ? rg : null;
        String label = ch == 'L' ? left : ch == 'R' ? right : String.valueOf(ch);
        if (g != null) {
            Glyph gv = t.ink(new Glyph(c, g));
            t.addView(gv, new LayoutParams(Ui.dp(c, 22), Ui.dp(c, 22)));
            t.setContentDescription(label);
        } else if ((ch >= '0' && ch <= '9') || ".".equals(label)) {
            TextView tv = t.ink(Ui.bigNumber(c, label, 30, sky.ink));
            tv.setGravity(Gravity.CENTER);
            t.addView(tv);
        } else {
            TextView tv = t.ink(Ui.text(c, label, 16, Ui.bodySemi(c), sky.ink));
            tv.setSingleLine(true);
            tv.setGravity(Gravity.CENTER);
            t.addView(tv);
        }
        return t;
    }

    public void applySky(Sky sky) {
        for (int i = 0; i < allKeys.length; i++) {
            Tile t = allKeys[i];
            t.colors(isAction[i] ? sky.cardStrong : sky.card, sky.ink, sky.inkMuted);
            t.focusColors(sky.solidFocusBg, sky.solidFocusInk, sky.solidFocusMuted);
            t.border(sky.focusBorder, sky.focusHalo);
        }
    }

    public Tile firstKey() { return first; }
    public Tile[] leftColumnKeys() { return leftCol; }
    public Tile[] bottomRowKeys() { return bottomRow; }
}
