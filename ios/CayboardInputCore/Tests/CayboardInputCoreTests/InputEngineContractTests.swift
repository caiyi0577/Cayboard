import XCTest
@testable import CayboardInputCore

final class InputEngineContractTests: XCTestCase {
    func testCandidateSelectionBelongsToItsCompositionRevision() {
        let first = InputComposition(
            revision: 10,
            decoderID: "cayboard_t9_pinyin",
            input: "3",
            preedit: "的",
            candidates: [
                InputCandidate(selection: .engine(revision: 10, index: 0, text: "的", comment: "de"), text: "的", comment: "de"),
                InputCandidate(selection: .engine(revision: 10, index: 1, text: "得", comment: "de"), text: "得", comment: "de"),
            ]
        )
        let next = InputComposition(
            revision: 11,
            decoderID: "cayboard_t9_pinyin",
            input: "33",
            preedit: "得",
            candidates: [InputCandidate(selection: .engine(revision: 11, index: 0, text: "得", comment: "de"), text: "得", comment: "de")]
        )

        XCTAssertEqual(first.decoderID, "cayboard_t9_pinyin")
        XCTAssertEqual(first.candidateSelection(at: 1), .engine(revision: 10, index: 1, text: "得", comment: "de"))
        XCTAssertNil(first.candidateSelection(at: 2))
        XCTAssertNotEqual(first.candidateSelection(at: 0), next.candidateSelection(at: 0))
        XCTAssertNotEqual(
            CandidateSelection.remembered(revision: 10, text: "的", comment: "de"),
            CandidateSelection.remembered(revision: 11, text: "的", comment: "de")
        )
    }

    func testEngineUpdateKeepsCommitSeparateFromComposition() {
        let composition = InputComposition(revision: 12, input: "", preedit: "", candidates: [])
        let update = InputEngineUpdate(
            composition: composition,
            committedText: "你好",
            candidateLearningEvent: CandidateLearningEvent(
                decoderID: "cayboard_t9_pinyin",
                input: "3",
                candidate: RememberedCandidate(text: "的", comment: "de")
            )
        )

        XCTAssertEqual(update.committedText, "你好")
        XCTAssertEqual(update.candidateLearningEvent?.candidate.text, "的")
        XCTAssertEqual(update.candidateLearningEvent?.input, "3")
        XCTAssertTrue(update.composition.input.isEmpty)
        XCTAssertTrue(update.composition.preedit.isEmpty)
    }

    func testNineKeyLayoutSendsDigitsWithoutExpandingToLetters() {
        let key3 = NineKeyLayout.rows[0][2]
        let key8 = NineKeyLayout.rows[2][1]

        XCTAssertEqual(key3.action, .insert("3"))
        XCTAssertEqual(key3.subtitle, "DEF")
        XCTAssertEqual(key8.action, .insert("8"))
        XCTAssertEqual(key8.subtitle, "TUV")
        XCTAssertEqual(NineKeyLayout.bottomRow(hasNextCandidate: false).map(\.action), [
            .toggleSymbols, .toggleLanguage, .space, .toggleNumbers, .insert("0"), .deleteBackward, .newline,
        ])
        XCTAssertEqual(NineKeyLayout.bottomRow(hasNextCandidate: true)[4].action, .nextCandidate)
        XCTAssertEqual(NineKeyLayout.bottomRow(hasNextCandidate: true)[4].subtitle, "下一项")
    }

    func testSymbolsLayoutProvidesDigitRowAndReturnsToNineKeyMode() {
        XCTAssertEqual(SymbolsKeyboardLayout.rows[0].map(\.title), Array("1234567890").map { String($0) })
        XCTAssertEqual(SymbolsKeyboardLayout.rows[3][0].title, "ABC")
        XCTAssertEqual(SymbolsKeyboardLayout.rows[3][0].action, .toggleSymbols)
    }

    func testAndroidSymbolCatalogLoadsOrderedCategories() {
        let catalog = CayboardSymbolCatalog.load(from: "punctuationSymbols\t中\t，\npunctuationSymbols\t中\t。\nmath\t数\t±\n")
        XCTAssertEqual(catalog.map(\.id), ["punctuationSymbols", "math"])
        XCTAssertEqual(catalog.first?.symbols, ["，", "。"])
        XCTAssertEqual(catalog.last?.name, "数")
    }

    func testT9RailOptionsExposeIdlePunctuationAndInputPinyin() {
        let idle = InputComposition(revision: 1, decoderID: "t9_pinyin", input: "", preedit: "",
            candidates: [], t9LeftPanelIdle: true)
        let composing = InputComposition(revision: 2, decoderID: "t9_pinyin", input: "4663", preedit: "",
            candidates: [], t9PinyinOptions: ["ni|2", "ming|4"], t9LeftPanelIdle: false)

        XCTAssertTrue(idle.t9LeftPanelIdle)
        XCTAssertEqual(composing.t9PinyinOptions, ["ni|2", "ming|4"])
        XCTAssertFalse(composing.t9LeftPanelIdle)
    }

    func testEditorContextExposesDocumentTextAvailableToKeyboardExtensions() {
        let context = InputEditorContext(textBeforeCursor: "你好", textAfterCursor: "世界")
        XCTAssertEqual(context.textBeforeCursor, "你好")
        XCTAssertEqual(context.textAfterCursor, "世界")
    }

