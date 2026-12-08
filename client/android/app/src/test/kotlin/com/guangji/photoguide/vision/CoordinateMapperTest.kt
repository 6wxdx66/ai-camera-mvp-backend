package com.guangji.photoguide.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CoordinateMapperTest {
    @Test
    fun rulerAAndBMapToExpectedCoordinates() {
        val a = CoordinateMapper.map(200f, 300f, 1000f, 1000f)
        val b = CoordinateMapper.map(800f, 700f, 1000f, 1000f)
        assertEquals(0.2f, a?.x ?: -1f, 0.0001f)
        assertEquals(0.3f, a?.y ?: -1f, 0.0001f)
        assertEquals(0.8f, b?.x ?: -1f, 0.0001f)
        assertEquals(0.7f, b?.y ?: -1f, 0.0001f)
    }

    @Test
    fun mirrorFlipsOnlyX() {
        val mirrored = CoordinateMapper.mapNormalized(0.2f, 0.3f, mirror = true)
        assertEquals(0.8f, mirrored.x, 0.0001f)
        assertEquals(0.3f, mirrored.y, 0.0001f)
    }

    @Test
    fun rotation180MapsAToBottomRight() {
        val rotated = CoordinateMapper.mapNormalized(0.2f, 0.3f, rotationDegrees = 180)
        assertEquals(0.8f, rotated.x, 0.0001f)
        assertEquals(0.7f, rotated.y, 0.0001f)
    }

    @Test
    fun cropMapsToSubRect() {
        val left = CoordinateMapper.mapNormalized(
            0f,
            0.5f,
            crop = CropRect(0.1f, 0.2f, 0.8f, 0.6f),
        )
        val right = CoordinateMapper.mapNormalized(
            1f,
            0.5f,
            crop = CropRect(0.1f, 0.2f, 0.8f, 0.6f),
        )
        assertEquals(0.1f, left.x, 0.0001f)
        assertEquals(0.9f, right.x, 0.0001f)
        assertEquals(0.5f, left.y, 0.0001f)
    }

    @Test
    fun zeroViewportReturnsNull() {
        assertNull(CoordinateMapper.map(10f, 10f, 0f, 0f))
    }
}
