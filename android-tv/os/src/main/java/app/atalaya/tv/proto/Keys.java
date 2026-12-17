package app.atalaya.tv.proto;

import android.util.SparseIntArray;
import android.view.KeyEvent;

/** Key code tables: Android KeyEvent and Windows virtual keys -> macOS virtual key codes (what Atalaya input uses). */
public final class Keys {
    private Keys() {}

    public static final int RETURN = 36, TAB = 48, SPACE = 49, DELETE = 51, ESCAPE = 53, FORWARD_DELETE = 117;
    public static final int HOME = 115, END = 119, PAGE_UP = 116, PAGE_DOWN = 121;
    public static final int LEFT = 123, RIGHT = 124, DOWN = 125, UP = 126;

    // a..z in alphabetical order
    private static final int[] LETTERS = {0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6};
    // 0..9
    private static final int[] DIGITS = {29, 18, 19, 20, 21, 23, 22, 26, 28, 25};
    private static final int[] KEYPAD = {82, 83, 84, 85, 86, 87, 88, 89, 91, 92};
    private static final int[] FKEYS = {122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111};

    private static final SparseIntArray VK = new SparseIntArray();
    private static final SparseIntArray ANDROID = new SparseIntArray();

    static {
        for (int i = 0; i < 26; i++) VK.put(0x41 + i, LETTERS[i]);
        for (int i = 0; i < 10; i++) VK.put(0x30 + i, DIGITS[i]);
        for (int i = 0; i < 10; i++) VK.put(0x60 + i, KEYPAD[i]);
        for (int i = 0; i < 12; i++) VK.put(0x70 + i, FKEYS[i]);
        int[][] vk = {
                {0x08, DELETE}, {0x09, TAB}, {0x0D, RETURN}, {0x14, 57}, {0x1B, ESCAPE}, {0x20, SPACE},
                {0x21, PAGE_UP}, {0x22, PAGE_DOWN}, {0x23, END}, {0x24, HOME},
                {0x25, LEFT}, {0x26, UP}, {0x27, RIGHT}, {0x28, DOWN}, {0x2D, 114}, {0x2E, FORWARD_DELETE},
                {0x6A, 67}, {0x6B, 69}, {0x6D, 78}, {0x6E, 65}, {0x6F, 75}, {0x90, 71},
                {0xBA, 41}, {0xBB, 24}, {0xBC, 43}, {0xBD, 27}, {0xBE, 47}, {0xBF, 44}, {0xC0, 50},
                {0xDB, 33}, {0xDC, 42}, {0xDD, 30}, {0xDE, 39}, {0xE2, 10},
        };
        for (int[] e : vk) VK.put(e[0], e[1]);

        for (int i = 0; i < 26; i++) ANDROID.put(KeyEvent.KEYCODE_A + i, LETTERS[i]);
        for (int i = 0; i < 10; i++) ANDROID.put(KeyEvent.KEYCODE_0 + i, DIGITS[i]);
        for (int i = 0; i < 10; i++) ANDROID.put(KeyEvent.KEYCODE_NUMPAD_0 + i, KEYPAD[i]);
        for (int i = 0; i < 12; i++) ANDROID.put(KeyEvent.KEYCODE_F1 + i, FKEYS[i]);
        int[][] an = {
                {KeyEvent.KEYCODE_ENTER, RETURN}, {KeyEvent.KEYCODE_NUMPAD_ENTER, 76}, {KeyEvent.KEYCODE_TAB, TAB},
                {KeyEvent.KEYCODE_SPACE, SPACE}, {KeyEvent.KEYCODE_DEL, DELETE}, {KeyEvent.KEYCODE_FORWARD_DEL, FORWARD_DELETE},
                {KeyEvent.KEYCODE_ESCAPE, ESCAPE}, {KeyEvent.KEYCODE_MOVE_HOME, HOME}, {KeyEvent.KEYCODE_MOVE_END, END},
                {KeyEvent.KEYCODE_PAGE_UP, PAGE_UP}, {KeyEvent.KEYCODE_PAGE_DOWN, PAGE_DOWN},
                {KeyEvent.KEYCODE_DPAD_LEFT, LEFT}, {KeyEvent.KEYCODE_DPAD_RIGHT, RIGHT},
                {KeyEvent.KEYCODE_DPAD_UP, UP}, {KeyEvent.KEYCODE_DPAD_DOWN, DOWN},
                {KeyEvent.KEYCODE_MINUS, 27}, {KeyEvent.KEYCODE_EQUALS, 24}, {KeyEvent.KEYCODE_LEFT_BRACKET, 33},
                {KeyEvent.KEYCODE_RIGHT_BRACKET, 30}, {KeyEvent.KEYCODE_BACKSLASH, 42}, {KeyEvent.KEYCODE_SEMICOLON, 41},
                {KeyEvent.KEYCODE_APOSTROPHE, 39}, {KeyEvent.KEYCODE_COMMA, 43}, {KeyEvent.KEYCODE_PERIOD, 47},
                {KeyEvent.KEYCODE_SLASH, 44}, {KeyEvent.KEYCODE_GRAVE, 50}, {KeyEvent.KEYCODE_CAPS_LOCK, 57},
                {KeyEvent.KEYCODE_INSERT, 114}, {KeyEvent.KEYCODE_NUMPAD_DOT, 65}, {KeyEvent.KEYCODE_NUMPAD_MULTIPLY, 67},
                {KeyEvent.KEYCODE_NUMPAD_ADD, 69}, {KeyEvent.KEYCODE_NUMPAD_SUBTRACT, 78}, {KeyEvent.KEYCODE_NUMPAD_DIVIDE, 75},
        };
        for (int[] e : an) ANDROID.put(e[0], e[1]);
    }

    /** Windows virtual key (what a phone companion sends) -> Mac key code, or -1. Modifier keys return -1. */
    public static int fromWindowsVk(int vk) {
        return VK.get(vk & 0xFF, -1);
    }

    public static boolean isWindowsModifier(int vk) {
        vk &= 0xFF;
        return (vk >= 0xA0 && vk <= 0xA5) || vk == 0x10 || vk == 0x11 || vk == 0x12 || vk == 0x5B || vk == 0x5C;
    }

    /** Android hardware key -> Mac key code, or -1. */
    public static int fromAndroid(int keyCode) {
        return ANDROID.get(keyCode, -1);
    }

    public static int modifiersFromAndroid(int metaState) {
        int m = 0;
        if ((metaState & KeyEvent.META_SHIFT_ON) != 0) m |= Proto.MOD_SHIFT;
        if ((metaState & KeyEvent.META_CTRL_ON) != 0) m |= Proto.MOD_CONTROL;
        if ((metaState & KeyEvent.META_ALT_ON) != 0) m |= Proto.MOD_OPTION;
        if ((metaState & KeyEvent.META_META_ON) != 0) m |= Proto.MOD_COMMAND;
        return m;
    }
}
