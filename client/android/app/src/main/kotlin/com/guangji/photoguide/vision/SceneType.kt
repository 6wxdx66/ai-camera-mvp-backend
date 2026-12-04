package com.guangji.photoguide.vision

/** 四类场景加未知，未知时 UI 必须隐藏具体建议。 */
enum class SceneType(val wireName: String, val label: String) {
    PORTRAIT("portrait", "人像"),
    LANDSCAPE("landscape", "风景"),
    FOOD("food", "美食"),
    PET("pet", "宠物"),
    UNKNOWN("unknown", "未知");

    companion object {
        fun fromWire(value: String?): SceneType =
            values().firstOrNull { it.wireName == value } ?: UNKNOWN
    }
}

data class SceneResult(
    val type: SceneType,
    val confidence: Float,
    val source: String = "local",
)
