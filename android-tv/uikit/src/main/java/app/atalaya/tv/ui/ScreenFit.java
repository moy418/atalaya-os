package app.atalaya.tv.ui;

import android.content.Context;
import android.content.res.Configuration;
import android.util.DisplayMetrics;

/**
 * The screens are laid out for a TV (at least 540dp tall). On a phone in landscape the short side is
 * smaller, so we lower the density for this app only: the same layout, uniformly a bit smaller.
 */
public final class ScreenFit {
    static final int MIN_SHORT_SIDE_DP = 540;

    private ScreenFit() {}

    public static Context wrap(Context base) {
        DisplayMetrics m = base.getResources().getDisplayMetrics();
        int dpi = fittedDensityDpi(Math.min(m.widthPixels, m.heightPixels), m.densityDpi);
        if (dpi == m.densityDpi) return base;
        Configuration c = new Configuration(base.getResources().getConfiguration());
        c.densityDpi = dpi;
        return base.createConfigurationContext(c);
    }

    /** Density that gives the short side at least MIN_SHORT_SIDE_DP, never larger than the device's own. */
    public static int fittedDensityDpi(int shortSidePx, int densityDpi) {
        if (shortSidePx <= 0 || densityDpi <= 0) return densityDpi;
        int needed = shortSidePx * 160 / MIN_SHORT_SIDE_DP;
        return Math.min(densityDpi, Math.max(120, needed));
    }
}
