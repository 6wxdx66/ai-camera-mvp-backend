package com.guangji.photoguide.render

data class FilterRecipe(
    val id: String,
    val strength: Float = 0f,
    val saturation: Float = 1f,
    val contrast: Float = 1f,
    val warmth: Float = 0f,
    val version: Int = 1,
    val name: String = "",
    val lut: String? = null,
    val thumbnail: String? = null,
    val lutSize: Int = 0,
    val lutColorSpace: String = "sRGB",
    val lutSha256: String? = null,
    val license: String = "",
    val previewSupported: Boolean = false,
    val captureSupported: Boolean = false,
) {
    fun normalized(): FilterRecipe = copy(
        strength = strength.coerceIn(0f, 1f),
        saturation = saturation.coerceIn(0f, 2f),
        contrast = contrast.coerceIn(0.5f, 2f),
        warmth = warmth.coerceIn(-1f, 1f),
        version = version.coerceAtLeast(1),
        lutSize = lutSize.coerceAtLeast(0),
    )

    fun toMap(): Map<String, Any?> = mapOf(
        "id" to id,
        "name" to name,
        "strength" to strength,
        "intensity" to strength,
        "saturation" to saturation,
        "contrast" to contrast,
        "warmth" to warmth,
        "version" to version,
        "lut" to lut,
        "thumbnail" to thumbnail,
        "lutSize" to lutSize,
        "lutColorSpace" to lutColorSpace,
        "lutSha256" to lutSha256,
        "license" to license,
        "previewSupported" to previewSupported,
        "captureSupported" to captureSupported,
    )

    companion object {
        fun fromMap(map: Map<*, *>?, fallback: FilterRecipe? = null): FilterRecipe {
            val source = map ?: emptyMap<String, Any>()
            val id = source["id"]?.toString() ?: fallback?.id ?: FilterCatalog.ORIGINAL
            return FilterRecipe(
                id = id,
                strength = (source["strength"] as? Number)?.toFloat()
                    ?: (source["intensity"] as? Number)?.toFloat()
                    ?: fallback?.strength ?: 0f,
                saturation = (source["saturation"] as? Number)?.toFloat()
                    ?: fallback?.saturation ?: 1f,
                contrast = (source["contrast"] as? Number)?.toFloat()
                    ?: fallback?.contrast ?: 1f,
                warmth = (source["warmth"] as? Number)?.toFloat()
                    ?: fallback?.warmth ?: 0f,
                version = (source["version"] as? Number)?.toInt()
                    ?: fallback?.version ?: 1,
                name = fallback?.name ?: "",
                lut = fallback?.lut,
                thumbnail = fallback?.thumbnail,
                lutSize = fallback?.lutSize ?: 0,
                lutColorSpace = fallback?.lutColorSpace ?: "sRGB",
                lutSha256 = fallback?.lutSha256,
                license = fallback?.license ?: "",
                previewSupported = fallback?.previewSupported ?: false,
                captureSupported = fallback?.captureSupported ?: false,
            ).normalized()
        }
    }
}
