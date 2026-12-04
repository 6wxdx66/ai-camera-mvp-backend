package com.guangji.photoguide.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PoseEvaluatorTest {
    @Test
    fun rightAngleArmMatchesHandUpTemplate() {
        val result = PoseEvaluator.evaluate(
            PoseTemplate(
                id = "hand_up",
                minElbowAngle = 60f,
                maxElbowAngle = 120f,
                wristAboveShoulder = true,
            ),
            PoseLandmarks(
                leftShoulder = PosePoint(0f, 1f),
                leftElbow = PosePoint(0f, 0f),
                leftWrist = PosePoint(-1f, 0f),
            ),
        )
        assertTrue(result?.matched == true)
        assertEquals("left", result?.side)
    }

    @Test
    fun missingLandmarkReturnsNull() {
        val result = PoseEvaluator.evaluate(
            PoseTemplate(id = "hand_up"),
            PoseLandmarks(leftShoulder = PosePoint(0f, 0f)),
        )
        assertNull(result)
    }
}
