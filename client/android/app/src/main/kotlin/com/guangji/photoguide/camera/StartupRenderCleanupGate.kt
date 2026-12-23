package com.guangji.photoguide.camera

/** Accessed on the Android MethodChannel main thread before Flutter opens routes. */
internal class StartupRenderCleanupGate {
    private var claimed = false
    private var finished = false
    private val waiters = mutableListOf<(Boolean) -> Unit>()

    fun claim(reply: (Boolean) -> Unit) {
        when {
            finished -> reply(false)
            claimed -> waiters.add(reply)
            else -> {
                claimed = true
                reply(true)
            }
        }
    }

    fun finish() {
        finished = true
        waiters.forEach { it(false) }
        waiters.clear()
    }
}
