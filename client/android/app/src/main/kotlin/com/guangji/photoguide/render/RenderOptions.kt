package com.guangji.photoguide.render

/** 组合渲染的裁剪框：EXIF 转正后的画面、左上原点、归一化 [0,1]。 */
data class RenderCrop(
    val x: Float = 0f,
    val y: Float = 0f,
    val w: Float = 1f,
    val h: Float = 1f,
) {
    fun validated(): RenderCrop {
        val values = listOf(x, y, w, h)
        if (values.any { !it.isFinite() }) {
            throw RenderException("INVALID_CROP", "crop values must be finite")
        }
        if (x < -0.0001f || y < -0.0001f || w <= 0f || h <= 0f ||
            x + w > 1.0001f || y + h > 1.0001f
        ) {
            throw RenderException(
                "INVALID_CROP",
                "crop must be within normalized oriented bounds: x,y,w,h",
            )
        }
        return RenderCrop(
            x = x.coerceIn(0f, 1f),
            y = y.coerceIn(0f, 1f),
            w = w.coerceIn(0f, 1f),
            h = h.coerceIn(0f, 1f),
        )
    }

    fun toMap(): Map<String, Any> = mapOf(
        "x" to x,
        "y" to y,
        "w" to w,
        "h" to h,
    )
}

/** 组合渲染入参；与 W03.1 FilterRecipe 分开，避免改变快门配方语义。 */
data class RenderOptions(
    val filterId: String = FilterCatalog.ORIGINAL,
    val strength: Float = 0f,
    val exposureEv: Float = 0f,
    val contrast: Float = 1f,
    val saturation: Float = 1f,
    val warmth: Float = 0f,
    val crop: RenderCrop = RenderCrop(),
    val outputPath: String? = null,
    val renderId: String? = null,
    val cropPreset: RenderCropPreset? = null,
) {
    fun normalized(): RenderOptions = copy(
        strength = strength.coerceIn(0f, 1f),
        exposureEv = exposureEv.coerceIn(-2f, 2f),
        contrast = contrast.coerceIn(0.5f, 2f),
        saturation = saturation.coerceIn(0f, 2f),
        warmth = warmth.coerceIn(-1f, 1f),
    )

    companion object {
        private val TOP_LEVEL_COMBINED_KEYS = setOf(
            "filterId", "lutStrength", "crop", "cropRect", "cropSpace",
            "exposureEv", "exposure", "contrast", "saturation", "warmth",
            "outputPath", "renderId", "renderVersion", "cropPreset",
        )
        private val NESTED_COMBINED_KEYS = setOf(
            "filterId", "lutStrength", "crop", "cropRect", "cropSpace",
            "exposureEv", "exposure", "outputPath", "renderId", "renderVersion", "cropPreset",
        )

        /** 判断是否走组合渲染；旧 inputPath + recipe 继续走原静态渲染。 */
        fun isCombinedCall(args: Map<*, *>): Boolean {
            if (args.keys.any { it.toString() in TOP_LEVEL_COMBINED_KEYS }) return true
            val recipe = args["recipe"] as? Map<*, *> ?: return false
            return recipe.keys.any { it.toString() in NESTED_COMBINED_KEYS }
        }

        fun fromCall(args: Map<*, *>): RenderOptions {
            val recipe = args["recipe"] as? Map<*, *>
            fun get(key: String): Any? = args[key] ?: recipe?.get(key)
            val rawId = get("filterId")?.toString()
                ?: recipe?.get("id")?.toString()
                ?: FilterCatalog.ORIGINAL
            val cropSpace = get("cropSpace")?.toString()
            if (cropSpace != null && cropSpace != "normalized_oriented") {
                throw RenderException(
                    "INVALID_CROP_SPACE",
                    "cropSpace must be normalized_oriented",
                )
            }
            val info = FilterCatalog.find(rawId)
                ?: throw RenderException("UNKNOWN_FILTER", "unknown filter id: $rawId")
            val strength = floatOrNull(get("strength"))
                ?: floatOrNull(get("lutStrength"))
                ?: floatOrNull(recipe?.get("strength"))
                ?: info.defaultStrength
            val cropMap = (args["crop"] as? Map<*, *>)
                ?: (args["cropRect"] as? Map<*, *>)
                ?: (recipe?.get("crop") as? Map<*, *>)
                ?: (recipe?.get("cropRect") as? Map<*, *>)
            val crop = if (cropMap == null) RenderCrop() else RenderCrop(
                x = floatOrNull(cropMap["x"]) ?: 0f,
                y = floatOrNull(cropMap["y"]) ?: 0f,
                w = floatOrNull(cropMap["w"]) ?: 1f,
                h = floatOrNull(cropMap["h"]) ?: 1f,
            ).validated()
            val options = RenderOptions(
                filterId = info.id,
                strength = if (info.id == FilterCatalog.ORIGINAL) 0f else strength,
                exposureEv = floatOrNull(get("exposureEv"))
                    ?: floatOrNull(get("exposure")) ?: 0f,
                contrast = floatOrNull(get("contrast")) ?: 1f,
                saturation = floatOrNull(get("saturation")) ?: 1f,
                warmth = floatOrNull(get("warmth")) ?: 0f,
                crop = crop,
                outputPath = get("outputPath")?.toString(),
                renderId = get("renderId")?.toString(),
                cropPreset = get("cropPreset")?.let { raw ->
                    RenderCropPreset.entries.find { it.name == raw }
                        ?: throw RenderException("INVALID_CROP", "unknown crop preset")
                },
            ).normalized()
            if (!options.exposureEv.isFinite() || !options.contrast.isFinite() ||
                !options.saturation.isFinite() || !options.warmth.isFinite() ||
                !options.strength.isFinite()
            ) {
                throw RenderException("INVALID_PARAMETER", "render parameters must be finite")
            }
            return options
        }

        private fun floatOrNull(value: Any?): Float? {
            if(value==null)return null
            val parsed=when(value){is Number->value.toFloat();is String->value.toFloatOrNull();else->null}
            if(parsed==null || !parsed.isFinite())throw RenderException("INVALID_PARAMETER","parameters must be finite numbers")
            return parsed
        }

    }
}

