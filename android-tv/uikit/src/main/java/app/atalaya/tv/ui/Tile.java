package app.atalaya.tv.ui;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.KeyEvent;
import android.view.View;
import android.view.animation.DecelerateInterpolator;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.List;

/**
 * A focusable Atalaya surface for the 10-foot UI.
 * Supports two focus styles:
 * - CARD: flat tinted card that scales smoothly, brightens slightly, and draws a crisp border + outer halo inside haloPad.
 * - SOLID: pill/key tile that inverts to high-contrast focusSurface/focusInk with an outer luminous halo.
 */
public class Tile extends LinearLayout {
    public enum FocusStyle { CARD, SOLID }

    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint ring = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint halo = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF rect = new RectF();
    private final RectF haloRect = new RectF();
    private final List<View> inked = new ArrayList<>();
    private final List<View> muted = new ArrayList<>();

    private FocusStyle style = FocusStyle.SOLID;
    private int surface = Sky.PANEL_CARD, ink = Sky.PANEL_INK, mutedInk = Sky.PANEL_MUTED;
    private int focusSurface = Sky.PANEL_FOCUS_BG, focusInk = Sky.PANEL_FOCUS_INK, focusMuted = Sky.PANEL_FOCUS_MUTED;
    private int tintColor = 0;
    private float tintAlpha = 0f;
    private int focusBorder = 0xFFFFFFFF;
    private int focusHalo = 0xFFFFFFFF;
    private int chosenColor = Sky.OK;

    private float radius;
    private float focusScale = 1.07f;
    private float focusAnim = 0f;
    private ValueAnimator animator;
    private int haloPad;
    private int padL, padT, padR, padB;
    private boolean hasUserPad;
    private boolean selected;
    private boolean dimmed;
    private Runnable onClick, onLongClick, onFocus;
    private boolean longFired;
    private final Runnable longPress = () -> {
        longFired = true;
        if (onLongClick != null) onLongClick.run();
    };

    public Tile(Context c) {
        super(c);
        setFocusable(true);
        setClickable(true);
        setWillNotDraw(false);
        radius = Ui.dp(c, 18);
        haloPad = Ui.dp(c, 4);
        ring.setStyle(Paint.Style.STROKE);
        ring.setStrokeWidth(Ui.dp(c, 2.5f));
        halo.setStyle(Paint.Style.FILL);

        setOnFocusChangeListener((v, has) -> {
            animate().scaleX(has ? focusScale : 1f)
                    .scaleY(has ? focusScale : 1f)
                    .translationZ(has ? Ui.dp(c, 16) : 0)
                    .setDuration(180)
                    .setInterpolator(new DecelerateInterpolator(2.2f))
                    .start();
            animateFocusValue(has ? 1f : 0f);
            applyColors();
            applyChildDim(has);
            if (has && onFocus != null) onFocus.run();
        });
        setOnClickListener(v -> { if (onClick != null) onClick.run(); });
    }

    private void animateFocusValue(float target) {
        if (animator != null) animator.cancel();
        animator = ValueAnimator.ofFloat(focusAnim, target);
        animator.setDuration(180);
        animator.setInterpolator(new DecelerateInterpolator(2.2f));
        animator.addUpdateListener(a -> {
            focusAnim = (float) a.getAnimatedValue();
            invalidate();
        });
        animator.start();
    }

    public Tile focusStyle(FocusStyle s) {
        style = s;
        haloPad = Ui.dp(getContext(), s == FocusStyle.CARD ? 5 : 4);
        if (hasUserPad) applyPadding();
        invalidate();
        return this;
    }

    public int haloPad() { return haloPad; }

    public Tile cardPadding(int l, int t, int r, int b) {
        padL = l; padT = t; padR = r; padB = b;
        hasUserPad = true;
        applyPadding();
        return this;
    }

    private void applyPadding() {
        setPadding(padL + haloPad, padT + haloPad, padR + haloPad, padB + haloPad);
    }

    public Tile colors(int surface, int ink, int mutedInk) {
        this.surface = surface;
        this.ink = ink;
        this.mutedInk = mutedInk;
        applyColors();
        return this;
    }

    public Tile focusColors(int surface, int ink, int mutedInk) {
        focusSurface = surface;
        focusInk = ink;
        focusMuted = mutedInk;
        applyColors();
        return this;
    }

    public Tile tint(int color, float alpha) {
        this.tintColor = color;
        this.tintAlpha = alpha;
        invalidate();
        return this;
    }

    public Tile border(int borderColor, int haloColor) {
        this.focusBorder = borderColor;
        this.focusHalo = haloColor;
        invalidate();
        return this;
    }

    public Tile chosenColor(int color) {
        this.chosenColor = color;
        invalidate();
        return this;
    }

    public Tile radius(float px) { radius = px; invalidate(); return this; }
    public Tile focusScale(float s) { focusScale = s; return this; }
    public Tile onClick(Runnable r) { onClick = r; return this; }
    public Tile onLongClick(Runnable r) { onLongClick = r; return this; }
    public Tile onFocus(Runnable r) { onFocus = r; return this; }

    /** A thin indicator outline when not focused, for active toggles/modes. */
    public void setChosen(boolean b) { selected = b; invalidate(); }

    /** Slightly dims card content when unavailable, while keeping focus border and halo at full crispness. */
    public Tile dimmed(boolean d) {
        dimmed = d;
        applyChildDim(isFocused());
        return this;
    }

