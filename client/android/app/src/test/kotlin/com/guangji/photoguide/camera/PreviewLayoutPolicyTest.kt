package com.guangji.photoguide.camera
import org.junit.Assert.*
import org.junit.Test
class PreviewLayoutPolicyTest {
    @Test fun cancelledLayoutWaitCannotStartWhenOldLayoutArrives() {
        val wait=LayoutWaitState(4);wait.cancel();assertFalse(wait.complete(4,true))
    }
    @Test fun onlyCurrentGenerationCompletesOnce() {
        val wait=LayoutWaitState(5);assertFalse(wait.complete(4,true));assertFalse(wait.complete(5,false))
        assertTrue(wait.complete(5,true));assertFalse(wait.complete(5,true))
    }
    @Test fun detachedPositiveSizeIsNotReady() { assertFalse(PreviewLayoutPolicy.ready(false,1080,1440)) }
    @Test fun attachedZeroDimensionsAreNotReady() {
        assertFalse(PreviewLayoutPolicy.ready(true,0,1440));assertFalse(PreviewLayoutPolicy.ready(true,1080,0))
    }
    @Test fun attachedPositiveLayoutIsReady() { assertTrue(PreviewLayoutPolicy.ready(true,1080,1440)) }
}
