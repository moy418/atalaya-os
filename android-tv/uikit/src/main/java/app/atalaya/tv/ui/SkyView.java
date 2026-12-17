package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.view.View;

import java.util.Random;

/** The time-of-day sky with the house's horizon: hills, a few roofs and the lookout tower (atalaya). */
public final class SkyView extends View {
    private Sky sky = Sky.now();
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path = new Path();
    private final float[] stars = new float[3 * 90];
    private final Runnable tick = new Runnable() {
        @Override public void run() {
            sky = Sky.now();
            if (onSkyChange != null) onSkyChange.onSky(sky);
            invalidate();
            postDelayed(this, 60_000);
        }
    };
    private boolean showHorizon = true;
    private boolean pinned;
    public interface OnSkyChange { void onSky(Sky s); }
    private OnSkyChange onSkyChange;

    public SkyView(Context c) {
        super(c);
        Random r = new Random(47700);
        for (int i = 0; i < stars.length; i += 3) {
            stars[i] = r.nextFloat();
            stars[i + 1] = (float) Math.pow(r.nextFloat(), 1.6) * 0.62f;
            stars[i + 2] = 0.6f + r.nextFloat() * 1.6f;
        }
    }

    public Sky sky() { return sky; }
    public void setShowHorizon(boolean b) { showHorizon = b; invalidate(); }
    public void setOnSkyChange(OnSkyChange l) { onSkyChange = l; if (l != null) l.onSky(sky); }

