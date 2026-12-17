package app.atalaya.tv.ui;

import android.os.Handler;
import android.os.SystemClock;
import android.view.Choreographer;
import android.view.KeyEvent;

import app.atalaya.tv.proto.Keys;
import app.atalaya.tv.proto.Proto;

/**
 * Drives the remote pointer from TV D-pad presses (nudge on tap, quadratic acceleration on hold),
 * scroll/drag modes, click/multi-click timing, and iPhone companion stick/mouse events.
 */
public final class PointerController {
    public interface Host {
        boolean isStreaming();
        void sendInput(String json);
        void onShowOverlay();
        void onModeChanged(boolean scrollMode, boolean dragMode);
        void tapKey(int macCode, int modifiers);
    }

    private final Handler main;
    private final CursorView cursor;
    private final Host host;

    private float px = 0.5f, py = 0.5f;
    private boolean pointerDirty;
    private boolean scrollMode, dragMode, dragHeld;
    private boolean up, down, left, right;
    private long dirSince;
    private float stickX, stickY, stickSX, stickSY;
    private float scrollAccX, scrollAccY;
    private long lastFrameNanos;
    private boolean loopRunning;

    private boolean okLongFired;
    private boolean backLongFired;
    private long lastClickAt;
    private float lastClickX, lastClickY;
    private int clickCount;
    private long companionLastUp;
    private int companionClicks;

    private final Runnable okLong = new Runnable() {
        @Override public void run() {
            okLongFired = true;
            if (!dragMode) click("right");
        }
    };

    private final Runnable backLong = new Runnable() {
        @Override public void run() {
            backLongFired = true;
            host.onShowOverlay();
        }
    };

    private final Choreographer.FrameCallback frame = new Choreographer.FrameCallback() {
        @Override public void doFrame(long nanos) {
            float dt = lastFrameNanos == 0 ? 1 / 60f : Math.min(0.05f, (nanos - lastFrameNanos) / 1e9f);
            lastFrameNanos = nanos;
            boolean active = step(dt);
            if (pointerDirty) sendPointer();
            if (active) {
                Choreographer.getInstance().postFrameCallback(this);
            } else {
                loopRunning = false;
                lastFrameNanos = 0;
            }
        }
    };

    public PointerController(Handler main, CursorView cursor, Host host) {
        this.main = main;
        this.cursor = cursor;
        this.host = host;
    }

    public float x() { return px; }
    public float y() { return py; }
    public boolean isScrollMode() { return scrollMode; }
    public boolean isDragMode() { return dragMode; }

    public void setPosition(float nx, float ny) {
        px = nx;
        py = ny;
    }

    public void moveToAbsolute(float nx, float ny) {
        px = nx;
        py = ny;
        cursor.moveTo(px, py);
        pointerDirty = true;
        ensureLoop();
    }

    public void moveBy(float dx, float dy) {
        if (!host.isStreaming()) return;
        px = clamp01(px + dx);
        py = clamp01(py + dy);
        cursor.moveTo(px, py);
        pointerDirty = true;
        ensureLoop();
    }

    public void sendPointer() {
        host.sendInput(Proto.pointerMove(px, py));
        pointerDirty = false;
    }

    public void flushPointer() {
        if (pointerDirty) sendPointer();
    }

    public void click(String button) {
        flushPointer();
        long now = SystemClock.uptimeMillis();
        if (button.equals("left")) {
            clickCount = nextClickCount(now, lastClickAt, px, py, lastClickX, lastClickY, clickCount);
            lastClickAt = now;
            lastClickX = px;
            lastClickY = py;
        }
        int count = button.equals("left") ? clickCount : 1;
        host.sendInput(Proto.pointerButton(px, py, button, true, count));
        host.sendInput(Proto.pointerButton(px, py, button, false, count));
        cursor.pulse(!button.equals("left"));
    }

