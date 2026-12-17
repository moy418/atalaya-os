package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.Locale;

import app.atalaya.tv.net.HostStore;
import app.atalaya.tv.proto.Keys;
import app.atalaya.tv.proto.Proto;

/**
 * Bottom options overlay shown during a streaming session (long Back or Menu):
 * quick controls, shortcut keys, session/quality toggles, and computer switcher.
 */
public final class SessionOverlay {
    public static final int[] SCALE_PRESETS = {100, 125, 150, 175, 200};

    public static final class State {
        public HostStore.Host host;
        public int streamW, streamH;
        public float fps;
        public long rttMicros;
        public boolean hostIsWorkspace;
        public int currentScalePercent;
        public int requestW, requestH;
        public boolean scrollMode, dragMode;
    }

    public interface Callbacks {
        void onOpenApps();
        void onShowKeyboard();
        void onEnableScroll();
        void onEnableDrag();
        void onRightClick();
        void onTapKey(int macCode, int modifiers);
        void onCycleTextSize();
        void onCycleWorkspaceScale();
        void onCycleQuality();
        void onToggleSound();
        void onToggleStats();
        void onSwitchHost(HostStore.Host host);
        void onLeaveSession();
        void onVisibilityChanged(boolean restoreFocus);
    }

    private final Context context;
    private final HostStore store;
    private final Callbacks callbacks;

    private final LinearLayout root;
    private LinearLayout overlayHostIcon, overlayRow2, switchRow;
    private TextView overlayHostTitle, overlayInfo, overlayRow3Label;
    private Tile overlayFirst, pillText, pillScale, pillQuality, pillSound, pillStats, pillKeyboard, pillScroll, pillDrag;
    private boolean backDownInOverlay;

