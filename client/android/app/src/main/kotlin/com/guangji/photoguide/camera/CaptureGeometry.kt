package com.guangji.photoguide.camera

/** Pixel-edge coordinates, row-major matrices. No bitmap rewrite or JPEG recompression. */
object CaptureGeometry {
    fun sourceCropToJpeg(x: Int,y: Int,w: Int,h: Int,rotation: Int,jw: Int,jh: Int): List<Float> {
        val exif = when(rotation) { 90 -> 6; 180 -> 3; 270 -> 8; else -> 1 }
        val r = exifTransform(exif,w,h)
        val translate = listOf(1f,0f,-x.toFloat(),0f,1f,-y.toFloat(),0f,0f,1f)
        val scale = listOf(jw.toFloat()/r.second.first,0f,0f,0f,jh.toFloat()/r.second.second,0f,0f,0f,1f)
        return multiply(scale,multiply(r.first,translate))
    }
    fun multiply(a: List<Float>, b: List<Float>): List<Float> = (0..8).map { i ->
        (0..2).sumOf { k -> (a[i / 3 * 3 + k] * b[k * 3 + i % 3]).toDouble() }.toFloat()
    }
    fun inverse(m: List<Float>): List<Float> {
        val det = m[0] * m[4] - m[1] * m[3]
        require(det != 0f)
        return listOf(m[4]/det, -m[1]/det, (m[1]*m[5]-m[4]*m[2])/det,
            -m[3]/det, m[0]/det, (m[3]*m[2]-m[0]*m[5])/det, 0f,0f,1f)
    }
    fun exifTransform(exif: Int, w: Int, h: Int): Pair<List<Float>, Pair<Int,Int>> {
        val x=w.toFloat(); val y=h.toFloat()
        val m = when(exif) {
            2 -> listOf(-1f,0f,x,0f,1f,0f)
            3 -> listOf(-1f,0f,x,0f,-1f,y)
            4 -> listOf(1f,0f,0f,0f,-1f,y)
            5 -> listOf(0f,1f,0f,1f,0f,0f)
            6 -> listOf(0f,-1f,y,1f,0f,0f)
            7 -> listOf(0f,-1f,y,-1f,0f,x)
            8 -> listOf(0f,1f,0f,-1f,0f,x)
            else -> listOf(1f,0f,0f,0f,1f,0f)
        }
        return (m+listOf(0f,0f,1f)) to if(exif in 5..8) h to w else w to h
    }
    fun fill(w: Int,h: Int,vw: Int,vh: Int,mirror: Boolean): List<Float> {
        require(w>0 && h>0 && vw>0 && vh>0)
        val scale=maxOf(vw.toFloat()/w,vh.toFloat()/h)
        val tx=(vw-w*scale)/2; val ty=(vh-h*scale)/2
        return listOf(if(mirror) -scale else scale,0f,if(mirror) vw-tx else tx,0f,scale,ty,0f,0f,1f)
    }
}