    public void setScrollMode(boolean on) {
        scrollMode = on;
        if (cursor != null) cursor.setScrollMode(on);
        host.onModeChanged(scrollMode, dragMode);
    }

    public void setDragMode(boolean on) {
        if (!on && dragHeld) {
            host.sendInput(Proto.pointerButton(px, py, "left", false, 1));
            dragHeld = false;
            cursor.setHeld(false);
        }
        dragMode = on;
        host.onModeChanged(scrollMode, dragMode);
    }

    public void releaseInput() {
        up = down = left = right = false;
        stickX = stickY = stickSX = stickSY = 0;
        if (dragHeld) {
            host.sendInput(Proto.pointerButton(px, py, "left", false, 1));
            dragHeld = false;
            if (cursor != null) cursor.setHeld(false);
        }
    }

    public void companionMouseMove(int dx, int dy) {
        // Mouse counts are pixels of a 1080p-sized desktop, whatever the stream size.
        moveBy(dx / 1920f, dy / 1080f);
    }

    public void companionMouseButton(int b, boolean isDown) {
        String button = b == 3 ? "right" : b == 2 ? "middle" : "left";
        long now = SystemClock.uptimeMillis();
        if (b == 1 && isDown) {
            companionClicks = now - companionLastUp < 420 ? Math.min(companionClicks + 1, 3) : 1;
        }
        if (b == 1 && !isDown) companionLastUp = now;
        int count = b == 1 ? Math.max(1, companionClicks) : 1;
        flushPointer();
        host.sendInput(Proto.pointerButton(px, py, button, isDown, count));
        if (isDown) cursor.pulse(b == 3);
    }

    public void companionScroll(int v, boolean horizontal) {
        double amount = -v / 120.0 * 0.04;
        if (horizontal) host.sendInput(Proto.scroll(px, py, -amount, 0));
        else host.sendInput(Proto.scroll(px, py, 0, amount));
    }

    public void companionSticks(float cx, float cy, float sx, float sy) {
        stickX = cx;
        stickY = cy;
        stickSX = sx;
        stickSY = sy;
        ensureLoop();
    }

    public boolean handleStreamingKey(KeyEvent e) {
        int k = e.getKeyCode();
        boolean isDown = e.getAction() == KeyEvent.ACTION_DOWN;
        if (isDpad(k)) {
            if (isDown) { if (e.getRepeatCount() == 0) dpadDown(k); } else dpadUp(k);
            return true;
        }
        if (isOk(k)) {
            if (isDown && e.getRepeatCount() == 0) {
                okLongFired = false;
                main.removeCallbacks(okLong);
                if (!scrollMode && !dragMode) main.postDelayed(okLong, 550);
            } else if (isDown && e.isLongPress() && !okLongFired && !scrollMode && !dragMode) {
                // The system flags the long press on the first repeat; don't wait for our own timer.
                main.removeCallbacks(okLong);
                okLong.run();
            } else if (!isDown) {
                main.removeCallbacks(okLong);
                if (!okLongFired) okPressed();
                okLongFired = false;
            }
            return true;
        }
        if (k == KeyEvent.KEYCODE_BACK || k == KeyEvent.KEYCODE_BUTTON_B) {
            if (isDown && e.getRepeatCount() == 0) {
                backLongFired = false;
                main.removeCallbacks(backLong);
                main.postDelayed(backLong, 500);
            } else if (isDown && e.isLongPress() && !backLongFired) {
                main.removeCallbacks(backLong);
                backLong.run();
            } else if (!isDown) {
                main.removeCallbacks(backLong);
                if (!backLongFired) {
                    if (scrollMode) setScrollMode(false);
                    else if (dragMode) setDragMode(false);
                    else host.tapKey(Keys.ESCAPE, 0);
                }
                backLongFired = false;
            }
            return true;
        }
        if (isMenu(k)) {
            if (!isDown) host.onShowOverlay();
            return true;
        }
        if (k >= KeyEvent.KEYCODE_0 && k <= KeyEvent.KEYCODE_9) {
            if (isDown && e.getRepeatCount() == 0) host.tapKey(Keys.fromAndroid(k), 0);
            return true;
        }
        if (k == KeyEvent.KEYCODE_CHANNEL_UP || k == KeyEvent.KEYCODE_PAGE_UP) {
            if (isDown) host.tapKey(Keys.PAGE_UP, 0);
            return true;
        }
        if (k == KeyEvent.KEYCODE_CHANNEL_DOWN || k == KeyEvent.KEYCODE_PAGE_DOWN) {
            if (isDown) host.tapKey(Keys.PAGE_DOWN, 0);
            return true;
        }
        if (k == KeyEvent.KEYCODE_DEL) {
            if (isDown) host.tapKey(Keys.DELETE, 0);
            return true;
        }
        return false;
    }

