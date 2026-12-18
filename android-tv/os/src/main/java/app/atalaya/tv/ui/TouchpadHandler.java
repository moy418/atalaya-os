package app.atalaya.tv.ui;

import android.os.Handler;
import android.os.SystemClock;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.View;

import app.atalaya.tv.proto.Proto;

/**
 * Turns a phone or tablet touchscreen into a laptop-style trackpad over the remote screen:
 * one finger moves the pointer, a tap clicks, a two-finger tap right-clicks, two fingers scroll,
 * touch-and-hold then move drags, and a three-finger tap opens the session options.
 */
public final class TouchpadHandler {
    public interface Host {
        boolean active();
        PointerController pointer();
        void sendInput(String json);
        void showOptions();
    }

    static final long TAP_MAX_MS = 280;
    static final long HOLD_MS = 450;
    static final float SLOP_DP = 10f;

    private final Handler main;
    private final Host host;
    private final float slopPx;

    private float downX, downY, lastX, lastY, lastCx, lastCy;
    private long downAt;
    private int maxPointers;
    private boolean moved, dragging, tracking;
    private double scrollAccX, scrollAccY;

    private final Runnable hold = new Runnable() {
        @Override public void run() {
            if (!tracking || moved || maxPointers != 1 || !host.active()) return;
            PointerController p = host.pointer();
            p.flushPointer();
            host.sendInput(Proto.pointerButton(p.x(), p.y(), "left", true, 1));
            dragging = true;
        }
    };

    public TouchpadHandler(Handler main, float density, Host host) {
        this.main = main;
        this.host = host;
        this.slopPx = SLOP_DP * density;
    }

    public static boolean isFinger(MotionEvent e) {
        return (e.getSource() & InputDevice.SOURCE_TOUCHSCREEN) == InputDevice.SOURCE_TOUCHSCREEN
                && e.getToolType(0) != MotionEvent.TOOL_TYPE_MOUSE;
    }

    /** Returns true when the event was used as trackpad input. */
    public boolean handle(MotionEvent e, View area) {
        if (!tracking && (e.getActionMasked() != MotionEvent.ACTION_DOWN || !isFinger(e) || !host.active())) {
            return false;
        }
        float w = Math.max(1, area.getWidth()), h = Math.max(1, area.getHeight());
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                tracking = true;
                moved = dragging = false;
                maxPointers = 1;
                downX = lastX = e.getX();
                downY = lastY = e.getY();
                downAt = SystemClock.uptimeMillis();
                scrollAccX = scrollAccY = 0;
                main.postDelayed(hold, HOLD_MS);
                return true;
            case MotionEvent.ACTION_POINTER_DOWN:
                maxPointers = Math.max(maxPointers, e.getPointerCount());
                main.removeCallbacks(hold);
                lastCx = centroidX(e);
                lastCy = centroidY(e);
                return true;
            case MotionEvent.ACTION_MOVE: {
                if (!host.active()) return true;
                int n = e.getPointerCount();
                if (n == 1 && maxPointers == 1) {
                    float x = e.getX(), y = e.getY();
                    if (!moved && Math.hypot(x - downX, y - downY) > slopPx) {
                        moved = true;
                        if (!dragging) main.removeCallbacks(hold);
                    }
                    if (moved) {
                        float[] d = pointerDelta(x - lastX, y - lastY, w, h);
                        host.pointer().moveBy(d[0], d[1]);
                    }
                    lastX = x;
                    lastY = y;
                } else if (n == 2) {
                    float cx = centroidX(e), cy = centroidY(e);
                    float dx = cx - lastCx, dy = cy - lastCy;
                    if (Math.hypot(cx - downX, cy - downY) > slopPx) moved = true;
                    // Natural scrolling, like a trackpad: content follows the fingers.
                    scrollAccX += -dx / w * 1.6;
                    scrollAccY += -dy / h * 1.6;
                    if (Math.abs(scrollAccX) > 0.004 || Math.abs(scrollAccY) > 0.004) {
                        PointerController p = host.pointer();
                        p.flushPointer();
                        host.sendInput(Proto.scroll(p.x(), p.y(), scrollAccX, scrollAccY));
                        scrollAccX = scrollAccY = 0;
                    }
                    lastCx = cx;
                    lastCy = cy;
                }
                return true;
            }
            case MotionEvent.ACTION_POINTER_UP: {
                // Keep following the fingers that remain.
                int up = e.getActionIndex();
                int keep = up == 0 ? 1 : 0;
                lastX = e.getX(keep);
                lastY = e.getY(keep);
                lastCx = lastX;
                lastCy = lastY;
                return true;
            }
            case MotionEvent.ACTION_UP: {
                main.removeCallbacks(hold);
                long held = SystemClock.uptimeMillis() - downAt;
                if (dragging) {
                    PointerController p = host.pointer();
                    p.flushPointer();
                    host.sendInput(Proto.pointerButton(p.x(), p.y(), "left", false, 1));
                } else if (host.active()) {
                    String action = tapAction(maxPointers, moved, held);
                    if ("left".equals(action) || "right".equals(action)) host.pointer().click(action);
                    else if ("options".equals(action)) host.showOptions();
                }
                reset();
                return true;
            }
            case MotionEvent.ACTION_CANCEL:
                main.removeCallbacks(hold);
                if (dragging) {
                    PointerController p = host.pointer();
                    host.sendInput(Proto.pointerButton(p.x(), p.y(), "left", false, 1));
                }
                reset();
                return true;
            default:
                return true;
        }
    }

    private void reset() {
        tracking = moved = dragging = false;
        maxPointers = 0;
    }

    /** What a finished touch means: "left", "right", "options" or null (it was a move or scroll). */
    static String tapAction(int fingers, boolean moved, long heldMs) {
        if (fingers >= 3) return moved ? null : "options";
        if (moved || heldMs > TAP_MAX_MS * (fingers == 2 ? 1.5 : 1)) return null;
        if (fingers == 2) return "right";
        if (fingers == 1) return "left";
        return null;
    }

    /** Finger movement in pixels to normalized pointer movement, with gentle acceleration. */
    static float[] pointerDelta(float dxPx, float dyPx, float w, float h) {
        double speed = Math.hypot(dxPx, dyPx);
        double gain = 1.3 * (1 + Math.min(1.6, speed / 28.0));
        return new float[]{(float) (dxPx / w * gain), (float) (dyPx / h * gain)};
    }

    private static float centroidX(MotionEvent e) {
        float s = 0;
        for (int i = 0; i < e.getPointerCount(); i++) s += e.getX(i);
        return s / e.getPointerCount();
    }

    private static float centroidY(MotionEvent e) {
        float s = 0;
        for (int i = 0; i < e.getPointerCount(); i++) s += e.getY(i);
        return s / e.getPointerCount();
    }
}
