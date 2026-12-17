package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.os.SystemClock;
import android.view.View;

/**
 * Local pointer feedback drawn over the video: an amber ring around the hotspot, so the remote's moves
 * show up instantly while the computer's own pointer catches up in the stream. It fades out when idle,
 * pulses on clicks, and turns into a solid "held" ring while dragging.
 */
public final class CursorView extends View {
    private final RectF video = new RectF();
    private float x = 0.5f, y = 0.5f;
    private long lastMove;
    private long pulseAt;
    private boolean pulseRight;
    private boolean held, scrollMode;
    private boolean alwaysVisible;
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final float ringR, stroke;

    public CursorView(Context c) {
        super(c);
        ringR = Ui.dp(c, 15);
        stroke = Ui.dp(c, 3.2f);
        p.setStyle(Paint.Style.STROKE);
    }

    public void setVideoRect(float l, float t, float r, float b) { video.set(l, t, r, b); invalidate(); }
    public void setAlwaysVisible(boolean b) { alwaysVisible = b; invalidate(); }

    public void moveTo(float nx, float ny) {
        x = nx;
        y = ny;
        lastMove = SystemClock.uptimeMillis();
        invalidate();
    }

    public void pulse(boolean right) {
        pulseAt = SystemClock.uptimeMillis();
        pulseRight = right;
        lastMove = pulseAt;
        invalidate();
    }

    public void setHeld(boolean b) { held = b; lastMove = SystemClock.uptimeMillis(); invalidate(); }
    public void setScrollMode(boolean b) { scrollMode = b; lastMove = SystemClock.uptimeMillis(); invalidate(); }

    @Override protected void onDraw(Canvas c) {
        if (video.width() <= 0) return;
        long now = SystemClock.uptimeMillis();
        float idle = now - lastMove;
        float alpha = (alwaysVisible || held || scrollMode) ? 1f : idle < 1400 ? 1f : Math.max(0f, 1f - (idle - 1400) / 450f);
        float cx = video.left + x * video.width(), cy = video.top + y * video.height();

        float sincePulse = now - pulseAt;
        if (sincePulse < 380) {
            float t = sincePulse / 380f;
            p.setStyle(Paint.Style.STROKE);
            p.setStrokeWidth(stroke * (1 - t) + 1);
            p.setColor(Sky.alpha(pulseRight ? 0xFF8FC8FF : Sky.FOCUS, 0.9f * (1 - t)));
            c.drawCircle(cx, cy, ringR * (1.1f + 1.6f * t), p);
        }
        if (alpha > 0) {
            float r = scrollMode ? ringR * 1.25f : ringR;
            // dark outline for contrast on light windows, then the amber ring
            p.setStyle(Paint.Style.STROKE);
            p.setStrokeWidth(stroke + Ui.dp(getContext(), 2.4f));
            p.setColor(Sky.alpha(0xFF0B1024, 0.55f * alpha));
            c.drawCircle(cx, cy, r, p);
            p.setStrokeWidth(stroke);
            p.setColor(Sky.alpha(held ? 0xFFFF8A4C : Sky.FOCUS, alpha));
            c.drawCircle(cx, cy, r, p);
            if (held) {
                p.setStyle(Paint.Style.FILL);
                p.setColor(Sky.alpha(0xFFFF8A4C, 0.35f * alpha));
                c.drawCircle(cx, cy, r - stroke / 2, p);
            }
            if (scrollMode) {
                // little chevrons above and below
                p.setStyle(Paint.Style.STROKE);
                p.setStrokeWidth(stroke * 0.8f);
                p.setColor(Sky.alpha(Sky.FOCUS, alpha));
                float a = r * 0.45f, o = r + Ui.dp(getContext(), 8);
                c.drawLine(cx - a, cy - o + a * 0.6f, cx, cy - o, p);
                c.drawLine(cx + a, cy - o + a * 0.6f, cx, cy - o, p);
                c.drawLine(cx - a, cy + o - a * 0.6f, cx, cy + o, p);
                c.drawLine(cx + a, cy + o - a * 0.6f, cx, cy + o, p);
            }
        }
        if (sincePulse < 380 || (alpha > 0 && alpha < 1) || (alpha == 1 && !alwaysVisible && !held && !scrollMode)) {
            postInvalidateOnAnimation();
        }
    }
}
