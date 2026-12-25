package com.guangji.photoguide.vision

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class VisionWireFixtureTest {
    @Test fun poseResultRequiresRealValidPoints() {
        val noPoints = poseResult(emptyMap())
        assertEquals("ok", noPoints.first)
        assertEquals(emptyList<Map<String, Any?>>(), noPoints.second)
        val onePoint = poseResult(mapOf("nose" to (.25 to .5)))
        assertEquals("partial", onePoint.first)
        assertFalse(onePoint.second.single().containsKey("box"))
        val twoPoints = poseResult(mapOf("nose" to (.25 to .5), "leftShoulder" to (.4 to .8)))
        assertEquals("partial", twoPoints.first)
        assertEquals("poseDerived", twoPoints.second.single()["boxSource"])
        assertFalse(twoPoints.second.single().containsKey("detectionConfidence"))
    }

    @Test fun actualPublisherMatchesCrossPlatformFixture() {
        val publisher = VisionEventPublisher("native-fixture") { 1_050L }
        val geometry = checkNotNull(VisionGeometryCalculator.fromAnalysis(
            lens = "front", aspectRatio = "4:3",
            analysisWidth = 600, analysisHeight = 800,
            cropLeft = 0, cropTop = 0, cropRight = 600, cropBottom = 800,
            rotationDegrees = 0, previewWidth = 1080, previewHeight = 1920,
            previewMirrored = true,
        ))
        val events = mutableListOf(
            publisher.state(VisionProtocol.STATE_READY, VisionProtocol.capabilities()),
            publisher.geometry(1, geometry),
        )
        val samples = listOf(emptyMap(), mapOf("nose" to (.25 to .5)),
            mapOf("nose" to (.25 to .5), "leftShoulder" to (.4 to .8)))
        samples.forEachIndexed { index, points ->
            val (status, subjects) = poseResult(points)
            events += publisher.result(1, index + 1, 1_000L, 1_040L,
                status = status, subjects = subjects, inferenceMs = 20.0)
        }
        events += publisher.result(1, 4, 1_000L, 1_040L, status = VisionProtocol.STATUS_SKIPPED)
        events += publisher.result(1, 5, 1_000L, 1_040L, status = VisionProtocol.STATUS_INFERENCE_FAILED,
            error = VisionProtocol.error("INFERENCE_FAILED", true))
        // Additional publisher samples for the finalized v1 contract.
        val other = VisionEventPublisher("native-back") { 1_100L }
        val back = checkNotNull(VisionGeometryCalculator.fromAnalysis(
            lens = "back", aspectRatio = "4:3",
            analysisWidth = 600, analysisHeight = 800,
            cropLeft = 0, cropTop = 0, cropRight = 600, cropBottom = 800,
            rotationDegrees = 0, previewWidth = 1080, previewHeight = 1920,
            previewMirrored = false,
        ))
        events += publisher.state(VisionProtocol.STATE_STOPPED)
        events += other.state(VisionProtocol.STATE_LOADING)
        events += other.state(VisionProtocol.STATE_READY, VisionProtocol.capabilities())
        events += other.geometry(1, back)
        val (status, subjects) = poseResult(VisionProtocol.keypointNames.associateWith { .25 to .5 })
        events += other.result(1, 101, 1_000L, 1_040L,
            status = status, subjects = subjects, inferenceMs = 20.0)
        events += other.geometry(2, back.copy(rotationDegrees = 180))
        events += other.result(2, 104, 1_010L, 1_050L,
            status = status, subjects = subjects, inferenceMs = 20.0)
        // Same ordering and fresh sequences as a native resubscribe snapshot.
        events += other.state(VisionProtocol.STATE_READY, VisionProtocol.capabilities())
        events += other.geometry(2, back.copy(rotationDegrees = 180))
        events += other.result(2, 109, 1_020L, 1_060L, status = VisionProtocol.STATUS_INFERENCE_FAILED,
            inferenceMs = 21.0, error = VisionProtocol.error("INFERENCE_FAILED", true))
        val failed = VisionEventPublisher("native-failed") { 1_100L }
        events += failed.state(VisionProtocol.STATE_LOADING)
        events += failed.state(VisionProtocol.STATE_INIT_FAILED,
            error = VisionProtocol.error("MODEL_INIT_FAILED", true))

        val json = events.joinToString(",\n  ", "[\n  ", "\n]\n", transform = ::jsonValue)
        val export = System.getenv("VISION_WIRE_FIXTURE_EXPORT")
        if (export != null) {
            File(export).writeText(json)
        } else {
            val fixtures = generateSequence(File(".").canonicalFile) { it.parentFile }
                .map { File(it, "test/fixtures") }
                .first { File(it, "w05_0_vision_events.json").isFile }
            assertEquals(json, File(fixtures, "w05_b1_native_events.json").readText().replace("\r\n", "\n"))
        }
    }

    private fun jsonValue(value: Any?): String = when (value) {
        null -> "null"
        is Boolean, is Number -> value.toString()
        is String -> {
            check(value.all { it >= ' ' && it != '"' && it != '\\' })
            "\"$value\""
        }
        is List<*> -> value.joinToString(",", "[", "]", transform = ::jsonValue)
        is Map<*, *> -> value.entries.joinToString(",", "{", "}") {
            "${jsonValue(it.key)}:${jsonValue(it.value)}"
        }
        else -> error("Unsupported fixture value")
    }
}
