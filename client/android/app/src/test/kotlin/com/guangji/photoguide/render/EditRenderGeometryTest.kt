package com.guangji.photoguide.render

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class EditRenderGeometryTest {
    @Test fun legacyDriftIsReproducibleAndOnlyExplicitSquareSnaps() {
        val size = PixelSize(2978, 3970)
        val crop = RenderCrop(0f, .125f, 1f, .75f)
        val legacy = pixelCrop(crop, size)
        assertEquals(PixelCrop(0, 496, 2978, 2977), legacy)
        assertEquals(PixelCrop(0, 496, 2978, 2978), pixelCrop(crop, size, RenderCropPreset.square))
        assertNull(RenderOptions.fromCall(mapOf("crop" to crop.toMap())).cropPreset)
        assertEquals(RenderCropPreset.square, RenderOptions.fromCall(
            mapOf("crop" to crop.toMap(), "cropPreset" to "square")
        ).cropPreset)
    }

    @Test fun oddEvenPortraitLandscapeAndAllEdgesStayInside() {
        for (full in listOf(PixelSize(2978, 3970), PixelSize(3970, 2978),
            PixelSize(3023, 4031), PixelSize(4031, 3023))) {
            for (decoded in listOf(full, PixelSize(full.width / 4, full.height / 4))) {
                for (x in listOf(0f, .37f)) for (y in listOf(0f, .21f)) {
                    val box = RenderCrop(x, y, .63f, .79f)
                    for (preset in RenderCropPreset.entries) {
                        val p = pixelCrop(box, decoded, preset, full)
                        val portrait = full.width < full.height
                        val ratio = when (preset) {
                            RenderCropPreset.square -> 1.0
                            RenderCropPreset.original -> full.width.toDouble() / full.height
                            RenderCropPreset.fourThree -> if (portrait) 3.0 / 4 else 4.0 / 3
                            RenderCropPreset.sixteenNine -> if (portrait) 9.0 / 16 else 16.0 / 9
                        }
                        assertTrue(p.left >= 0 && p.top >= 0 && p.width > 0 && p.height > 0)
                        assertTrue(p.left + p.width <= decoded.width && p.top + p.height <= decoded.height)
                        if (preset == RenderCropPreset.square) assertEquals(p.width, p.height)
                        val error = if (ratio >= 1) abs(p.width / ratio - p.height) else abs(p.height * ratio - p.width)
                        assertTrue(error <= .5)
                    }
                }
            }
        }
    }

    @Test fun exifGeometryUsesOrientedAxesBeforeApplyingPreset() {
        for (exif in 0..8) {
            val full = orientedSize(3970, 2978, exif)
            val oriented = if (exif in 5..8) PixelSize(2978, 3970) else PixelSize(3970, 2978)
            assertEquals(oriented, full)
            val p = pixelCrop(RenderCrop(), full, RenderCropPreset.fourThree)
            assertEquals(exif in 5..8, p.width < p.height)
        }
    }

    @Test fun borderOutsideCropUsesFullSizeMinimumAndAddsOnlyForInstant() {
        for (strength in listOf(0f, .25f, .8f)) {
            val options = RenderOptions.fromCall(mapOf("filterId" to "instant", "strength" to strength))
            assertEquals(RenderBorder(12, 18), renderBorder(options.filterId, 200, 200))
            assertEquals(RenderBorder(3, 5), renderBorder(options.filterId, 50, 200))
            val border = renderBorder(options.filterId, 2978, 2978)
            assertEquals(PixelSize(3186, 3238), PixelSize(2978 + border.side * 2, 2978 + border.side + border.bottom))
        }
        for (id in listOf("original", "film", "ccd")) {
            assertEquals(RenderBorder(0, 0), renderBorder(id, 200, 200))
        }
    }
}
