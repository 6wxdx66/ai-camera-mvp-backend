package com.guangji.photoguide.vision

import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageProxy
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetector
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.face.FaceLandmark
import java.io.Closeable

/**
 * 人像 MVP 的主体检测：ML Kit Face Detection（端侧、免费）。
 *
 * 输出归一化 SubjectBox + 眼睛关键点，供分步引导使用。
 * 只做人脸，不做风景/美食/全身姿态；后续再换 TFLite。
 */
data class SubjectDetection(
    val box: SubjectBox,
    val confidence: Float = 1f,
    val leftEye: PosePoint? = null,
    val rightEye: PosePoint? = null,
)

class FaceSubjectDetector : Closeable {
    private val detector: FaceDetector = FaceDetection.getClient(
        FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_FAST)
            .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_ALL)
            .setClassificationMode(FaceDetectorOptions.CLASSIFICATION_MODE_NONE)
            .setMinFaceSize(0.12f)
            .build(),
    )

    @ExperimentalGetImage
    fun detect(
        imageProxy: ImageProxy,
        onResult: (List<SubjectDetection>) -> Unit,
    ) {
        val mediaImage = imageProxy.image
        if (mediaImage == null) {
            onResult(emptyList())
            imageProxy.close()
            return
        }
        val input = InputImage.fromMediaImage(
            mediaImage,
            imageProxy.imageInfo.rotationDegrees,
        )
        detector.process(input)
            .addOnSuccessListener { faces ->
                // ML Kit 返回的是旋转后图像坐标；90/270 时宽高要交换。
                val rotation = imageProxy.imageInfo.rotationDegrees
                val swapped = rotation == 90 || rotation == 270
                val width = (if (swapped) imageProxy.height else imageProxy.width)
                    .toFloat()
                    .coerceAtLeast(1f)
                val height = (if (swapped) imageProxy.width else imageProxy.height)
                    .toFloat()
                    .coerceAtLeast(1f)
                val detections = faces.mapNotNull { face ->
                    val bounds = face.boundingBox
                    val faceLeft = bounds.left / width
                    val faceTop = bounds.top / height
                    val faceRight = bounds.right / width
                    val faceBottom = bounds.bottom / height
                    val faceW = (faceRight - faceLeft).coerceAtLeast(0.01f)
                    val faceH = (faceBottom - faceTop).coerceAtLeast(0.01f)
                    // 人脸框扩成“上半身近似框”：MVP 引导按上半身构图，真机再调系数。
                    val box = SubjectBox(
                        left = faceLeft - faceW * 0.65f,
                        top = faceTop - faceH * 0.35f,
                        right = faceRight + faceW * 0.65f,
                        bottom = faceBottom + faceH * 2.2f,
                    ).normalized()
                    if (box.width <= 0.01f || box.height <= 0.01f) return@mapNotNull null
                    SubjectDetection(
                        box = box,
                        confidence = 1f,
                        leftEye = face.getLandmark(FaceLandmark.LEFT_EYE)?.position?.let {
                            PosePoint(it.x / width, it.y / height, 1f)
                        },
                        rightEye = face.getLandmark(FaceLandmark.RIGHT_EYE)?.position?.let {
                            PosePoint(it.x / width, it.y / height, 1f)
                        },
                    )
                }
                onResult(detections)
            }
            .addOnFailureListener {
                onResult(emptyList())
            }
            .addOnCompleteListener {
                imageProxy.close()
            }
    }

    override fun close() {
        detector.close()
    }
}
