package com.guangji.photoguide.vision

import org.junit.Assert.*
import org.junit.Test

class VisionFrameFreshnessTest {
    @Test fun stalePendingIsRejectedAndFreshFramesRemainEligibleAfterSlowTasks() {
        for (duration in listOf(60L, 150L, 300L, 450L, 700L)) {
            val latest = duration / 150 * 150
            assertTrue(visionFrameCanStart(latest, duration))
        }
        assertTrue(visionFrameCanStart(1000, 1449))
        assertFalse(visionFrameCanStart(1000, 1450))
        assertFalse(visionFrameCanStart(1000, 1700))
        assertTrue(visionFrameCanStart(1750, 1755))
    }
}
