package app.atalaya.tv.ui;

import android.app.Activity;
import android.content.Intent;
import android.graphics.drawable.GradientDrawable;
import android.content.Context;
import android.os.Bundle;
import android.view.Gravity;
import android.view.KeyEvent;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.util.Collections;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import app.atalaya.tv.R;
import app.atalaya.tv.net.HostStore;
import app.atalaya.tv.proto.Proto;

/** Manual address entry with a Atalaya D-pad number pad (supports optional :port and remote number keys). */
public final class AddHostActivity extends Activity {
    @Override protected void attachBaseContext(Context base) {
        super.attachBaseContext(ScreenFit.wrap(base));
    }

    private static final Pattern ADDR_RE = Pattern.compile("^(\\d{1,3}(?:\\.\\d{1,3}){3})(?::(\\d{1,5}))?$");

    private final StringBuilder address = new StringBuilder();
    private TextView field, error;
    private boolean caret = true;
    private final Runnable blink = new Runnable() {
        @Override public void run() {
            caret = !caret;
            render();
            field.postDelayed(this, 530);
        }
    };

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        address.append(subnetPrefix());

        FrameLayout root = new FrameLayout(this);
        SkyView sky = new SkyView(this);
        float hour = getIntent().getFloatExtra("hour", -1);
        if (hour >= 0) sky.setHour(hour);
        root.addView(sky, new FrameLayout.LayoutParams(-1, -1));
        Sky s = sky.sky();

        LinearLayout row = new LinearLayout(this);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(Ui.dp(this, 56), Ui.dp(this, 24), Ui.dp(this, 56), Ui.dp(this, 24));
        row.setClipChildren(false);
        row.setClipToPadding(false);

        LinearLayout left = new LinearLayout(this);
        left.setOrientation(LinearLayout.VERTICAL);
        left.setClipChildren(false);
        left.setClipToPadding(false);
        left.setPadding(0, 0, Ui.dp(this, 40), 0);

        left.addView(Ui.eyebrow(this, "AGREGAR POR IP", Glyph.Kind.WIFI, Sky.TOPIC_NETWORK, s.inkMuted, null));
        TextView title = Ui.condensedTitle(this, "Escribe su dirección IP", 36, s.ink);
        LinearLayout.LayoutParams tl = new LinearLayout.LayoutParams(-2, -2);
        tl.topMargin = Ui.dp(this, 6);
        left.addView(title, tl);

        TextView body = Ui.body(this, "La computadora necesita Atalaya abierto. Puedes agregar :puerto si usa otro (ej. 127.0.0.1:8765).", 15.5f, s.inkMuted);
        LinearLayout.LayoutParams bl = new LinearLayout.LayoutParams(Ui.dp(this, 440), -2);
        bl.topMargin = Ui.dp(this, 8);
        left.addView(body, bl);

        // IP display card
        LinearLayout fieldCard = new LinearLayout(this);
        fieldCard.setOrientation(LinearLayout.VERTICAL);
        fieldCard.setGravity(Gravity.CENTER_VERTICAL);
        fieldCard.setPadding(Ui.dp(this, 22), Ui.dp(this, 14), Ui.dp(this, 22), Ui.dp(this, 14));
        GradientDrawable fb = Ui.flatCardBg(this, s.cardStrong, 20);
        fb.setStroke(Ui.dp(this, 1.5f), Sky.alpha(s.ink, 0.22f));
        fieldCard.setBackground(fb);

        TextView fieldLbl = Ui.text(this, "DIRECCIÓN", 11, Ui.bodyBold(this), s.inkMuted);
        fieldLbl.setLetterSpacing(0.08f);
        fieldCard.addView(fieldLbl);

        field = Ui.bigNumber(this, "", 38, s.ink);
        field.setSingleLine(true);
        LinearLayout.LayoutParams fl = new LinearLayout.LayoutParams(-1, -2);
        fl.topMargin = Ui.dp(this, 4);
        fieldCard.addView(field, fl);

        LinearLayout.LayoutParams fcl = new LinearLayout.LayoutParams(Ui.dp(this, 440), Ui.dp(this, 94));
        fcl.topMargin = Ui.dp(this, 22);
        left.addView(fieldCard, fcl);

        error = Ui.text(this, "", 14.5f, Ui.bodySemi(this), s.badInk);
        LinearLayout.LayoutParams el = new LinearLayout.LayoutParams(Ui.dp(this, 440), -2);
        el.topMargin = Ui.dp(this, 8);
        left.addView(error, el);

