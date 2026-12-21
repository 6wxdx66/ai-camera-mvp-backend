package com.guangji.photoguide.render
import org.junit.Assert.*
import org.junit.Test
class CombinedPixelsTest {
 @Test fun neutralAndExposureClamp(){
  assertEquals(0xff804020.toInt(),CombinedPixels.apply(0xff804020.toInt(),RenderOptions(),null))
  assertEquals(0xffffffff.toInt(),CombinedPixels.apply(0xff808080.toInt(),RenderOptions(exposureEv=2f),null))
  assertEquals(0xff202020.toInt(),CombinedPixels.apply(0xff808080.toInt(),RenderOptions(exposureEv=-2f),null))
 }
 @Test fun saturationUsesRec601(){val c=CombinedPixels.apply(0xffff0000.toInt(),RenderOptions(saturation=0f),null);assertEquals(0xff4c4c4c.toInt(),c)}
}