    /** For screenshots and testing: pin the sky to an hour (negative = follow the clock). */
    public void setHour(float hour) {
        removeCallbacks(tick);
        pinned = hour >= 0;
        if (!pinned) { post(tick); return; }
        sky = Sky.forHour(hour);
        if (onSkyChange != null) onSkyChange.onSky(sky);
        invalidate();
    }

    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        removeCallbacks(tick);
        if (!pinned) post(tick);
    }

    @Override protected void onDetachedFromWindow() {
        removeCallbacks(tick);
        super.onDetachedFromWindow();
    }

    @Override protected void onDraw(Canvas c) {
        int w = getWidth(), h = getHeight();
        if (w == 0 || h == 0) return;
        paint.setShader(new LinearGradient(0, 0, 0, h, new int[]{sky.top, sky.mid, sky.bottom},
                new float[]{0f, 0.58f, 1f}, Shader.TileMode.CLAMP));
        c.drawRect(0, 0, w, h, paint);
        paint.setShader(null);

        // Stars
        if (sky.starAlpha > 0.01f) {
            float u = w / 960f;
            for (int i = 0; i < stars.length; i += 3) {
                float a = sky.starAlpha * (0.35f + 0.65f * ((i * 37) % 100) / 100f);
                paint.setColor(Sky.alpha(0xFFFFFFFF, a));
                c.drawCircle(stars[i] * w, stars[i + 1] * h, stars[i + 2] * u, paint);
            }
        }

        // Sun or moon in the open upper-right sky band (never behind the title text).
        float bx = w * (0.60f + 0.14f * sky.bodyX), by = h * (0.085f + 0.065f * sky.bodyY);
        float r = h * (sky.night ? 0.032f : 0.038f);
        int bodyColor = sky.night ? 0xFFF2F0E6 : 0xFFFFF4CC;
        paint.setShader(new RadialGradient(bx, by, r * 5.5f, new int[]{Sky.alpha(bodyColor, sky.night ? 0.18f : 0.28f), 0x00FFFFFF},
                null, Shader.TileMode.CLAMP));
        c.drawCircle(bx, by, r * 5.5f, paint);
        paint.setShader(null);
        paint.setColor(sky.night ? bodyColor : Sky.alpha(bodyColor, 0.72f));
        c.drawCircle(bx, by, r, paint);
        if (sky.night) {
            // crescent: cut with the sky color
            paint.setColor(Sky.mix(sky.top, sky.mid, Math.min(1f, by / (h * 0.6f))));
            c.drawCircle(bx + r * 0.45f, by - r * 0.25f, r * 0.86f, paint);
        }

        if (showHorizon) drawHorizon(c, w, h);
    }

    private void drawHorizon(Canvas c, int w, int h) {
        // Far hills
        path.reset();
        path.moveTo(0, h);
        path.lineTo(0, h * 0.88f);
        path.cubicTo(w * 0.18f, h * 0.84f, w * 0.32f, h * 0.87f, w * 0.48f, h * 0.86f);
        path.cubicTo(w * 0.64f, h * 0.855f, w * 0.78f, h * 0.82f, w, h * 0.85f);
        path.lineTo(w, h);
        path.close();
        paint.setColor(sky.landFar);
        c.drawPath(path, paint);

        // Near hills
        path.reset();
        path.moveTo(0, h);
        path.lineTo(0, h * 0.93f);
        path.cubicTo(w * 0.22f, h * 0.90f, w * 0.40f, h * 0.945f, w * 0.60f, h * 0.92f);
        path.cubicTo(w * 0.76f, h * 0.90f, w * 0.88f, h * 0.885f, w, h * 0.90f);
        path.lineTo(w, h);
        path.close();
        paint.setColor(sky.land);
        c.drawPath(path, paint);

        float u = w / 960f;
        // A few houses along the near hill.
        house(c, w * 0.12f, h * 0.92f, 24 * u, 16 * u, true);
        house(c, w * 0.17f, h * 0.925f, 18 * u, 13 * u, false);
        house(c, w * 0.66f, h * 0.92f, 20 * u, 14 * u, false);
        // The lookout tower on the right hill.
        float tx = w * 0.88f, ty = h * 0.89f;
        paint.setColor(sky.land);
        path.reset();
        path.moveTo(tx - 9 * u, ty);
        path.lineTo(tx - 5 * u, ty - 46 * u);
        path.lineTo(tx + 5 * u, ty - 46 * u);
        path.lineTo(tx + 9 * u, ty);
        path.close();
        c.drawPath(path, paint);
        c.drawRect(tx - 8 * u, ty - 50 * u, tx + 8 * u, ty - 46 * u, paint);
        c.drawRect(tx - 6 * u, ty - 60 * u, tx + 6 * u, ty - 50 * u, paint);
        path.reset();
        path.moveTo(tx - 8 * u, ty - 60 * u);
        path.lineTo(tx, ty - 68 * u);
        path.lineTo(tx + 8 * u, ty - 60 * u);
        path.close();
        c.drawPath(path, paint);
        // Lantern
        float glow = sky.night ? 1f : 0.55f;
        paint.setShader(new RadialGradient(tx, ty - 55 * u, 26 * u, new int[]{Sky.alpha(Sky.FOCUS, 0.55f * glow), 0x00FFB547},
                null, Shader.TileMode.CLAMP));
        c.drawCircle(tx, ty - 55 * u, 26 * u, paint);
        paint.setShader(null);
        paint.setColor(Sky.alpha(Sky.FOCUS, 0.5f + 0.5f * glow));
        c.drawRect(tx - 3.5f * u, ty - 58 * u, tx + 3.5f * u, ty - 52 * u, paint);
    }

    private void house(Canvas c, float x, float baseY, float w, float hgt, boolean litWindow) {
        paint.setColor(sky.land);
        c.drawRect(x - w / 2, baseY - hgt, x + w / 2, baseY + 4, paint);
        path.reset();
        path.moveTo(x - w / 2 - w * 0.12f, baseY - hgt);
        path.lineTo(x, baseY - hgt - w * 0.5f);
        path.lineTo(x + w / 2 + w * 0.12f, baseY - hgt);
        path.close();
        c.drawPath(path, paint);
        if (sky.starAlpha > 0.2f) {
            paint.setColor(Sky.alpha(0xFFFFC970, Math.min(1f, sky.starAlpha)));
            float s = w * 0.18f;
            c.drawRect(x - w * 0.22f - s / 2, baseY - hgt * 0.62f, x - w * 0.22f + s / 2, baseY - hgt * 0.62f + s, paint);
            if (litWindow) c.drawRect(x + w * 0.2f - s / 2, baseY - hgt * 0.62f, x + w * 0.2f + s / 2, baseY - hgt * 0.62f + s, paint);
        }
    }
}
