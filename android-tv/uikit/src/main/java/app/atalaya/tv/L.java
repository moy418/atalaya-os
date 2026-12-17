package app.atalaya.tv;

import android.util.Log;

/**
 * Logging. Some TVs drop everything below ERROR from logcat, so while diagnostics
 * are on ("Estadísticas: sí") messages are written at ERROR level to stay visible to adb logcat.
 */
public final class L {
    private L() {}

    public static volatile boolean loud;

    public static void i(String tag, String msg) {
        if (loud) Log.e(tag, msg); else Log.i(tag, msg);
    }

    public static void w(String tag, String msg) {
        if (loud) Log.e(tag, msg); else Log.w(tag, msg);
    }

    public static void w(String tag, String msg, Throwable t) {
        if (loud) Log.e(tag, msg, t); else Log.w(tag, msg, t);
    }
}
