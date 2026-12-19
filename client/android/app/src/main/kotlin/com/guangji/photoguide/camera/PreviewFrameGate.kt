package com.guangji.photoguide.camera

/** Binding is not readiness: an effect also needs a real GL output frame. */
class PreviewFrameGate(private val generation: Int, private val requiresGl: Boolean) {
    var streaming = false
        private set
    private var glFrame = false
    val ready get() = streaming && (!requiresGl || glFrame)
    fun onStreaming(token: Int, active: Boolean) { if (token == generation) streaming = active }
    fun onGlFrame(token: Int) { if (token == generation) glFrame = true }
}

class PreviewAttachment<T> {
    var view: T? = null
    fun detach(expected: T): Boolean {
        if (view !== expected) return false
        view = null
        return true
    }
}
