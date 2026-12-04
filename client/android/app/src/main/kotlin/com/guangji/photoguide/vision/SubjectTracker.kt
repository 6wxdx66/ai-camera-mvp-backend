package com.guangji.photoguide.vision

data class TrackedSubject(
    val trackId: Int,
    val box: SubjectBox,
    val missedFrames: Int = 0,
)

/**
 * 轻量多人跟踪：用上一帧框和当前检测框的 IoU 做贪心匹配。
 *
 * 这是手册第 8 周的基线实现。交叉遮挡严重时调用方应把
 * reliable=false 的事件发给 Flutter，而不是继续显示错误箭头。
 */
class SubjectTracker(
    private val iouThreshold: Float = 0.3f,
    private val maxMissedFrames: Int = 5,
) {
    private var nextTrackId = 1
    private val tracks = mutableListOf<TrackedSubject>()

    fun reset() {
        tracks.clear()
        nextTrackId = 1
    }

    fun update(detections: List<SubjectBox>): List<TrackedSubject> {
        val remaining = detections.toMutableList()
        val updated = mutableListOf<TrackedSubject>()

        for (track in tracks) {
            val best = remaining.maxByOrNull { track.box.iou(it) }
            val bestIou = best?.let { track.box.iou(it) } ?: 0f
            if (best != null && bestIou >= iouThreshold) {
                updated += TrackedSubject(
                    trackId = track.trackId,
                    box = best.normalized(),
                    missedFrames = 0,
                )
                remaining.remove(best)
            } else if (track.missedFrames + 1 <= maxMissedFrames) {
                updated += track.copy(missedFrames = track.missedFrames + 1)
            }
        }

        for (detection in remaining) {
            updated += TrackedSubject(
                trackId = nextTrackId++,
                box = detection.normalized(),
                missedFrames = 0,
            )
        }

        tracks.clear()
        tracks.addAll(updated)
        return updated.toList()
    }
}
