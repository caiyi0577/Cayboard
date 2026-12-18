package com.cayboard.ui.keyboard

internal data class QwertyBottomRowWeights(
    val mode: Float, val punctuation: Float, val space: Float, val language: Float, val enter: Float,
    val secondMode: Float = mode,
) {
    val leftControls: Float get() = mode + secondMode
    val total: Float get() = leftControls + punctuation + space + language + enter
    companion object {
        // 总权重10：逗号、地球各占1个字母键；符号/数字入口各加宽20%。
        val Standard = QwertyBottomRowWeights(1.2f, 1f, 3.9f, 1f, 1.7f)
        val English = QwertyBottomRowWeights(
            mode = 1.5f, punctuation = 1f, space = 4f, language = 1f, enter = 1.5f, secondMode = 1f,
        )
        val Legacy = QwertyBottomRowWeights(0.7f, 0.6f, 3f, 0.8f, 1.2f)
    }
}
