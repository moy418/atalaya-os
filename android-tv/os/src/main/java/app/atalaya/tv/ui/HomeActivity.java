package app.atalaya.tv.ui;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Rect;
import android.content.Context;
import android.os.Bundle;
import android.text.TextUtils;
import android.text.format.DateFormat;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.Date;
import java.util.List;

import app.atalaya.tv.R;
import app.atalaya.tv.net.HostStore;

/**
 * Atalaya OS for Android TV: sky header (with the iPhone companion code), computer
 * picker row, Agregar por IP card,
 * and "Agregar por IP" entry point.
 */
public final class HomeActivity extends Activity {
    @Override protected void attachBaseContext(Context base) {
        super.attachBaseContext(ScreenFit.wrap(base));
    }

    private HostStore store;
    private HomeMonitor monitor;
    private ComputerCardView cardFactory;
    private HomeDialogs dialogs;
    private String lastSignature;

    private SkyView sky;
    private HorizontalScrollView scroll;
    private LinearLayout row, heroEyebrowHost, companionCard, companionCodeBox, companionHeaderHost;
    private TextView wordmark, tvTag, greeting, clock, heroTitle, companionSub, hint;
    private Tile addCard;
    private FrameLayout root;
    private String focusId;
    private String pendingHostTarget;
    private boolean autoFocusedAdd;
    private boolean rebuilding;
    private final Runnable clockTick = new Runnable() {
        @Override public void run() {
            clock.setText(DateFormat.getTimeFormat(HomeActivity.this).format(new Date()));
            clock.postDelayed(this, 15_000);
        }
    };

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        store = HostStore.get(this);
        Intent intent = getIntent();
        if (intent.hasExtra("diag")) store.setShowStats(intent.getBooleanExtra("diag", false));
        app.atalaya.tv.L.loud = store.showStats();

