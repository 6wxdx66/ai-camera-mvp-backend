package com.guangji.photoguide.render

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RenderContractTest {
    @Test fun combinedOptionsNormalizeAndClamp() {
        val options = RenderOptions.fromCall(
            mapOf(
                "filterId" to "film",
                "strength" to 1.2,
                "exposureEv" to 9,
                "contrast" to 0.1,
                "saturation" to -1,
                "warmth" to 2,
                "crop" to mapOf("x" to 0.1, "y" to 0.1, "w" to 0.5, "h" to 0.5),
            ),
        )
        assertEquals("film", options.filterId)
        assertEquals(1f, options.strength, 0.00001f)
        assertEquals(2f, options.exposureEv, 0.00001f)
        assertEquals(0.5f, options.contrast, 0.00001f)
        assertEquals(0f, options.saturation, 0.00001f)
        assertEquals(1f, options.warmth, 0.00001f)
        assertEquals(0.1f, options.crop.x, 0.00001f)
    }

    @Test fun originalForcesZeroLutStrength() {
        val options = RenderOptions.fromCall(
            mapOf("filterId" to "original", "strength" to 0.8, "exposureEv" to 0.5),
        )
        assertEquals(0f, options.strength, 0.00001f)
        assertEquals(0.5f, options.exposureEv, 0.00001f)
    }

    @Test fun cropMustStayInsideNormalizedOrientedBounds() {
        try {
            RenderCrop(x = 0.8f, y = 0f, w = 0.3f, h = 1f).validated()
            throw AssertionError("expected INVALID_CROP")
        } catch (expected: RenderException) {
            assertEquals("INVALID_CROP", expected.code)
        }
    }

    @Test fun legacyRecipeDoesNotAccidentallyUseCombinedPath() {
        assertFalse(
            RenderOptions.isCombinedCall(
                mapOf(
                    "inputPath" to "a.jpg",
                    "recipe" to mapOf(
                        "id" to "film",
                        "strength" to 0.65,
                        "saturation" to 1.0,
                        "contrast" to 1.0,
                        "warmth" to 0.0,
                    ),
                ),
            ),
        )
        assertTrue(
            RenderOptions.isCombinedCall(
                mapOf("inputPath" to "a.jpg", "crop" to mapOf("x" to 0f)),
            ),
        )
        assertEquals(
            listOf(
                "exif_orient", "crop", "exposure", "contrast", "saturation",
                "warmth", "lut", "instant_border", "encode",
            ),
            RenderCapabilities.order,
        )
    }
}
