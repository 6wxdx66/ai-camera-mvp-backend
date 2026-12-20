package com.guangji.photoguide.render

import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized
import java.io.File
import kotlin.math.floor

@RunWith(Parameterized::class)
class FilterExportColorTest(private val id: String,private val strength: Float) {
    companion object {
        @JvmStatic @Parameterized.Parameters(name="{0} strength={1}") fun parameters(): List<Array<Any>> =
            listOf(arrayOf<Any>("original",0f)) + listOf("film","ccd","instant").flatMap { id ->
                listOf(0f,.5f,1f).map { arrayOf<Any>(id,it) } }
        val chart=intArrayOf(0xff000000.toInt(),0xffffffff.toInt(),0xffff0000.toInt(),0xff00ff00.toInt(),
            0xff0000ff.toInt(),0xffffff00.toInt(),0xffff00ff.toInt(),0xff00ffff.toInt(),
            0xff808080.toInt(),0xff010203.toInt(),0xfffdfefd.toInt(),0xffc08040.toInt(),
            0xff336699.toInt(),0xffe0a090.toInt(),0xff104020.toInt(),0xff4050c0.toInt())
    }
    @Test fun fixedChartMatchesShaderAtlasSamplingWithoutJpegCompression() {
        val folder=File("../../build/w033-evidence").apply { mkdirs() }
        val ppm=buildString {
            append("P3\n128 128\n255\n")
            for(y in 0 until 128)for(x in 0 until 128){val c=chart[(y/32)*4+x/32];append("${c ushr 16 and 255} ${c ushr 8 and 255} ${c and 255}\n")}
        }
        File(folder,"fixed-chart.ppm").writeText(ppm)
        if(id=="original") {for(color in chart) assertEquals(color,FilterPixels.apply(color,null,0f));return}
        val raw=Lut3D.parse(File("../../assets/luts/$id.cube").readText())
        val lut=raw.previewQuantized();val atlas=PreparedLut.from(raw);val n=raw.size
        fun tex(r:Int,g:Int,b:Int,c:Int)= (atlas.rgba.get(((g*n*n+b*n+r)*4)+c).toInt() and 255)/255.0
        for(color in chart) {
            val input=doubleArrayOf((color ushr 16 and 255)/255.0,(color ushr 8 and 255)/255.0,(color and 255)/255.0)
            val x=input[0]*(n-1);val y=input[1]*(n-1);val z=input[2]*(n-1)
            val x0=floor(x).toInt();val y0=floor(y).toInt();val z0=floor(z).toInt()
            val x1=minOf(n-1,x0+1);val y1=minOf(n-1,y0+1);val z1=minOf(n-1,z0+1)
            val result=FilterPixels.apply(color,lut,strength)
            for(c in 0..2) {
                fun plane(b:Int):Double = tex(x0,y0,b,c)*(1-(x-x0))*(1-(y-y0))+
                    tex(x1,y0,b,c)*(x-x0)*(1-(y-y0))+tex(x0,y1,b,c)*(1-(x-x0))*(y-y0)+tex(x1,y1,b,c)*(x-x0)*(y-y0)
                val graded=plane(z0)*(1-(z-z0))+plane(z1)*(z-z0)
                val expected=((input[c]+(graded-input[c])*strength).coerceIn(0.0,1.0)*255+.5).toInt()
                val actual=result ushr ((2-c)*8) and 255
                assertTrue("$id strength=$strength color=$color channel=$c expected=$expected actual=$actual",kotlin.math.abs(actual-expected)<=1)
            }
            if(strength==0f) assertEquals(color,result)
        }
    }
}
