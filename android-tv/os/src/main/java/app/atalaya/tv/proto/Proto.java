package app.atalaya.tv.proto;

import org.json.JSONException;
import org.json.JSONObject;

/**
 * Atalaya wire protocol v1 (see atalaya-ref/docs/SPEC.md and AtalayaKit/Messages.swift).
 * Frame: u32 big-endian payload length | u8 type | payload. Types 1, 2 and 6 travel in the clear,
 * everything else is sealed with ChaChaPoly (the type byte is the AAD).
 */
public final class Proto {
    private Proto() {}

    public static final int VERSION = 1;
    public static final String SERVICE_TYPE = "_atalaya._tcp";
    public static final int DEFAULT_PORT = 47700;
    public static final int MAX_PAYLOAD = 32 * 1024 * 1024;

    // Plaintext handshake
    public static final int HELLO = 1;
    public static final int HELLO_ACK = 2;
    public static final int AUTH_FAILED = 6;
    // Encrypted
    public static final int AUTH = 3;
    public static final int SESSION_CONFIG = 5;
    public static final int VIDEO = 10;
    public static final int AUDIO = 11;
    public static final int REQUEST_KEYFRAME = 12;
    public static final int AUDIO_CONTROL = 13;
    public static final int MIC_AUDIO = 14;     // visor -> host: micrófono (la tele no lo manda)
    public static final int INPUT = 20;
    public static final int SCREEN_SIZE = 22;
    public static final int TEXT_FOCUS = 23;
    public static final int DISPLAY_SCALE = 24;
    public static final int CLIPBOARD = 30;
    public static final int CLIPBOARD_REQUEST = 31;
    public static final int APP_LIST_REQUEST = 32;
    public static final int APP_LIST = 33;
    public static final int FOCUS_APP = 34;
    public static final int FRONT_APP = 38;
    public static final int LOCK_STATE = 39;
    public static final int AGENT_STATE = 40;
    public static final int AGENT_REQUEST = 41;
    public static final int AGENT_DECISION = 42;
    public static final int PING = 50;
    public static final int PONG = 51;
    public static final int INSTALLED_APPS_REQUEST = 60;
    public static final int INSTALLED_APPS = 61;
    public static final int LAUNCH_APP = 62;

    public static boolean isPlaintext(int type) {
        return type == HELLO || type == HELLO_ACK || type == AUTH_FAILED;
    }

    // Modifier bits (KeyModifiers option set)
    public static final int MOD_SHIFT = 1;
    public static final int MOD_CONTROL = 2;
    public static final int MOD_OPTION = 4;
    public static final int MOD_COMMAND = 8;

    // MARK: InputEvent JSON, exactly as Swift's synthesized Codable for enums with associated values encodes it.

    private static double clamp01(double v) {
        if (Double.isNaN(v)) return 0.5;
        return Math.max(0, Math.min(1, v));
    }

    private static String wrap(String caseName, JSONObject body) {
        try {
            return new JSONObject().put(caseName, body).toString();
        } catch (JSONException e) {
            throw new IllegalStateException(e);
        }
    }

    public static String pointerMove(double x, double y) {
        try {
            return wrap("pointerMove", new JSONObject().put("x", clamp01(x)).put("y", clamp01(y)));
        } catch (JSONException e) { throw new IllegalStateException(e); }
    }

    public static String pointerButton(double x, double y, String button, boolean down, int clickCount) {
        try {
            return wrap("pointerButton", new JSONObject().put("x", clamp01(x)).put("y", clamp01(y))
                    .put("button", button).put("down", down).put("clickCount", clickCount));
        } catch (JSONException e) { throw new IllegalStateException(e); }
    }

    public static String tap(double x, double y, String button, int clickCount) {
        try {
            return wrap("tap", new JSONObject().put("x", clamp01(x)).put("y", clamp01(y))
                    .put("button", button).put("clickCount", clickCount));
        } catch (JSONException e) { throw new IllegalStateException(e); }
    }

    /** dx/dy are fractions of the display; dy > 0 reveals content further down. */
    public static String scroll(double x, double y, double dx, double dy) {
        try {
            return wrap("scroll", new JSONObject().put("x", clamp01(x)).put("y", clamp01(y))
                    .put("dx", dx).put("dy", dy));
        } catch (JSONException e) { throw new IllegalStateException(e); }
    }

    public static String key(int macCode, boolean down, int modifiers) {
        try {
            return wrap("key", new JSONObject().put("code", macCode).put("down", down).put("modifiers", modifiers));
        } catch (JSONException e) { throw new IllegalStateException(e); }
    }

    public static String text(String s) {
        try {
            return wrap("text", new JSONObject().put("_0", s));
        } catch (JSONException e) { throw new IllegalStateException(e); }
    }

    /** Parses LOCK_STATE (39) JSON payload: {"locked": bool}; missing or invalid defaults to false. */
    public static boolean parseLockState(String json) {
        if (json == null || json.isEmpty()) return false;
        try {
            return new JSONObject(json).optBoolean("locked", false);
        } catch (JSONException e) {
            return false;
        }
    }

    /** Spanish text for the reasons the Mac host sends in English. */
    public static String translateReason(String reason) {
        if (reason == null || reason.isEmpty()) return "La computadora rechazó la conexión.";
        if (reason.startsWith("Wrong code")) return "El código no coincide. Inténtalo otra vez con el código nuevo.";
        if (reason.startsWith("Pairing is locked"))
            return "La vinculación está bloqueada por demasiados intentos. Desbloquéala desde el menú de Atalaya en la computadora.";
        if (reason.startsWith("Too many wrong codes")) {
            String digits = reason.replaceAll("[^0-9]", "");
            return "Demasiados códigos incorrectos. Espera " + (digits.isEmpty() ? "un minuto" : digits + " s") + " e inténtalo de nuevo.";
        }
        if (reason.contains("protocol")) return "La computadora usa otra versión de Atalaya. Actualiza ambas apps.";
        if (reason.contains("identity could not be verified")) return "No se pudo verificar la identidad del dispositivo.";
        if (reason.startsWith("Another device")) return "Otro dispositivo se conectó a esta computadora.";
        return reason;
    }
}
