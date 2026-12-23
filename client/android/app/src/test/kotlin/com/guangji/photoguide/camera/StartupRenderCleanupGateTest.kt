package com.guangji.photoguide.camera

import org.junit.Assert.assertEquals
import org.junit.Test

class StartupRenderCleanupGateTest {
    @Test
    fun onlyFirstLaunchCleansAndOtherLaunchesWaitBeforeOpeningRoutes() {
        val gate = StartupRenderCleanupGate()
        val first = mutableListOf<Boolean>()
        val waiting = mutableListOf<Boolean>()
        gate.claim { first.add(it) }
        gate.claim { waiting.add(it) }
        gate.claim { waiting.add(it) }
        assertEquals(listOf(true), first)
        assertEquals(emptyList<Boolean>(), waiting)
        gate.finish()
        assertEquals(listOf(false, false), waiting)
        gate.claim { first.add(it) }
        gate.finish()
        assertEquals(listOf(true, false), first)
        assertEquals(listOf(false, false), waiting)
    }
}
