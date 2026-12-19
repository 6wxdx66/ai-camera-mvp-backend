package com.guangji.photoguide.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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
    fun centeredFullFrameSubjectWith90DegreeRollScores60() {
        val box = SubjectBox(
            left = 0.0f,
            top = 0.0f,
            right = 1.0f,
            bottom = 1.0f,
        )
        val result = CompositionScorer.score(box, target, rollDegrees = 90f)
        // P=1, M=0 (touches every edge), H=0: 100 * 0.60 = 60.
        assertEquals(60, result?.score ?: -1)
        assertEquals(CompositionParts(1f, 0f, 0f), result?.parts)
    }

    @Test
    fun centeredSubjectWithSufficientMarginsAndNoRollScores100() {
        val box = SubjectBox(left = 0.25f, top = 0.25f, right = 0.75f, bottom = 0.75f)
        val result = CompositionScorer.score(box, target, rollDegrees = 0f)
        assertEquals(100, result?.score ?: -1)
        assertEquals(CompositionParts(1f, 1f, 1f), result?.parts)
    }

    @Test
    fun distantEdgeSubjectWith90DegreeRollScoresZero() {
        val box = SubjectBox(left = 0f, top = 0f, right = 0.1f, bottom = 0.1f)
        val result = CompositionScorer.score(box, target, rollDegrees = 90f)
        // Center distance > 0.35, zero minimum margin, |roll| > 12 degrees.
        assertEquals(0, result?.score ?: -1)
        assertEquals(CompositionParts(0f, 0f, 0f), result?.parts)
    }

    @Test
    fun validSubjectsTargetsAndRollsKeepScoresWithinInclusiveZeroTo100() {
        val boxes = listOf(
            SubjectBox(left = 0f, top = 0f, right = 1f, bottom = 1f),
            SubjectBox(left = 0.25f, top = 0.25f, right = 0.75f, bottom = 0.75f),
            SubjectBox(left = 0f, top = 0f, right = 0.1f, bottom = 0.1f),
            SubjectBox(left = 0.9f, top = 0.9f, right = 1f, bottom = 1f),
            SubjectBox(left = 0.025f, top = 0.35f, right = 0.275f, bottom = 0.65f),
        )
        val targets = listOf(0f to 0f, 1f to 1f, 0.5f to 0.5f, 1f / 3f to 2f / 3f)
        val rolls = listOf(-180f, -90f, -12f, -6f, 0f, 6f, 12f, 90f, 180f)
        val observed = mutableSetOf<Int>()
        for (box in boxes) for ((x, y) in targets) for (roll in rolls) {
            val case = "box=$box target=($x,$y) roll=$roll"
            val result = requireNotNull(CompositionScorer.score(
                box, target.copy(targetX = x, targetY = y), rollDegrees = roll,
            )) { case }
            assertTrue(case, result.score in 0..100)
            for (part in listOf(result.parts.position, result.parts.margin, result.parts.horizon)) {
                assertTrue(case, part.isFinite() && part in 0f..1f)
            }
            observed += result.score
        }
        // Ensure the cases actually exercise both ends, not just intermediate scores.
        assertTrue(observed.containsAll(listOf(0, 100)))
    }
}