        LinearLayout buttons = new LinearLayout(this);
        buttons.setClipChildren(false);
        buttons.setClipToPadding(false);
        Tile connect = Pill.makeOnSky(this, s, "Conectar", Glyph.Kind.CHECK, true);
        connect.setId(R.id.add_connect);
        Tile cancel = Pill.makeOnSky(this, s, "Cancelar", null, false);
        cancel.setId(R.id.add_cancel);
        connect.onClick(this::submit);
        cancel.onClick(this::finishBack);
        buttons.addView(connect, Pill.params(this));
        buttons.addView(cancel, Pill.params(this));
        LinearLayout.LayoutParams btl = new LinearLayout.LayoutParams(-2, -2);
        btl.topMargin = Ui.dp(this, 16);
        left.addView(buttons, btl);
        row.addView(left, new LinearLayout.LayoutParams(0, -2, 1));

        // Right column: Atalaya card NumPad + [: Puerto] [Limpiar] utility row
        LinearLayout right = new LinearLayout(this);
        right.setOrientation(LinearLayout.VERTICAL);
        right.setClipChildren(false);
        right.setClipToPadding(false);

        NumPad pad = new NumPad(this, s, ".", null, "Borrar", Glyph.Kind.BACKSPACE, new NumPad.Listener() {
            @Override public void onDigit(char d) { type(d); }
            @Override public void onLeft() { type('.'); }
            @Override public void onRight() { backspace(); }
        });
        right.addView(pad);

        LinearLayout utilRow = new LinearLayout(this);
        utilRow.setOrientation(LinearLayout.HORIZONTAL);
        utilRow.setClipChildren(false);
        utilRow.setClipToPadding(false);

        Tile colonBtn = utilTile(s, ":  Puerto", null);
        colonBtn.setId(R.id.add_colon);
        colonBtn.onClick(() -> type(':'));
        Tile clearBtn = utilTile(s, "Limpiar", Glyph.Kind.CLEAR);
        clearBtn.setId(R.id.add_clear);
        clearBtn.onClick(this::clearAddress);

        LinearLayout.LayoutParams ul1 = new LinearLayout.LayoutParams(0, Ui.dp(this, 54), 1f);
        ul1.rightMargin = Ui.dp(this, 4);
        utilRow.addView(colonBtn, ul1);
        utilRow.addView(clearBtn, new LinearLayout.LayoutParams(0, Ui.dp(this, 54), 1f));

        LinearLayout.LayoutParams url = new LinearLayout.LayoutParams(Ui.dp(this, 320), -2);
        url.topMargin = Ui.dp(this, 6);
        right.addView(utilRow, url);

        row.addView(right, new LinearLayout.LayoutParams(-2, -2));
        root.addView(row, new FrameLayout.LayoutParams(-1, -1));
        setContentView(root);

        // Explicit D-pad wiring so focus never escapes or gets lost
        for (Tile k : pad.leftColumnKeys()) k.setNextFocusLeftId(R.id.add_cancel);
        Tile[] bottom = pad.bottomRowKeys();
        bottom[0].setNextFocusDownId(R.id.add_colon);
        bottom[1].setNextFocusDownId(R.id.add_colon);
        bottom[2].setNextFocusDownId(R.id.add_clear);

        colonBtn.setNextFocusUpId(bottom[0].getId());
        colonBtn.setNextFocusLeftId(R.id.add_cancel);
        colonBtn.setNextFocusRightId(R.id.add_clear);
        colonBtn.setNextFocusDownId(R.id.add_colon);

        clearBtn.setNextFocusUpId(bottom[2].getId());
        clearBtn.setNextFocusLeftId(R.id.add_colon);
        clearBtn.setNextFocusRightId(R.id.add_clear);
        clearBtn.setNextFocusDownId(R.id.add_clear);

        connect.setNextFocusLeftId(R.id.add_connect);
        connect.setNextFocusRightId(R.id.add_cancel);
        connect.setNextFocusUpId(R.id.add_connect);
        connect.setNextFocusDownId(R.id.add_connect);

        cancel.setNextFocusLeftId(R.id.add_connect);
        cancel.setNextFocusRightId(pad.firstKey().getId());
        cancel.setNextFocusUpId(R.id.add_cancel);
        cancel.setNextFocusDownId(R.id.add_cancel);

