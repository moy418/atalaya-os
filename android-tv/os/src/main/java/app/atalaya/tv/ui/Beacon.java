package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.os.SystemClock;
import android.view.View;

/** Waiting indicator: the lookout's lantern sending out slow rings. */
public final class Beacon extends View {
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    private boolean running = true;
    private int color = Sky.FOCUS;

    public Beacon(Context c) { super(c); }

    public void setRunning(boolean b) { running = b; invalidate(); }
    public void setColor(int c) { color = c; invalidate(); }

    @Override protected void onDraw(Canvas c) {
        float cx = getWidth() / 2f, cy = getHeight() / 2f, max = Math.min(cx, cy);
        float core = max * 0.26f;
        long t = SystemClock.uptimeMillis();
        if (running) {
            p.setStyle(Paint.Style.STROKE);
            p.setStrokeWidth(max * 0.06f);
            for (int i = 0; i < 3; i++) {
                float ph = ((t + i * 600) % 1800) / 1800f;
                p.setColor(Sky.alpha(color, 0.7f * (1 - ph)));
                c.drawCircle(cx, cy, core + (max - core) * ph, p);
            }
        }
        p.setStyle(Paint.Style.FILL);
        p.setColor(color);
        c.drawCircle(cx, cy, core, p);
        if (running && getVisibility() == VISIBLE) postInvalidateOnAnimation();
    }
}
