package app.atalaya.tv.ui;

import android.content.Context;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;

import app.atalaya.tv.R;
import app.atalaya.tv.net.HostStore;
import app.atalaya.tv.proto.Proto;

/**
 * Factory for the Atalaya-styled computer cards and "Agregar por IP" card on the Home screen.
 */
public final class ComputerCardView {
    public interface CardCallbacks {
        void onClick(ComputerEntry entry);
        void onForget(ComputerEntry entry);
    }

    private final Context context;

    public ComputerCardView(Context context) {
        this.context = context;
    }

    public Tile buildAddCard(Sky s, Runnable onFocus, Runnable onClick) {
        return buildActionCard(s, R.id.home_add_ip, "add", Glyph.Kind.PLUS, Sky.TOPIC_NETWORK,
                "RED LOCAL", "Agregar por IP", "Conectar directo por dirección", onFocus, onClick);
    }

    /** A card in the home's bottom row (Agregar por IP): icon, eyebrow, title and a line. */
    public Tile buildActionCard(Sky s, int id, String tag, Glyph.Kind icon, int topic, String eyebrow, String title,
                                String sub, Runnable onFocus, Runnable onClick) {
        Tile t = new Tile(context);
        t.setId(id);
        t.focusStyle(Tile.FocusStyle.CARD);
        t.setOrientation(LinearLayout.HORIZONTAL);
        t.setGravity(Gravity.CENTER_VERTICAL);
        t.radius(Ui.dp(context, 22));
        t.focusScale(1.05f);
        t.cardPadding(Ui.dp(context, 18), Ui.dp(context, 12), Ui.dp(context, 18), Ui.dp(context, 12));
        t.colors(s.card, s.ink, s.inkMuted);
        t.focusColors(s.cardFocus, s.ink, s.inkMuted);
        t.border(s.focusBorder, s.focusHalo);
        t.setTag(tag);

        t.addView(Ui.iconTile(context, icon, topic, 44));

        LinearLayout textCol = new LinearLayout(context);
        textCol.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams tcl = new LinearLayout.LayoutParams(0, -2, 1);
        tcl.leftMargin = Ui.dp(context, 14);

        TextView eb = t.muted(Ui.text(context, eyebrow, 11, Ui.bodyBold(context), s.inkMuted));
        eb.setLetterSpacing(0.08f);
        eb.setSingleLine(true);
        textCol.addView(eb);

        TextView tt = t.ink(Ui.condensedTitle(context, title, 20, s.ink));
        tt.setSingleLine(true);
        LinearLayout.LayoutParams atl = new LinearLayout.LayoutParams(-2, -2);
        atl.topMargin = Ui.dp(context, 2);
        textCol.addView(tt, atl);

        TextView st = t.muted(Ui.text(context, sub, 13, Ui.body(context), s.inkMuted));
        st.setSingleLine(true);
        st.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams asl = new LinearLayout.LayoutParams(-2, -2);
        asl.topMargin = Ui.dp(context, 2);
        textCol.addView(st, asl);

        t.addView(textCol, tcl);
        t.setNextFocusDownId(id);
        t.onFocus(onFocus);
        t.onClick(onClick);
        return t;
    }

    public Tile buildComputerCard(ComputerEntry e, Sky s, boolean initialProbeDone, CardCallbacks callbacks) {
        HostStore.SystemKind os = e.system;
        ComputerEntry.ModeKind mode = ComputerEntry.inferMode(e);

        Tile t = new Tile(context);
        t.focusStyle(Tile.FocusStyle.CARD);
        t.setOrientation(LinearLayout.VERTICAL);
        t.radius(Ui.dp(context, 22));
        t.focusScale(1.06f);
        t.cardPadding(Ui.dp(context, 20), Ui.dp(context, 18), Ui.dp(context, 20), Ui.dp(context, 16));
        t.colors(s.card, s.ink, s.inkMuted);
        t.focusColors(s.cardFocus, s.ink, s.inkMuted);
        t.border(s.focusBorder, s.focusHalo);
        if (e.online) {
            t.tint(Sky.OK, s.dark ? 0.08f : 0.06f);
        } else {
            t.dimmed(true);
        }

        // Top row: OS IconTile + Status Chip
        LinearLayout top = new LinearLayout(context);
        top.setGravity(Gravity.CENTER_VERTICAL);
        top.addView(Ui.iconTile(context, osIcon(os), osColor(os), 46));
        top.addView(new View(context), new LinearLayout.LayoutParams(0, 1, 1));
        top.addView(statusChip(e, s, initialProbeDone));
        t.addView(top, new LinearLayout.LayoutParams(-1, -2));

        // Computer name
        TextView name = t.ink(Ui.condensedTitle(context, e.name, 22, s.ink));
        name.setMaxLines(1);
        name.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams nl = new LinearLayout.LayoutParams(-1, -2);
        nl.topMargin = Ui.dp(context, 12);
        t.addView(name, nl);

        // Chips row: OS chip + mode chip
        LinearLayout chips = new LinearLayout(context);
        chips.setOrientation(LinearLayout.HORIZONTAL);
        chips.setGravity(Gravity.CENTER_VERTICAL);
        chips.addView(osChip(os, s));
        // Fixed computers: the PC picks the best mode for this TV (its own screen), so no mode chip.
        if (mode != ComputerEntry.ModeKind.UNKNOWN && e.fixed == null) {
            LinearLayout mc = modeChip(mode, s);
            LinearLayout.LayoutParams mcl = new LinearLayout.LayoutParams(-2, -2);
            mcl.leftMargin = Ui.dp(context, 6);
            chips.addView(mc, mcl);
        }
        LinearLayout.LayoutParams chl = new LinearLayout.LayoutParams(-1, -2);
        chl.topMargin = Ui.dp(context, 8);
        t.addView(chips, chl);

        t.addView(new View(context), new LinearLayout.LayoutParams(1, 0, 1));

        // Bottom line: dual-boot status note or IP address
        String sub;
        if (!e.online && e.otherOsActive == HostStore.SystemKind.LINUX) {
            sub = "La PC está en Linux";
        } else if (!e.online && e.otherOsActive == HostStore.SystemKind.WINDOWS) {
            sub = "La PC está en Windows";
        } else {
            sub = e.address + (e.port == Proto.DEFAULT_PORT ? "" : ":" + e.port);
            if (e.online && e.paired) sub += "  ·  emparejada";
            else if (e.online && !e.saved && e.fixed == null) sub += "  ·  nueva";
        }
        TextView addr = t.muted(Ui.text(context, sub, 13, Ui.bodyMedium(context), s.inkMuted));
        addr.setSingleLine(true);
        addr.setEllipsize(TextUtils.TruncateAt.END);
        t.addView(addr);

        t.onClick(() -> callbacks.onClick(e));
        if (e.fixed != null) {
            if (e.paired) t.onLongClick(() -> callbacks.onForget(e));
        } else if (e.saved) {
            t.onLongClick(() -> callbacks.onForget(e));
        }
        return t;
    }

