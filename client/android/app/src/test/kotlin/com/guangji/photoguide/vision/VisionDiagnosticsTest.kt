package com.guangji.photoguide.vision

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VisionDiagnosticsTest {
    private val names = VisionProtocol.keypointNames
    private val imageWidth = 600
    private val imageHeight = 800

    private fun point(
        name: String,
        present: Boolean = true,
        x: Double? = 0.0,
        y: Double? = 0.0,
        likelihood: Double? = 0.9,
    ) = RawVisionPoint(name, present, x, y, likelihood)

    private fun missingAll() = names.map { RawVisionPoint(it, false, null, null, null) }

    private fun debugByName(raw: List<RawVisionPoint>): Map<String, Map<*, *>> =
        VisionPointPolicy.debugPoints(raw, imageWidth, imageHeight)
            .associateBy { it["name"] as String }

    private fun assertFinite(value: Any?) {
        when (value) {
            is Double -> assertTrue("non-finite double: $value", value.isFinite())
            is Float -> assertTrue("non-finite float: $value", value.isFinite())
            is Map<*, *> -> value.values.forEach(::assertFinite)
            is List<*> -> value.forEach(::assertFinite)
        }
    }

    @Test fun rawLowMissingInvalidAndOutOfFramePointsRemainDistinct() {
        val raw = names.map { name ->
            when (name) {
                "nose" -> point(name, x = 160.0, y = 120.0, likelihood = 0.97)
                "leftEar" -> point(name, x = 300.0, y = 200.0, likelihood = 0.31)
                "rightEar" -> point(name, present = false, x = null, y = null, likelihood = null)
                "leftWrist" -> point(name, x = Double.NaN, y = 100.0, likelihood = 0.80)
                "rightWrist" -> point(name, x = 720.0, y = 720.0, likelihood = 0.62)
                else -> point(name, present = false, x = null, y = null, likelihood = null)
            }
        }
        val valid = VisionPointPolicy.validPoints(raw, imageWidth, imageHeight)
        assertEquals(setOf("nose", "rightWrist"), valid.keys)
        assertEquals(0.2666666667, valid.getValue("nose").first, 1e-9)
        assertEquals(0.15, valid.getValue("nose").second, 1e-9)
        assertEquals(1.2, valid.getValue("rightWrist").first, 1e-9)
        assertEquals(0.9, valid.getValue("rightWrist").second, 1e-9)

        val debug = debugByName(raw)
        assertEquals(names.size, debug.size)
        val low = debug.getValue("leftEar")
        assertEquals(false, low["valid"])
        assertEquals("belowThreshold", low["pointState"])
        assertEquals(0.5, low["x"] as Double, 1e-9)
        assertEquals(0.25, low["y"] as Double, 1e-9)
        assertEquals(0.31, low["inFrameLikelihood"] as Double, 1e-9)

        val missing = debug.getValue("rightEar")
        assertEquals(false, missing["valid"])
        assertEquals("missing", missing["pointState"])
        assertNull(missing["x"])
        assertNull(missing["y"])
        assertNull(missing["inFrameLikelihood"])

        val invalid = debug.getValue("leftWrist")
        assertEquals(false, invalid["valid"])
        assertEquals("invalidPosition", invalid["pointState"])
        assertNull(invalid["x"])
        assertNull(invalid["y"])
        assertEquals(0.80, invalid["inFrameLikelihood"] as Double, 1e-9)

        val validDebug = debug.getValue("rightWrist")
        assertEquals(true, validDebug["valid"])
        assertEquals("valid", validDebug["pointState"])
        assertEquals(1.2, validDebug["x"] as Double, 1e-9)
        assertTrue((validDebug["x"] as Double) > 1.0)
        assertFinite(debug)
    }

    @Test fun thresholdBoundaryIsStillHalf() {
        val raw = names.map { name ->
            when (name) {
                "nose" -> point(name, likelihood = 0.5)
                "leftEye" -> point(name, likelihood = 0.499)
                else -> point(name, present = false, x = null, y = null, likelihood = null)
            }
        }
        val valid = VisionPointPolicy.validPoints(raw, imageWidth, imageHeight)
        assertTrue(valid.containsKey("nose"))
        assertFalse(valid.containsKey("leftEye"))
        val debug = debugByName(raw)
        assertEquals("valid", debug.getValue("nose")["pointState"])
        assertEquals("belowThreshold", debug.getValue("leftEye")["pointState"])
    }

    @Test fun allInvalidPointsStillProduceSeventeenDebugPointsAndEmptyBusinessResult() {
        val raw = names.map { point(it, x = 100.0, y = 200.0, likelihood = 0.21) }
        val (status, subjects) = poseResult(VisionPointPolicy.validPoints(raw, imageWidth, imageHeight))
        assertEquals("ok", status)
        assertTrue(subjects.isEmpty())

        val debug = VisionPointPolicy.debugObject(raw, imageWidth, imageHeight)
        val points = debug["points"] as List<*>
        assertEquals(names.size, points.size)
        for (item in points) {
            val pointMap = item as Map<*, *>
            assertEquals(false, pointMap["valid"])
            assertEquals("belowThreshold", pointMap["pointState"])
            assertNotNull(pointMap["x"])
            assertNotNull(pointMap["y"])
            assertNotNull(pointMap["inFrameLikelihood"])
        }

        val result = VisionProtocol.result(
            sessionId = "s", eventSeq = 1, emittedAtMs = 200,
            geometryId = 1, frameId = 1,
            frameReceivedAtMs = 100, completedAtMs = 150,
            status = status, subjects = subjects, inferenceMs = 20.0,
            debug = debug,
        )
        assertEquals("ok", result["status"])
        assertEquals(emptyList<Any>(), result["subjects"])
        assertEquals(names.size, ((result["debug"] as Map<*, *>)["points"] as List<*>).size)
        assertFinite(result["debug"])
    }

    @Test fun allMissingPointsRemainNullAndDoNotBreakResult() {
        val raw = missingAll()
        val (status, subjects) = poseResult(VisionPointPolicy.validPoints(raw, imageWidth, imageHeight))
        assertEquals("ok", status)
        assertTrue(subjects.isEmpty())
        val debug = VisionPointPolicy.debugObject(raw, imageWidth, imageHeight)
        val points = debug["points"] as List<*>
        assertEquals(names.size, points.size)
        for (item in points) {
            val pointMap = item as Map<*, *>
            assertEquals("missing", pointMap["pointState"])
            assertNull(pointMap["x"])
            assertNull(pointMap["y"])
            assertNull(pointMap["inFrameLikelihood"])
        }
        assertFinite(debug)
    }

    @Test fun debugPayloadDoesNotChangeBusinessFields() {
        val raw = names.map { name ->
            when (name) {
                "nose" -> point(name, x = 160.0, y = 120.0, likelihood = 0.97)
                "leftEar" -> point(name, x = 300.0, y = 200.0, likelihood = 0.31)
                else -> point(name, present = false, x = null, y = null, likelihood = null)
            }
        }
        val valid = VisionPointPolicy.validPoints(raw, imageWidth, imageHeight)
        val (status, subjects) = poseResult(valid)
        assertNull(VisionPointPolicy.debugObjectIf(false, raw, imageWidth, imageHeight))
        val debug = VisionPointPolicy.debugObjectIf(true, raw, imageWidth, imageHeight)
        assertNotNull(debug)
        val base = VisionProtocol.result(
            sessionId = "s", eventSeq = 1, emittedAtMs = 200,
            geometryId = 1, frameId = 1,
            frameReceivedAtMs = 100, completedAtMs = 150,
            status = status, subjects = subjects, inferenceMs = 20.0,
        )
        val withDebug = VisionProtocol.result(
            sessionId = "s", eventSeq = 1, emittedAtMs = 200,
            geometryId = 1, frameId = 1,
            frameReceivedAtMs = 100, completedAtMs = 150,
            status = status, subjects = subjects, inferenceMs = 20.0,
            debug = debug,
        )
        assertFalse(base.containsKey("debug"))
        assertTrue(withDebug.containsKey("debug"))
        assertEquals(base, withDebug.filterKeys { it != "debug" })
    }
}
