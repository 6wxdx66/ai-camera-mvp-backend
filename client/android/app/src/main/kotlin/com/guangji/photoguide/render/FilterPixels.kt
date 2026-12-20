package com.guangji.photoguide.render

/** Reuses B's trilinear interpolation; same normalized-sRGB mix as the preview shader. */
object FilterPixels {
    fun apply(color: Int,lut: Lut3D?,strength: Float,sample: FloatArray=FloatArray(3)): Int {
        if(lut==null || strength==0f) return color
        val r=(color ushr 16 and 255)/255f;val g=(color ushr 8 and 255)/255f;val b=(color and 255)/255f
        lut.apply(r,g,b,sample)
        fun mixed(a: Float,v: Float) = ((a+(v-a)*strength).coerceIn(0f,1f)*255f+.5f).toInt()
        return (color and -0x1000000) or (mixed(r,sample[0]) shl 16) or (mixed(g,sample[1]) shl 8) or mixed(b,sample[2])
    }
}
