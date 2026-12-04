package com.guangji.photoguide.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LightingJudgeTest {
    @Test
    fun backlightIsDetected() {
        val result = LightingJudge.judge(
            LightingSample(
                face = 70f,
                leftCheek = 72f,
                rightCheek = 69f,
                eye = 68f,
                forehead = 80f,
                background = 160f,
            ),
        )
        assertEquals("backlight", result?.type)
    }

    @Test
    fun evenLightReturnsNull() {
        val result = LightingJudge.judge(
            LightingSample(
                face = 120f,
                leftCheek = 118f,
                rightCheek = 122f,
                eye = 115f,
                forehead = 124f,
                background = 126f,
            ),
        )
        assertNull(result)
    }
}
