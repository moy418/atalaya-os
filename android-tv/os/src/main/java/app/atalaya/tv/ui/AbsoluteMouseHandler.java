package app.atalaya.tv.ui;

import android.os.SystemClock;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.SurfaceView;

import app.atalaya.tv.proto.Proto;

/**
 * Handles a USB or Bluetooth mouse connected directly to the TV: the TV's pointer coordinates
 * over the video SurfaceView map 1:1 to normalized coordinates on the remote computer.
 */
public final class AbsoluteMouseHandler {
    public interface Sink {
        void sendInput(String json);
    }

    private long mouseLastUp;
    private int mouseClicks;

    public static boolean isMouse(MotionEvent e) {
        return (e.getSource() & InputDevice.SOURCE_MOUSE) == InputDevice.SOURCE_MOUSE;
    }

    public boolean handle(MotionEvent e, SurfaceView surface, boolean active,
                          PointerController pointer, CursorView cursor, Sink sink) {
        if (!isMouse(e) || !active) return false;
        int[] loc = new int[2];
        surface.getLocationOnScreen(loc);
        float w = surface.getWidth(), h = surface.getHeight();
        if (w <= 0 || h <= 0) return true;
        float[] norm = normalize(e.getRawX(), e.getRawY(), loc[0], loc[1], w, h);
        float nx = norm[0], ny = norm[1];
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_HOVER_MOVE:
            case MotionEvent.ACTION_MOVE:
                pointer.moveToAbsolute(nx, ny);
                return true;
            case MotionEvent.ACTION_BUTTON_PRESS:
            case MotionEvent.ACTION_BUTTON_RELEASE: {
                boolean down = e.getActionMasked() == MotionEvent.ACTION_BUTTON_PRESS;
                int b = e.getActionButton();
                String name = b == MotionEvent.BUTTON_SECONDARY ? "right"
                        : b == MotionEvent.BUTTON_TERTIARY ? "middle" : "left";
                long now = SystemClock.uptimeMillis();
                if (name.equals("left") && down) mouseClicks = nextMouseClicks(now, mouseLastUp, mouseClicks);
                if (name.equals("left") && !down) mouseLastUp = now;
                pointer.setPosition(nx, ny);
                pointer.flushPointer();
                sink.sendInput(Proto.pointerButton(nx, ny, name, down, name.equals("left") ? Math.max(1, mouseClicks) : 1));
                if (down) cursor.pulse(!name.equals("left"));
                return true;
            }
            case MotionEvent.ACTION_SCROLL: {
                float v = e.getAxisValue(MotionEvent.AXIS_VSCROLL);
                float hs = e.getAxisValue(MotionEvent.AXIS_HSCROLL);
                pointer.flushPointer();
                if (v != 0 || hs != 0) sink.sendInput(Proto.scroll(pointer.x(), pointer.y(), -hs * 0.04, -v * 0.04));
                return true;
            }
            default:
                // DOWN/UP and the rest: buttons travel as BUTTON_PRESS/RELEASE above.
                return true;
        }
    }

    public static float[] normalize(float rawX, float rawY, int surfaceLeft, int surfaceTop,
                                    float surfaceW, float surfaceH) {
        float nx = Math.max(0f, Math.min(1f, (rawX - surfaceLeft) / surfaceW));
        float ny = Math.max(0f, Math.min(1f, (rawY - surfaceTop) / surfaceH));
        return new float[]{nx, ny};
    }

    public static int nextMouseClicks(long nowMs, long lastUpMs, int prevClicks) {
        return nowMs - lastUpMs < 420 ? Math.min(prevClicks + 1, 3) : 1;
    }
}