    func testImmediateChoiceLeadsAndDurableDictionaryOrdersTheTail() {
        let candidates = [
            InputCandidate(selection: .engine(revision: 4, index: 0, text: "饿", comment: "e"), text: "饿", comment: "e"),
            InputCandidate(selection: .engine(revision: 4, index: 1, text: "额", comment: "e"), text: "额", comment: "e"),
            InputCandidate(selection: .engine(revision: 4, index: 2, text: "鹅", comment: "e"), text: "鹅", comment: "e"),
        ]

        let ordered = CandidateOrdering.order(
            candidates,
            previous: RememberedCandidate(text: "的", comment: "de"),
            durableOrder: ["鹅", "额", "饿"],
            revision: 4
        )

        XCTAssertEqual(ordered.map(\.text), ["的", "鹅", "额", "饿"])
        XCTAssertEqual(ordered.first?.selection, .remembered(revision: 4, text: "的", comment: "de"))
        XCTAssertEqual(ordered.dropFirst().map(\.selection), Array(candidates.map(\.selection).reversed()))
    }

    func testDefaultFirstRemainsWhileDurableDictionaryOrdersOtherCandidates() {
        let candidates = [
            InputCandidate(selection: .engine(revision: 5, index: 0, text: "饿", comment: ""), text: "饿"),
            InputCandidate(selection: .engine(revision: 5, index: 1, text: "额", comment: ""), text: "额"),
            InputCandidate(selection: .engine(revision: 5, index: 2, text: "鹅", comment: ""), text: "鹅"),
        ]

        let ordered = CandidateOrdering.order(candidates, previous: nil, durableOrder: ["鹅", "额"])

        XCTAssertEqual(ordered.map(\.text), ["饿", "鹅", "额"])
        XCTAssertEqual(ordered.first?.selection, .engine(revision: 5, index: 0, text: "饿", comment: ""))
    }

    func testT9DurableOrderCannotReplaceTheImmediateMemorySlot() {
        let candidates = [
            InputCandidate(selection: .engine(revision: 6, index: 0, text: "饿", comment: "e"), text: "饿", comment: "e"),
            InputCandidate(selection: .engine(revision: 6, index: 1, text: "额", comment: "e"), text: "额", comment: "e"),
            InputCandidate(selection: .engine(revision: 6, index: 2, text: "鹅", comment: "e"), text: "鹅", comment: "e"),
        ]

        let ordered = CandidateOrdering.order(
            candidates,
            previous: RememberedCandidate(text: "的", comment: "de"),
            durableOrder: ["额", "的", "鹅"],
            firstCandidateIsImmediateMemory: true,
            revision: 6
        )

        XCTAssertEqual(ordered.map(\.text), ["的", "额", "鹅", "饿"])
        XCTAssertEqual(ordered.first?.selection, .remembered(revision: 6, text: "的", comment: "de"))
    }

    func testDurableOrderStillAppliesWhenImmediateMemoryIsDisabled() async {
        let candidates = [
            InputCandidate(selection: .engine(revision: 9, index: 0, text: "饿", comment: "e"), text: "饿", comment: "e"),
            InputCandidate(selection: .engine(revision: 9, index: 1, text: "额", comment: "e"), text: "额", comment: "e"),
            InputCandidate(selection: .engine(revision: 9, index: 2, text: "鹅", comment: "e"), text: "鹅", comment: "e"),
        ]
        let memory = CandidateChoiceMemory(fileURL: nil)
        let result = await memory.order(candidates, decoderID: "t9_pinyin", input: "3",
            durableOrder: ["鹅", "额"], enabled: false, durableOrderEnabled: true, revision: 9)
        XCTAssertEqual(result.map(\.text), ["饿", "鹅", "额"])
    }

    func testImmediateMemoryRemainsActiveWhenBothLearningWritesAreDisabled() async {
        let candidates = [
            InputCandidate(selection: .engine(revision: 11, index: 0, text: "饿", comment: "e"), text: "饿", comment: "e"),
            InputCandidate(selection: .engine(revision: 11, index: 1, text: "额", comment: "e"), text: "额", comment: "e"),
        ]
        let memory = CandidateChoiceMemory(fileURL: nil)
        await memory.remember(decoderID: "t9_pinyin", input: "3",
                              candidate: RememberedCandidate(text: "额", comment: "e"))
        let ordered = await memory.order(candidates, decoderID: "t9_pinyin", input: "3",
            durableOrder: [], enabled: false, durableOrderEnabled: false, revision: 11)
        XCTAssertEqual(ordered.map(\.text), ["额", "饿"])
        XCTAssertEqual(ordered.first?.selection, .remembered(revision: 11, text: "额", comment: "e"))
    }

    func testChoiceMemoryPersistsPerDecoderAndInput() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("candidate-choices.json")

        let memory = CandidateChoiceMemory(fileURL: file)
        let saved = await memory.remember(
            decoderID: "cayboard_t9_pinyin",
            input: "3",
            candidate: RememberedCandidate(text: "的", comment: "de")
        )
        XCTAssertTrue(saved)

        let restored = CandidateChoiceMemory(fileURL: file)
        let previous = await restored.previous(decoderID: "cayboard_t9_pinyin", input: "3")
        let otherInput = await restored.previous(decoderID: "cayboard_t9_pinyin", input: "33")
        let otherDecoder = await restored.previous(decoderID: "cayboard_english", input: "3")
        XCTAssertEqual(previous, RememberedCandidate(text: "的", comment: "de"))
        XCTAssertNil(otherInput)
        XCTAssertNil(otherDecoder)
    }
}
