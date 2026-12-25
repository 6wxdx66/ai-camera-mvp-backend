package com.guangji.photoguide.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class VisionContractTest {
    private fun map(m: List<Double>, x: Double, y: Double): Pair<Double, Double> {
        val w = m[6] * x + m[7] * y + m[8]
        return Pair(
            (m[0] * x + m[1] * y + m[2]) / w,
            (m[3] * x + m[4] * y + m[5]) / w,
        )
    }

    @Test fun backFillCenterMatrixMatchesFixture() {
        val g = VisionGeometryCalculator.fromAnalysis(
            lens = "back", aspectRatio = "4:3",
            analysisWidth = 600, analysisHeight = 800,
            cropLeft = 0, cropTop = 0, cropRight = 600, cropBottom = 800,
            rotationDegrees = 0, previewWidth = 1080, previewHeight = 1920,
            previewMirrored = false, zoomRatio = 1f,
        )
        assertNotNull(g)
        assertEquals(listOf(1440.0, 0.0, -180.0, 0.0, 1920.0, 0.0, 0.0, 0.0, 1.0), g!!.toPreviewPx)
        val p = map(g.toPreviewPx, .25, .5)
        assertEquals(180.0, p.first, .0001)
        assertEquals(960.0, p.second, .0001)
    }

    @Test fun frontMirrorMatrixMatchesFixture() {
        val g = VisionGeometryCalculator.fromAnalysis(
            lens = "front", aspectRatio = "4:3",
            analysisWidth = 600, analysisHeight = 800,
            cropLeft = 0, cropTop = 0, cropRight = 600, cropBottom = 800,
            rotationDegrees = 0, previewWidth = 1080, previewHeight = 1920,
            previewMirrored = true, zoomRatio = 1f,
        )
        assertNotNull(g)
        assertEquals(listOf(-1440.0, 0.0, 1260.0, 0.0, 1920.0, 0.0, 0.0, 0.0, 1.0), g!!.toPreviewPx)
        val p = map(g.toPreviewPx, .25, .5)
        assertEquals(900.0, p.first, .0001)
        assertEquals(960.0, p.second, .0001)
    }

    @Test fun rotationSwapsCropAndMatrix() {
        val g = VisionGeometryCalculator.fromAnalysis(
            lens = "back", aspectRatio = "16:9",
            analysisWidth = 100, analysisHeight = 200,
            cropLeft = 0, cropTop = 0, cropRight = 100, cropBottom = 200,
            rotationDegrees = 90, previewWidth = 800, previewHeight = 400,
            previewMirrored = false, zoomRatio = 1f,
        )
        assertNotNull(g)
        assertEquals(listOf(800.0, 0.0, 0.0, 0.0, 400.0, 0.0, 0.0, 0.0, 1.0), g!!.toPreviewPx)
        assertEquals(listOf(0, 0, 100, 200), g.analysisCropPx)
    }

    @Test fun invalidCropOrRotationIsRejected() {
        assertNull(
            VisionGeometryCalculator.fromAnalysis(
                lens = "back", aspectRatio = "4:3",
                analysisWidth = 600, analysisHeight = 800,
                cropLeft = 500, cropTop = 0, cropRight = 600, cropBottom = 800,
                rotationDegrees = 45, previewWidth = 1080, previewHeight = 1440,
                previewMirrored = false,
            ),
        )
        assertNull(
            VisionGeometryCalculator.fromAnalysis(
                lens = "back", aspectRatio = "4:3",
                analysisWidth = 600, analysisHeight = 800,
                cropLeft = 600, cropTop = 0, cropRight = 600, cropBottom = 800,
                rotationDegrees = 0, previewWidth = 1080, previewHeight = 1440,
                previewMirrored = false,
            ),
        )
    }

    @Test fun capabilitiesExposeSinglePoseAndStableNames() {
        val caps = VisionProtocol.capabilities()
        assertEquals(1, caps["maxSubjects"])
        assertEquals(true, caps["poses"])
        assertEquals(false, caps["tracking"])
        assertEquals(listOf("poseDerived"), caps["boxSources"])
        val names = caps["keypointNames"] as List<*>
        assertEquals(17, names.size)
        assertEquals("nose", names.first())
        assertEquals("rightAnkle", names.last())
    }

    @Test fun skippedResultOmitsSubjectsAndMetrics() {
        val result = VisionProtocol.result(
            sessionId = "s", eventSeq = 2, emittedAtMs = 200,
            geometryId = 1, frameId = 1,
            frameReceivedAtMs = 100, completedAtMs = 150,
            status = VisionProtocol.STATUS_SKIPPED,
        )
        assertFalse(result.containsKey("subjects"))
        assertFalse(result.containsKey("inferenceMs"))
        assertFalse(result.containsKey("error"))
    }

    @Test fun inferenceFailedCarriesErrorAndNoSubjects() {
        val result = VisionProtocol.result(
            sessionId = "s", eventSeq = 2, emittedAtMs = 200,
            geometryId = 1, frameId = 1,
            frameReceivedAtMs = 100, completedAtMs = 150,
            status = VisionProtocol.STATUS_INFERENCE_FAILED,
            error = VisionProtocol.error("INFERENCE_FAILED", true),
        )
        assertFalse(result.containsKey("subjects"))
        assertEquals("INFERENCE_FAILED", (result["error"] as Map<*, *>)["code"])
    }
}
