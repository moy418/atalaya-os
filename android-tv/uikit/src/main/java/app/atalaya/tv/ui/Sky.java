package app.atalaya.tv.ui;

import android.graphics.Color;

import java.util.Calendar;

/**
 * "Sky" palette: follows the time of day, matching Atalaya's sky and flat tinted card language.
 * Keyframes are blended by hour so the sky drifts smoothly from night to dawn, day, dusk and back.
 */
public final class Sky {
    public final int top, mid, bottom;
    /** Horizon silhouette (hills and roofs). */
    public final int land, landFar;
    public final int surface, surfaceInk, surfaceMuted;
    public final int ink, inkMuted, inkFaint;
    public final int card, cardStrong, cardFocus;
    public final int focusBorder, focusHalo;
    public final int solidFocusBg, solidFocusInk, solidFocusMuted;
    public final int okInk, warnInk, badInk, infoInk;
    public final float starAlpha;
    /** 0..1 across the sky for the sun (day) or moon (night); y 0 = high, 1 = at the horizon. */
    public final float bodyX, bodyY;
    public final boolean night;
    public final boolean dark;
    public final String greeting;

    // Atalaya topic colors
    public static final int TOPIC_COMPUTERS = 0xFF4D73D9;
    public static final int TOPIC_NETWORK   = 0xFF2999CC;
    public static final int TOPIC_WINDOWS   = 0xFF0078D4;
    public static final int TOPIC_TV        = 0xFF8C5CD9;
    public static final int TOPIC_MAC       = 0xFF6B738C;
    public static final int TOPIC_HOME      = 0xFFE08A3C;   // Home: the house dashboard
    public static final int TOPIC_CAMERAS   = 0xFF3FA37A;   // the house cameras

    // Atalaya semantic status colors
    public static final int OK   = 0xFF4CC38A;
    public static final int WARN = 0xFFF2B24C;
    public static final int BAD  = 0xFFFF6B70;
    public static final int INFO = 0xFF4D73D9;

    // Lantern / cursor accent
    public static final int FOCUS     = 0xFFF2B24C;
    public static final int FOCUS_INK = 0xFF1C1405;

    // Flat Atalaya night panel palette for overlays on top of video and dialogs
    public static final int PANEL             = 0xF2121A33;
    public static final int PANEL_CARD        = 0xFF1F2A4A;
    public static final int PANEL_CARD2       = 0xFF2A365C;
    public static final int PANEL_RAISED      = PANEL_CARD;
    public static final int PANEL_INK         = 0xFFF3F6FC;
    public static final int PANEL_MUTED       = 0xFFA4B0CC;
    public static final int PANEL_FOCUS_BG    = 0xFFF5F8FF;
    public static final int PANEL_FOCUS_INK   = 0xFF121A33;
    public static final int PANEL_FOCUS_MUTED = 0xB3121A33;

    private static final class Key {
        final float hour;
        final int top, mid, bottom, land, landFar;
        final float stars;

        Key(float hour, int top, int mid, int bottom, int land, int landFar, float stars) {
            this.hour = hour;
            this.top = top;
            this.mid = mid;
            this.bottom = bottom;
            this.land = land;
            this.landFar = landFar;
            this.stars = stars;
        }
    }

    private static final Key NIGHT   = new Key(0, 0xFF0A1026, 0xFF121B3A, 0xFF1E2A52, 0xFF070B1A, 0xFF0D142E, 1f);
    private static final Key DAWN    = new Key(0, 0xFF25305E, 0xFF6B4E7A, 0xFFC78472, 0xFF1E1933, 0xFF3E2D4F, 0.25f);
    private static final Key MORNING = new Key(0, 0xFF8CB8DC, 0xFFA6CBE6, 0xFFD0E4F4, 0xFF5D7FA0, 0xFF81A4C4, 0f);
    private static final Key NOON    = new Key(0, 0xFF7EB2DC, 0xFF9EC3DE, 0xFFC8E0F2, 0xFF53799E, 0xFF799EC0, 0f);
    private static final Key DUSK    = new Key(0, 0xFF1F2859, 0xFF743F6E, 0xFFC46D58, 0xFF19132B, 0xFF3B2447, 0.3f);

    private static final Key[] DAY = {
            at(0, NIGHT), at(5.0f, NIGHT), at(6.3f, DAWN), at(8.0f, MORNING), at(12.5f, NOON),
            at(16.8f, MORNING), at(18.6f, DUSK), at(20.2f, NIGHT), at(24, NIGHT)
    };

