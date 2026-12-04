package com.guangji.photoguide.render

data class FilterRecipe(
    val id: String,
    val strength: Float = 1f,
    val saturation: Float = 1f,
    val contrast: Float = 1f,
    val warmth: Float = 0f,
    val version: Int = 1,
) {
    fun normalized(): FilterRecipe = copy(
        strength = strength.coerceIn(0f, 1f),
        saturation = saturation.coerceIn(0f, 2f),
        contrast = contrast.coerceIn(0.5f, 2f),
        warmth = warmth.coerceIn(-1f, 1f),
        version = version.coerceAtLeast(1),
    )

    fun toMap(): Map<String, Any> = mapOf(
        "id" to id,
        "strength" to strength,
        "saturation" to saturation,
        "contrast" to contrast,
        "warmth" to warmth,
        "version" to version,
    )

    companion object {
        fun fromMap(map: Map<*, *>?): FilterRecipe {
            val source = map ?: emptyMap<String, Any>()
            return FilterRecipe(
                id = source["id"]?.toString() ?: "original",
                strength = (source["strength"] as? Number)?.toFloat() ?: 1f,
                saturation = (source["saturation"] as? Number)?.toFloat() ?: 1f,
                contrast = (source["contrast"] as? Number)?.toFloat() ?: 1f,
                warmth = (source["warmth"] as? Number)?.toFloat() ?: 0f,
                version = (source["version"] as? Number)?.toInt() ?: 1,
            ).normalized()
        }
    }
}