    private void applyChildDim(boolean focused) {
        float a = !dimmed ? 1f : (focused ? 0.96f : 0.62f);
        for (int i = 0; i < getChildCount(); i++) {
            getChildAt(i).setAlpha(a);
        }
    }

    @Override public void addView(View child, int index, android.view.ViewGroup.LayoutParams params) {
        super.addView(child, index, params);
        if (dimmed) child.setAlpha(isFocused() ? 0.96f : 0.62f);
    }

    public <T extends View> T ink(T v) { inked.add(v); applyColors(); return v; }
    public <T extends View> T muted(T v) { muted.add(v); applyColors(); return v; }

    private void applyColors() {
        boolean f = isFocused();
        int i = f ? focusInk : ink, m = f ? focusMuted : mutedInk;
        for (View v : inked) tintView(v, i);
        for (View v : muted) tintView(v, m);
        invalidate();
    }

    private static void tintView(View v, int color) {
        if (v instanceof TextView) ((TextView) v).setTextColor(color);
        else if (v instanceof Glyph) ((Glyph) v).setColor(color);
        else if (v instanceof Dot) ((Dot) v).setInk(color);
    }

    @Override protected void onDraw(Canvas c) {
        int w = getWidth(), h = getHeight();
        if (w <= 0 || h <= 0) return;

        float inset = haloPad;
        rect.set(inset, inset, w - inset, h - inset);

        // Outer luminous halo drawn strictly inside haloPad so hardware clipping never cuts it off.
        if (focusAnim > 0.01f && focusHalo != 0) {
            float e1 = inset * focusAnim;
            haloRect.set(rect.left - e1, rect.top - e1, rect.right + e1, rect.bottom + e1);
            halo.setColor(Sky.alpha(focusHalo, 0.20f * focusAnim));
            c.drawRoundRect(haloRect, radius + e1, radius + e1, halo);

            float e2 = inset * 0.55f * focusAnim;
            haloRect.set(rect.left - e2, rect.top - e2, rect.right + e2, rect.bottom + e2);
            halo.setColor(Sky.alpha(focusHalo, 0.36f * focusAnim));
            c.drawRoundRect(haloRect, radius + e2, radius + e2, halo);
        }

        int base = tintAlpha > 0f ? Sky.mix(surface, tintColor, tintAlpha) : surface;
        int curFill = focusAnim > 0.001f ? Sky.mix(base, focusSurface, focusAnim) : base;
        fill.setColor(curFill);
        c.drawRoundRect(rect, radius, radius, fill);

        if (style == FocusStyle.CARD && focusAnim > 0.01f && focusBorder != 0) {
            float stroke = Ui.dp(getContext(), 3f);
            ring.setStrokeWidth(stroke);
            ring.setColor(Sky.alpha(focusBorder, focusAnim));
            haloRect.set(rect);
            haloRect.inset(stroke / 2f, stroke / 2f);
            c.drawRoundRect(haloRect, Math.max(0, radius - stroke / 2f), Math.max(0, radius - stroke / 2f), ring);
        } else if (selected && !isFocused()) {
            float stroke = Ui.dp(getContext(), 2f);
            ring.setStrokeWidth(stroke);
            ring.setColor(chosenColor);
            haloRect.set(rect);
            haloRect.inset(stroke / 2f, stroke / 2f);
            c.drawRoundRect(haloRect, Math.max(0, radius - stroke / 2f), Math.max(0, radius - stroke / 2f), ring);
        }
        super.onDraw(c);
    }

    // Long press on OK for secondary actions (remote controls don't have a context button).
    @Override public boolean onKeyDown(int keyCode, KeyEvent e) {
        if (isConfirm(keyCode) && onLongClick != null) {
            if (e.getRepeatCount() == 0) {
                longFired = false;
                removeCallbacks(longPress);
                postDelayed(longPress, 650);
            }
            return true;
        }
        return super.onKeyDown(keyCode, e);
    }

    @Override public boolean onKeyUp(int keyCode, KeyEvent e) {
        if (isConfirm(keyCode) && onLongClick != null) {
            removeCallbacks(longPress);
            if (!longFired) {
                performClick();
            }
            longFired = false;
            return true;
        }
        return super.onKeyUp(keyCode, e);
    }

    static boolean isConfirm(int k) {
        return k == KeyEvent.KEYCODE_DPAD_CENTER || k == KeyEvent.KEYCODE_ENTER || k == KeyEvent.KEYCODE_NUMPAD_ENTER;
    }

    /** A status dot whose ring follows the ink color. */
    public static final class Dot extends View {
        private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        private int color;
        private int inkColor = 0xFFFFFFFF;
        public Dot(Context c, int color) { super(c); this.color = color; }
        public void setColor(int c) { color = c; invalidate(); }
        void setInk(int c) { inkColor = c; invalidate(); }
        @Override protected void onDraw(Canvas c) {
            float r = Math.min(getWidth(), getHeight()) / 2f;
            p.setStyle(Paint.Style.FILL);
            p.setColor(color);
            c.drawCircle(getWidth() / 2f, getHeight() / 2f, r * 0.78f, p);
            p.setStyle(Paint.Style.STROKE);
            p.setStrokeWidth(r * 0.22f);
            p.setColor(Sky.alpha(inkColor, 0.35f));
            c.drawCircle(getWidth() / 2f, getHeight() / 2f, r * 0.86f, p);
        }
    }
}