    public SessionOverlay(Context context, HostStore store, Callbacks callbacks) {
        this.context = context;
        this.store = store;
        this.callbacks = callbacks;

        root = new LinearLayout(context);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setDescendantFocusability(ViewGroup.FOCUS_AFTER_DESCENDANTS);
        root.setClipChildren(false);
        root.setClipToPadding(false);
        GradientDrawable bg = Ui.flatCardBg(context, Sky.PANEL, 26);
        bg.setStroke(Ui.dp(context, 1), 0x22FFFFFF);
        root.setBackground(bg);
        root.setPadding(Ui.dp(context, 26), Ui.dp(context, 18), Ui.dp(context, 26), Ui.dp(context, 16));

        // Header: host icon tile + host name + EN LÍNEA chip + telemetry & iPhone capsules
        LinearLayout head = new LinearLayout(context);
        head.setGravity(Gravity.CENTER_VERTICAL);
        overlayHostIcon = new LinearLayout(context);
        overlayHostIcon.setOrientation(LinearLayout.HORIZONTAL);
        head.addView(overlayHostIcon);

        overlayHostTitle = Ui.condensedTitle(context, "", 24, Sky.PANEL_INK);
        LinearLayout.LayoutParams htl = new LinearLayout.LayoutParams(-2, -2);
        htl.leftMargin = Ui.dp(context, 12);
        head.addView(overlayHostTitle, htl);

        LinearLayout liveChip = Ui.statusChip(context, "EN LÍNEA", Sky.alpha(Sky.OK, 0.22f), Sky.OK, Sky.OK, null);
        LinearLayout.LayoutParams lcl = new LinearLayout.LayoutParams(-2, -2);
        lcl.leftMargin = Ui.dp(context, 10);
        head.addView(liveChip, lcl);

        head.addView(new View(context), new LinearLayout.LayoutParams(0, 1, 1));

        overlayInfo = Ui.text(context, "", 13.5f, Ui.bodyMedium(context), Sky.PANEL_MUTED);
        overlayInfo.setFontFeatureSettings("tnum");
        overlayInfo.setPadding(Ui.dp(context, 12), Ui.dp(context, 6), Ui.dp(context, 12), Ui.dp(context, 6));
        overlayInfo.setBackground(Ui.flatCardBg(context, Sky.PANEL_CARD, 999));
        head.addView(overlayInfo);

        LinearLayout iphoneChip = Ui.statusChip(context, "iPhone " + HomeActivity.spaced(store.companionCode()),
                Sky.mix(Sky.PANEL_CARD, Sky.TOPIC_TV, 0.22f), Sky.PANEL_INK, 0, Glyph.Kind.PHONE);
        LinearLayout.LayoutParams icl = new LinearLayout.LayoutParams(-2, -2);
        icl.leftMargin = Ui.dp(context, 8);
        iphoneChip.setVisibility(View.GONE);   // phone companion is off in the public beta
        head.addView(iphoneChip, icl);

        root.addView(head, new LinearLayout.LayoutParams(-1, -2));

        // Row 1: Control (6 Atalaya ActionTiles)
        root.addView(sectionLabel("CONTROL"), sectionParams(10));
        LinearLayout row1 = new LinearLayout(context);
        row1.setClipChildren(false);
        row1.setClipToPadding(false);
        overlayFirst = addActionTile(row1, "Seguir", Glyph.Kind.RESUME, Sky.OK, false, () -> hide(true));
        addActionTile(row1, "Apps", Glyph.Kind.APPS, Sky.TOPIC_COMPUTERS, false, callbacks::onOpenApps);
        pillKeyboard = addActionTile(row1, "Teclado", Glyph.Kind.KEYBOARD, 0, false, callbacks::onShowKeyboard);
        pillScroll = addActionTile(row1, "Desplazar", Glyph.Kind.SCROLL, 0, false, () -> { hide(true); callbacks.onEnableScroll(); });
        pillDrag = addActionTile(row1, "Arrastrar", Glyph.Kind.DRAG, 0, false, () -> { hide(true); callbacks.onEnableDrag(); });
        addActionTile(row1, "Clic derecho", Glyph.Kind.MOUSE, 0, true, () -> { hide(true); callbacks.onRightClick(); });
        LinearLayout.LayoutParams r1 = new LinearLayout.LayoutParams(-1, -2);
        r1.topMargin = Ui.dp(context, 6);
        root.addView(row1, r1);

        // Row 2: Teclas rápidas (6 Atalaya pills)
        root.addView(sectionLabel("TECLAS RÁPIDAS"), sectionParams(10));
        LinearLayout keys = new LinearLayout(context);
        keys.setClipChildren(false);
        keys.setClipToPadding(false);
        addPill(keys, "Esc", Glyph.Kind.ESC, () -> callbacks.onTapKey(Keys.ESCAPE, 0));
        addPill(keys, "Tab", null, () -> callbacks.onTapKey(Keys.TAB, 0));
        addPill(keys, "Intro", null, () -> callbacks.onTapKey(Keys.RETURN, 0));
        addPill(keys, "Borrar", Glyph.Kind.BACKSPACE, () -> callbacks.onTapKey(Keys.DELETE, 0));
        addPill(keys, "Cambiar de app", Glyph.Kind.SWITCH, () -> { hide(true); callbacks.onTapKey(Keys.TAB, Proto.MOD_COMMAND); });
        addPill(keys, "Buscar", Glyph.Kind.SEARCH, () -> { hide(true); callbacks.onTapKey(Keys.SPACE, Proto.MOD_COMMAND); });
        LinearLayout.LayoutParams rk = new LinearLayout.LayoutParams(-2, -2);
        rk.topMargin = Ui.dp(context, 6);
        root.addView(keys, rk);

        // Row 3: Sesión y calidad (or switch computer)
        overlayRow3Label = sectionLabel("SESIÓN Y CALIDAD");
        root.addView(overlayRow3Label, sectionParams(10));

        overlayRow2 = new LinearLayout(context);
        overlayRow2.setClipChildren(false);
        overlayRow2.setClipToPadding(false);
        pillText = addPill(overlayRow2, textSizeLabel(store.textSize()), Glyph.Kind.TEXT_SIZE, callbacks::onCycleTextSize);
        pillScale = addPill(overlayRow2, scaleLabel(150), Glyph.Kind.SCALE, callbacks::onCycleWorkspaceScale);
        pillScale.setVisibility(View.GONE);
        pillQuality = addPill(overlayRow2, "Imagen", Glyph.Kind.QUALITY, callbacks::onCycleQuality);
        pillSound = addPill(overlayRow2, soundLabel(store.soundEnabled()),
                store.soundEnabled() ? Glyph.Kind.SOUND : Glyph.Kind.SOUND_OFF, callbacks::onToggleSound);
        pillStats = addPill(overlayRow2, "Estadísticas", Glyph.Kind.STATS, callbacks::onToggleStats);
        addPill(overlayRow2, "Otra computadora", Glyph.Kind.MONITOR, () -> showSwitchRow(true, null));
        Tile exitPill = addPill(overlayRow2, "Salir", Glyph.Kind.EXIT, callbacks::onLeaveSession);
        exitPill.tint(Sky.BAD, 0.24f);
        exitPill.focusColors(Sky.BAD, 0xFF140708, 0xB3140708);
        LinearLayout.LayoutParams r2 = new LinearLayout.LayoutParams(-2, -2);
        r2.topMargin = Ui.dp(context, 6);
        root.addView(overlayRow2, r2);

        switchRow = new LinearLayout(context);
        switchRow.setClipChildren(false);
        switchRow.setClipToPadding(false);
        switchRow.setVisibility(View.GONE);
        LinearLayout.LayoutParams swl = new LinearLayout.LayoutParams(-2, -2);
        swl.topMargin = Ui.dp(context, 6);
        root.addView(switchRow, swl);

        TextView hint = Ui.text(context, "Atrás: salir de la sesión  ·  Menú: volver a la computadora  ·  En sesión, Atrás corto = Esc", 12.5f,
                Ui.body(context), Sky.PANEL_MUTED);
        LinearLayout.LayoutParams hl = new LinearLayout.LayoutParams(-2, -2);
        hl.topMargin = Ui.dp(context, 10);
        root.addView(hint, hl);

        root.setVisibility(View.GONE);
    }

