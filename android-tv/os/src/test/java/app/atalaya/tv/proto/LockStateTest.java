package app.atalaya.tv.proto;

import org.junit.Test;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

public final class LockStateTest {
    @Test public void lockStateTypeIs39AndEncrypted() {
        assertEquals(39, Proto.LOCK_STATE);
        assertFalse(Proto.isPlaintext(Proto.LOCK_STATE));
    }

    @Test public void parsesLockedBooleanSafely() {
        assertTrue(Proto.parseLockState("{\"locked\":true}"));
        assertFalse(Proto.parseLockState("{\"locked\":false}"));
        assertFalse(Proto.parseLockState("{}"));
        assertFalse(Proto.parseLockState(""));
        assertFalse(Proto.parseLockState(null));
        assertFalse(Proto.parseLockState("not-json"));
    }
}