        render();
        pad.firstKey().requestFocus();
    }

    private Tile utilTile(Sky s, String label, Glyph.Kind glyph) {
        Tile t = new Tile(this);
        t.focusStyle(Tile.FocusStyle.SOLID);
        t.setOrientation(LinearLayout.HORIZONTAL);
        t.setGravity(Gravity.CENTER);
        t.radius(Ui.dp(this, 16));
        t.focusScale(1.06f);
        t.colors(s.cardStrong, s.ink, s.inkMuted);
        t.focusColors(s.solidFocusBg, s.solidFocusInk, s.solidFocusMuted);
        t.border(s.focusBorder, s.focusHalo);
        t.cardPadding(Ui.dp(this, 10), Ui.dp(this, 6), Ui.dp(this, 10), Ui.dp(this, 6));
        if (glyph != null) {
            Glyph g = t.ink(new Glyph(this, glyph));
            LinearLayout.LayoutParams gl = new LinearLayout.LayoutParams(Ui.dp(this, 17), Ui.dp(this, 17));
            gl.rightMargin = Ui.dp(this, 7);
            t.addView(g, gl);
        }
        TextView tv = t.ink(Ui.text(this, label, 15.5f, Ui.bodySemi(this), s.ink));
        tv.setSingleLine(true);
        t.addView(tv);
        return t;
    }

    @Override protected void onStart() { super.onStart(); field.post(blink); }
    @Override protected void onStop() { field.removeCallbacks(blink); super.onStop(); }

    private void type(char c) {
        if (c == ':' && (address.length() == 0 || address.indexOf(":") >= 0)) return;
        if (address.length() >= 21) return;
        address.append(c);
        error.setText("");
        caret = true;
        render();
    }

    private void backspace() {
        if (address.length() > 0) address.setLength(address.length() - 1);
        error.setText("");
        render();
    }

    private void clearAddress() {
        address.setLength(0);
        error.setText("");
        caret = true;
        render();
    }

    private void render() {
        field.setText(address + (caret ? "|" : " "));
    }

    private void submit() {
        String a = address.toString().trim();
        Matcher m = ADDR_RE.matcher(a);
        if (!m.matches()) {
            error.setText("Escribe una IP completa, como 192.168.1.20");
            return;
        }
        String ip = m.group(1);
        for (String part : ip.split("\\.")) {
            if (Integer.parseInt(part) > 255) {
                error.setText("Cada número de la IP va de 0 a 255");
                return;
            }
        }
        int port = Proto.DEFAULT_PORT;
        if (m.group(2) != null) {
            port = Integer.parseInt(m.group(2));
            if (port < 1 || port > 65535) {
                error.setText("El puerto debe ir de 1 a 65535");
                return;
            }
        }
        HostStore store = HostStore.get(this);
        HostStore.Host h = store.upsert(ip, ip, port);
        Intent i = new Intent(this, SessionActivity.class);
        i.putExtra(SessionActivity.EXTRA_HOST, h.id);
        startActivity(i);
        overridePendingTransition(R.anim.enter, R.anim.exit);
        finish();
    }

    private void finishBack() {
        finish();
        overridePendingTransition(R.anim.back_enter, R.anim.back_exit);
    }

    @Override public boolean onKeyDown(int keyCode, KeyEvent e) {
        if (keyCode >= KeyEvent.KEYCODE_0 && keyCode <= KeyEvent.KEYCODE_9) { type((char) ('0' + keyCode - KeyEvent.KEYCODE_0)); return true; }
        if (keyCode >= KeyEvent.KEYCODE_NUMPAD_0 && keyCode <= KeyEvent.KEYCODE_NUMPAD_9) { type((char) ('0' + keyCode - KeyEvent.KEYCODE_NUMPAD_0)); return true; }
        if (keyCode == KeyEvent.KEYCODE_PERIOD || keyCode == KeyEvent.KEYCODE_NUMPAD_DOT) { type('.'); return true; }
        if (keyCode == KeyEvent.KEYCODE_SEMICOLON || e.getUnicodeChar() == ':') { type(':'); return true; }
        if (keyCode == KeyEvent.KEYCODE_DEL) { backspace(); return true; }
        if (keyCode == KeyEvent.KEYCODE_BACK) { finishBack(); return true; }
        return super.onKeyDown(keyCode, e);
    }

    /** "192.168.1." (for example) from the TV's own address, so usually only the last number is missing. */
    static String subnetPrefix() {
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InetAddress a : Collections.list(ni.getInetAddresses())) {
                    if (a instanceof Inet4Address && a.isSiteLocalAddress()) {
                        String s = a.getHostAddress();
                        return s.substring(0, s.lastIndexOf('.') + 1);
                    }
                }
            }
        } catch (Exception ignored) {
        }
        return "";
    }
}
