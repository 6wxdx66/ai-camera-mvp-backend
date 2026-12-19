package com.guangji.photoguide.render

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class FilterContractTest {
    private val identity = Lut3D(2,
        floatArrayOf(0f, 1f, 0f, 1f, 0f, 1f, 0f, 1f),
        floatArrayOf(0f, 0f, 1f, 1f, 0f, 0f, 1f, 1f),
        floatArrayOf(0f, 0f, 0f, 0f, 1f, 1f, 1f, 1f))

    @Test fun lutUsesRedFastestAxisAndTrilinearInterpolation() {
        assertArrayEquals(floatArrayOf(.2f, .7f, .4f), identity.apply(.2f, .7f, .4f), .00001f)
        assertArrayEquals(floatArrayOf(1f, 0f, 1f), identity.apply(1f, 0f, 1f), .00001f)
    }

    @Test fun lutClampsInputAtBothBoundaries() {
        assertArrayEquals(floatArrayOf(0f, 1f, .5f), identity.apply(-1f, 2f, .5f), .00001f)
    }

    @Test fun formalCatalogDefaultsAndRecipeRemainOriginalCaptureOnly() {
        val expected = mapOf("original" to 0f, "film" to .65f, "ccd" to .60f, "instant" to .70f)
        assertEquals(expected.keys, FilterCatalog.filters.map { it.id }.toSet())
        expected.forEach { (id, strength) ->
            val recipe = FilterCatalog.recipeFor(id)
            assertEquals(strength, recipe.strength, .00001f)
            assertEquals(1, recipe.version)
            assertEquals(strength, recipe.toMap()["strength"])
            if (id != "original") {
                assertEquals(17, recipe.lutSize)
                assertFalse(recipe.captureSupported)
            }
        }
    }
}
