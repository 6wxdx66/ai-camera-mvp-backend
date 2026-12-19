package com.guangji.photoguide.camera

/** One filtered rebind, then one original fallback, then a visible terminal failure. */
class PreviewRecoveryBudget {
    enum class Action { REBIND, ORIGINAL, FAIL }
    private var rebound = false
    private var original = false
    fun next(effectsDisabled: Boolean, glFailure: Boolean = false): Action {
        if (!effectsDisabled && !glFailure && !rebound) {
            rebound = true
            return Action.REBIND
        }
        if (!effectsDisabled && !original) {
            original = true
            return Action.ORIGINAL
        }
        return Action.FAIL
    }
}
