package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Shared dark TV visual language matching YouTubeActivity (dark cards, white focus border, focus zoom). */
public final class TvStyle {
    public static final int BG = Color.rgb(15, 15, 18);
    public static final int CARD = Color.rgb(27, 27, 33);
    public static final int CARD_ON = Color.rgb(48, 48, 58);
    public static final int CARD_SUB = Color.rgb(34, 34, 42);
    public static final int TEXT = Color.WHITE;
    public static final int TEXT_MUTED = Color.rgb(170, 170, 180);
    public static final int TEXT_DIM = Color.rgb(120, 120, 132);

    public static final int ACCENT_CASA = Color.rgb(77, 115, 217);
    public static final int ACCENT_YT = Color.rgb(214, 32, 32);
    public static final int ACCENT_CAM = Color.rgb(63, 163, 122);
    public static final int ACCENT_PC = Color.rgb(77, 115, 217);
    public static final int ACCENT_VPN = Color.rgb(142, 99, 214);

    public static final int OK = Color.rgb(76, 195, 138);
    public static final int WARN = Color.rgb(242, 178, 76);
    public static final int BAD = Color.rgb(255, 107, 112);

    private static final int[] AVATAR_COLORS = {
            Color.rgb(214, 72, 72), Color.rgb(77, 134, 224), Color.rgb(63, 173, 130),
            Color.rgb(154, 108, 224), Color.rgb(224, 146, 62), Color.rgb(68, 168, 198),
            Color.rgb(206, 88, 146), Color.rgb(112, 168, 82)
    };

    private TvStyle() {}

    /** Fondo atmosférico nocturno para que las capas translúcidas de Liquid Glass tengan profundidad. */
    public static GradientDrawable liquidCanvas() {
        return new GradientDrawable(GradientDrawable.Orientation.TL_BR, new int[]{
                Color.rgb(10, 14, 26), Color.rgb(17, 23, 40), Color.rgb(11, 13, 22)
        });
    }