/** 组合渲染固定的执行顺序；返回给 A 用于诊断/文档对齐。 */
object RenderCapabilities {
    const val VERSION = 2
    val order: List<String> = listOf(
        "exif_orient",
        "crop",
        "exposure",
        "contrast",
        "saturation",
        "warmth",
        "lut",
        "instant_border",
        "encode",
    )

    fun toMap(): Map<String, Any?> = mapOf(
        "version" to VERSION,
        "supported" to true,
        "cropSpace" to "normalized_oriented",
        "order" to order,
        "exif" to mapOf(
            "appliedBeforeCrop" to true,
            "orientationRange" to "1..8; 0/unknown treated as normal",
            "outputExifOrientation" to 1,
        ),
        "filterDefaults" to FilterCatalog.filters.associate { it.id to it.defaultStrength },
        "params" to mapOf(
            "exposureEv" to mapOf("min" to -2.0, "max" to 2.0, "default" to 0.0, "unit" to "EV stop"),
            "contrast" to mapOf("min" to 0.5, "max" to 2.0, "default" to 1.0, "unit" to "factor, pivot 0.5"),
            "saturation" to mapOf("min" to 0.0, "max" to 2.0, "default" to 1.0, "unit" to "factor"),
            "warmth" to mapOf("min" to -1.0, "max" to 1.0, "default" to 0.0, "unit" to "signed factor"),
            "lutStrength" to mapOf("min" to 0.0, "max" to 1.0, "default" to "per filter", "unit" to "blend factor"),
            "crop" to mapOf(
                "space" to "normalized_oriented",
                "presets" to RenderCropPreset.entries.map { it.name },
                "x" to mapOf("min" to 0.0, "max" to 1.0),
                "y" to mapOf("min" to 0.0, "max" to 1.0),
                "w" to mapOf("min" to 0.0, "max" to 1.0),
                "h" to mapOf("min" to 0.0, "max" to 1.0),
            ),
        ),
        "output" to mapOf(
            "preservesOriginal" to true,
            "independentNewFile" to true,
            "atomicReplace" to true,
            "jpegQuality" to 92,
            "preservedOldOutputOnFailure" to true,
        ),
    )
}

class RenderException(
    val code: String,
    message: String,
) : Exception(message)
