package com.guangji.photoguide.camera

import org.junit.Assert.*
import org.junit.Test

class CaptureGeometryTest {
    private fun point(m: List<Float>, x: Float, y: Float) =
        (m[0]*x+m[1]*y+m[2]) to (m[3]*x+m[4]*y+m[5])
    @Test fun knownPortraitExifAndRoundTrip() {
        // Raw 4000x3000 rotated 90 CW -> 3000x4000 -> 1080x1440.
        val exif = CaptureGeometry.exifTransform(6,4000,3000)
        assertEquals(3000 to 4000, exif.second)
        val m=CaptureGeometry.multiply(CaptureGeometry.fill(3000,4000,1080,1440,false),exif.first)
        val p=point(m,800f,900f)
        assertEquals(756f,p.first,0.01f); assertEquals(288f,p.second,0.01f)
        val back=point(CaptureGeometry.inverse(m),756f,288f)
        assertEquals(800f,back.first,0.01f); assertEquals(900f,back.second,0.01f)
    }
    @Test fun independentSquareCropReference() {
        // 4000x3000 source cropped at x=500 to 3000 square, rotated CW.
        val m=CaptureGeometry.sourceCropToJpeg(500,0,3000,3000,90,3000,3000)
        val p=point(m,1100f,900f)
        assertEquals(2100f,p.first,0.01f); assertEquals(600f,p.second,0.01f)
        val q=point(CaptureGeometry.inverse(m),2100f,600f)
        assertEquals(1100f,q.first,0.01f); assertEquals(900f,q.second,0.01f)
    }
    @Test fun unknownExifIsNotFakedAndAllEightOrientationsInvert() {
        assertEquals(3000 to 2250,CaptureGeometry.exifTransform(0,3000,2250).second)
        for (e in 0..8) {
            val m=CaptureGeometry.exifTransform(e,4000,3000).first
            val p=point(m,800f,900f); val q=point(CaptureGeometry.inverse(m),p.first,p.second)
            assertEquals(800f,q.first,0.01f); assertEquals(900f,q.second,0.01f)
        }
    }
    @Test fun sixAspectOutputsDoNotRequireCenterCropWhenAligned() {
        for ((w,h) in listOf(3000 to 4000,4000 to 3000,3000 to 3000,3000 to 3000,2250 to 4000,4000 to 2250)) {
            val m=CaptureGeometry.fill(w,h,w,h,false)
            assertEquals(0f,m[2],0f); assertEquals(0f,m[5],0f)
        }
    }
}
