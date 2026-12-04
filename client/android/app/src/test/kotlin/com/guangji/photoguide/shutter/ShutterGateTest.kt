package com.guangji.photoguide.shutter

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ShutterGateTest {
    @Test
    fun firesAfterStableWindow() {
        val gate = ShutterGate(minScore = 80, maxFrameAgeMs = 300, stableMs = 800)
        assertFalse(gate.onFrame(90, 100, 0).shouldCapture)
        assertFalse(gate.onFrame(90, 100, 500).shouldCapture)
        assertTrue(gate.onFrame(90, 100, 900).shouldCapture)
    }

    @Test
    fun lowScoreResetsWindow() {
        val gate = ShutterGate(minScore = 80, maxFrameAgeMs = 300, stableMs = 800)
        assertFalse(gate.onFrame(90, 100, 0).shouldCapture)
        assertFalse(gate.onFrame(50, 100, 500).shouldCapture)
        assertFalse(gate.onFrame(90, 100, 900).shouldCapture)
    }

    @Test
    fun staleFrameDoesNotCount() {
        val gate = ShutterGate(minScore = 80, maxFrameAgeMs = 300, stableMs = 800)
        assertFalse(gate.onFrame(90, 500, 0).shouldCapture)
    }
}
