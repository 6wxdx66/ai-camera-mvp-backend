package com.guangji.photoguide.render

import org.junit.Assert.*
import org.junit.Test

class PhotoThumbnailsTest {
    @Test fun fullResolutionJpegIsSubsampledBeforeDecode() {
        for((w,h) in listOf(2978 to 3970,3970 to 2978,8000 to 6000,640 to 480,128 to 128)) {
            val sample=PhotoThumbnails.sampleSize(w,h)
            assertTrue(sample>=1 && sample and (sample-1)==0)
            assertTrue(maxOf(w,h)/sample<=640)
        }
    }
    @Test(expected=IllegalArgumentException::class) fun invalidBoundsCannotDecode() {
        PhotoThumbnails.sampleSize(0,100)
    }
}
