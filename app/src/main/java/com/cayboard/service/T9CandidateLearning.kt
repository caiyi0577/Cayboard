package com.cayboard.service

import com.cayboard.engine.EngineCandidate
import com.cayboard.engine.LearnedCandidateChoice

/** A confirmed segment is still composing. Keep its exact keys until the whole text is committed. */
data class T9PartialSegment(val text: String, val pinyin: String, val consumedInput: String? = null)

internal fun consumedT9Prefix(input: String, remainingInput: String): String? {
    if (remainingInput.isEmpty() || !input.endsWith(remainingInput)) return null
    return input.dropLast(remainingInput.length).takeIf { it.any(Char::isLetterOrDigit) }
}

internal fun completeT9Choice(
    schemaId: String,
    input: String,
    committedText: String,
    pinyin: String,
    partials: List<T9PartialSegment>,
): LearnedCandidateChoice? {
    if (input.isEmpty() || committedText.isEmpty()) return null
    if (partials.isEmpty()) {
        return LearnedCandidateChoice(schemaId, input, EngineCandidate(committedText, pinyin), isT9 = true)
    }
    if (pinyin.isBlank() || partials.any { it.consumedInput == null || it.pinyin.isBlank() }) return null
    val completeInput = partials.joinToString("") { checkNotNull(it.consumedInput) } + input
    val completePinyin = (partials.map { it.pinyin } + pinyin).joinToString(" ")
    return LearnedCandidateChoice(schemaId, completeInput, EngineCandidate(committedText, completePinyin), isT9 = true)
}
