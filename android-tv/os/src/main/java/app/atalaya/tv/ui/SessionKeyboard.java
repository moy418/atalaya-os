package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.View;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;

import app.atalaya.tv.proto.Keys;
import app.atalaya.tv.proto.Proto;

/**
 * Handles both the on-screen keyboard input bar (KbField) and physical USB/Bluetooth keyboards
 * connected directly to the TV.
 */
public final class SessionKeyboard {
    public interface Sink {
        void sendInput(String json);
        void tapKey(int macCode, int modifiers);
        void onHidden();
    }

    public static final class TextDiff {
        public final int deletes;
        public final String insert;

        public TextDiff(int deletes, String insert) {
            this.deletes = deletes;
            this.insert = insert;
        }
    }

    private final Context context;
    private final Handler main;
    private final Sink sink;
    private final LinearLayout bar;
    private final KbField field;

    public SessionKeyboard(Context context, Handler main, Sink sink) {
        this.context = context;
        this.main = main;
        this.sink = sink;

        bar = new LinearLayout(context);
        bar.setOrientation(LinearLayout.HORIZONTAL);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        GradientDrawable kb = new GradientDrawable();
        kb.setColor(Sky.PANEL);
        kb.setCornerRadius(Ui.dp(context, 22));
        kb.setStroke(Ui.dp(context, 1), 0x22FFFFFF);
        bar.setBackground(kb);
        bar.setPadding(Ui.dp(context, 18), Ui.dp(context, 10), Ui.dp(context, 22), Ui.dp(context, 10));
        bar.addView(Ui.iconTile(context, Glyph.Kind.KEYBOARD, Sky.TOPIC_COMPUTERS, 32));

        field = new KbField(context);
        field.setTextColor(Sky.PANEL_INK);
        field.setHintTextColor(Sky.PANEL_MUTED);
        field.setHint("Lo que escribas llega a la computadora");
        field.setTypeface(Ui.bodyMedium(context));
        field.setTextSize(19);
        field.setBackground(null);
        LinearLayout.LayoutParams kl = new LinearLayout.LayoutParams(Ui.dp(context, 560), -2);
        kl.leftMargin = Ui.dp(context, 12);
        bar.addView(field, kl);
        bar.setVisibility(View.GONE);
    }

    public LinearLayout view() {
        return bar;
    }

    public FrameLayout.LayoutParams layoutParams() {
        FrameLayout.LayoutParams kbl = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        kbl.topMargin = Ui.dp(context, 20);
        return kbl;
    }

    public boolean isVisible() {
        return bar != null && bar.getVisibility() == View.VISIBLE;
    }

    public void show() {
        field.reset();
        bar.setVisibility(View.VISIBLE);
        field.requestFocus();
        main.postDelayed(() -> {
            InputMethodManager imm = (InputMethodManager) context.getSystemService(Context.INPUT_METHOD_SERVICE);
            if (imm != null) imm.showSoftInput(field, InputMethodManager.SHOW_FORCED);
        }, 120);
    }

    public void hide() {
        if (bar == null || bar.getVisibility() != View.VISIBLE) return;
        InputMethodManager imm = (InputMethodManager) context.getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null) imm.hideSoftInputFromWindow(field.getWindowToken(), 0);
        bar.setVisibility(View.GONE);
        sink.onHidden();
    }

    /** A real keyboard plugged into the TV (not the remote): its keys go straight to the computer. */
    public static boolean isPhysicalKeyboard(KeyEvent e) {
        InputDevice d = e.getDevice();
        if (d == null || d.isVirtual()) return false;
        if (d.getKeyboardType() != InputDevice.KEYBOARD_TYPE_ALPHABETIC) return false;
        boolean[] has = d.hasKeys(KeyEvent.KEYCODE_Q, KeyEvent.KEYCODE_Z, KeyEvent.KEYCODE_SPACE);
        return has[0] && has[1] && has[2];
    }

    public boolean handlePhysicalKey(KeyEvent e) {
        int k = e.getKeyCode();
        if (!isPhysicalKeyboard(e) || k == KeyEvent.KEYCODE_BACK) return false;
        int mac = Keys.fromAndroid(k);
        if (mac < 0) return false;
        boolean isDown = e.getAction() == KeyEvent.ACTION_DOWN;
        if (e.getAction() == KeyEvent.ACTION_DOWN || e.getAction() == KeyEvent.ACTION_UP) {
            sink.sendInput(Proto.key(mac, isDown, Keys.modifiersFromAndroid(e.getMetaState())));
        }
        return true;
    }

    public static TextDiff diffText(String previous, String current) {
        int p = 0, max = Math.min(current.length(), previous.length());
        while (p < max && current.charAt(p) == previous.charAt(p)) p++;
        int deletes = previous.length() - p;
        String insert = current.length() > p ? current.substring(p) : "";
        return new TextDiff(deletes, insert);
    }

    /** EditText whose content is mirrored to the computer: new text is typed, removed text becomes Delete. */
    private final class KbField extends EditText {
        String last = "";
        boolean resetting;

        KbField(Context c) {
            super(c);
            setSingleLine(true);
            setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
            setImeOptions(EditorInfo.IME_ACTION_SEND | EditorInfo.IME_FLAG_NO_EXTRACT_UI | EditorInfo.IME_FLAG_NO_FULLSCREEN);
            addTextChangedListener(new TextWatcher() {
                @Override public void beforeTextChanged(CharSequence s, int a, int b, int c) {}
                @Override public void onTextChanged(CharSequence s, int a, int b, int c) {}
                @Override public void afterTextChanged(Editable s) {
                    if (resetting) return;
                    String now = s.toString();
                    TextDiff diff = diffText(last, now);
                    for (int i = 0; i < diff.deletes; i++) sink.tapKey(Keys.DELETE, 0);
                    if (!diff.insert.isEmpty()) sink.sendInput(Proto.text(diff.insert));
                    last = now;
                    if (now.length() > 120) reset();
                }
            });
            setOnEditorActionListener((v, action, ev) -> {
                sink.tapKey(Keys.RETURN, 0);
                reset();
                return true;
            });
        }

        void reset() {
            resetting = true;
            setText("");
            last = "";
            resetting = false;
        }

        @Override public boolean dispatchKeyEvent(KeyEvent e) {
            int k = e.getKeyCode();
            if (e.getAction() == KeyEvent.ACTION_DOWN) {
                if (k == KeyEvent.KEYCODE_DEL && length() == 0) { sink.tapKey(Keys.DELETE, 0); return true; }
                if (k == KeyEvent.KEYCODE_ENTER) { sink.tapKey(Keys.RETURN, 0); reset(); return true; }
            }
            return super.dispatchKeyEvent(e);
        }

        @Override public boolean onKeyPreIme(int keyCode, KeyEvent e) {
            if (keyCode == KeyEvent.KEYCODE_BACK && e.getAction() == KeyEvent.ACTION_UP) {
                hide();
                return true;
            }
            return super.onKeyPreIme(keyCode, e);
        }
    }
}
