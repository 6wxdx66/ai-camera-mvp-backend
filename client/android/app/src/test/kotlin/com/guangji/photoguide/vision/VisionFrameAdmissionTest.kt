package com.guangji.photoguide.vision

import org.junit.Assert.*
import org.junit.Test

class VisionFrameAdmissionTest {
    @Test fun busyFramesNeverConvertAndFirstFreshFrameAfterCompletionCanEnter() {
        val gate = VisionFrameAdmission()
        var converted = 0
        var rejected = 0
        for (now in 0..960 step 32) {
            if (now == 320 || now == 640 || now == 960) gate.release()
            if (gate.tryAcquire()) converted++ else rejected++
        }
        assertEquals(4, converted)
        assertEquals(27, rejected)
        assertFalse(gate.tryAcquire())
    }

    @Test fun stoppingWhileInFlightDoesNotReopenTheOldSession() {
        val old = VisionFrameAdmission()
        assertTrue(old.tryAcquire())
        old.stop()
        val current = VisionFrameAdmission()
        assertTrue(current.tryAcquire())
        old.release()
        assertFalse(old.tryAcquire())
        assertFalse(current.tryAcquire())
        current.release()
        assertTrue(current.tryAcquire())
    }
}
