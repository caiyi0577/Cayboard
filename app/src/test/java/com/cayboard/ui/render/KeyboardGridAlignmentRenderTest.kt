package com.cayboard.ui.render

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.cayboard.engine.T9InputController
import com.cayboard.settings.KeysConfigHelper
import com.cayboard.ui.keyboard.AppFonts
import com.cayboard.ui.keyboard.KeyboardCallbacks
import com.cayboard.ui.keyboard.KeyboardInputPreferences
import com.cayboard.ui.keyboard.KeyboardLayout
import com.cayboard.ui.keyboard.LocalKeyboardInputPreferences
import com.cayboard.ui.keyboard.NumberKeyboardLayout
import com.cayboard.ui.keyboard.SymbolKeyboardLayout
import com.cayboard.ui.keyboard.T9KeyboardLayout
import com.cayboard.ui.theme.CayboardTheme
import com.cayboard.ui.theme.KeyboardThemes
import com.cayboard.viewmodel.KeyboardUiState
import com.cayboard.viewmodel.KeyboardViewModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.mockito.kotlin.doReturn
import org.mockito.kotlin.mock
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import kotlin.math.roundToInt

@RunWith(AndroidJUnit4::class)
@Config(sdk = [34], application = Application::class, qualifiers = "w900dp-h900dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class KeyboardGridAlignmentRenderTest {
    @get:Rule val rule = createAndroidComposeRule<androidx.activity.ComponentActivity>()

    private enum class Panel { T9, NUMBER, SYMBOL, ENGLISH }

    @Test fun footerKeysFollowTheVisibleGrid() {
        val app = rule.activity.application
        KeysConfigHelper.loadConfig(app)
        KeyboardThemes.initFromConfig(app)
        AppFonts.initialize(app)
        val panel = mutableStateOf(Panel.T9)
        val size = mutableStateOf(385 to 230)
        val floating = mutableStateOf(false)
        val actions = mutableListOf<String>()
        val callbacks = KeyboardCallbacks(onKeyPress = { key, _ -> actions += key }, onCandidateSelect = {})
        val controller = mock<T9InputController> {
            on { leftPanelState } doReturn T9InputController.LeftPanelState.IDLE
            on { firstOptions } doReturn emptyList()
        }
        val vm = KeyboardViewModel(app)
        vm.resetKeyboard(true, "cayboard_pinyin")
        rule.setContent {
            val (width, height) = size.value
            val background = Color(0xFF202020)
            val key = Color(0xFF405056)
            val special = Color(0xFF778D94)
            val text = Color.White
            CayboardTheme(darkTheme = true, themeId = "soft_blue") {
                CompositionLocalProvider(LocalKeyboardInputPreferences provides KeyboardInputPreferences(numberRow = true)) {
                    Box(Modifier.requiredSize(width.dp, height.dp).background(background).testTag("layout-viewport")) {
                        val modifier = Modifier.fillMaxSize()
                        when (panel.value) {
                            Panel.T9 -> T9KeyboardLayout({ actions += it }, callbacks,
                                KeyboardUiState(currentSchemaId = "t9_pinyin", isDarkTheme = true),
                                controller, key, text, special, keyboardBackgroundColor = background,
                                modifier = modifier, isFloatingMode = floating.value)
                            Panel.NUMBER -> NumberKeyboardLayout({ actions += it }, key, text, special,
                                keyboardBackgroundColor = background, modifier = modifier,
                                isFloatingMode = floating.value)
                            Panel.SYMBOL -> SymbolKeyboardLayout({ actions += it }, { actions += "abc" },
                                backgroundColor = background, textColor = text, accentColor = special,
                                keyBgColor = key, onNumber = { actions += "123" }, modifier = modifier,
                                isFloatingMode = floating.value)
                            Panel.ENGLISH -> KeyboardLayout({ actions += it }, vm, callbacks,
                                KeyboardUiState(currentSchemaId = "cayboard_pinyin", isAsciiMode = true,
                                    isDarkTheme = true, isFloatingMode = floating.value),
                                true, modifier)
                        }
                    }
                }
            }
        }
        for ((width, height) in listOf(385 to 230, 250 to 165, 800 to 315)) {
            rule.runOnIdle { size.value = width to height; floating.value = width == 250 }
            var keypadColors: List<Int> = emptyList()
            for (current in Panel.entries) {
                rule.runOnIdle { panel.value = current }
                rule.waitForIdle()
                save("${current.name.lowercase()}-$width")
                when (current) {
                    Panel.T9 -> {
                        sameColumn("t9-digit:2", "space-key")
                        sameColumn("t9-digit:3", "mode-slot-2")
                        if (width == 385) keypadColors = listOf(
                            keyFaceColor("t9-left-rail"), keyFaceColor("t9-digit:2"))
                    }
                    Panel.NUMBER -> {
                        sameColumn("number-digit:1", "mode-slot-2")
                        sameColumn("number-digit:2", "number-zero")
                        sameColumn("number-digit:3", "number-dot-key")
                        if (width == 385) {
                            assertEquals(keypadColors[0], keyFaceColor("number-operators"))
                            for (digit in 1..9) {
                                assertEquals("Digit $digit uses the nine-key face", keypadColors[1],
                                    keyFaceColor("number-digit:$digit"))
                            }
                        }
                    }
                    Panel.SYMBOL -> {
                        sameColumn("symbol-key:，", "mode-slot-1")
                        sameColumn("symbol-key:。", "mode-slot-2")
                        sameColumn("symbol-key:？", "symbol-category:common")
                    }
                    Panel.ENGLISH -> {
                        sameColumn("shift-key", "mode-slot-1")
                        sameColumn("qwerty-delete-key", "qwerty-enter-key")
                        sameColumn("shift-key", "qwerty-key:a")
                        sameColumn("qwerty-delete-key", "qwerty-key:l")
                        sameColumn("qwerty-key:s", "mode-slot-2")
                        sameColumn("qwerty-key:d", "qwerty-punctuation-key")
                        sameColumn("qwerty-key:j", "qwerty-period-key")
                        sameColumn("qwerty-key:k", "qwerty-number-key")
                        val letterWidth = bounds("qwerty-key:q").width
                        assertEquals(letterWidth, bounds("qwerty-key:s").width, 2f)
                        assertEquals(letterWidth * 3, bounds("space-key").width, 3f)
                    }
                }
            }
        }
        rule.runOnIdle { panel.value = Panel.SYMBOL; size.value = 385 to 230 }
        rule.onNodeWithTag("mode-slot-2", true).performTouchInput { click() }
        rule.onNodeWithTag("mode-slot-1", true).performTouchInput { click() }
        rule.runOnIdle { assertEquals(listOf("123", "abc"), actions) }
        val commonLeft = bounds("symbol-category:common").left
        rule.onNodeWithTag("symbol-category-strip", true).performTouchInput { swipeLeft() }
        assertTrue(bounds("symbol-category:common").left < commonLeft ||
            bounds("symbol-category:common").width == 0f)
    }

    private fun bounds(tag: String): Rect = rule.onNodeWithTag(tag, true).fetchSemanticsNode().boundsInRoot

    private fun keyFaceColor(tag: String): Int {
        val bounds = rule.onNodeWithTag(tag, true).fetchSemanticsNode().boundsInWindow
        val pixel = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
        rule.runOnIdle {
            val canvas = Canvas(pixel)
            canvas.translate(-bounds.left - 16f, -bounds.top - 16f)
            rule.activity.window.decorView.draw(canvas)
        }
        return pixel.getPixel(0, 0)
    }

    private fun sameColumn(top: String, bottom: String) {
        val expected = bounds(top)
        val actual = bounds(bottom)
        assertEquals("$top / $bottom left", expected.left, actual.left, 2f)
        assertEquals("$top / $bottom right", expected.right, actual.right, 2f)
    }

    private fun save(name: String) {
        val dir = System.getenv("CAYBOARD_RENDER_OUT")?.let(::File) ?: return
        val box = rule.onNodeWithTag("layout-viewport").fetchSemanticsNode().boundsInWindow
        val view = rule.activity.window.decorView
        val bitmap = Bitmap.createBitmap(box.width.roundToInt(), box.height.roundToInt(), Bitmap.Config.ARGB_8888)
        rule.runOnIdle {
            val canvas = Canvas(bitmap)
            canvas.translate(-box.left, -box.top)
            view.draw(canvas)
        }
        dir.mkdirs()
        File(dir, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }
}
