package com.guangji.photoguide.vision

import android.graphics.Bitmap

/**
 * 场景模型接口。模型文件放入 assets/models 后由实现类加载。
 * 没有模型时返回 unknown，不能伪造置信度。
 */
interface SceneClassifier {
    fun classify(bitmap: Bitmap): SceneResult
}

class UnavailableSceneClassifier : SceneClassifier {
    override fun classify(bitmap: Bitmap): SceneResult =
        SceneResult(SceneType.UNKNOWN, 0f, "model-not-installed")
}
