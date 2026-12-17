package app.atalaya.tv.ui;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.view.View;

/** Small line icons drawn in code (no emoji, no icon font), in a 24×24 grid. */
public final class Glyph extends View {
    public enum Kind {
        MONITOR, PLUS, KEYBOARD, SCROLL, DRAG, MOUSE, TEXT_SIZE, QUALITY, SWITCH, EXIT, RESUME, STATS,
        PHONE, BACKSPACE, CHECK, ESC, TRASH, WIFI,
        LAPTOP, APPLE, LINUX, WINDOWS, WORKSPACE, MIRROR, TV, SEARCH, CLEAR, KEY, SOUND, SOUND_OFF, APPS, SCALE, WINDOW, CAMERA, HOUSE,
        PAUSE, REWIND, FORWARD
    }

    private Kind kind;
    private int color = 0xFFFFFFFF;
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path = new Path();
    private final RectF r = new RectF();

    public Glyph(Context c, Kind kind) {
        super(c);
        this.kind = kind;
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeCap(Paint.Cap.ROUND);
        p.setStrokeJoin(Paint.Join.ROUND);
    }

    public void setColor(int c) { color = c; invalidate(); }
    public void setKind(Kind k) { kind = k; invalidate(); }

    @Override protected void onDraw(Canvas c) {
        float s = Math.min(getWidth(), getHeight()) / 24f;
        c.save();
        c.translate((getWidth() - 24 * s) / 2, (getHeight() - 24 * s) / 2);
        c.scale(s, s);
        p.setColor(color);
        p.setStrokeWidth(1.9f);
        p.setStyle(Paint.Style.STROKE);
        path.setFillType(Path.FillType.WINDING);
        path.reset();
        switch (kind) {
            case MONITOR:
                r.set(2.5f, 3.5f, 21.5f, 16.5f); c.drawRoundRect(r, 2.2f, 2.2f, p);
                c.drawLine(12, 16.5f, 12, 20.5f, p); c.drawLine(8, 20.5f, 16, 20.5f, p);
                break;
            case PLUS:
                c.drawLine(12, 5, 12, 19, p); c.drawLine(5, 12, 19, 12, p);
                break;
            case KEYBOARD:
                r.set(2, 6, 22, 18); c.drawRoundRect(r, 2.2f, 2.2f, p);
                p.setStyle(Paint.Style.FILL);
                for (int i = 0; i < 5; i++) c.drawCircle(5.5f + i * 3.25f, 10, 0.95f, p);
                for (int i = 0; i < 4; i++) c.drawCircle(7.1f + i * 3.25f, 13, 0.95f, p);
                p.setStyle(Paint.Style.STROKE);
                c.drawLine(8.5f, 15.6f, 15.5f, 15.6f, p);
                break;
            case SCROLL:
                c.drawLine(12, 3.5f, 12, 20.5f, p);
                path.moveTo(7.5f, 8); path.lineTo(12, 3.5f); path.lineTo(16.5f, 8);
                path.moveTo(7.5f, 16); path.lineTo(12, 20.5f); path.lineTo(16.5f, 16);
                c.drawPath(path, p);
                break;
            case DRAG:
                r.set(3, 3, 15, 15); c.drawRoundRect(r, 2, 2, p);
                path.moveTo(11, 11); path.lineTo(21, 15); path.lineTo(16.5f, 16.5f); path.lineTo(15, 21); path.close();
                p.setStyle(Paint.Style.FILL); c.drawPath(path, p);
                break;
            case MOUSE:
                r.set(6, 2.5f, 18, 21.5f); c.drawRoundRect(r, 6, 6, p);
                c.drawLine(12, 2.5f, 12, 10, p); c.drawLine(6, 10, 18, 10, p);
                p.setStyle(Paint.Style.FILL);
                r.set(12.2f, 3.2f, 17.4f, 9.6f); c.drawRoundRect(r, 3.5f, 3.5f, p);
                break;
            case TEXT_SIZE:
                path.moveTo(2.5f, 19); path.lineTo(8, 6); path.lineTo(13.5f, 19);
                path.moveTo(4.6f, 14.5f); path.lineTo(11.4f, 14.5f);
                path.moveTo(14, 19); path.lineTo(17.5f, 11); path.lineTo(21, 19);
                path.moveTo(15.3f, 16.4f); path.lineTo(19.7f, 16.4f);
                c.drawPath(path, p);
                break;
            case QUALITY:
                r.set(2.5f, 5, 21.5f, 19); c.drawRoundRect(r, 2.5f, 2.5f, p);
                path.moveTo(6.5f, 9); path.lineTo(6.5f, 15); path.moveTo(6.5f, 12); path.lineTo(10, 12);
                path.moveTo(10, 9); path.lineTo(10, 15);
                path.moveTo(13.5f, 9); path.lineTo(13.5f, 15); path.lineTo(15.5f, 15);
                path.cubicTo(18.5f, 15, 18.5f, 9, 15.5f, 9); path.lineTo(13.5f, 9);
                c.drawPath(path, p);
                break;
            case SWITCH:
                path.moveTo(4, 8); path.lineTo(19, 8); path.moveTo(15, 4); path.lineTo(19, 8); path.lineTo(15, 12);
                path.moveTo(20, 16); path.lineTo(5, 16); path.moveTo(9, 12); path.lineTo(5, 16); path.lineTo(9, 20);
                c.drawPath(path, p);
                break;
            case EXIT:
                path.moveTo(10, 4); path.lineTo(5, 4); path.lineTo(5, 20); path.lineTo(10, 20);
                path.moveTo(10, 12); path.lineTo(20, 12); path.moveTo(16, 8); path.lineTo(20, 12); path.lineTo(16, 16);
                c.drawPath(path, p);
                break;
            case RESUME:
                path.moveTo(8, 5); path.lineTo(19, 12); path.lineTo(8, 19); path.close();
                p.setStyle(Paint.Style.FILL); c.drawPath(path, p);
                break;
            case STATS:
                c.drawLine(5, 20, 5, 13, p); c.drawLine(10, 20, 10, 7, p); c.drawLine(15, 20, 15, 11, p); c.drawLine(20, 20, 20, 4, p);
                break;
            case PHONE:
                r.set(7, 2.5f, 17, 21.5f); c.drawRoundRect(r, 2.5f, 2.5f, p);
                c.drawLine(10.5f, 18.2f, 13.5f, 18.2f, p);
                break;
            case BACKSPACE:
                path.moveTo(8, 5); path.lineTo(21, 5); path.lineTo(21, 19); path.lineTo(8, 19); path.lineTo(2.5f, 12); path.close();
                path.moveTo(11.5f, 9); path.lineTo(17, 15); path.moveTo(17, 9); path.lineTo(11.5f, 15);
                c.drawPath(path, p);
                break;
            case CHECK:
                path.moveTo(4.5f, 12.5f); path.lineTo(9.5f, 17.5f); path.lineTo(19.5f, 6.5f);
                c.drawPath(path, p);
                break;
            case ESC:
                r.set(2.5f, 5, 21.5f, 19); c.drawRoundRect(r, 2.5f, 2.5f, p);
                path.moveTo(8, 9); path.lineTo(16, 15); path.moveTo(16, 9); path.lineTo(8, 15);
                c.drawPath(path, p);
                break;
            case TRASH:
                c.drawLine(4, 6.5f, 20, 6.5f, p);
                path.moveTo(9, 6.5f); path.lineTo(9.5f, 3.5f); path.lineTo(14.5f, 3.5f); path.lineTo(15, 6.5f);
                path.moveTo(6, 6.5f); path.lineTo(7, 20.5f); path.lineTo(17, 20.5f); path.lineTo(18, 6.5f);
                c.drawPath(path, p);
                break;
            case WIFI:
                r.set(2, 5, 22, 25); c.drawArc(r, 225, 90, false, p);
                r.set(6, 9, 18, 21); c.drawArc(r, 225, 90, false, p);
                p.setStyle(Paint.Style.FILL); c.drawCircle(12, 18, 1.6f, p);
                break;
            case LAPTOP:
                r.set(4, 5, 20, 16); c.drawRoundRect(r, 2f, 2f, p);
                c.drawLine(2, 19, 22, 19, p);
                break;
            case APPLE:
                p.setStyle(Paint.Style.FILL);
                // Tilted leaf
                path.moveTo(12.1f, 6.3f);
                path.cubicTo(11.9f, 4.2f, 13.4f, 2.3f, 15.6f, 2.1f);
                path.cubicTo(15.8f, 4.3f, 14.3f, 6.2f, 12.1f, 6.3f);
                path.close();
                // Apple body with concave bite on the right
                path.moveTo(12.0f, 7.6f);
                path.cubicTo(13.3f, 7.6f, 14.3f, 6.7f, 16.0f, 6.7f);
                path.cubicTo(17.7f, 6.7f, 19.0f, 7.5f, 19.7f, 8.8f);
                path.cubicTo(17.5f, 10.1f, 17.4f, 13.7f, 20.0f, 15.0f);
                path.cubicTo(19.3f, 17.5f, 17.7f, 21.2f, 15.7f, 21.4f);
                path.cubicTo(14.5f, 21.5f, 13.7f, 20.6f, 12.1f, 20.6f);
                path.cubicTo(10.5f, 20.6f, 9.7f, 21.5f, 8.5f, 21.4f);
                path.cubicTo(6.5f, 21.2f, 4.2f, 16.5f, 4.2f, 12.2f);
                path.cubicTo(4.2f, 8.8f, 6.3f, 6.7f, 8.6f, 6.7f);
                path.cubicTo(10.2f, 6.7f, 11.0f, 7.6f, 12.0f, 7.6f);
                path.close();
                c.drawPath(path, p);
                break;
            case LINUX:
                p.setStyle(Paint.Style.FILL);
                path.setFillType(Path.FillType.EVEN_ODD);
                // Tux silhouette: head, flippers, torso, two feet
                path.moveTo(12.0f, 2.3f);
                path.cubicTo(14.9f, 2.3f, 16.4f, 4.4f, 16.3f, 7.3f);
                path.cubicTo(16.2f, 8.6f, 19.6f, 11.8f, 19.9f, 14.6f);
                path.cubicTo(20.1f, 15.9f, 18.8f, 16.2f, 17.6f, 14.5f);
                path.cubicTo(17.9f, 16.7f, 17.5f, 18.4f, 16.8f, 19.1f);
                path.cubicTo(18.6f, 19.6f, 19.0f, 21.2f, 17.0f, 21.4f);
                path.cubicTo(15.3f, 21.6f, 13.7f, 21.3f, 13.2f, 20.4f);
                path.cubicTo(12.6f, 20.6f, 11.4f, 20.6f, 10.8f, 20.4f);
                path.cubicTo(10.3f, 21.3f, 8.7f, 21.6f, 7.0f, 21.4f);
                path.cubicTo(5.0f, 21.2f, 5.4f, 19.6f, 7.2f, 19.1f);
                path.cubicTo(6.5f, 18.4f, 6.1f, 16.7f, 6.4f, 14.5f);
                path.cubicTo(5.2f, 16.2f, 3.9f, 15.9f, 4.1f, 14.6f);
                path.cubicTo(4.4f, 11.8f, 7.8f, 8.6f, 7.7f, 7.3f);
                path.cubicTo(7.6f, 4.4f, 9.1f, 2.3f, 12.0f, 2.3f);
                path.close();
                // Cutouts: belly, eyes, beak
                r.set(8.2f, 10.2f, 15.8f, 18.9f);
                path.addOval(r, Path.Direction.CW);
                path.addCircle(10.2f, 5.8f, 0.95f, Path.Direction.CW);
                path.addCircle(13.8f, 5.8f, 0.95f, Path.Direction.CW);
                path.moveTo(12.0f, 7.0f);
                path.lineTo(14.3f, 8.0f);
                path.lineTo(12.0f, 9.2f);
                path.lineTo(9.7f, 8.0f);
                path.close();
                c.drawPath(path, p);
                break;
            case WINDOWS:
                p.setStyle(Paint.Style.FILL);
                r.set(3.5f, 3.5f, 11.2f, 11.2f); c.drawRoundRect(r, 0.9f, 0.9f, p);
                r.set(12.8f, 3.5f, 20.5f, 11.2f); c.drawRoundRect(r, 0.9f, 0.9f, p);
                r.set(3.5f, 12.8f, 11.2f, 20.5f); c.drawRoundRect(r, 0.9f, 0.9f, p);
                r.set(12.8f, 12.8f, 20.5f, 20.5f); c.drawRoundRect(r, 0.9f, 0.9f, p);
                break;
            case WORKSPACE:
                r.set(3, 4.5f, 10.5f, 19.5f); c.drawRoundRect(r, 2f, 2f, p);
                r.set(13.5f, 4.5f, 21, 19.5f); c.drawRoundRect(r, 2f, 2f, p);
                break;
            case MIRROR:
                r.set(3, 4.5f, 15.5f, 14.5f); c.drawRoundRect(r, 2f, 2f, p);
                r.set(8.5f, 9.5f, 21, 19.5f); c.drawRoundRect(r, 2f, 2f, p);
                break;
            case HOUSE:
                path.moveTo(3, 11.5f); path.lineTo(12, 3.5f); path.lineTo(21, 11.5f);
                path.moveTo(5.5f, 9.5f); path.lineTo(5.5f, 20.5f); path.lineTo(18.5f, 20.5f); path.lineTo(18.5f, 9.5f);
                path.moveTo(10, 20.5f); path.lineTo(10, 14.5f); path.lineTo(14, 14.5f); path.lineTo(14, 20.5f);
                c.drawPath(path, p);
                break;
            case CAMERA:
                r.set(2.5f, 7, 16.5f, 18); c.drawRoundRect(r, 2.2f, 2.2f, p);
                path.moveTo(16.5f, 11); path.lineTo(21.5f, 8); path.lineTo(21.5f, 17); path.lineTo(16.5f, 14);
                c.drawPath(path, p);
                break;
            case TV:
                r.set(2.5f, 4.5f, 21.5f, 17); c.drawRoundRect(r, 2.2f, 2.2f, p);
                c.drawLine(8, 20, 16, 20, p);
                c.drawLine(9.5f, 17, 8.5f, 20, p);
                c.drawLine(14.5f, 17, 15.5f, 20, p);
                break;
            case SEARCH:
                c.drawCircle(10.5f, 10.5f, 6, p);
                c.drawLine(15, 15, 20, 20, p);
                break;
            case CLEAR:
                c.drawCircle(12, 12, 8.5f, p);
                c.drawLine(9, 9, 15, 15, p);
                c.drawLine(15, 9, 9, 15, p);
                break;
            case KEY:
                c.drawCircle(8, 12, 4, p);
                c.drawLine(12, 12, 20.5f, 12, p);
                c.drawLine(17.5f, 12, 17.5f, 16, p);
                c.drawLine(20.5f, 12, 20.5f, 15, p);
                break;
            case SOUND:
                path.moveTo(4, 9.5f); path.lineTo(8, 9.5f); path.lineTo(13, 5); path.lineTo(13, 19);
                path.lineTo(8, 14.5f); path.lineTo(4, 14.5f); path.close();
                c.drawPath(path, p);
                r.set(14.5f, 8.5f, 18.5f, 15.5f); c.drawArc(r, -50, 100, false, p);
                r.set(16.5f, 5.5f, 22.5f, 18.5f); c.drawArc(r, -50, 100, false, p);
                break;
            case SOUND_OFF:
                path.moveTo(4, 9.5f); path.lineTo(8, 9.5f); path.lineTo(13, 5); path.lineTo(13, 19);
                path.lineTo(8, 14.5f); path.lineTo(4, 14.5f); path.close();
                c.drawPath(path, p);
                c.drawLine(16, 9.5f, 21, 14.5f, p);
                c.drawLine(21, 9.5f, 16, 14.5f, p);
                break;
            case APPS:
                r.set(3.5f, 3.5f, 10.5f, 10.5f); c.drawRoundRect(r, 2f, 2f, p);
                r.set(13.5f, 3.5f, 20.5f, 10.5f); c.drawRoundRect(r, 2f, 2f, p);
                r.set(3.5f, 13.5f, 10.5f, 20.5f); c.drawRoundRect(r, 2f, 2f, p);
                r.set(13.5f, 13.5f, 20.5f, 20.5f); c.drawRoundRect(r, 2f, 2f, p);
                break;
            case SCALE:
                path.moveTo(14, 4); path.lineTo(20, 4); path.lineTo(20, 10);
                path.moveTo(20, 4); path.lineTo(13.5f, 10.5f);
                path.moveTo(10, 20); path.lineTo(4, 20); path.lineTo(4, 14);
                path.moveTo(4, 20); path.lineTo(10.5f, 13.5f);
                c.drawPath(path, p);
                break;
            case WINDOW:
                r.set(3, 4.5f, 21, 19.5f); c.drawRoundRect(r, 2.2f, 2.2f, p);
                c.drawLine(3, 9, 21, 9, p);
                break;
            case PAUSE:
                p.setStyle(Paint.Style.FILL);
                r.set(6, 5, 10.2f, 19); c.drawRoundRect(r, 1.2f, 1.2f, p);
                r.set(13.8f, 5, 18, 19); c.drawRoundRect(r, 1.2f, 1.2f, p);
                break;
            case REWIND:
                p.setStyle(Paint.Style.FILL);
                path.moveTo(12, 6); path.lineTo(3.5f, 12); path.lineTo(12, 18); path.close();
                path.moveTo(20.5f, 6); path.lineTo(12, 12); path.lineTo(20.5f, 18); path.close();
                c.drawPath(path, p);
                break;
            case FORWARD:
                p.setStyle(Paint.Style.FILL);
                path.moveTo(3.5f, 6); path.lineTo(12, 12); path.lineTo(3.5f, 18); path.close();
                path.moveTo(12, 6); path.lineTo(20.5f, 12); path.lineTo(12, 18); path.close();
                c.drawPath(path, p);
                break;
        }
        c.restore();
    }
}
