package com.cayboard.service

/** Connection and the user's visible keyboard choice have independent lifetimes. */
internal data class HardwareKeyboardDisplayState(
    val connected: Boolean = false,
    /** Temporary expansion from the toolbar. Only this can collapse on typing or Back. */
    val screenKeyboardRequested: Boolean = false,
    val useScreenKeyboard: Boolean = false,
) {
    val compact: Boolean get() = connected && !useScreenKeyboard && !screenKeyboardRequested

    fun withScreenKeyboardPreference(enabled: Boolean): HardwareKeyboardDisplayState =
        if (enabled == useScreenKeyboard) this
        else copy(useScreenKeyboard = enabled, screenKeyboardRequested = false)

    /** Focus/configuration refreshes preserve an explicit expansion; a new connection does not. */
    fun withConnection(value: Boolean): HardwareKeyboardDisplayState = copy(
        connected = value,
        screenKeyboardRequested = value && connected && screenKeyboardRequested,
    )

    fun showOnScreen(): HardwareKeyboardDisplayState =
        if (compact) copy(screenKeyboardRequested = true) else this

    fun collapseToToolbar(): HardwareKeyboardDisplayState =
        if (connected) copy(screenKeyboardRequested = false) else this
}