    private HostStore.Host currentHost;

    public LinearLayout view() {
        return root;
    }

    public FrameLayout.LayoutParams layoutParams() {
        FrameLayout.LayoutParams ovl = new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM);
        ovl.leftMargin = Ui.dp(context, 28);
        ovl.rightMargin = Ui.dp(context, 28);
        ovl.bottomMargin = Ui.dp(context, 20);
        return ovl;
    }

    public boolean isVisible() {
        return root != null && root.getVisibility() == View.VISIBLE;
    }

    public void show(State state, boolean textFocused) {
        if (isVisible()) return;
        refresh(state);
        showSwitchRow(false, state.host);
        backDownInOverlay = false;
        root.setVisibility(View.VISIBLE);
        root.setTranslationY(Ui.dp(context, 60));
        root.setAlpha(0f);
        root.animate().translationY(0).alpha(1f).setDuration(200).start();
        final Tile target = textFocused ? pillKeyboard : overlayFirst;
        target.post(target::requestFocus);
        callbacks.onVisibilityChanged(false);
    }

    public void hide(boolean restoreFocus) {
        if (!isVisible()) return;
        root.animate().cancel();
        if (!restoreFocus) {
            root.setVisibility(View.GONE);
            callbacks.onVisibilityChanged(false);
            return;
        }
        root.animate().translationY(Ui.dp(context, 60)).alpha(0f).setDuration(160)
                .withEndAction(() -> {
                    root.setVisibility(View.GONE);
                    callbacks.onVisibilityChanged(false);
                }).start();
        callbacks.onVisibilityChanged(true);
    }

    public void refresh(State state) {
        currentHost = state.host;
        Pill.setLabel(pillText, textSizeLabel(store.textSize()));
        if (pillText != null) pillText.setVisibility(state.hostIsWorkspace ? View.GONE : View.VISIBLE);
        if (pillScale != null) {
            pillScale.setVisibility(state.hostIsWorkspace ? View.VISIBLE : View.GONE);
            Pill.setLabel(pillScale, scaleLabel(state.currentScalePercent));
        }
        String q = store.quality();
        String auto = "auto".equals(q) ? SessionConnection.autoQuality(state.requestW, state.requestH) : null;
        Pill.setLabel(pillQuality, qualityLabel(q, auto));
        if (pillSound != null) {
            Pill.setLabel(pillSound, soundLabel(store.soundEnabled()));
            Pill.setIcon(pillSound, store.soundEnabled() ? Glyph.Kind.SOUND : Glyph.Kind.SOUND_OFF);
            pillSound.setChosen(store.soundEnabled());
        }
        Pill.setLabel(pillStats, store.showStats() ? "Estadísticas: sí" : "Estadísticas: no");
        if (pillStats != null) pillStats.setChosen(store.showStats());
        if (pillScroll != null) pillScroll.setChosen(state.scrollMode);
        if (pillDrag != null) pillDrag.setChosen(state.dragMode);
        if (overlayHostTitle != null && state.host != null && !state.host.name.contentEquals(overlayHostTitle.getText()))
            overlayHostTitle.setText(state.host.name);
        if (overlayHostIcon != null && state.host != null) {
            overlayHostIcon.removeAllViews();
            String n = state.host.name == null ? "" : state.host.name.toLowerCase(Locale.ROOT);
            Glyph.Kind k = n.contains("mac") ? Glyph.Kind.LAPTOP
                    : n.contains("win") ? Glyph.Kind.WINDOWS
                    : n.contains("linux") || n.contains("mock") ? Glyph.Kind.LINUX
                    : Glyph.Kind.MONITOR;
            int c = n.contains("mac") ? Sky.TOPIC_MAC : Sky.TOPIC_COMPUTERS;
            overlayHostIcon.addView(Ui.iconTile(context, k, c, 36));
        }
        String info = state.streamW + "×" + state.streamH + "  ·  " + Math.round(state.fps) + " fps  ·  "
                + (state.rttMicros > 0 ? Math.round(state.rttMicros / 1000f) + " ms" : "— ms");
        overlayInfo.setText(info);
    }

    public boolean handleKeyEvent(KeyEvent e) {
        int k = e.getKeyCode();
        boolean isDown = e.getAction() == KeyEvent.ACTION_DOWN;
        if (k == KeyEvent.KEYCODE_BACK) {
            // Only a press that started with the options open leaves (not the long press that opened them).
            if (isDown && e.getRepeatCount() == 0) backDownInOverlay = true;
            else if (!isDown && backDownInOverlay) { backDownInOverlay = false; callbacks.onLeaveSession(); }
            return true;
        }
        if (PointerController.isMenu(k)) {
            if (!isDown) hide(true);
            return true;
        }
        return false;
    }

    private void showSwitchRow(boolean on, HostStore.Host activeHost) {
        HostStore.Host hRef = activeHost != null ? activeHost : currentHost;
        if (overlayRow3Label != null) {
            overlayRow3Label.setText(on ? "CAMBIAR DE COMPUTADORA" : "SESIÓN Y CALIDAD");
        }
        overlayRow2.setVisibility(on ? View.GONE : View.VISIBLE);
        switchRow.setVisibility(on ? View.VISIBLE : View.GONE);
        if (!on) return;
        switchRow.removeAllViews();
        Tile firstTile = null;
        for (HostStore.Host h : store.hosts()) {
            if (hRef != null && h.id.equals(hRef.id)) continue;
            Tile t = Pill.make(context, h.name, Glyph.Kind.MONITOR, true);
            t.onClick(() -> callbacks.onSwitchHost(h));
            switchRow.addView(t, Pill.compactParams(context));
            if (firstTile == null) firstTile = t;
        }
        Tile all = Pill.make(context, "Ver todas", Glyph.Kind.SWITCH, true);
        all.onClick(callbacks::onLeaveSession);
        switchRow.addView(all, Pill.compactParams(context));
        Tile back = Pill.make(context, "Volver", null, true);
        back.onClick(() -> { showSwitchRow(false, hRef); overlayFirst.requestFocus(); });
        switchRow.addView(back, Pill.compactParams(context));
        (firstTile != null ? firstTile : all).requestFocus();
    }

    private TextView sectionLabel(String title) {
        TextView tv = Ui.text(context, title, 11, Ui.bodyBold(context), Sky.PANEL_MUTED);
        tv.setLetterSpacing(0.08f);
        return tv;
    }

    private LinearLayout.LayoutParams sectionParams(int topDp) {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.topMargin = Ui.dp(context, topDp);
        return lp;
    }

    private Tile addActionTile(LinearLayout row, String label, Glyph.Kind g, int accentTint, boolean last, Runnable action) {
        Tile t = Pill.actionTile(context, label, g, accentTint);
        t.onClick(action);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, Ui.dp(context, 80), 1f);
        if (!last) lp.rightMargin = Ui.dp(context, 6);
        row.addView(t, lp);
        return t;
    }

    private Tile addPill(LinearLayout row, String label, Glyph.Kind g, Runnable action) {
        Tile t = Pill.make(context, label, g, true);
        t.onClick(action);
        row.addView(t, Pill.compactParams(context));
        return t;
    }

    public static int nearestScalePreset(double scale) {
        long pct = Math.round(scale * 100.0);
        int best = SCALE_PRESETS[0];
        long bestDiff = Math.abs(pct - best);
        for (int p : SCALE_PRESETS) {
            long diff = Math.abs(pct - p);
            if (diff < bestDiff) {
                bestDiff = diff;
                best = p;
            }
        }
        return best;
    }

    public static int nextScalePreset(int currentPercent) {
        int idx = 0;
        for (int i = 0; i < SCALE_PRESETS.length; i++) {
            if (SCALE_PRESETS[i] == currentPercent) { idx = i; break; }
        }
        return SCALE_PRESETS[(idx + 1) % SCALE_PRESETS.length];
    }

    public static int nextTextSize(int currentPoints) {
        return currentPoints <= 1280 ? 1600 : currentPoints <= 1600 ? 1920 : 1280;
    }

    public static String scaleLabel(int percent) {
        return "Tamaño: " + percent + "%";
    }

    public static String textSizeLabel(int points) {
        return "Texto: " + (points <= 1280 ? "grande" : points <= 1600 ? "mediano" : "pequeño");
    }

    public static String qualityLabel(String storedQuality, String autoResolvedQuality) {
        String q = "auto".equals(storedQuality) && autoResolvedQuality != null
                ? autoResolvedQuality + "-auto"
                : storedQuality;
        return "Imagen: " + (q.startsWith("4k") ? "4K" : "1080p");
    }

    public static String soundLabel(boolean enabled) {
        return enabled ? "Sonido: sí" : "Sonido: no";
    }
}
