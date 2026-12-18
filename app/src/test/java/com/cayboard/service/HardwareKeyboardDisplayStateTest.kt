package com.cayboard.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HardwareKeyboardDisplayStateTest {
    @Test fun `without a physical keyboard the normal screen keyboard remains available`() {
        val state = HardwareKeyboardDisplayState()
        assertFalse(state.connected)
        assertFalse(state.compact)
    }

    @Test fun `a new physical keyboard connection starts with the toolbar`() {
        val state = HardwareKeyboardDisplayState().withConnection(true)
        assertTrue(state.connected)
        assertTrue(state.compact)
        assertFalse(state.screenKeyboardRequested)
    }

    @Test fun `explicit expansion survives repeated focus and configuration notifications`() {
        val expanded = HardwareKeyboardDisplayState().withConnection(true).showOnScreen()
        assertTrue(expanded.connected)
        assertTrue(expanded.screenKeyboardRequested)
        assertFalse(expanded.compact)
        assertEquals(expanded, expanded.withConnection(true).withConnection(true))
    }

    @Test fun `collapse returns to the toolbar without disconnecting physical input`() {
        val collapsed = HardwareKeyboardDisplayState().withConnection(true).showOnScreen().collapseToToolbar()
        assertTrue(collapsed.connected)
        assertTrue(collapsed.compact)
        assertFalse(collapsed.screenKeyboardRequested)
    }

    @Test fun `disconnecting clears expansion while retaining the normal keyboard mode`() {
        val disconnected = HardwareKeyboardDisplayState().withConnection(true).showOnScreen().withConnection(false)
        assertEquals(HardwareKeyboardDisplayState(), disconnected)
        assertFalse(disconnected.compact)
    }

    @Test fun `reconnecting after disconnect starts with the toolbar again`() {
        val reconnected = HardwareKeyboardDisplayState().withConnection(true).showOnScreen()
            .withConnection(false).withConnection(true)
        assertTrue(reconnected.compact)
        assertFalse(reconnected.screenKeyboardRequested)
    }

    @Test fun `screen keyboard preference keeps physical input connected across focus and hotplug`() {
        val preferred = HardwareKeyboardDisplayState().withScreenKeyboardPreference(true)
        assertFalse(preferred.compact)
        val connected = preferred.withConnection(true)
        assertTrue(connected.connected)
        assertFalse(connected.compact)
        assertFalse(connected.screenKeyboardRequested)
        assertEquals(connected, connected.withConnection(true))
        assertEquals(preferred, connected.withConnection(false))
        assertEquals(connected, connected.withConnection(false).withConnection(true))
    }

    @Test fun `opening tools in screen keyboard mode never arms collapse on typing or back`() {
        val preferred = HardwareKeyboardDisplayState(connected = true).withScreenKeyboardPreference(true)
        val afterTool = preferred.showOnScreen()
        assertFalse(afterTool.screenKeyboardRequested)
        assertEquals(preferred, afterTool.collapseToToolbar())
        assertFalse(afterTool.compact)
    }

    @Test fun `switching modes clears just the previous temporary expansion`() {
        val expanded = HardwareKeyboardDisplayState(connected = true).showOnScreen()
        assertEquals(expanded, expanded.withScreenKeyboardPreference(false))
        val preferred = expanded.withScreenKeyboardPreference(true)
        assertFalse(preferred.screenKeyboardRequested)
        assertFalse(preferred.compact)
        val restored = preferred.withScreenKeyboardPreference(false)
        assertTrue(restored.connected)
        assertTrue(restored.compact)
        assertEquals(expanded, restored.showOnScreen())
        assertEquals(restored, restored.showOnScreen().collapseToToolbar())
    }

    @Test fun `toolbar actions cannot change display mode while disconnected`() {
        val disconnected = HardwareKeyboardDisplayState()
        assertEquals(disconnected, disconnected.showOnScreen())
        assertEquals(disconnected, disconnected.collapseToToolbar())
    }

    @Test fun `repeated explicit actions are stable`() {
        val connected = HardwareKeyboardDisplayState(connected = true)
        assertEquals(connected.showOnScreen(), connected.showOnScreen().showOnScreen())
        assertEquals(connected, connected.collapseToToolbar().collapseToToolbar())
    }
}