    private static Key at(float hour, Key k) {
        return new Key(hour, k.top, k.mid, k.bottom, k.land, k.landFar, k.stars);
    }

    private Sky(Key a, Key b, float t, float hour) {
        top = mix(a.top, b.top, t);
        mid = mix(a.mid, b.mid, t);
        bottom = mix(a.bottom, b.bottom, t);
        land = mix(a.land, b.land, t);
        landFar = mix(a.landFar, b.landFar, t);
        starAlpha = a.stars + (b.stars - a.stars) * t;

        float lum = (0.299f * Color.red(mid) + 0.587f * Color.green(mid) + 0.114f * Color.blue(mid)) / 255f;
        dark = lum < 0.48f;

        if (dark) {
            ink = 0xFFF3F6FC;
            inkMuted = 0xB8F3F6FC;
            inkFaint = 0x66F3F6FC;
            card = alpha(ink, 0.11f);
            cardStrong = alpha(ink, 0.17f);
            cardFocus = 0xF2283A6E;
            focusBorder = 0xFFFFFFFF;
            focusHalo = 0xFFFFFFFF;
            solidFocusBg = 0xFFF5F8FF;
            solidFocusInk = 0xFF121A33;
            solidFocusMuted = 0xB3121A33;
            okInk = OK;
            warnInk = WARN;
            badInk = BAD;
            infoInk = 0xFF8CBEFF;
        } else {
            ink = 0xFF14213D;
            inkMuted = 0xAD14213D;
            inkFaint = 0x5914213D;
            card = alpha(ink, 0.085f);
            cardStrong = alpha(ink, 0.145f);
            cardFocus = 0xECFFFFFF;
            focusBorder = 0xFF14213D;
            focusHalo = TOPIC_COMPUTERS;
            solidFocusBg = 0xFF14213D;
            solidFocusInk = 0xFFF5F8FF;
            solidFocusMuted = 0xB8F5F8FF;
            okInk = 0xFF127F4A;
            warnInk = 0xFFA86100;
            badInk = 0xFFC72B33;
            infoInk = 0xFF265CB3;
        }

        surface = card;
        surfaceInk = ink;
        surfaceMuted = inkMuted;
        night = hour < 6.0f || hour >= 19.5f;

        // Sun from 6:30 to 19:00, moon the rest of the time.
        float x, y;
        if (hour >= 6.5f && hour < 19f) {
            float p = (hour - 6.5f) / 12.5f;
            x = 0.08f + 0.84f * p;
            y = 1f - (float) Math.sin(Math.PI * p);
        } else {
            float h = hour >= 19f ? hour - 19f : hour + 5f;
            float p = h / 11.5f;
            x = 0.1f + 0.8f * p;
            y = 1f - (float) Math.sin(Math.PI * p);
        }
        bodyX = x;
        bodyY = y;
        if (hour >= 5 && hour < 12) greeting = "Buenos días";
        else if (hour >= 12 && hour < 19.5f) greeting = "Buenas tardes";
        else greeting = "Buenas noches";
    }

    public static Sky now() {
        Calendar c = Calendar.getInstance();
        float hour = c.get(Calendar.HOUR_OF_DAY) + c.get(Calendar.MINUTE) / 60f;
        return forHour(hour);
    }

    public static Sky forHour(float hour) {
        for (int i = 0; i < DAY.length - 1; i++) {
            Key a = DAY[i], b = DAY[i + 1];
            if (hour >= a.hour && hour <= b.hour) {
                float t = b.hour == a.hour ? 0 : (hour - a.hour) / (b.hour - a.hour);
                t = t * t * (3 - 2 * t);
                return new Sky(a, b, t, hour);
            }
        }
        return new Sky(NIGHT, NIGHT, 0, hour);
    }

    public static int mix(int a, int b, float t) {
        int aa = Color.alpha(a), ar = Color.red(a), ag = Color.green(a), ab = Color.blue(a);
        int ba = Color.alpha(b), br = Color.red(b), bg = Color.green(b), bb = Color.blue(b);
        return Color.argb(Math.round(aa + (ba - aa) * t), Math.round(ar + (br - ar) * t),
                Math.round(ag + (bg - ag) * t), Math.round(ab + (bb - ab) * t));
    }

    public static int alpha(int color, float a) {
        return (color & 0x00FFFFFF) | (Math.round(255 * Math.max(0f, Math.min(1f, a))) << 24);
    }
}
