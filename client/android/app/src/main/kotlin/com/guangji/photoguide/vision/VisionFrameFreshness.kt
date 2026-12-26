package com.guangji.photoguide.vision

internal fun visionFrameCanStart(receivedAtMs: Long, nowMs: Long): Boolean =
    nowMs - receivedAtMs in 0L until 450L