        ComputerEntry.EndpointOverrides overrides = ComputerEntry.EndpointOverrides.fromIntent(intent);
        monitor = new HomeMonitor(this, store, overrides, this::rebuildIfChanged);
        cardFactory = new ComputerCardView(this);
        build();
        float hour = intent.getFloatExtra("hour", -1);
        if (hour >= 0) sky.setHour(hour);
        captureHostTarget(intent);
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        captureHostTarget(intent);
        tryOpenPendingTarget(monitor.entries());
    }

    private void captureHostTarget(Intent intent) {
        if (intent == null || intent.getData() == null) return;
        String h = intent.getData().getQueryParameter("host");
        if (h != null && !h.trim().isEmpty()) {
            pendingHostTarget = h.trim().toLowerCase(java.util.Locale.ROOT);
        }
    }

    private void tryOpenPendingTarget(List<ComputerEntry> list) {
        if (pendingHostTarget == null) return;
        ComputerEntry match = null;
        if ("pc".equals(pendingHostTarget)) {
            ComputerEntry win = findByKey(list, HostStore.FIXED_WINDOWS_ID);
            ComputerEntry lin = findByKey(list, HostStore.FIXED_LINUX_ID);
            if (win != null && win.online) match = win;
            else if (lin != null && lin.online) match = lin;
            else if (monitor.isInitialProbeDone()) {
                focusId = HostStore.FIXED_LINUX_ID;
                pendingHostTarget = null;
                return;
            }
        } else {
            String key = "mac".equals(pendingHostTarget) ? HostStore.FIXED_MAC_ID
                    : "windows".equals(pendingHostTarget) ? HostStore.FIXED_WINDOWS_ID
                    : "linux".equals(pendingHostTarget) ? HostStore.FIXED_LINUX_ID : null;
            if (key == null) {
                pendingHostTarget = null;
                return;
            }
            ComputerEntry cand = findByKey(list, key);
            if (cand != null && cand.online) {
                match = cand;
            } else if (monitor.isInitialProbeDone()) {
                focusId = key;
                pendingHostTarget = null;
                return;
            }
        }
        if (match != null) {
            pendingHostTarget = null;
            focusId = match.focusKey;
            openEntry(match, match.fixed != null ? match.fixed.mirrorPort : match.port);
        }
    }

    private static ComputerEntry findByKey(List<ComputerEntry> list, String key) {
        for (ComputerEntry e : list) if (key.equals(e.focusKey)) return e;
        return null;
    }

    private void build() {
        root = new FrameLayout(this);
        sky = new SkyView(this);
        root.addView(sky, new FrameLayout.LayoutParams(-1, -1));
        Sky s = sky.sky();

        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setPadding(Ui.dp(this, 48), Ui.dp(this, 24), Ui.dp(this, 48), Ui.dp(this, 16));
        col.setClipChildren(false);
        col.setClipToPadding(false);

        // Top bar: TV icon tile + Atalaya OS wordmark + greeting · clock
        LinearLayout header = new LinearLayout(this);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.addView(Ui.iconTile(this, Glyph.Kind.TV, Sky.TOPIC_TV, 32));
        wordmark = Ui.condensedTitle(this, "Atalaya OS", 23, s.ink);
        LinearLayout.LayoutParams wl = new LinearLayout.LayoutParams(-2, -2);
        wl.leftMargin = Ui.dp(this, 11);
        header.addView(wordmark, wl);

        tvTag = Ui.text(this, "TV", 11.5f, Ui.bodyBold(this), s.inkMuted);
        tvTag.setLetterSpacing(0.06f);
        tvTag.setPadding(Ui.dp(this, 8), Ui.dp(this, 3), Ui.dp(this, 8), Ui.dp(this, 3));
        tvTag.setBackground(Ui.flatCardBg(this, s.cardStrong, 999));
        LinearLayout.LayoutParams tvl = new LinearLayout.LayoutParams(-2, -2);
        tvl.leftMargin = Ui.dp(this, 10);
        header.addView(tvTag, tvl);

        header.addView(new View(this), new LinearLayout.LayoutParams(0, 1, 1));

        // Phone companion code chip (port 48100). Hidden in the public beta: no phone app pairs with it yet.
        companionCard = new LinearLayout(this);
        companionCard.setOrientation(LinearLayout.HORIZONTAL);
        companionCard.setGravity(Gravity.CENTER_VERTICAL);
        companionCard.setPadding(Ui.dp(this, 12), Ui.dp(this, 5), Ui.dp(this, 14), Ui.dp(this, 5));
        companionCard.setBackground(Ui.flatCardBg(this, s.cardStrong, 999));
        companionHeaderHost = new LinearLayout(this);   // phone glyph
        companionHeaderHost.addView(Ui.iconTile(this, Glyph.Kind.PHONE, Sky.TOPIC_TV, 22));
        companionCard.addView(companionHeaderHost);
        companionSub = Ui.text(this, "iPhone", 13, Ui.bodySemi(this), s.inkMuted);
        LinearLayout.LayoutParams csl = new LinearLayout.LayoutParams(-2, -2);
        csl.leftMargin = Ui.dp(this, 8);
        companionCard.addView(companionSub, csl);
        companionCodeBox = new LinearLayout(this);
        TextView codeTv = Ui.bigNumber(this, spaced(store.companionCode()), 18, s.ink);
        companionCodeBox.addView(codeTv);
        companionCodeBox.setTag(codeTv);
        LinearLayout.LayoutParams cbl = new LinearLayout.LayoutParams(-2, -2);
        cbl.leftMargin = Ui.dp(this, 8);
        companionCard.addView(companionCodeBox, cbl);
        LinearLayout.LayoutParams chl = new LinearLayout.LayoutParams(-2, -2);
        chl.rightMargin = Ui.dp(this, 18);
        companionCard.setVisibility(View.GONE);
        header.addView(companionCard, chl);

        greeting = Ui.text(this, s.greeting, 15, Ui.bodySemi(this), s.inkMuted);
        header.addView(greeting);
        clock = Ui.bigNumber(this, "", 24, s.ink);
        LinearLayout.LayoutParams ckl = new LinearLayout.LayoutParams(-2, -2);
        ckl.leftMargin = Ui.dp(this, 14);
        header.addView(clock, ckl);
        col.addView(header);

        // Hero section header
        heroEyebrowHost = new LinearLayout(this);
        heroEyebrowHost.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams hel = new LinearLayout.LayoutParams(-1, -2);
        hel.topMargin = Ui.dp(this, 14);
        col.addView(heroEyebrowHost, hel);

        heroTitle = Ui.condensedTitle(this, "¿A qué computadora te conectas?", 32, s.ink);
        LinearLayout.LayoutParams htl = new LinearLayout.LayoutParams(-2, -2);
        htl.topMargin = Ui.dp(this, 4);
        col.addView(heroTitle, htl);

        // Horizontal computer cards row (full-bleed width with symmetric 48dp visual margins)
        scroll = new HorizontalScrollView(this) {
            @Override protected int computeScrollDeltaToGetChildRectOnScreen(Rect rect) {
                return 0;
            }
        };
        scroll.setHorizontalScrollBarEnabled(false);
        scroll.setFocusable(false);
        scroll.setDescendantFocusability(ViewGroup.FOCUS_AFTER_DESCENDANTS);
        scroll.setClipChildren(false);
        scroll.setClipToPadding(false);
        int edgePad = Ui.dp(this, 43); // + 5dp Tile haloPad = 48dp (96px) visual margin on both sides
        scroll.setPadding(edgePad, Ui.dp(this, 10), edgePad, Ui.dp(this, 10));
        row = new LinearLayout(this);
        row.setClipChildren(false);
        row.setClipToPadding(false);
        scroll.addView(row);
        LinearLayout.LayoutParams sl = new LinearLayout.LayoutParams(-1, -2);
        sl.topMargin = Ui.dp(this, 8);
        sl.leftMargin = -Ui.dp(this, 48);
        sl.rightMargin = -Ui.dp(this, 48);
        col.addView(scroll, sl);

        // Bottom row below cards: "Agregar por IP" card
        LinearLayout bottomRow = new LinearLayout(this);
        bottomRow.setOrientation(LinearLayout.HORIZONTAL);
        bottomRow.setGravity(Gravity.CENTER_VERTICAL);
        bottomRow.setClipChildren(false);
        bottomRow.setClipToPadding(false);
        LinearLayout.LayoutParams brl = new LinearLayout.LayoutParams(-1, -2);
        brl.topMargin = Ui.dp(this, 8);



        addCard = cardFactory.buildAddCard(
                s,
                () -> { if (!rebuilding && !autoFocusedAdd) focusId = "add"; },
                () -> {
                    startActivity(new Intent(this, AddHostActivity.class));
                    overridePendingTransition(R.anim.enter, R.anim.exit);
                }
        );
        addCard.setNextFocusRightId(R.id.home_add_ip);
        addCard.setNextFocusLeftId(R.id.home_add_ip);
        LinearLayout.LayoutParams acl = new LinearLayout.LayoutParams(Ui.dp(this, 360), Ui.dp(this, 104));
        bottomRow.addView(addCard, acl);
        col.addView(bottomRow, brl);

        hint = Ui.text(this, "", 13, Ui.bodyMedium(this), s.inkMuted);
        hint.setSingleLine(true);
        LinearLayout.LayoutParams hl = new LinearLayout.LayoutParams(-2, -2);
        hl.topMargin = Ui.dp(this, 6);
        col.addView(hint, hl);

        root.addView(col, new FrameLayout.LayoutParams(-1, -1));
        setContentView(root);

        dialogs = new HomeDialogs(this, root, new HomeDialogs.Host() {
            @Override public void onForgetHost(ComputerEntry e) {
                if (e.fixed != null) {
                    store.unpairFixed(e.fixed, e.address);
                } else {
                    store.remove(e.savedId);
                    focusId = null;
                }
            }

            @Override public void onDialogClosed() {
                rebuildRow();
            }
        });

        applySky(s);
        sky.setOnSkyChange(ns -> {
            applySky(ns);
            rebuildRow();
        });
    }

    private void applySky(Sky s) {
        wordmark.setTextColor(s.ink);
        tvTag.setTextColor(s.inkMuted);
        tvTag.setBackground(Ui.flatCardBg(this, s.cardStrong, 999));
        greeting.setText(s.greeting);
        greeting.setTextColor(s.inkMuted);
        clock.setTextColor(s.ink);
        heroTitle.setTextColor(s.ink);
        companionCard.setBackground(Ui.flatCardBg(this, s.cardStrong, 999));
        companionSub.setTextColor(s.inkMuted);
        if (companionCodeBox.getTag() instanceof TextView) {
            ((TextView) companionCodeBox.getTag()).setTextColor(s.ink);
        }
        addCard.colors(s.card, s.ink, s.inkMuted);
        addCard.focusColors(s.cardFocus, s.ink, s.inkMuted);
        addCard.border(s.focusBorder, s.focusHalo);
        hint.setTextColor(s.inkMuted);
    }

    static String spaced(String code) {
        return code.length() == 6 ? code.substring(0, 3) + " " + code.substring(3) : code;
    }

    @Override protected void onStart() {
        super.onStart();
        monitor.start();
        clock.post(clockTick);
        rebuildIfChanged();
    }

    @Override protected void onStop() {
        monitor.stop();
        clock.removeCallbacks(clockTick);
        super.onStop();
    }

    private void rebuildIfChanged() {
        List<ComputerEntry> list = monitor.entries();
        tryOpenPendingTarget(list);
        String sig = ComputerEntry.signature(list, monitor.isInitialProbeDone(), sky.sky().dark);
        if (sig.equals(lastSignature)) return;
        lastSignature = sig;
        rebuildRowWith(list);
    }

    private void rebuildRow() {
        List<ComputerEntry> list = monitor.entries();
        lastSignature = ComputerEntry.signature(list, monitor.isInitialProbeDone(), sky.sky().dark);
        rebuildRowWith(list);
    }

    private void rebuildRowWith(List<ComputerEntry> list) {
        rebuilding = true;
        try {
            Sky s = sky.sky();
            row.removeAllViews();
            int onlineCount = 0;
            for (ComputerEntry e : list) if (e.online) onlineCount++;
            String trailing = !monitor.isInitialProbeDone() && onlineCount == 0
                    ? "Comprobando disponibilidad…"
                    : onlineCount > 0 ? onlineCount + " en línea"
                    : "Ninguna en línea";
            heroEyebrowHost.removeAllViews();
            heroEyebrowHost.addView(Ui.eyebrow(this, "COMPUTADORAS", Glyph.Kind.MONITOR, Sky.TOPIC_COMPUTERS, s.inkMuted, trailing));

            View toFocus = null;
            if ("add".equals(focusId)) toFocus = addCard;

            List<Tile> tiles = new ArrayList<>();
            for (int i = 0; i < list.size(); i++) {
                ComputerEntry e = list.get(i);
                Tile t = cardFactory.buildComputerCard(e, s, monitor.isInitialProbeDone(), cardCallbacks);
                t.setId(View.generateViewId());
                final String key = e.focusKey;
                t.setTag(key);
                t.onFocus(() -> {
                    if (!rebuilding) {
                        focusId = key;
                        addCard.setNextFocusUpId(t.getId());
                    }
                    ensureCardVisible(t);
                });
                if (key.equals(focusId)) toFocus = t;
                tiles.add(t);
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(Ui.dp(this, 284), Ui.dp(this, 182));
                lp.rightMargin = i == list.size() - 1 ? 0 : Ui.dp(this, 11);
                row.addView(t, lp);
            }

            if (tiles.isEmpty()) {
                addCard.setNextFocusUpId(R.id.home_add_ip);
                autoFocusedAdd = true;
                toFocus = addCard;
            } else {
                autoFocusedAdd = false;
                for (int i = 0; i < tiles.size(); i++) {
                    Tile cur = tiles.get(i);
                    cur.setNextFocusUpId(cur.getId());
                    cur.setNextFocusDownId(R.id.home_add_ip);
                    cur.setNextFocusLeftId(i == 0 ? cur.getId() : tiles.get(i - 1).getId());
                    cur.setNextFocusRightId(i == tiles.size() - 1 ? cur.getId() : tiles.get(i + 1).getId());
                }
                if (toFocus == null) toFocus = tiles.get(0);
                if (toFocus != addCard) addCard.setNextFocusUpId(toFocus.getId());
                else addCard.setNextFocusUpId(tiles.get(0).getId());
            }

            final View f = toFocus;
            if (!dialogs.isShowing() && f != null) {
                f.requestFocus();
                f.post(() -> {
                    if (!dialogs.isShowing()) {
                        f.requestFocus();
                        if (f.getParent() == row) ensureCardVisible(f);
                    }
                });
            }

            hint.setText("OK elegir computadora  ·  Mantén OK sobre una emparejada o agregada para olvidarla");
        } finally {
            rebuilding = false;
        }
    }

    private final ComputerCardView.CardCallbacks cardCallbacks = new ComputerCardView.CardCallbacks() {
        @Override public void onClick(ComputerEntry e) {
            if (!e.online) {
                focusId = e.focusKey;
                dialogs.showUnavailable(e);
                return;
            }
            // One entry per computer: connect to the main port and let the PC choose (a screen sized to the TV).
            openEntry(e, e.fixed != null ? e.fixed.mirrorPort : e.port);
        }

        @Override public void onForget(ComputerEntry e) {
            focusId = e.focusKey;
            dialogs.showForget(e);
        }
    };

    private void ensureCardVisible(View card) {
        if (scroll == null) return;
        scroll.post(() -> {
            int vp = scroll.getWidth() - scroll.getPaddingLeft() - scroll.getPaddingRight();
            if (vp <= 0) return;
            int left = card.getLeft();
            int right = card.getRight();
            int sx = scroll.getScrollX();
            if (left < sx) {
                scroll.smoothScrollTo(left, 0);
            } else if (right > sx + vp) {
                scroll.smoothScrollTo(right - vp, 0);
            }
        });
    }

    private void openEntry(ComputerEntry e, int targetPort) {
        HostStore.Host h;
        if (e.fixed != null) {
            String displayName = targetPort == e.workspacePort ? "PC Linux · espacio" : e.fixed.name;
            h = store.upsertForFixed(e.fixed, e.address, targetPort, displayName);
        } else {
            h = e.saved ? store.find(e.savedId) : store.upsert(e.name, e.address, targetPort);
            if (h != null && e.online && !e.name.equals(h.name)) {
                h.name = e.name;
                store.update(h);
            }
        }
        if (h == null) return;
        Intent i = new Intent(this, SessionActivity.class);
        i.putExtra(SessionActivity.EXTRA_HOST, h.id);
        startActivity(i);
        overridePendingTransition(R.anim.enter, R.anim.exit);
    }

    @Override public boolean dispatchKeyEvent(KeyEvent e) {
        if (dialogs.handleKeyEvent(e)) return true;
        return super.dispatchKeyEvent(e);
    }
}
