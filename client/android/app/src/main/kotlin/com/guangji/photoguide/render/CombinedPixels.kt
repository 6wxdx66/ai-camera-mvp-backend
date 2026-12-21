package com.guangji.photoguide.render
import kotlin.math.pow
object CombinedPixels {
 fun apply(color:Int,options:RenderOptions,lut:Lut3D?,gain:Float=2f.pow(options.exposureEv),sample:FloatArray=FloatArray(3)):Int {
        val contrast = options.contrast
        val saturation = options.saturation
        val warmthShift = options.warmth * (18f / 255f)
        val lutStrength = if (lut == null) 0f else options.strength.coerceIn(0f, 1f)
            var r = ((color shr 16) and 0xFF) / 255f
            var g = ((color shr 8) and 0xFF) / 255f
            var b = (color and 0xFF) / 255f

            // sRGB-encoded 8-bit domain; each stage clamped to [0,1].
            r = (r * gain).coerceIn(0f, 1f)
            g = (g * gain).coerceIn(0f, 1f)
            b = (b * gain).coerceIn(0f, 1f)

            r = ((r - 0.5f) * contrast + 0.5f).coerceIn(0f, 1f)
            g = ((g - 0.5f) * contrast + 0.5f).coerceIn(0f, 1f)
            b = ((b - 0.5f) * contrast + 0.5f).coerceIn(0f, 1f)

            val luma = 0.299f * r + 0.587f * g + 0.114f * b
            r = (luma + (r - luma) * saturation).coerceIn(0f, 1f)
            g = (luma + (g - luma) * saturation).coerceIn(0f, 1f)
            b = (luma + (b - luma) * saturation).coerceIn(0f, 1f)

            r = (r + warmthShift).coerceIn(0f, 1f)
            b = (b - warmthShift).coerceIn(0f, 1f)

            if (lut != null && lutStrength > 0f) {
                val out = lut.apply(r, g, b,sample)
                r = (r + (out[0] - r) * lutStrength).coerceIn(0f, 1f)
                g = (g + (out[1] - g) * lutStrength).coerceIn(0f, 1f)
                b = (b + (out[2] - b) * lutStrength).coerceIn(0f, 1f)
            }
            return (color and 0xFF000000.toInt()) or
                ((r * 255f + 0.5f).toInt() shl 16) or
                ((g * 255f + 0.5f).toInt() shl 8) or
                (b * 255f + 0.5f).toInt()
 }
}