package com.guangji.photoguide.render

import android.content.Context

/** CPU 侧解析 .cube；用于静态渲染和缩略图校验。GPU 侧用同一份 LUT。 */
data class Lut3D(
    val size: Int,
    val red: FloatArray,
    val green: FloatArray,
    val blue: FloatArray,
    val readMs: Double = 0.0,
    val parseMs: Double = 0.0,
) {
    fun apply(r: Float, g: Float, b: Float, output: FloatArray = FloatArray(3)): FloatArray {
        if (size <= 1) return floatArrayOf(r, g, b)
        val rf = r.coerceIn(0f, 1f) * (size - 1)
        val gf = g.coerceIn(0f, 1f) * (size - 1)
        val bf = b.coerceIn(0f, 1f) * (size - 1)
        val r0 = rf.toInt().coerceAtMost(size - 1)
        val g0 = gf.toInt().coerceAtMost(size - 1)
        val b0 = bf.toInt().coerceAtMost(size - 1)
        val r1 = (r0 + 1).coerceAtMost(size - 1)
        val g1 = (g0 + 1).coerceAtMost(size - 1)
        val b1 = (b0 + 1).coerceAtMost(size - 1)
        val tr = rf - r0
        val tg = gf - g0
        val tb = bf - b0

        fun idx(ri: Int, gi: Int, bi: Int) = ((bi * size + gi) * size + ri)
        fun lerp(a: Float, b: Float, t: Float) = a + (b - a) * t

        val c000 = idx(r0, g0, b0)
        val c100 = idx(r1, g0, b0)
        val c010 = idx(r0, g1, b0)
        val c110 = idx(r1, g1, b0)
        val c001 = idx(r0, g0, b1)
        val c101 = idx(r1, g0, b1)
        val c011 = idx(r0, g1, b1)
        val c111 = idx(r1, g1, b1)

        fun blend(channel: FloatArray): Float {
            val c00 = lerp(channel[c000], channel[c100], tr)
            val c10 = lerp(channel[c010], channel[c110], tr)
            val c01 = lerp(channel[c001], channel[c101], tr)
            val c11 = lerp(channel[c011], channel[c111], tr)
            return lerp(lerp(c00, c10, tg), lerp(c01, c11, tg), tb)
        }
        output[0]=blend(red);output[1]=blend(green);output[2]=blend(blue);return output
    }

    fun previewQuantized(): Lut3D = copy(
        red=FloatArray(red.size){(red[it].coerceIn(0f,1f)*255f+.5f).toInt()/255f},
        green=FloatArray(green.size){(green[it].coerceIn(0f,1f)*255f+.5f).toInt()/255f},
        blue=FloatArray(blue.size){(blue[it].coerceIn(0f,1f)*255f+.5f).toInt()/255f})
    companion object {
        private val parsed = java.util.concurrent.ConcurrentHashMap<String, java.util.concurrent.FutureTask<Lut3D>>()
        fun load(context: Context, path: String): Lut3D {
            val task = java.util.concurrent.FutureTask {
                val start=System.nanoTime()
                val text=FilterCatalog.openAsset(context,path).bufferedReader().use { it.readText() }
                val readEnd=System.nanoTime()
                val result=parse(text)
                result.copy(readMs=(readEnd-start)/1e6,parseMs=(System.nanoTime()-readEnd)/1e6)
            }
            val existing = parsed.putIfAbsent(path, task)
            val result = existing ?: task.also { it.run() }
            try { return result.get() } catch (error: Exception) { parsed.remove(path,result); throw error }
        }
        fun parse(text: String): Lut3D {
            var size = 0
            var red = FloatArray(0); var green = FloatArray(0); var blue = FloatArray(0)
            var count = 0
            text.lineSequence().forEach { raw ->
                val tokens = java.util.StringTokenizer(raw)
                if (!tokens.hasMoreTokens()) return@forEach
                val first = tokens.nextToken()
                if (first.startsWith("#")) return@forEach
                when (first) {
                    "LUT_3D_SIZE" -> {
                        size = tokens.nextToken().toInt()
                        require(size in 2..64) { "BAD_LUT_SIZE" }
                        red=FloatArray(size*size*size);green=FloatArray(red.size);blue=FloatArray(red.size)
                    }
                    "TITLE", "DOMAIN_MIN", "DOMAIN_MAX", "LUT_1D_SIZE" -> Unit
                    else -> {
                        require(count < red.size && tokens.countTokens() >= 2) { "BAD_LUT" }
                        val r=first.toFloat();val g=tokens.nextToken().toFloat();val b=tokens.nextToken().toFloat()
                        require(r.isFinite() && g.isFinite() && b.isFinite()) { "BAD_LUT_VALUE" }
                        red[count]=r;green[count]=g;blue[count]=b;count++
                    }
                }
            }
            require(size > 1 && count == red.size) { "BAD_LUT" }
            return Lut3D(size,red,green,blue)
        }
    }
}
