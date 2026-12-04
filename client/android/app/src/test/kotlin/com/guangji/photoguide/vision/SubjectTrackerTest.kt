package com.guangji.photoguide.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SubjectTrackerTest {
    @Test
    fun movesKeepTrackId() {
        val tracker = SubjectTracker(iouThreshold = 0.2f)
        val first = tracker.update(
            listOf(
                SubjectBox(0, 0.1f, 0.1f, 0.3f, 0.5f),
                SubjectBox(0, 0.6f, 0.1f, 0.8f, 0.5f),
            ),
        )
        assertEquals(listOf(1, 2), first.map { it.trackId })

        val second = tracker.update(
            listOf(
                SubjectBox(0, 0.12f, 0.1f, 0.32f, 0.5f),
                SubjectBox(0, 0.58f, 0.1f, 0.78f, 0.5f),
            ),
        )
        assertEquals(listOf(1, 2), second.map { it.trackId })
    }

    @Test
    fun missedTracksAreDropped() {
        val tracker = SubjectTracker(maxMissedFrames = 0)
        tracker.update(listOf(SubjectBox(0, 0.1f, 0.1f, 0.3f, 0.5f)))
        assertTrue(tracker.update(emptyList()).isEmpty())
    }
}
