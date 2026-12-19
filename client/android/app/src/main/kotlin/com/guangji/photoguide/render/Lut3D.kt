package com.guangji.photoguide.render

import android.content.Context

/** CPU 侧解析 .cube；用于静态渲染和缩略图校验。GPU 侧用同一份 LUT。 */
data class Lut3D(
    val size: Int,
    val red: FloatArray,
    val green: FloatArray,
    val blue: FloatArray,
) {
    fun apply(r: Float, g: Float, b: Float): FloatArray {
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
        return floatArrayOf(blend(red), blend(green), blend(blue))
    }

    companion object {
        private val cache = java.util.concurrent.ConcurrentHashMap<String, Lut3D>()
        fun load(context: Context, path: String): Lut3D {
            cache[path]?.let { return it }
            val lines = FilterCatalog.openAsset(context, path).bufferedReader().useLines { it.toList() }
            var size = 0
            val values = ArrayList<Float>()
            for (raw in lines) {
                val line = raw.trim()
                if (line.isEmpty() || line.startsWith("#")) continue
                if (line.startsWith("LUT_3D_SIZE")) {
                    size = line.split(Regex("\\s+")).lastOrNull()?.toIntOrNull() ?: 0
                } else if (line.startsWith("TITLE") || line.startsWith("DOMAIN_MIN") ||
                    line.startsWith("DOMAIN_MAX") || line.startsWith("LUT_1D_SIZE")) {
                    continue
                } else {
                    val parts = line.split(Regex("\\s+"))
                    if (parts.size >= 3) {
                        val r = parts[0].toFloatOrNull()
                        val g = parts[1].toFloatOrNull()
                        val b = parts[2].toFloatOrNull()
                        if (r != null && g != null && b != null) {
                            values.add(r); values.add(g); values.add(b)
                        }
                    }
                }
            }
            require(size > 1 && values.size >= size * size * size * 3) { "BAD_LUT" }
            val count = size * size * size
            val red = FloatArray(count)
            val green = FloatArray(count)
            val blue = FloatArray(count)
            for (i in 0 until count) {
                red[i] = values[i * 3]
                green[i] = values[i * 3 + 1]
                blue[i] = values[i * 3 + 2]
            }
            return Lut3D(size, red, green, blue).also { cache[path] = it }
        }
    }
}
