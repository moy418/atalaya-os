package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Rect;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

import app.atalaya.tv.net.HostConnection;

/**
 * Full-screen scrollable Apps picker overlay listing open windows and installed apps on the host.
 */
public final class AppsPanel {
    public interface Callbacks {
        void onRequestLists();
        void onFocusApp(HostConnection.OpenApp app);
        void onLaunchApp(HostConnection.InstalledApp app);
        void onHidden(boolean restoreFocus);
    }

    private static final int[] APP_BADGE_COLORS = {
            Sky.TOPIC_COMPUTERS, Sky.TOPIC_NETWORK, Sky.TOPIC_TV, Sky.OK, Sky.WARN, Sky.TOPIC_MAC
    };

    private final Context context;
    private final Callbacks callbacks;

    private final LinearLayout root;
    private final ScrollView scroll;
    private final LinearLayout scrollContent;
    private final TextView hostLabel;

    private List<HostConnection.OpenApp> openApps;
    private List<HostConnection.InstalledApp> installedApps;
    private String focusKey;
    private boolean backDownInApps;
    private boolean autoFocus;

    public AppsPanel(Context context, Callbacks callbacks) {
        this.context = context;
        this.callbacks = callbacks;

        root = new LinearLayout(context);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setDescendantFocusability(ViewGroup.FOCUS_AFTER_DESCENDANTS);
        root.setClipChildren(false);
        root.setClipToPadding(false);
        GradientDrawable bg = Ui.flatCardBg(context, Sky.PANEL, 26);
        bg.setStroke(Ui.dp(context, 1), 0x22FFFFFF);
        root.setBackground(bg);
        root.setPadding(Ui.dp(context, 26), Ui.dp(context, 20), Ui.dp(context, 26), Ui.dp(context, 16));

        LinearLayout head = new LinearLayout(context);
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.addView(Ui.iconTile(context, Glyph.Kind.APPS, Sky.TOPIC_COMPUTERS, 36));

        TextView title = Ui.condensedTitle(context, "Apps", 26, Sky.PANEL_INK);
        LinearLayout.LayoutParams tl = new LinearLayout.LayoutParams(-2, -2);
        tl.leftMargin = Ui.dp(context, 12);
        head.addView(title, tl);

        hostLabel = Ui.text(context, "", 14.5f, Ui.bodyMedium(context), Sky.PANEL_MUTED);
        LinearLayout.LayoutParams hl = new LinearLayout.LayoutParams(-2, -2);
        hl.leftMargin = Ui.dp(context, 12);
        head.addView(hostLabel, hl);

        head.addView(new View(context), new LinearLayout.LayoutParams(0, 1, 1));

        TextView hint = Ui.text(context, "OK elegir  ·  Atrás volver", 13.5f, Ui.bodyMedium(context), Sky.PANEL_MUTED);
        head.addView(hint);
        root.addView(head, new LinearLayout.LayoutParams(-1, -2));

        scroll = new ScrollView(context) {
            @Override protected int computeScrollDeltaToGetChildRectOnScreen(Rect rect) {
                return 0;
            }
        };
        scroll.setFocusable(false);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setDescendantFocusability(ViewGroup.FOCUS_AFTER_DESCENDANTS);
        scroll.setClipChildren(true);
        scroll.setClipToPadding(true);
        int edgePad = Ui.dp(context, 8);
        scroll.setPadding(edgePad, Ui.dp(context, 10), edgePad, Ui.dp(context, 14));

        scrollContent = new LinearLayout(context);
        scrollContent.setOrientation(LinearLayout.VERTICAL);
        scrollContent.setClipChildren(false);
        scrollContent.setClipToPadding(false);
        scroll.addView(scrollContent, new FrameLayout.LayoutParams(-1, -2));

        LinearLayout.LayoutParams sl = new LinearLayout.LayoutParams(-1, 0, 1f);
        sl.topMargin = Ui.dp(context, 10);
        sl.leftMargin = -edgePad;
        sl.rightMargin = -edgePad;
        root.addView(scroll, sl);

        root.setVisibility(View.GONE);
    }

