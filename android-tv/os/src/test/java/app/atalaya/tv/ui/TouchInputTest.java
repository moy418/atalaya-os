package app.atalaya.tv.ui;

import static org.junit.Assert.*;

import org.junit.Test;

public class TouchInputTest {
    @Test public void tapsBecomeClicks() {
        assertEquals("left", TouchpadHandler.tapAction(1, false, 120));
        assertEquals("right", TouchpadHandler.tapAction(2, false, 200));
        assertEquals("options", TouchpadHandler.tapAction(3, false, 300));
    }

    @Test public void movesAndLongTouchesAreNotClicks() {
        assertNull(TouchpadHandler.tapAction(1, true, 100));
        assertNull(TouchpadHandler.tapAction(2, true, 100));
        assertNull(TouchpadHandler.tapAction(1, false, 900));
        assertNull(TouchpadHandler.tapAction(3, true, 100));
    }

    @Test public void fasterFingersMoveFurther() {
        float slow = TouchpadHandler.pointerDelta(2, 0, 1000, 500)[0] / 2;
        float fast = TouchpadHandler.pointerDelta(60, 0, 1000, 500)[0] / 60;
        assertTrue(fast > slow);
        assertEquals(0f, TouchpadHandler.pointerDelta(0, 0, 1000, 500)[1], 0f);
    }

    @Test public void phonesShrinkButTvsAndTabletsDoNot() {
        assertEquals(320, ScreenFit.fittedDensityDpi(1080, 420));   // phone, landscape short side 1080 px
        assertEquals(320, ScreenFit.fittedDensityDpi(1080, 320));   // 1080p TV stays as is
        assertEquals(320, ScreenFit.fittedDensityDpi(1600, 320));   // tablet stays as is
        assertEquals(240, ScreenFit.fittedDensityDpi(0, 240));
    }
}
