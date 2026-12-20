package com.guangji.photoguide.camera

object PreviewLayoutPolicy {
    fun ready(attached: Boolean,width: Int,height: Int) = attached && width>0 && height>0
}
class LayoutWaitState(private val generation: Int) {
    var active=true
        private set
    fun cancel() { active=false }
    fun complete(token: Int, ready: Boolean): Boolean {
        if (!active || token!=generation || !ready) return false
        active=false;return true
    }
}