    public LinearLayout view() {
        return root;
    }

    public FrameLayout.LayoutParams layoutParams() {
        FrameLayout.LayoutParams apl = new FrameLayout.LayoutParams(-1, -1);
        apl.leftMargin = Ui.dp(context, 28);
        apl.rightMargin = Ui.dp(context, 28);
        apl.topMargin = Ui.dp(context, 20);
        apl.bottomMargin = Ui.dp(context, 20);
        return apl;
    }

    public boolean isVisible() {
        return root != null && root.getVisibility() == View.VISIBLE;
    }

    public void clearData() {
        openApps = null;
        installedApps = null;
    }

    public void setOpenApps(List<HostConnection.OpenApp> apps) {
        this.openApps = apps;
        if (isVisible()) rebuild();
    }

    public void setInstalledApps(List<HostConnection.InstalledApp> apps) {
        this.installedApps = apps;
        if (isVisible()) rebuild();
    }

    public void open(String hostName) {
        focusKey = null;
        backDownInApps = false;
        if (hostLabel != null) hostLabel.setText(hostName);
        root.setVisibility(View.VISIBLE);
        root.setTranslationY(Ui.dp(context, 40));
        root.setAlpha(0f);
        root.animate().translationY(0).alpha(1f).setDuration(180).start();
        rebuild();
        callbacks.onRequestLists();
        callbacks.onHidden(false);
    }

    public void hide(boolean restoreFocus) {
        if (!isVisible()) return;
        root.animate().cancel();
        if (!restoreFocus) {
            root.setVisibility(View.GONE);
            callbacks.onHidden(false);
            return;
        }
        root.animate().translationY(Ui.dp(context, 40)).alpha(0f).setDuration(150)
                .withEndAction(() -> {
                    root.setVisibility(View.GONE);
                    callbacks.onHidden(false);
                }).start();
        callbacks.onHidden(true);
    }

    public boolean handleKeyEvent(KeyEvent e) {
        int k = e.getKeyCode();
        boolean isDown = e.getAction() == KeyEvent.ACTION_DOWN;
        if (k == KeyEvent.KEYCODE_BACK || k == KeyEvent.KEYCODE_BUTTON_B) {
            if (isDown && e.getRepeatCount() == 0) backDownInApps = true;
            else if (!isDown && backDownInApps) { backDownInApps = false; hide(true); }
            return true;
        }
        if (PointerController.isMenu(k)) {
            if (!isDown) hide(true);
            return true;
        }
        return false;
    }

    private void rebuild() {
        scrollContent.removeAllViews();
        List<List<Tile>> navRows = new ArrayList<>();
        Tile toFocus = null;

        String openTrailing = openApps == null ? "Cargando…"
                : openApps.size() + (openApps.size() == 1 ? " ventana" : " ventanas");
        scrollContent.addView(Ui.eyebrow(context, "ABIERTAS", Glyph.Kind.WINDOW, Sky.OK, Sky.PANEL_MUTED, openTrailing));

        if (openApps == null) {
            toFocus = addPlaceholder("Buscando ventanas abiertas…");
        } else if (openApps.isEmpty()) {
            toFocus = addPlaceholder("No hay ventanas abiertas.");
        } else {
            toFocus = addOpenAppGrid(openApps, navRows, toFocus);
        }

        String instTrailing = installedApps == null ? "Cargando…" : installedApps.size() + " apps";
        LinearLayout instHeader = Ui.eyebrow(context, "ABRIR APP", Glyph.Kind.APPS, Sky.TOPIC_COMPUTERS, Sky.PANEL_MUTED, instTrailing);
        LinearLayout.LayoutParams ihl = new LinearLayout.LayoutParams(-1, -2);
        ihl.topMargin = Ui.dp(context, 18);
        scrollContent.addView(instHeader, ihl);

        if (installedApps == null) {
            addPlaceholder("Buscando aplicaciones…");
        } else if (installedApps.isEmpty()) {
            addPlaceholder("No se encontraron aplicaciones.");
        } else {
            toFocus = addInstalledAppGrid(installedApps, navRows, toFocus);
        }

        wireGridFocus(navRows);
        if (toFocus == null && !navRows.isEmpty() && !navRows.get(0).isEmpty()) {
            toFocus = navRows.get(0).get(0);
        }
        final Tile focusTarget = toFocus;
        if (focusTarget != null) {
            focusTarget.post(() -> {
                autoFocus = true;
                try {
                    focusTarget.requestFocus();
                } finally {
                    autoFocus = false;
                }
                ensureCardVisible(focusTarget);
            });
        }
    }