    /** Cápsula flotante de vidrio esmerilado (dock superior de navegación). */
    public static GradientDrawable glassDock(Context c, float radiusDp) {
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{
                Color.argb(30, 255, 255, 255), Color.argb(14, 255, 255, 255)
        });
        g.setCornerRadius(Ui.dp(c, radiusDp));
        g.setStroke(Math.max(1, Ui.dp(c, 1f)), Color.argb(48, 255, 255, 255));
        return g;
    }

    /** Píldora Liquid Glass para pestañas y botones flotantes. */
    public static GradientDrawable glassCapsule(Context c, boolean active, boolean focused, int accentColor) {
        int top, bot, stroke;
        float strokeDp;
        if (active) {
            int r = Color.red(accentColor), gr = Color.green(accentColor), b = Color.blue(accentColor);
            top = Color.argb(focused ? 240 : 205, Math.min(255, r + 24), Math.min(255, gr + 24), Math.min(255, b + 24));
            bot = Color.argb(focused ? 220 : 175, r, gr, b);
            stroke = focused ? Color.argb(245, 255, 255, 255) : Color.argb(95, 255, 255, 255);
            strokeDp = focused ? 2.2f : 1f;
        } else if (focused) {
            top = Color.argb(68, 255, 255, 255);
            bot = Color.argb(34, 255, 255, 255);
            stroke = Color.argb(235, 255, 255, 255);
            strokeDp = 2.2f;
        } else {
            top = Color.argb(18, 255, 255, 255);
            bot = Color.argb(8, 255, 255, 255);
            stroke = Color.argb(34, 255, 255, 255);
            strokeDp = 1f;
        }
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{top, bot});
        g.setCornerRadius(Ui.dp(c, 999));
        g.setStroke(Math.max(1, Ui.dp(c, strokeDp)), stroke);
        return g;
    }

    /** Tarjeta Liquid Glass con brillo especular superior y borde luminoso al enfocar. */
    public static GradientDrawable glassCard(Context c, boolean focused, float radiusDp) {
        int top = focused ? Color.argb(66, 255, 255, 255) : Color.argb(28, 255, 255, 255);
        int bot = focused ? Color.argb(28, 255, 255, 255) : Color.argb(11, 255, 255, 255);
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{top, bot});
        g.setCornerRadius(Ui.dp(c, radiusDp));
        g.setStroke(Math.max(1, Ui.dp(c, focused ? 2.4f : 1f)),
                focused ? Color.argb(235, 255, 255, 255) : Color.argb(42, 255, 255, 255));
        return g;
    }

    /** Panel modal Liquid Glass oscuro para diálogos, Info y controles sobre video. */
    public static GradientDrawable glassPanel(Context c, float radiusDp) {
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{
                Color.argb(238, 28, 34, 52), Color.argb(244, 15, 18, 28)
        });
        g.setCornerRadius(Ui.dp(c, radiusDp));
        g.setStroke(Math.max(1, Ui.dp(c, 1.2f)), Color.argb(68, 255, 255, 255));
        return g;
    }

    /** Avatar circular con inicial del canal en color consistente. */
    public static TextView avatarBadge(Context c, String channel, int sizeDp) {
        String s = channel == null ? "" : channel.trim();
        String letter = s.isEmpty() ? "?" : s.substring(0, 1).toUpperCase(java.util.Locale.ROOT);
        int color = AVATAR_COLORS[Math.abs(s.hashCode()) % AVATAR_COLORS.length];
        TextView tv = Ui.text(c, letter, sizeDp * 0.52f, Ui.bodyBold(c), Color.WHITE);
        tv.setGravity(Gravity.CENTER);
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.OVAL);
        g.setColor(color);
        g.setStroke(Math.max(1, Ui.dp(c, 1f)), Color.argb(90, 255, 255, 255));
        tv.setBackground(g);
        int px = Ui.dp(c, sizeDp);
        tv.setLayoutParams(new LinearLayout.LayoutParams(px, px));
        return tv;
    }

    public static GradientDrawable rounded(Context c, int fill, int strokeColor, float strokeDp, float radiusDp) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(fill);
        g.setCornerRadius(Ui.dp(c, radiusDp));
        if (strokeColor != 0 && strokeDp > 0f) {
            g.setStroke(Math.max(1, Ui.dp(c, strokeDp)), strokeColor);
        }
        return g;
    }

    public static void attachCardFocus(View v, int normalFill, int focusFill, float radiusDp, float scale) {
        attachCardFocus(v, normalFill, focusFill, radiusDp, scale, null);
    }

    public static void attachCardFocus(View v, int normalFill, int focusFill, float radiusDp, float scale,
                                       FocusCallback callback) {
        Context c = v.getContext();
        v.setFocusable(true);
        v.setClickable(true);
        v.setBackground(rounded(c, normalFill, 0, 0, radiusDp));
        v.setOnFocusChangeListener((view, has) -> {
            view.setBackground(rounded(c, has ? focusFill : normalFill, has ? Color.WHITE : 0, 3f, radiusDp));
            view.animate().scaleX(has ? scale : 1f).scaleY(has ? scale : 1f).setDuration(120).start();
            view.setElevation(has ? Ui.dp(c, 8) : 0);
            if (view.getParent() instanceof View) {
                ((View) view.getParent()).setTranslationZ(has ? Ui.dp(c, 10) : 0);
            }
            if (callback != null) callback.onFocusChanged(view, has);
        });
    }

    public interface FocusCallback {
        void onFocusChanged(View v, boolean hasFocus);
    }

    public static View dot(Context c, int color, int sizeDp) {
        View d = new View(c);
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.OVAL);
        g.setColor(color);
        d.setBackground(g);
        int px = Ui.dp(c, sizeDp);
        d.setLayoutParams(new LinearLayout.LayoutParams(px, px));
        return d;
    }

    public static LinearLayout cardHeader(Context c, String title, Glyph.Kind icon, int topicColor, String trailing) {
        LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        if (icon != null) {
            row.addView(Ui.iconTile(c, icon, topicColor, 22));
        }
        TextView tv = Ui.text(c, title.toUpperCase(java.util.Locale.ROOT), 12f, Ui.bodyBold(c), TEXT_MUTED);
        tv.setLetterSpacing(0.08f);
        tv.setSingleLine(true);
        tv.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams tl = new LinearLayout.LayoutParams(0, -2, 1f);
        if (icon != null) tl.leftMargin = Ui.dp(c, 9);
        row.addView(tv, tl);
        if (trailing != null) {
            TextView tr = Ui.text(c, trailing, 12.5f, Ui.bodyMedium(c), TEXT_DIM);
            tr.setSingleLine(true);
            tr.setEllipsize(TextUtils.TruncateAt.END);
            LinearLayout.LayoutParams trl = new LinearLayout.LayoutParams(-2, -2);
            trl.leftMargin = Ui.dp(c, 8);
            row.addView(tr, trl);
        }
        return row;
    }
}