    private void ensureLoop() {
        if (loopRunning) return;
        loopRunning = true;
        lastFrameNanos = 0;
        Choreographer.getInstance().postFrameCallback(frame);
    }

    /** Advances held D-pad directions and sticks by dt seconds. Returns whether to keep running. */
    private boolean step(float dt) {
        boolean dpad = up || down || left || right;
        float held = dpad ? (SystemClock.uptimeMillis() - dirSince) / 1000f : 0f;
        float hx = (right ? 1 : 0) - (left ? 1 : 0);
        float hy = (down ? 1 : 0) - (up ? 1 : 0);
        float[] d = stepDelta(hx, hy, held, dt, scrollMode, stickX, stickY, stickSX, stickSY);
        if (d[0] != 0f || d[1] != 0f) moveBy(d[0], d[1]);
        scrollAccX += d[2];
        scrollAccY += d[3];
        if (Math.abs(scrollAccX) > 0.004f || Math.abs(scrollAccY) > 0.004f) {
            flushPointer();
            host.sendInput(Proto.scroll(px, py, scrollAccX, scrollAccY));
            scrollAccX = scrollAccY = 0;
        }
        return dpad || stickX != 0 || stickY != 0 || stickSX != 0 || stickSY != 0;
    }

    private void dpadDown(int keyCode) {
        boolean wasIdle = !(up || down || left || right);
        switch (keyCode) {
            case KeyEvent.KEYCODE_DPAD_UP: up = true; break;
            case KeyEvent.KEYCODE_DPAD_DOWN: down = true; break;
            case KeyEvent.KEYCODE_DPAD_LEFT: left = true; break;
            case KeyEvent.KEYCODE_DPAD_RIGHT: right = true; break;
            default: return;
        }
        if (wasIdle) dirSince = SystemClock.uptimeMillis();
        // A single press nudges by a small fixed step, so short taps are precise.
        float hx = keyCode == KeyEvent.KEYCODE_DPAD_RIGHT ? 1 : keyCode == KeyEvent.KEYCODE_DPAD_LEFT ? -1 : 0;
        float hy = keyCode == KeyEvent.KEYCODE_DPAD_DOWN ? 1 : keyCode == KeyEvent.KEYCODE_DPAD_UP ? -1 : 0;
        float[] d = nudgeDelta(hx, hy, scrollMode);
        if (scrollMode) {
            flushPointer();
            host.sendInput(Proto.scroll(px, py, d[2], d[3]));
            cursor.setScrollMode(true);
        } else {
            moveBy(d[0], d[1]);
        }
        ensureLoop();
    }

    private void dpadUp(int keyCode) {
        switch (keyCode) {
            case KeyEvent.KEYCODE_DPAD_UP: up = false; break;
            case KeyEvent.KEYCODE_DPAD_DOWN: down = false; break;
            case KeyEvent.KEYCODE_DPAD_LEFT: left = false; break;
            case KeyEvent.KEYCODE_DPAD_RIGHT: right = false; break;
            default: break;
        }
        if (up || down || left || right) dirSince = SystemClock.uptimeMillis();
    }

