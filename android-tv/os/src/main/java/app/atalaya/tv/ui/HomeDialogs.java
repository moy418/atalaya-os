package app.atalaya.tv.ui;

import android.content.Context;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.Locale;

import app.atalaya.tv.net.HostStore;

/**
 * Modal dialogs displayed over the Home screen: unavailable host details and forget confirmation.
 */
public final class HomeDialogs {
    public interface Host {
        void onForgetHost(ComputerEntry entry);
        void onDialogClosed();
    }

    private final Context context;
    private final FrameLayout root;
    private final Host host;
    private View confirm;

    public HomeDialogs(Context context, FrameLayout root, Host host) {
        this.context = context;
        this.root = root;
        this.host = host;
    }

    public boolean isShowing() {
        return confirm != null;
    }

    public void showUnavailable(ComputerEntry e) {
        if (confirm != null) return;

        FrameLayout scrim = new FrameLayout(context);
        scrim.setBackgroundColor(0xBD070B1A);

        LinearLayout panel = new LinearLayout(context);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setPadding(Ui.dp(context, 32), Ui.dp(context, 26), Ui.dp(context, 32), Ui.dp(context, 26));
        panel.setBackground(Ui.flatCardBg(context, Sky.PANEL, 24));
        panel.setClipChildren(false);
        panel.setClipToPadding(false);

        panel.addView(Ui.eyebrow(context, e.name.toUpperCase(Locale.ROOT),
                ComputerCardView.osIcon(e.system), ComputerCardView.osColor(e.system), Sky.PANEL_MUTED, null));

        String title = e.fixed != null ? e.fixed.offlineMessage : "Computadora no disponible";
        TextView head = Ui.condensedTitle(context, title, 28, Sky.PANEL_INK);
        LinearLayout.LayoutParams htl = new LinearLayout.LayoutParams(-2, -2);
        htl.topMargin = Ui.dp(context, 8);
        panel.addView(head, htl);

        String detail;
        if (e.otherOsActive == HostStore.SystemKind.LINUX) {
            detail = "La PC está en Linux en este momento (" + e.address + "). Reiníciala y elige Windows para conectarte aquí.";
        } else if (e.otherOsActive == HostStore.SystemKind.WINDOWS) {
            detail = "La PC está en Windows en este momento (" + e.address + "). Reiníciala y elige Linux para usar PC Linux.";
        } else if (e.fixed != null && e.fixed.system == HostStore.SystemKind.MAC) {
            detail = "El host de Atalaya no responde en " + e.address + ". Ábrelo en tu Mac y aparecerá en línea aquí.";
        } else if (e.fixed != null && e.fixed.system == HostStore.SystemKind.WINDOWS) {
            detail = "No responde Atalaya en " + e.address + ". Enciende la PC en Windows y abre Atalaya.";
        } else if (e.fixed != null && e.fixed.system == HostStore.SystemKind.LINUX) {
            detail = "No responde Atalaya en " + e.address + ". Enciende la PC y revisa que el host de Atalaya esté activo.";
        } else {
            detail = "No se pudo alcanzar " + e.address + ":" + e.port + " en la red local.";
        }

        TextView body = Ui.body(context, detail, 16, Sky.PANEL_MUTED);
        LinearLayout.LayoutParams bl = new LinearLayout.LayoutParams(Ui.dp(context, 500), -2);
        bl.topMargin = Ui.dp(context, 10);
        panel.addView(body, bl);

        LinearLayout buttons = new LinearLayout(context);
        buttons.setClipChildren(false);
        buttons.setClipToPadding(false);
        LinearLayout.LayoutParams btl = new LinearLayout.LayoutParams(-2, -2);
        btl.topMargin = Ui.dp(context, 22);
        Tile ok = Pill.make(context, "Entendido", Glyph.Kind.CHECK);
        ok.setId(View.generateViewId());
        ok.setNextFocusLeftId(ok.getId());
        ok.setNextFocusRightId(ok.getId());
        ok.setNextFocusUpId(ok.getId());
        ok.setNextFocusDownId(ok.getId());
        ok.onClick(() -> close(true));
        buttons.addView(ok, Pill.params(context));
        panel.addView(buttons, btl);

        scrim.addView(panel, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        scrim.setAlpha(0f);
        root.addView(scrim, new FrameLayout.LayoutParams(-1, -1));
        scrim.animate().alpha(1f).setDuration(160).start();
        confirm = scrim;
        ok.requestFocus();
    }

    public void showForget(ComputerEntry e) {
        if (confirm != null) return;
        FrameLayout scrim = new FrameLayout(context);
        scrim.setBackgroundColor(0xBD070B1A);

        LinearLayout panel = new LinearLayout(context);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setPadding(Ui.dp(context, 32), Ui.dp(context, 26), Ui.dp(context, 32), Ui.dp(context, 26));
        panel.setBackground(Ui.flatCardBg(context, Sky.PANEL, 24));
        panel.addView(Ui.eyebrow(context, "OLVIDAR COMPUTADORA", Glyph.Kind.TRASH, Sky.BAD, Sky.PANEL_MUTED, null));

        String titleText = e.fixed != null ? "¿Olvidar vinculación de " + e.name + "?" : "¿Olvidar " + e.name + "?";
        String bodyText = e.fixed != null
                ? "Se borra la clave emparejada de esta computadora. La tarjeta seguirá visible en el inicio y volverá a pedir código al conectarte."
                : "Se quita de la lista y de las computadoras de confianza de esta tele. Para usarla otra vez la vuelves a agregar.";

        TextView head = Ui.condensedTitle(context, titleText, 28, Sky.PANEL_INK);
        LinearLayout.LayoutParams htl = new LinearLayout.LayoutParams(-2, -2);
        htl.topMargin = Ui.dp(context, 8);
        panel.addView(head, htl);

        TextView body = Ui.body(context, bodyText, 16, Sky.PANEL_MUTED);
        LinearLayout.LayoutParams bl = new LinearLayout.LayoutParams(Ui.dp(context, 500), -2);
        bl.topMargin = Ui.dp(context, 10);
        panel.addView(body, bl);

        LinearLayout buttons = new LinearLayout(context);
        buttons.setClipChildren(false);
        LinearLayout.LayoutParams btl = new LinearLayout.LayoutParams(-2, -2);
        btl.topMargin = Ui.dp(context, 22);
        Tile cancel = Pill.make(context, "Cancelar", null);
        cancel.setId(View.generateViewId());
        Tile forget = Pill.make(context, "Olvidar", Glyph.Kind.TRASH);
        forget.setId(View.generateViewId());
        forget.tint(Sky.BAD, 0.25f);
        forget.focusColors(Sky.BAD, 0xFF140708, 0xB3140708);
        cancel.onClick(() -> close(true));
        forget.onClick(() -> {
            host.onForgetHost(e);
            close(true);
        });
        cancel.setNextFocusLeftId(cancel.getId());
        cancel.setNextFocusRightId(forget.getId());
        cancel.setNextFocusUpId(cancel.getId());
        cancel.setNextFocusDownId(cancel.getId());
        forget.setNextFocusLeftId(cancel.getId());
        forget.setNextFocusRightId(forget.getId());
        forget.setNextFocusUpId(forget.getId());
        forget.setNextFocusDownId(forget.getId());
        buttons.addView(cancel, Pill.params(context));
        buttons.addView(forget, Pill.params(context));
        panel.addView(buttons, btl);
        panel.setClipChildren(false);

        scrim.addView(panel, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        scrim.setAlpha(0f);
        root.addView(scrim, new FrameLayout.LayoutParams(-1, -1));
        scrim.animate().alpha(1f).setDuration(160).start();
        confirm = scrim;
        cancel.requestFocus();
    }

    public void close(boolean restoreFocus) {
        if (confirm == null) return;
        root.removeView(confirm);
        confirm = null;
        if (restoreFocus) host.onDialogClosed();
    }

    public boolean handleKeyEvent(KeyEvent e) {
        if (confirm != null && e.getKeyCode() == KeyEvent.KEYCODE_BACK) {
            if (e.getAction() == KeyEvent.ACTION_UP) close(true);
            return true;
        }
        return false;
    }
}
