package com.guangji.photoguide.render

import android.content.Context
import java.io.FileNotFoundException
import java.security.MessageDigest

/** 正式滤镜目录：W03.1 契约的唯一真源。 */
data class FilterInfo(
    val id: String,
    val name: String,
    val version: Int,
    val defaultStrength: Float,
    val thumbnail: String,
    val lut: String?,
    val lutFormat: String?,
    val lutSize: Int,
    val lutColorSpace: String,
    val lutSha256: String?,
    val license: String,
    val previewSupported: Boolean,
    val captureSupported: Boolean,
)

object FilterCatalog {
    private val readyCache = java.util.concurrent.ConcurrentHashMap<String, Boolean>()
    const val ORIGINAL = "original"

    val filters: List<FilterInfo> = listOf(
        FilterInfo(
            id = ORIGINAL,
            name = "原色",
            version = 1,
            defaultStrength = 0f,
            thumbnail = "assets/filters/neutral_thumbnail.png",
            lut = null,
            lutFormat = null,
            lutSize = 0,
            lutColorSpace = "sRGB",
            lutSha256 = null,
            license = "project-generated",
            previewSupported = true,
            captureSupported = true,
        ),
        FilterInfo(
            id = "film",
            name = "胶片",
            version = 1,
            defaultStrength = 0.65f,
            thumbnail = "assets/filters/thumbnails/film.png",
            lut = "assets/luts/film.cube",
            lutFormat = "cube",
            lutSize = 17,
            lutColorSpace = "sRGB",
            lutSha256 = "324ad15a223268de1d1f610dd9062d378e1c739d3f094efae103886e6fe71f87",
            license = "CC0-1.0 (project-generated)",
            previewSupported = true,
            captureSupported = false,
        ),
        FilterInfo(
            id = "ccd",
            name = "CCD",
            version = 1,
            defaultStrength = 0.60f,
            thumbnail = "assets/filters/thumbnails/ccd.png",
            lut = "assets/luts/ccd.cube",
            lutFormat = "cube",
            lutSize = 17,
            lutColorSpace = "sRGB",
            lutSha256 = "17d269b8209816cfd839d6f39cf133255432d848b78a22ae62c21be462d1f4b9",
            license = "CC0-1.0 (project-generated)",
            previewSupported = true,
            captureSupported = false,
        ),
        FilterInfo(
            id = "instant",
            name = "拍立得",
            version = 1,
            defaultStrength = 0.70f,
            thumbnail = "assets/filters/thumbnails/instant.png",
            lut = "assets/luts/instant.cube",
            lutFormat = "cube",
            lutSize = 17,
            lutColorSpace = "sRGB",
            lutSha256 = "27663e6d6a7ab96c1307d6d2c2add4c347be67acded0281b52288b28347650d4",
            license = "CC0-1.0 (project-generated)",
            previewSupported = true,
            captureSupported = false,
        ),
    )

    private val aliases = mapOf(
        "film_pending" to "film",
        "film_400" to "film",
        "film_negative" to "film",
        "ccd_pending" to "ccd",
        "ccd_soft" to "ccd",
        "ccd_dream" to "ccd",
        "instant_pending" to "instant",
        "instant_600" to "instant",
        "polaroid" to "instant",
    )

    fun find(raw: String?): FilterInfo? {
        val value = raw?.trim().orEmpty()
        if (value.isEmpty()) return null
        val lower = value.lowercase()
        val mapped = aliases[lower] ?: lower
        return filters.firstOrNull { it.id == mapped }
    }

    fun resolveId(raw: String?): String = find(raw)?.id ?: ORIGINAL

    fun info(id: String?): FilterInfo = find(id) ?: filters.first()

    fun recipeFor(id: String?, strength: Float? = null): FilterRecipe {
        val info = info(id)
        return FilterRecipe(
            id = info.id,
            strength = strength ?: info.defaultStrength,
            saturation = 1f,
            contrast = 1f,
            warmth = 0f,
            version = info.version,
            name = info.name,
            lut = info.lut,
            thumbnail = info.thumbnail,
            lutSize = info.lutSize,
            lutColorSpace = info.lutColorSpace,
            lutSha256 = info.lutSha256,
            license = info.license,
            previewSupported = info.previewSupported,
            captureSupported = info.captureSupported,
        ).normalized()
    }

    /** 原色始终可用；滤镜必须有 LUT、校验值匹配，并有缩略图。 */
    fun isReady(context: Context, info: FilterInfo): Boolean {
        if (info.id == ORIGINAL || info.lut == null) return true
        return readyCache.getOrPut("${info.id}:${info.version}:${info.lutSha256}") {
            hasAsset(context, info.lut) && hasAsset(context, info.thumbnail) &&
                (info.lutSha256 == null || info.lutSha256.equals(sha256(context, info.lut), ignoreCase = true))
        }
    }

    /** 能力查询：A 只启用 ready + previewSupported 的条目。 */
    fun capabilities(context: Context): List<Map<String, Any?>> =
        filters.map { info ->
            val ready = isReady(context, info)
            mapOf(
                "id" to info.id,
                "name" to info.name,
                "version" to info.version,
                "defaultStrength" to info.defaultStrength,
                "thumbnail" to info.thumbnail,
                "lut" to info.lut,
                "lutFormat" to info.lutFormat,
                "lutSize" to info.lutSize,
                "lutColorSpace" to info.lutColorSpace,
                "lutSha256" to info.lutSha256,
                "license" to info.license,
                "ready" to ready,
                "previewSupported" to (ready && info.previewSupported),
                "captureSupported" to (ready && info.captureSupported),
            )
        }

    fun hasAsset(context: Context, path: String?): Boolean {
        if (path.isNullOrEmpty()) return false
        return try {
            openAsset(context, path).use { true }
        } catch (_: Exception) {
            false
        }
    }

    fun openAsset(context: Context, path: String) =
        try {
            context.assets.open("flutter_assets/$path")
        } catch (_: FileNotFoundException) {
            context.assets.open(path)
        }

    fun sha256(context: Context, path: String): String? = try {
        openAsset(context, path).use { input ->
            val digest = MessageDigest.getInstance("SHA-256")
            val buffer = ByteArray(8192)
            while (true) {
                val read = input.read(buffer)
                if (read <= 0) break
                digest.update(buffer, 0, read)
            }
            digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xFF) }
        }
    } catch (_: Exception) {
        null
    }
}
