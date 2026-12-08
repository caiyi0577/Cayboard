package com.cayboard.engine

import com.cayboard.service.T9PartialSegment
import com.cayboard.service.completeT9Choice
import com.cayboard.service.consumedT9Prefix
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

class CandidateChoiceMemoryTest {
    private val nativeFirst = EngineCandidate("饿", "e")
    private val second = EngineCandidate("额", "e")
    private val chosen = EngineCandidate("的", "de")
    private val other = EngineCandidate("鹅", "e")

    @Test fun lastChoiceOwnsFirstSlotAndDictionaryOrdersTheTail() {
        val ordered = orderPersonalizedCandidates(
            arrayOf(nativeFirst, second, chosen, other),
            chosen,
            listOf("鹅", "饿", "的"),
        )
        assertEquals(listOf(chosen, other, nativeFirst, second), ordered.toList())
    }

    @Test fun defaultFirstStaysFirstUntilAChoiceHasBeenMade() {
        val ordered = orderPersonalizedCandidates(
            arrayOf(nativeFirst, second, chosen),
            null,
            listOf("的", "额"),
        )
        assertEquals(listOf(nativeFirst, chosen, second), ordered.toList())
    }

    @Test fun rememberedChoiceCanLeadFromOutsideTheDecoderPage() {
        val ordered = orderPersonalizedCandidates(
            arrayOf(nativeFirst, second),
            chosen,
            listOf("额"),
        )
        assertEquals(listOf(chosen, second, nativeFirst), ordered.toList())
    }

    @Test fun unlearnedInputReturnsTheNativeArrayDirectly() {
        val native = arrayOf(nativeFirst, other, second)
        assertSame(native, orderPersonalizedCandidates(native, null, emptyList()))
    }

    @Test fun fourAndFiveCharacterCandidatesCanLeadFromOutsideTheCurrentPage() {
        for (candidate in listOf(
            EngineCandidate("一心一意", "yi xin yi yi"),
            EngineCandidate("形容不出来", "xing rong bu chu lai"),
        )) {
            val input = canonicalT9Input(candidate.comment)
            val learned = checkNotNull(completeT9Choice("t9_pinyin", input, candidate.text, candidate.comment, emptyList()))
            assertEquals(input, learned.input)
            assertEquals(candidate, learned.candidate)
            assertEquals(candidate, orderPersonalizedCandidates(arrayOf(nativeFirst), learned.candidate, emptyList()).first())
        }
    }

    @Test fun completedSegmentsKeepTheFullCodeAndTheEditedSuffix() {
        val prefix = canonicalT9Input("xing rong")
        val originalSuffix = canonicalT9Input("bu chu")
        val consumed = consumedT9Prefix(prefix + originalSuffix, originalSuffix)
        assertEquals(prefix, consumed)

        val suffix = canonicalT9Input("bu chu lai")
        val learned = checkNotNull(completeT9Choice(
            "t9_pinyin", suffix, "形容不出来", "bu chu lai", listOf(T9PartialSegment("形容", "xing rong", consumed)),
        ))
        assertEquals(prefix + suffix, learned.input)
        assertEquals(EngineCandidate("形容不出来", "xing rong bu chu lai"), learned.candidate)
    }

    @Test fun unverifiedPartialCodeDoesNotLearnUnderTheSuffix() {
        assertNull(consumedT9Prefix("94648'7664", "7464"))
        assertNull(consumedT9Prefix("94648", "94648"))
        val partial = T9PartialSegment("形容", "xing rong")
        assertNull(completeT9Choice("t9_pinyin", "28248524", "形容不出来", "bu chu lai", listOf(partial)))
        assertNotNull(completeT9Choice("t9_pinyin", "28248524", "不出来", "bu chu lai", emptyList()))
    }

    @Test fun learnTirzepatideWhenDigitSelectionHasNotRefreshedTheDecoder() {
        for (readingOfBo in listOf("po", "bo")) {
            val reading = "ti er $readingOfBo tai"
            val fullInput = canonicalT9Input(reading)
            val choices = listOf("替" to "ti", "尔" to "er", "泊" to readingOfBo)
            val partials = mutableListOf<T9PartialSegment>()
            var input = fullInput
            for ((word, syllable) in choices) {
                val remainingDigits = input.removePrefix(canonicalT9Input(syllable))
                val selection = T9SelectionResult.fromEngine(
                    fullyConsumed = false, bufferedInput = remainingDigits, flushedInput = input,
                )
                partials += T9PartialSegment(word, syllable, consumedT9Prefix(input, selection.remainingInput))
                input = selection.remainingInput
            }
            val learned = checkNotNull(completeT9Choice("t9_pinyin", input, "替尔泊肽", "tai", partials))
            assertEquals(fullInput, learned.input)
            assertEquals(EngineCandidate("替尔泊肽", reading), learned.candidate)
            assertEquals(learned.candidate, orderPersonalizedCandidates(
                arrayOf(nativeFirst, second), learned.candidate, listOf(second.text),
            ).first())
        }
    }

    @Test fun letterOnlySelectionUsesTheFlushedDecoderInput() {
        val partial = T9SelectionResult.fromEngine(false, "", "erpotai")
        assertEquals("erpotai", partial.remainingInput)
        assertEquals("ti", consumedT9Prefix("tierpotai", partial.remainingInput))
        assertEquals("", T9SelectionResult.fromEngine(true, "", "tai").remainingInput)
    }
}