    private Tile addPlaceholder(String msg) {
        TextView tv = Ui.text(context, msg, 15.5f, Ui.bodyMedium(context), Sky.PANEL_MUTED);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, -2);
        lp.topMargin = Ui.dp(context, 10);
        scrollContent.addView(tv, lp);
        return null;
    }

    private Tile addOpenAppGrid(List<HostConnection.OpenApp> list, List<List<Tile>> navRows, Tile currentFocus) {
        final int cols = 3;
        Tile focus = currentFocus;
        for (int i = 0; i < list.size(); i += cols) {
            LinearLayout row = new LinearLayout(context);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setClipChildren(false);
            row.setClipToPadding(false);
            List<Tile> rowTiles = new ArrayList<>();
            for (int c = 0; c < cols; c++) {
                int idx = i + c;
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, Ui.dp(context, 90), 1f);
                if (c < cols - 1) lp.rightMargin = Ui.dp(context, 10);
                if (idx < list.size()) {
                    HostConnection.OpenApp app = list.get(idx);
                    String key = "open:" + app.pid + ":" + app.address;
                    Tile tile = openAppTile(app, key);
                    row.addView(tile, lp);
                    rowTiles.add(tile);
                    if (key.equals(focusKey)) focus = tile;
                } else {
                    row.addView(new View(context), lp);
                }
            }
            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
            rlp.topMargin = Ui.dp(context, 10);
            scrollContent.addView(row, rlp);
            navRows.add(rowTiles);
        }
        return focus;
    }

    private Tile addInstalledAppGrid(List<HostConnection.InstalledApp> list, List<List<Tile>> navRows, Tile currentFocus) {
        final int cols = 3;
        Tile focus = currentFocus;
        for (int i = 0; i < list.size(); i += cols) {
            LinearLayout row = new LinearLayout(context);
            row.setOrientation(LinearLayout.HORIZONTAL);
            row.setClipChildren(false);
            row.setClipToPadding(false);
            List<Tile> rowTiles = new ArrayList<>();
            for (int c = 0; c < cols; c++) {
                int idx = i + c;
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, Ui.dp(context, 76), 1f);
                if (c < cols - 1) lp.rightMargin = Ui.dp(context, 10);
                if (idx < list.size()) {
                    HostConnection.InstalledApp app = list.get(idx);
                    String key = "inst:" + app.id;
                    Tile tile = installedAppTile(app, key);
                    row.addView(tile, lp);
                    rowTiles.add(tile);
                    if (key.equals(focusKey)) focus = tile;
                } else {
                    row.addView(new View(context), lp);
                }
            }
            LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2);
            rlp.topMargin = Ui.dp(context, 10);
            scrollContent.addView(row, rlp);
            navRows.add(rowTiles);
        }
        return focus;
    }

    private Tile openAppTile(HostConnection.OpenApp app, String key) {
        Tile t = new Tile(context);
        t.setId(View.generateViewId());
        t.focusStyle(Tile.FocusStyle.CARD);
        t.setOrientation(LinearLayout.HORIZONTAL);
        t.setGravity(Gravity.CENTER_VERTICAL);
        t.radius(Ui.dp(context, 18));
        t.focusScale(1.04f);
        t.cardPadding(Ui.dp(context, 14), Ui.dp(context, 12), Ui.dp(context, 14), Ui.dp(context, 12));
        t.colors(Sky.PANEL_CARD, Sky.PANEL_INK, Sky.PANEL_MUTED);
        t.focusColors(Sky.PANEL_FOCUS_BG, Sky.PANEL_FOCUS_INK, Sky.PANEL_FOCUS_MUTED);
        t.border(0xFFFFFFFF, 0xFFFFFFFF);
        if (app.onWorkspace) t.tint(Sky.OK, 0.14f);

        t.addView(app.icon != null ? realIcon(app.icon, 42)
                : Ui.iconTile(context, Glyph.Kind.WINDOW, app.onWorkspace ? Sky.OK : Sky.TOPIC_COMPUTERS, 42));

        LinearLayout textCol = new LinearLayout(context);
        textCol.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams tcl = new LinearLayout.LayoutParams(0, -2, 1f);
        tcl.leftMargin = Ui.dp(context, 12);

        LinearLayout nameRow = new LinearLayout(context);
        nameRow.setOrientation(LinearLayout.HORIZONTAL);
        nameRow.setGravity(Gravity.CENTER_VERTICAL);
        TextView nameTv = t.ink(Ui.condensedTitle(context, app.name, 18.5f, Sky.PANEL_INK));
        nameTv.setSingleLine(true);
        nameTv.setEllipsize(TextUtils.TruncateAt.END);
        nameRow.addView(nameTv, new LinearLayout.LayoutParams(0, -2, 1f));

        if (app.onWorkspace) {
            LinearLayout badge = Ui.statusChip(context, "AQUÍ", Sky.OK, 0xFF0A1F14, 0, null);
            LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(-2, -2);
            blp.leftMargin = Ui.dp(context, 6);
            nameRow.addView(badge, blp);
        }
        textCol.addView(nameRow, new LinearLayout.LayoutParams(-1, -2));

        String subText = app.title != null ? app.title.trim() : "";
        if (!subText.isEmpty() && !subText.equalsIgnoreCase(app.name)) {
            TextView titleTv = t.muted(Ui.text(context, subText, 14f, Ui.bodyMedium(context), Sky.PANEL_MUTED));
            titleTv.setSingleLine(true);
            titleTv.setEllipsize(TextUtils.TruncateAt.END);
            LinearLayout.LayoutParams ttlp = new LinearLayout.LayoutParams(-1, -2);
            ttlp.topMargin = Ui.dp(context, 3);
            textCol.addView(titleTv, ttlp);
        }
        t.addView(textCol, tcl);

        t.onFocus(() -> {
            if (!autoFocus) focusKey = key;
            ensureCardVisible(t);
        });
        t.onClick(() -> {
            callbacks.onFocusApp(app);
            hide(true);
        });
        return t;
    }

    private Tile installedAppTile(HostConnection.InstalledApp app, String key) {
        Tile t = new Tile(context);
        t.setId(View.generateViewId());
        t.focusStyle(Tile.FocusStyle.CARD);
        t.setOrientation(LinearLayout.HORIZONTAL);
        t.setGravity(Gravity.CENTER_VERTICAL);
        t.radius(Ui.dp(context, 18));
        t.focusScale(1.04f);
        t.cardPadding(Ui.dp(context, 14), Ui.dp(context, 10), Ui.dp(context, 14), Ui.dp(context, 10));
        t.colors(Sky.PANEL_CARD, Sky.PANEL_INK, Sky.PANEL_MUTED);
        t.focusColors(Sky.PANEL_FOCUS_BG, Sky.PANEL_FOCUS_INK, Sky.PANEL_FOCUS_MUTED);
        t.border(0xFFFFFFFF, 0xFFFFFFFF);

        t.addView(app.icon != null ? realIcon(app.icon, 40) : monogramTile(app.name));

        TextView nameTv = t.ink(Ui.condensedTitle(context, app.name, 17.5f, Sky.PANEL_INK));
        nameTv.setMaxLines(2);
        nameTv.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams nlp = new LinearLayout.LayoutParams(0, -2, 1f);
        nlp.leftMargin = Ui.dp(context, 12);
        t.addView(nameTv, nlp);

        t.onFocus(() -> {
            if (!autoFocus) focusKey = key;
            ensureCardVisible(t);
        });
        t.onClick(() -> {
            callbacks.onLaunchApp(app);
            hide(true);
        });
        return t;
    }

    /** The app's own icon from the PC, drawn crisp at the tile's size. */
    private View realIcon(Bitmap bmp, int sizeDp) {
        int px = Ui.dp(context, sizeDp);
        ImageView iv = new ImageView(context);
        iv.setImageBitmap(bmp);
        iv.setScaleType(ImageView.ScaleType.FIT_CENTER);
        iv.setLayoutParams(new LinearLayout.LayoutParams(px, px));
        return iv;
    }

    private FrameLayout monogramTile(String name) {
        int px = Ui.dp(context, 40);
        int topicColor = APP_BADGE_COLORS[Math.abs((name == null ? "" : name).hashCode()) % APP_BADGE_COLORS.length];
        FrameLayout box = new FrameLayout(context);
        box.setLayoutParams(new LinearLayout.LayoutParams(px, px));
        GradientDrawable bg = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{
                Sky.mix(topicColor, 0xFFFFFFFF, 0.16f),
                Sky.mix(topicColor, 0xFF000000, 0.10f)
        });
        bg.setCornerRadius(Ui.dp(context, 11));
        box.setBackground(bg);

        String letter = "?";
        if (name != null) {
            String trimmed = name.trim();
            if (!trimmed.isEmpty()) letter = trimmed.substring(0, 1).toUpperCase(Locale.ROOT);
        }
        TextView tv = Ui.condensedTitle(context, letter, 20f, 0xFFFFFFFF);
        tv.setGravity(Gravity.CENTER);
        box.addView(tv, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        return box;
    }

    private static void wireGridFocus(List<List<Tile>> rows) {
        for (int r = 0; r < rows.size(); r++) {
            List<Tile> row = rows.get(r);
            for (int c = 0; c < row.size(); c++) {
                Tile cur = row.get(c);
                cur.setNextFocusLeftId(c > 0 ? row.get(c - 1).getId() : cur.getId());
                cur.setNextFocusRightId(c + 1 < row.size() ? row.get(c + 1).getId() : cur.getId());
                if (r > 0) {
                    List<Tile> prev = rows.get(r - 1);
                    cur.setNextFocusUpId(prev.get(Math.min(c, prev.size() - 1)).getId());
                } else {
                    cur.setNextFocusUpId(cur.getId());
                }
                if (r + 1 < rows.size()) {
                    List<Tile> next = rows.get(r + 1);
                    cur.setNextFocusDownId(next.get(Math.min(c, next.size() - 1)).getId());
                } else {
                    cur.setNextFocusDownId(cur.getId());
                }
            }
        }
    }

    private void ensureCardVisible(View card) {
        if (scroll == null) return;
        scroll.post(() -> {
            int vp = scroll.getHeight() - scroll.getPaddingTop() - scroll.getPaddingBottom();
            if (vp <= 0 || !(card.getParent() instanceof View)) return;
            View row = (View) card.getParent();
            int top = row.getTop();
            int bottom = row.getBottom();
            int pad = Ui.dp(context, 16);
            int sy = scroll.getScrollY();
            if (top - pad < sy) {
                scroll.smoothScrollTo(0, Math.max(0, top - pad));
            } else if (bottom + pad > sy + vp) {
                scroll.smoothScrollTo(0, bottom + pad - vp);
            }
        });
    }
}
