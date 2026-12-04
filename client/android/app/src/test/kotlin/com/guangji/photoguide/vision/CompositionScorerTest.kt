package com.guangji.photoguide.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CompositionScorerTest {
    private val target = CompositionTarget(
        ruleId = "third_left",
        targetX = 0.5f,
        targetY = 0.5f,
    )

    @Test
    fun score88ForPosition08Margin1Horizon1() {
        // 中心横向偏 0.07 -> P=0.8；最小边距 0.33 -> M=1；无横滚 -> H=1
        val box = SubjectBox(
            left = 0.47f,
            top = 0.35f,
            right = 0.67f,
            bottom = 0.65f,
        )
        val result = CompositionScorer.score(box, target, rollDegrees = 0f)
        assertEquals(88, result?.score ?: -1)
        assertEquals("third_left", result?.ruleId)
    }

    @Test
    fun missingSubjectReturnsNull() {
        assertNull(CompositionScorer.score(null, target))
    }

    @Test
    fun scoreIsClampedTo0To100() {
        val box = SubjectBox(
            left = 0.0f,
            top = 0.0f,
            right = 1.0f,
            bottom = 1.0f,
        )
        val result = CompositionScorer.score(box, target, rollDegrees = 90f)
        assertEquals(100, result?.score ?: -1)
    }
}
