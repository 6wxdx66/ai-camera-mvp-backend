package com.guangji.photoguide.camera

import org.junit.Assert.*
import org.junit.Test

class PreviewRecoveryTest {
    @Test fun missingFramesHaveOneRebindOneOriginalFallbackThenStop() {
        val budget = PreviewRecoveryBudget()
        assertEquals(PreviewRecoveryBudget.Action.REBIND, budget.next(false))
        assertEquals(PreviewRecoveryBudget.Action.ORIGINAL, budget.next(false))
        repeat(4) { assertEquals(PreviewRecoveryBudget.Action.FAIL, budget.next(true)) }
    }
    @Test fun realGlFailureFallsBackWithoutRepeatingBrokenGlInitialization() {
        val budget = PreviewRecoveryBudget()
        assertEquals(PreviewRecoveryBudget.Action.ORIGINAL, budget.next(false, true))
        assertEquals(PreviewRecoveryBudget.Action.FAIL, budget.next(true, true))
    }
    @Test fun originalPreviewFailureDoesNotLoop() {
        assertEquals(PreviewRecoveryBudget.Action.FAIL, PreviewRecoveryBudget().next(true))
    }
    @Test fun filteredBindingNeedsBothStreamingAndGlOutputInEitherOrder() {
        val gate = PreviewFrameGate(5, true)
        assertFalse(gate.ready)
        gate.onStreaming(5, true)
        assertFalse(gate.ready)
        gate.onGlFrame(5)
        assertTrue(gate.ready)
        gate.onStreaming(5, false)
        assertFalse(gate.ready)
        val reversed = PreviewFrameGate(6, true)
        reversed.onGlFrame(6)
        assertFalse(reversed.ready)
        reversed.onStreaming(6, true)
        assertTrue(reversed.ready)
    }
    @Test fun originalPreviewUsesActualStreamingWithoutPretendingThereWasGlOutput() {
        val gate = PreviewFrameGate(3, false)
        assertFalse(gate.ready)
        gate.onStreaming(3, true)
        assertTrue(gate.ready)
    }
    @Test fun delayedOldSessionSignalsCannotReadyNewSession() {
        val gate = PreviewFrameGate(8, true)
        gate.onGlFrame(7)
        gate.onStreaming(7, true)
        assertFalse(gate.ready)
        gate.onStreaming(8, true)
        assertFalse(gate.ready)
        gate.onGlFrame(8)
        assertTrue(gate.ready)
    }
    @Test fun disposingOldViewKeepsNewAttachment() {
        val old = Any(); val next = Any()
        val attachment = PreviewAttachment<Any>()
        attachment.view = old
        attachment.view = next
        assertFalse(attachment.detach(old))
        assertSame(next, attachment.view)
    }
    @Test fun disposingCurrentViewDetachesOnce() {
        val view = Any(); val attachment = PreviewAttachment<Any>()
        attachment.view = view
        assertTrue(attachment.detach(view))
        assertNull(attachment.view)
        assertFalse(attachment.detach(view))
    }
}
