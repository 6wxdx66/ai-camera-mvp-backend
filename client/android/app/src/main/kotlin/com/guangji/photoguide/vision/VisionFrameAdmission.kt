package com.guangji.photoguide.vision

/** One slot from preprocessing through Task completion. A busy analyzer never owns a queued image. */
internal class VisionFrameAdmission {
    private var occupied = false
    private var stopped = false

    @Synchronized
    fun tryAcquire(): Boolean {
        if (stopped || occupied) return false
        occupied = true
        return true
    }

    @Synchronized
    fun release() {
        occupied = false
    }

    @Synchronized
    fun stop() {
        stopped = true
    }
}
