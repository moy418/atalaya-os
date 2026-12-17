package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import app.atalaya.tv.net.HostStore;

/**
 * Session status card (connecting/checking/reconnecting/failed), 6-digit pairing panel,
 * dim scrim, floating notification chip, mode indicator chip, and telemetry stats pill.
 */
public final class SessionStatusView {
    public interface Callbacks {
        void onRetry();
        void onLeave();
        void onSubmitCode(String code);
    }

    private final Context context;
    private final Handler main;
    private final SkyView sky;
    private final Callbacks callbacks;

    private final View dim;
    private final LinearLayout statusPanel, statusButtons, statusEyebrowHost;
    private final Beacon beacon;
    private final TextView statusTitle, statusBody;
    private final Tile statusRetry, statusBack;

    private final LinearLayout pairPanel;
    private final TextView pairTitle, pairStatus;
    private final TextView[] codeBoxes = new TextView[6];
    private final StringBuilder code = new StringBuilder();
    private NumPad pad;

    private final TextView chip, modeChip, stats;
    private final LinearLayout lockBanner;
    private final Runnable hideChip;

    public SessionStatusView(Context context, Handler main, SkyView sky, Callbacks callbacks) {
        this.context = context;
        this.main = main;
        this.sky = sky;
        this.callbacks = callbacks;

        dim = new View(context);
        dim.setBackgroundColor(0xC8050816);
        dim.setVisibility(View.GONE);

        Sky s = sky.sky();
        statusPanel = new LinearLayout(context);
        statusPanel.setOrientation(LinearLayout.VERTICAL);
        statusPanel.setGravity(Gravity.CENTER_HORIZONTAL);
        statusPanel.setMinimumWidth(Ui.dp(context, 500));
        statusPanel.setPadding(Ui.dp(context, 40), Ui.dp(context, 30), Ui.dp(context, 40), Ui.dp(context, 30));
        statusPanel.setBackground(Ui.flatCardBg(context, s.cardStrong, 26));
        statusPanel.setClipChildren(false);
        statusPanel.setClipToPadding(false);

        beacon = new Beacon(context);
        statusPanel.addView(beacon, new LinearLayout.LayoutParams(Ui.dp(context, 88), Ui.dp(context, 88)));

        statusEyebrowHost = new LinearLayout(context);
        statusEyebrowHost.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams sehl = new LinearLayout.LayoutParams(-2, -2);
        sehl.topMargin = Ui.dp(context, 14);
        statusPanel.addView(statusEyebrowHost, sehl);

        statusTitle = Ui.condensedTitle(context, "", 32, s.ink);
        statusTitle.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams stl = new LinearLayout.LayoutParams(-2, -2);
        stl.topMargin = Ui.dp(context, 8);
        statusPanel.addView(statusTitle, stl);

        statusBody = Ui.body(context, "", 16.5f, s.inkMuted);
        statusBody.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams sbl = new LinearLayout.LayoutParams(Ui.dp(context, 540), -2);
        sbl.topMargin = Ui.dp(context, 8);
        statusPanel.addView(statusBody, sbl);

        statusButtons = new LinearLayout(context);
        statusButtons.setClipChildren(false);
        statusButtons.setClipToPadding(false);
        statusRetry = Pill.makeOnSky(context, s, "Reintentar", Glyph.Kind.SWITCH, true);
        statusRetry.onClick(callbacks::onRetry);
        statusBack = Pill.makeOnSky(context, s, "Volver a la lista", null, false);
        statusBack.onClick(callbacks::onLeave);
        statusButtons.addView(statusRetry, Pill.params(context));
        statusButtons.addView(statusBack, Pill.params(context));
        LinearLayout.LayoutParams sbtl = new LinearLayout.LayoutParams(-2, -2);
        sbtl.topMargin = Ui.dp(context, 22);
        statusPanel.addView(statusButtons, sbtl);

        // Pairing panel
        pairPanel = new LinearLayout(context);
        pairPanel.setOrientation(LinearLayout.HORIZONTAL);
        pairPanel.setGravity(Gravity.CENTER_VERTICAL);
        pairPanel.setClipChildren(false);
        pairPanel.setClipToPadding(false);

        LinearLayout leftCol = new LinearLayout(context);
        leftCol.setOrientation(LinearLayout.VERTICAL);
        leftCol.setClipChildren(false);
        leftCol.setClipToPadding(false);

        leftCol.addView(Ui.eyebrow(context, "EMPAREJAMIENTO", Glyph.Kind.KEY, Sky.TOPIC_COMPUTERS, s.inkMuted, null));
        pairTitle = Ui.condensedTitle(context, "Vincular", 36, s.ink);
        LinearLayout.LayoutParams ptl = new LinearLayout.LayoutParams(Ui.dp(context, 470), -2);
        ptl.topMargin = Ui.dp(context, 6);
        leftCol.addView(pairTitle, ptl);

        pairStatus = Ui.body(context, "", 16.5f, s.inkMuted);
        LinearLayout.LayoutParams psl = new LinearLayout.LayoutParams(Ui.dp(context, 460), -2);
        psl.topMargin = Ui.dp(context, 8);
        leftCol.addView(pairStatus, psl);

        LinearLayout boxes = new LinearLayout(context);
        boxes.setClipChildren(false);
        for (int i = 0; i < 6; i++) {
            TextView b = Ui.bigNumber(context, "", 44, s.ink);
            b.setGravity(Gravity.CENTER);
            GradientDrawable bg = Ui.flatCardBg(context, s.card, 18);
            b.setBackground(bg);
            LinearLayout.LayoutParams bl = new LinearLayout.LayoutParams(Ui.dp(context, 66), Ui.dp(context, 88));
            bl.rightMargin = Ui.dp(context, i == 2 ? 22 : 10);
            boxes.addView(b, bl);
            codeBoxes[i] = b;
        }
        LinearLayout.LayoutParams bxl = new LinearLayout.LayoutParams(-2, -2);
        bxl.topMargin = Ui.dp(context, 24);
        leftCol.addView(boxes, bxl);

        TextView tip = Ui.body(context, "También puedes usar los números del control remoto.", 14.5f, s.inkMuted);
        LinearLayout.LayoutParams tpl = new LinearLayout.LayoutParams(-2, -2);
        tpl.topMargin = Ui.dp(context, 16);
        leftCol.addView(tip, tpl);
        pairPanel.addView(leftCol);

        pad = new NumPad(context, s, "Cancelar", null, "Borrar", Glyph.Kind.BACKSPACE, new NumPad.Listener() {
            @Override public void onDigit(char d) { typeCode(d); }
            @Override public void onLeft() { callbacks.onLeave(); }
            @Override public void onRight() { eraseCode(); }
        });
        LinearLayout.LayoutParams pl = new LinearLayout.LayoutParams(-2, -2);
        pl.leftMargin = Ui.dp(context, 44);
        pairPanel.addView(pad, pl);

        // Chips & stats
        chip = Ui.text(context, "", 15.5f, Ui.bodyMedium(context), Sky.PANEL_INK);
        GradientDrawable cb = panelBg(Ui.dp(context, 999));
        cb.setStroke(Ui.dp(context, 1), 0x22FFFFFF);
        chip.setBackground(cb);
        chip.setPadding(Ui.dp(context, 20), Ui.dp(context, 10), Ui.dp(context, 20), Ui.dp(context, 10));
        chip.setVisibility(View.GONE);
        chip.setGravity(Gravity.CENTER);
        chip.setLineSpacing(0, 1.15f);
        hideChip = () -> chip.animate().alpha(0f).setDuration(300)
                .withEndAction(() -> chip.setVisibility(View.GONE)).start();

        modeChip = Ui.text(context, "", 15.5f, Ui.bodySemi(context), Sky.FOCUS_INK);
        modeChip.setBackground(Ui.flatCardBg(context, Sky.WARN, 999));
        modeChip.setPadding(Ui.dp(context, 20), Ui.dp(context, 10), Ui.dp(context, 20), Ui.dp(context, 10));
        modeChip.setVisibility(View.GONE);

        stats = Ui.text(context, "", 13.5f, Ui.bodyMedium(context), Sky.PANEL_INK);
        stats.setFontFeatureSettings("tnum");
        GradientDrawable sb = panelBg(Ui.dp(context, 999));
        sb.setStroke(Ui.dp(context, 1), 0x22FFFFFF);
        stats.setBackground(sb);
        stats.setPadding(Ui.dp(context, 14), Ui.dp(context, 7), Ui.dp(context, 14), Ui.dp(context, 7));
        stats.setVisibility(View.GONE);

        // Lock banner (shown over video when host sends LOCK_STATE=39 {"locked": true})
        lockBanner = new LinearLayout(context);
        lockBanner.setOrientation(LinearLayout.HORIZONTAL);
        lockBanner.setGravity(Gravity.CENTER_VERTICAL);
        lockBanner.setFocusable(false);
        GradientDrawable lbg = panelBg(Ui.dp(context, 18));
        lbg.setStroke(Ui.dp(context, 2), Sky.WARN);
        lockBanner.setBackground(lbg);
        lockBanner.setPadding(Ui.dp(context, 20), Ui.dp(context, 13), Ui.dp(context, 24), Ui.dp(context, 13));
        lockBanner.setVisibility(View.GONE);

        Glyph lockIcon = new Glyph(context, Glyph.Kind.KEY);
        lockIcon.setColor(Sky.WARN);
        lockBanner.addView(lockIcon, new LinearLayout.LayoutParams(Ui.dp(context, 24), Ui.dp(context, 24)));

        LinearLayout lockTexts = new LinearLayout(context);
        lockTexts.setOrientation(LinearLayout.VERTICAL);
        TextView lockTitle = Ui.text(context, "Computadora bloqueada", 17f, Ui.bodyBold(context), Sky.PANEL_INK);
        TextView lockSub = Ui.text(context, "Desbloquéala en la computadora para continuar", 13.5f, Ui.bodyMedium(context), Sky.PANEL_MUTED);
        lockTexts.addView(lockTitle);
        lockTexts.addView(lockSub);
        LinearLayout.LayoutParams ltl = new LinearLayout.LayoutParams(-2, -2);
        ltl.leftMargin = Ui.dp(context, 14);
        lockBanner.addView(lockTexts, ltl);
    }