    private void okPressed() {
        if (scrollMode) {
            setScrollMode(false);
            return;
        }
        if (dragMode) {
            flushPointer();
            dragHeld = !dragHeld;
            host.sendInput(Proto.pointerButton(px, py, "left", dragHeld, 1));
            cursor.setHeld(dragHeld);
            if (!dragHeld) setDragMode(false);
            return;
        }
        click("left");
    }

    public static boolean isDpad(int k) {
        return k == KeyEvent.KEYCODE_DPAD_UP || k == KeyEvent.KEYCODE_DPAD_DOWN
                || k == KeyEvent.KEYCODE_DPAD_LEFT || k == KeyEvent.KEYCODE_DPAD_RIGHT;
    }

    public static boolean isOk(int k) {
        return k == KeyEvent.KEYCODE_DPAD_CENTER || k == KeyEvent.KEYCODE_ENTER
                || k == KeyEvent.KEYCODE_NUMPAD_ENTER || k == KeyEvent.KEYCODE_BUTTON_A;
    }

    public static boolean isMenu(int k) {
        return k == KeyEvent.KEYCODE_MENU || k == KeyEvent.KEYCODE_INFO || k == KeyEvent.KEYCODE_GUIDE
                || k == KeyEvent.KEYCODE_BUTTON_START || k == KeyEvent.KEYCODE_PROG_RED || k == KeyEvent.KEYCODE_SETTINGS;
    }

    public static float clamp01(float v) {
        if (Float.isNaN(v)) return 0.5f;
        return Math.max(0f, Math.min(1f, v));
    }

    /** Computes {dpx, dpy, dsx, dsy} for one frame step of dt seconds. */
    public static float[] stepDelta(float hx, float hy, float heldSeconds, float dt, boolean scrollMode,
                                    float stickX, float stickY, float stickSX, float stickSY) {
        float dpx = 0f, dpy = 0f, dsx = 0f, dsy = 0f;
        boolean dpad = hx != 0f || hy != 0f;
        if (dpad && heldSeconds > 0.14f) {
            float t = Math.min(1f, (heldSeconds - 0.14f) / 1.3f);
            if (scrollMode) {
                float speed = 0.5f + 2.2f * t * t;          // screens per second
                dsx += hx * speed * dt;
                dsy += hy * speed * dt;
            } else {
                float speed = 220f + 2300f * t * t;         // reference pixels (1920-wide) per second
                float n = (float) Math.hypot(hx, hy);
                if (n > 0f) {
                    dpx += hx / n * speed * dt / 1920f;
                    dpy += hy / n * speed * dt / 1080f;
                }
            }
        }
        if (stickX != 0f || stickY != 0f) {
            dpx += stickX * 1400f * dt / 1920f;
            dpy += stickY * 1400f * dt / 1080f;
        }
        if (stickSX != 0f || stickSY != 0f) {
            dsx += stickSX * 1.6f * dt;
            dsy += stickSY * 1.6f * dt;
        }
        return new float[]{dpx, dpy, dsx, dsy};
    }

    /** Computes {dpx, dpy, dsx, dsy} for a single D-pad tap. */
    public static float[] nudgeDelta(float hx, float hy, boolean scrollMode) {
        if (scrollMode) {
            return new float[]{0f, 0f, hx * 0.06f, hy * 0.06f};
        }
        return new float[]{hx * 9f / 1920f, hy * 9f / 1080f, 0f, 0f};
    }

    public static int nextClickCount(long nowMs, long lastClickAtMs, float x, float y,
                                     float lastX, float lastY, int prevCount) {
        boolean same = Math.abs(x - lastX) < 0.012f && Math.abs(y - lastY) < 0.02f;
        return (nowMs - lastClickAtMs < 450 && same) ? Math.min(prevCount + 1, 3) : 1;
    }
}