    private LinearLayout statusChip(ComputerEntry e, Sky s, boolean initialProbeDone) {
        if (e.online) {
            if (e.paired) {
                return Ui.statusChip(context, "EMPAREJADA", Sky.alpha(Sky.OK, 0.22f), s.okInk, Sky.OK, null);
            }
            return Ui.statusChip(context, "EN LÍNEA", Sky.alpha(Sky.OK, 0.22f), s.okInk, Sky.OK, null);
        }
        if (!initialProbeDone) {
            return Ui.statusChip(context, "COMPROBANDO", s.cardStrong, s.inkMuted, s.inkFaint, null);
        }
        boolean isPcOff = e.fixed != null
                && (e.fixed.system == HostStore.SystemKind.LINUX || e.fixed.system == HostStore.SystemKind.WINDOWS)
                && e.otherOsActive == HostStore.SystemKind.UNKNOWN;
        String label = isPcOff ? "APAGADA" : "NO DISPONIBLE";
        return Ui.statusChip(context, label, s.cardStrong, s.inkMuted, s.inkFaint, null);
    }

    private LinearLayout osChip(HostStore.SystemKind os, Sky s) {
        String label;
        int bg;
        int fg;
        switch (os) {
            case MAC:
                label = "MAC";
                bg = Sky.alpha(Sky.TOPIC_MAC, 0.24f);
                fg = s.ink;
                break;
            case WINDOWS:
                label = "WINDOWS";
                bg = Sky.alpha(Sky.TOPIC_WINDOWS, 0.22f);
                fg = s.infoInk;
                break;
            case LINUX:
                label = "LINUX";
                bg = Sky.alpha(Sky.TOPIC_COMPUTERS, 0.22f);
                fg = s.infoInk;
                break;
            default:
                label = "RED";
                bg = s.cardStrong;
                fg = s.inkMuted;
                break;
        }
        return Ui.statusChip(context, label, bg, fg, 0, osIcon(os));
    }

    private LinearLayout modeChip(ComputerEntry.ModeKind mode, Sky s) {
        if (mode == ComputerEntry.ModeKind.BOTH) {
            return Ui.statusChip(context, "ESPACIO · ESPEJO", Sky.alpha(Sky.TOPIC_TV, 0.20f),
                    s.dark ? 0xFFCDB4FF : 0xFF5D34A6, 0, Glyph.Kind.WORKSPACE);
        }
        if (mode == ComputerEntry.ModeKind.WORKSPACE) {
            return Ui.statusChip(context, "ESPACIO", Sky.alpha(Sky.TOPIC_TV, 0.20f),
                    s.dark ? 0xFFCDB4FF : 0xFF5D34A6, 0, Glyph.Kind.WORKSPACE);
        }
        return Ui.statusChip(context, "ESPEJO", Sky.alpha(Sky.TOPIC_NETWORK, 0.20f),
                s.infoInk, 0, Glyph.Kind.MIRROR);
    }

    public static Glyph.Kind osIcon(HostStore.SystemKind os) {
        switch (os) {
            case MAC: return Glyph.Kind.APPLE;
            case WINDOWS: return Glyph.Kind.WINDOWS;
            case LINUX: return Glyph.Kind.LINUX;
            default: return Glyph.Kind.MONITOR;
        }
    }

    public static int osColor(HostStore.SystemKind os) {
        switch (os) {
            case MAC: return Sky.TOPIC_MAC;
            case WINDOWS: return Sky.TOPIC_WINDOWS;
            case LINUX: return Sky.TOPIC_COMPUTERS;
            default: return Sky.TOPIC_NETWORK;
        }
    }
}