    public void attachTo(FrameLayout root) {
        root.addView(dim, new FrameLayout.LayoutParams(-1, -1));
        root.addView(statusPanel, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        root.addView(pairPanel, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));

        FrameLayout.LayoutParams cl = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        cl.bottomMargin = Ui.dp(context, 26);
        root.addView(chip, cl);

        FrameLayout.LayoutParams ml = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        ml.bottomMargin = Ui.dp(context, 24);
        root.addView(modeChip, ml);

        FrameLayout.LayoutParams sl = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.END);
        sl.topMargin = Ui.dp(context, 16);
        sl.rightMargin = Ui.dp(context, 16);
        root.addView(stats, sl);

        FrameLayout.LayoutParams ll = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        ll.topMargin = Ui.dp(context, 22);
        root.addView(lockBanner, ll);
    }

    private GradientDrawable panelBg(float radius) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(Sky.PANEL);
        g.setCornerRadius(radius);
        return g;
    }

    public void hideDim() {
        dim.setVisibility(View.GONE);
    }

    public void setStatusTitle(String title) {
        statusTitle.setText(title);
    }

    public void setStatusBody(String body) {
        statusBody.setText(body);
    }

    public void preparePairing(String hostName) {
        code.setLength(0);
        pairTitle.setText("Vincular con " + hostName);
    }

    public void updatePhase(SessionConnection.Phase p, HostStore.Host host, boolean overVideo) {
        statusPanel.setVisibility(p == SessionConnection.Phase.CONNECTING
                || p == SessionConnection.Phase.RECONNECTING
                || p == SessionConnection.Phase.FAILED
                || p == SessionConnection.Phase.CHECKING
                ? View.VISIBLE : View.GONE);
        pairPanel.setVisibility(p == SessionConnection.Phase.PAIRING ? View.VISIBLE : View.GONE);
        dim.setVisibility(overVideo ? View.VISIBLE : View.GONE);
        beacon.setRunning(p != SessionConnection.Phase.FAILED);
        beacon.setColor(p == SessionConnection.Phase.FAILED ? Sky.BAD : Sky.TOPIC_COMPUTERS);
        statusButtons.setVisibility(p == SessionConnection.Phase.FAILED || p == SessionConnection.Phase.RECONNECTING
                ? View.VISIBLE : View.GONE);
        styleStatusCard(p, overVideo);
        switch (p) {
            case CONNECTING:
                statusTitle.setText("Conectando con " + host.name + "…");
                statusBody.setText(host.label());
                break;
            case CHECKING:
                statusTitle.setText("Comprobando el código…");
                statusBody.setText("Un momento.");
                break;
            case RECONNECTING:
                statusTitle.setText("Reconectando con " + host.name + "…");
                statusBody.setText("Se cortó la conexión. Volverá sola en cuanto la computadora responda.");
                break;
            case FAILED:
                statusTitle.setText("No se pudo conectar");
                break;
            case PAIRING:
                renderCode();
                pairStatus.setText("Escribe el código de 6 números que aparece en la computadora.");
                pad.firstKey().requestFocus();
                break;
            default:
                break;
        }
        if (p == SessionConnection.Phase.FAILED || p == SessionConnection.Phase.RECONNECTING) {
            View first = statusButtons.getChildAt(0);
            if (first != null) first.requestFocus();
        }
    }

    private void styleStatusCard(SessionConnection.Phase p, boolean overVideo) {
        Sky s = sky.sky();
        int bg = overVideo ? Sky.PANEL : s.cardStrong;
        int ink = overVideo ? Sky.PANEL_INK : s.ink;
        int muted = overVideo ? Sky.PANEL_MUTED : s.inkMuted;
        GradientDrawable cardBg = Ui.flatCardBg(context, bg, 26);
        if (overVideo) cardBg.setStroke(Ui.dp(context, 1), 0x22FFFFFF);
        statusPanel.setBackground(cardBg);
        statusTitle.setTextColor(ink);
        statusBody.setTextColor(muted);

        String eyebrowLabel;
        Glyph.Kind eyebrowIcon;
        int topicColor;
        switch (p) {
            case FAILED:
                eyebrowLabel = "SIN CONEXIÓN";
                eyebrowIcon = Glyph.Kind.WIFI;
                topicColor = Sky.BAD;
                break;
            case RECONNECTING:
                eyebrowLabel = "RECONECTANDO";
                eyebrowIcon = Glyph.Kind.SWITCH;
                topicColor = Sky.WARN;
                break;
            case CHECKING:
                eyebrowLabel = "VERIFICANDO";
                eyebrowIcon = Glyph.Kind.KEY;
                topicColor = Sky.OK;
                break;
            default:
                eyebrowLabel = "CONECTANDO";
                eyebrowIcon = Glyph.Kind.WIFI;
                topicColor = Sky.TOPIC_COMPUTERS;
                break;
        }
        statusEyebrowHost.removeAllViews();
        statusEyebrowHost.addView(Ui.eyebrow(context, eyebrowLabel, eyebrowIcon, topicColor, muted, null));

        if (overVideo) {
            statusRetry.colors(Sky.TOPIC_COMPUTERS, 0xFFFFFFFF, 0xD9FFFFFF);
            statusRetry.focusColors(Sky.PANEL_FOCUS_BG, Sky.PANEL_FOCUS_INK, Sky.PANEL_FOCUS_MUTED);
            statusRetry.border(0xFFFFFFFF, 0xFFFFFFFF);
            statusBack.colors(Sky.PANEL_CARD, Sky.PANEL_INK, Sky.PANEL_MUTED);
            statusBack.focusColors(Sky.PANEL_FOCUS_BG, Sky.PANEL_FOCUS_INK, Sky.PANEL_FOCUS_MUTED);
            statusBack.border(0xFFFFFFFF, 0xFFFFFFFF);
        } else {
            statusRetry.colors(Sky.TOPIC_COMPUTERS, 0xFFFFFFFF, 0xD9FFFFFF);
            statusRetry.focusColors(s.solidFocusBg, s.solidFocusInk, s.solidFocusMuted);
            statusRetry.border(s.focusBorder, s.focusHalo);
            statusBack.colors(s.cardStrong, s.ink, s.inkMuted);
            statusBack.focusColors(s.solidFocusBg, s.solidFocusInk, s.solidFocusMuted);
            statusBack.border(s.focusBorder, s.focusHalo);
        }
    }

    public boolean pairingKey(KeyEvent e) {
        int k = e.getKeyCode();
        boolean isDown = e.getAction() == KeyEvent.ACTION_DOWN;
        if (k >= KeyEvent.KEYCODE_0 && k <= KeyEvent.KEYCODE_9) {
            if (isDown) typeCode((char) ('0' + k - KeyEvent.KEYCODE_0));
            return true;
        }
        if (k >= KeyEvent.KEYCODE_NUMPAD_0 && k <= KeyEvent.KEYCODE_NUMPAD_9) {
            if (isDown) typeCode((char) ('0' + k - KeyEvent.KEYCODE_NUMPAD_0));
            return true;
        }
        if (k == KeyEvent.KEYCODE_DEL) {
            if (isDown) eraseCode();
            return true;
        }
        if (k == KeyEvent.KEYCODE_BACK) {
            if (!isDown) callbacks.onLeave();
            return true;
        }
        return false;
    }

    private void typeCode(char d) {
        if (code.length() >= 6) return;
        code.append(d);
        renderCode();
        if (code.length() == 6) {
            String c = code.toString();
            main.postDelayed(() -> callbacks.onSubmitCode(c), 250);
        }
    }

    private void eraseCode() {
        if (code.length() > 0) code.setLength(code.length() - 1);
        renderCode();
    }

    private void renderCode() {
        Sky s = sky.sky();
        int activeStroke = s.dark ? 0xFFFFFFFF : Sky.TOPIC_COMPUTERS;
        for (int i = 0; i < 6; i++) {
            TextView b = codeBoxes[i];
            boolean filled = i < code.length();
            b.setText(filled ? String.valueOf(code.charAt(i)) : "");
            b.setTextColor(s.ink);
            GradientDrawable bg = (GradientDrawable) b.getBackground();
            bg.setColor(filled ? s.cardStrong : s.card);
            boolean next = i == code.length();
            bg.setStroke(Ui.dp(context, next ? 3 : 1), next ? activeStroke : Sky.alpha(s.ink, 0.14f));
        }
    }

    public void showChip(String s, long ms) {
        chip.setText(s);
        chip.setVisibility(View.VISIBLE);
        chip.setAlpha(0f);
        chip.animate().alpha(1f).setDuration(220).start();
        main.removeCallbacks(hideChip);
        main.postDelayed(hideChip, ms);
    }

    public void hideChipNow() {
        chip.setVisibility(View.GONE);
    }

    public void updateModeChip(boolean scrollMode, boolean dragMode) {
        if (modeChip == null) return;
        if (scrollMode) modeChip.setText("Desplazar: las flechas mueven la página  ·  OK o Atrás para terminar");
        else if (dragMode) modeChip.setText("Arrastrar: OK toma, mueve con las flechas, OK suelta  ·  Atrás cancela");
        modeChip.setVisibility(scrollMode || dragMode ? View.VISIBLE : View.GONE);
    }

    public void setStatsText(String text) {
        stats.setText(text);
    }

    public void setStatsVisible(boolean visible) {
        stats.setVisibility(visible ? View.VISIBLE : View.GONE);
    }

    public void setLocked(boolean locked) {
        if (lockBanner == null) return;
        lockBanner.setVisibility(locked ? View.VISIBLE : View.GONE);
    }
}
