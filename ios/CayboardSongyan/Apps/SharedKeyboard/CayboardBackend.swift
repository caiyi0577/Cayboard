import CayboardInputCore
import CayboardNativeBridge
import Foundation
import KeyboardCore

/// EngineBackend adapter for Cayboard's existing offline engine. The class keeps the
/// synchronous contract expected by Songyan's InputSession, while every native call
/// runs on Cayboard's serialized engine queue.
public final class CayboardBackend: EngineBackend, @unchecked Sendable {
    public let kind: EngineBackendKind = .nativeCayboard
    public let sharedDirectory: URL
    public let userDirectory: URL
    public let prebuiltDirectory: URL?

    private let engine: NativeCayboardInputEngine
    private let queue = DispatchQueue(label: "com.cayboard.songyan.backend")
    private let queueKey = DispatchSpecificKey<Bool>()
    private let lock = NSRecursiveLock()
    private let pageSize: Int
    private var storedSnapshot = EngineSnapshot()
    private var storedComposition = InputComposition(revision: 0, input: "", preedit: "", candidates: [])
    private var storedDurableOrder: [String] = []
    private var storedCandidateSelections: [CandidateSelection] = []
    private var browsedSelections: [Int: CandidateSelection] = [:]
    private var storedRevision: UInt64 = 0
    private var storedPage = 0
    private var lastError: String?
    private var isActive = true
    private var storedHostVisible = true
    private var committedTextBuffer = ""
    private var choices: [String: RememberedCandidate] = [:]
    private var selectedReading = ""
    public var onCommit: ((String) -> Bool)?

    public var inputUnavailableReason: String? {
        lock.withLock { isActive ? nil : "Cayboard 键盘引擎已关闭" }
    }

    public var hostInputIsReady: Bool { lock.withLock { storedHostVisible && isActive } }

    public var availableSchemas: [KeyboardSchemaDescriptor] {
        (try? Self.readSchemaDescriptors(sharedDirectory: sharedDirectory)) ?? [KeyboardSchemaDescriptor(id: "t9_pinyin", name: "中文九键", alphabet: "23456789")]
    }

    public var lastErrorText: String? { lock.withLock { lastError } }
    public var supportsReadOnlyBrowsing: Bool { true }
    public var spellingDemand: (@Sendable () -> Bool)? {
        get { nil }
        set {}
    }

    public init(sharedDirectory: URL, userDirectory: URL, userID: String, pageSize: Int = 20) throws {
        self.sharedDirectory = sharedDirectory
        self.userDirectory = userDirectory
        self.prebuiltDirectory = nil
        self.pageSize = min(max(1, pageSize), 50)
        self.choices = try Self.readImmediateChoices(userDirectory: userDirectory)
        self.engine = try NativeCayboardInputEngine(
            userDataDirectory: userDirectory,
            sharedDataDirectory: sharedDirectory,
            userID: userID)
        queue.setSpecific(key: queueKey, value: true)
        let update = try run { native in
            try native.selectSchemaSynchronously("t9_pinyin")
            return try native.applySynchronously(.setPageSize(self.pageSize))
        }
        lock.withLock { publish(update) }
    }

    public func setup(sharedDirectory: URL, userDirectory: URL) throws {
        guard sharedDirectory.standardizedFileURL == self.sharedDirectory.standardizedFileURL,
              userDirectory.standardizedFileURL == self.userDirectory.standardizedFileURL else {
            throw EngineBackendError.setupFailed("Cayboard 引擎目录与键盘资源不匹配")
        }
    }

    public func selectSchema(_ schemaID: String) throws {
        try validateSchema(schemaID)
        let currentSchema = lock.withLock { storedComposition.decoderID }
        let update = try run { native -> InputEngineUpdate in
            if currentSchema != schemaID {
                try native.restartSynchronously()
            }
            var result = try native.selectSchemaSynchronously(schemaID)
            let defaults = UserDefaults(suiteName: CayboardKeyboardSettings.appGroupIdentifier) ?? .standard
            result = try native.applySynchronously(.setPageSize(self.pageSize))
            result = try native.setTraditionalSynchronously(
                enabled: defaults.object(forKey: CayboardKeyboardSettings.traditionalKey) as? Bool ?? false)
            result = try native.setASCIISynchronously(
                enabled: defaults.object(forKey: CayboardKeyboardSettings.isASCIIKey) as? Bool ?? false)
            result = try native.setPhysicalSuggestionsSynchronously(
                enabled: defaults.object(forKey: CayboardKeyboardSettings.physicalSuggestionsKey) as? Bool ?? true)
            result = try native.setPunctuationCandidateCommitSynchronously(
                enabled: defaults.object(forKey: CayboardKeyboardSettings.punctuationCommitsCandidateKey) as? Bool ?? true)
            return result
        }
        lock.withLock { publish(update) }
    }

    public func prepareIfNeeded() throws {
        let current = try run { try $0.currentSnapshotSynchronously() }
        if lock.withLock({ storedComposition.decoderID == current.composition.decoderID
            && !storedComposition.decoderID.isEmpty }) { return }
        try selectSchema("t9_pinyin")
    }

    public func validateSchema(_ schemaID: String) throws {
        guard schemaID == "t9_pinyin" || schemaID == "cayboard_pinyin" else {
            throw EngineBackendError.unsupportedSchema("当前移植版只启用 Cayboard 中文九键拼音")
        }
    }

    public func setASCII(enabled: Bool) throws -> EngineSnapshot {
        let update = try run { try $0.setASCIISynchronously(enabled: enabled) }
        return lock.withLock { publish(update) }
    }

    public func setPhysicalSuggestions(enabled: Bool) throws -> EngineSnapshot {
        let update = try run { try $0.setPhysicalSuggestionsSynchronously(enabled: enabled) }
        return lock.withLock { publish(update) }
    }

    public func setPunctuationCandidateCommit(enabled: Bool) throws -> EngineSnapshot {
        let update = try run { try $0.setPunctuationCandidateCommitSynchronously(enabled: enabled) }
        return lock.withLock { publish(update) }
    }

    public func setTraditional(enabled: Bool) throws -> EngineSnapshot {
        let update = try run { try $0.setTraditionalSynchronously(enabled: enabled) }
        return lock.withLock { publish(update) }
    }

    public func spellerAlphabet(schemaID: String) -> String? {
        guard schemaID == "t9_pinyin" || schemaID == "cayboard_pinyin" else { return nil }
        return "23456789"
    }

    public func processKey(_ keyValue: String) throws -> EngineSnapshot {
        let command = Self.command(for: keyValue)
        let update = try run { try $0.applySynchronously(command) }
        return lock.withLock { publish(update) }
    }

    public func processKeys(_ keys: [String], gate: any EngineKeyGate) -> EngineKeyBatch {
        var batch = EngineKeyBatch()
        guard !keys.isEmpty else { return batch }
        do {
            let update = try run { native -> InputEngineUpdate in
                var committed = ""
                var final = try native.currentSnapshotSynchronously()
                for key in keys {
                    var admitted = false
                    try gate.admit {
                        admitted = true
                        let next = try native.applySynchronously(Self.command(for: key))
                        committed += next.committedText
                        final = next
                    }
                    guard admitted else { break }
                    batch.processed += 1
                }
                guard batch.processed > 0 else { return final }
                return InputEngineUpdate(composition: final.composition, committedText: committed,
                                         candidateLearningEvent: final.candidateLearningEvent,
                                         durableCandidateOrder: final.durableCandidateOrder)
            }
            lock.withLock { batch.snapshot = publish(update) }
        } catch { batch.error = error }
        return batch
    }

    public func cancelComposition() throws -> EngineSnapshot {
        let update = try run { try $0.applySynchronously(.clearComposition) }
        guard update.composition.input.isEmpty, update.composition.preedit.isEmpty,
              update.committedText.isEmpty else {
            throw EngineBackendError.operationFailed("Cayboard 未能清除当前输入")
        }
        return lock.withLock { publish(update) }
    }

    public func dismissPrediction() throws -> EngineSnapshot { currentSnapshot() }

    public func selectCandidate(_ index: Int) throws -> EngineSnapshot {
        let current = lock.withLock { (storedCandidateSelections, storedRevision) }
        guard current.0.indices.contains(index) else {
            throw EngineBackendError.operationFailed("候选已变化，请重新输入")
        }
        return try select(current.0[index], revision: current.1)
    }

    public func selectCandidateAbsolute(_ index: Int) throws -> EngineSnapshot {
        guard index >= 0 else { throw EngineBackendError.operationFailed("候选位置无效") }
        let page = index / pageSize
        let localIndex = index % pageSize
        let currentPage = lock.withLock { storedPage }
        let localSelection = lock.withLock { storedCandidateSelections.indices.contains(localIndex) ? storedCandidateSelections[localIndex] : nil }
        let selected = lock.withLock { browsedSelections[index] } ?? (page == currentPage ? localSelection : nil)
        if let selected, case .remembered = selected {
            return try select(selected, revision: lock.withLock { storedRevision })
        }
        if page == currentPage, selected != nil { return try select(selected!, revision: lock.withLock { storedRevision }) }
        guard let selected else { throw EngineBackendError.operationFailed("候选位置无效或已过期") }
        let original = lock.withLock { storedPage }
        if page > original {
            for _ in original..<page { _ = try nextPage() }
        } else {
            for _ in page..<original { _ = try previousPage() }
        }
        guard case let .engine(_, _, text, comment) = selected else {
            throw EngineBackendError.operationFailed("候选位置无效或已过期")
        }
        let current = lock.withLock { (storedComposition, storedRevision) }
        guard let candidate = current.0.candidates.first(where: { $0.text == text && $0.comment == comment }) else {
            throw EngineBackendError.operationFailed("候选已变化，请重新输入")
        }
        guard case let .engine(revision, index, _, _) = candidate.selection else {
            throw EngineBackendError.operationFailed("候选位置无效或已过期")
        }
        return try select(.engine(revision: revision, index: index, text: text, comment: comment), revision: current.1)
    }

    public func readCandidates(fromIndex: Int, count: Int) throws -> [Candidate] {
        guard fromIndex >= 0, count > 0 else { throw EngineBackendError.operationFailed("候选读取范围无效") }
        return try run { native in
            let candidates = try native.readCandidatesSynchronously(fromIndex: fromIndex, count: count)
            let decoder = self.lock.withLock { self.storedComposition.decoderID }
            let code = self.lock.withLock { self.storedComposition.input }
            let previous = self.lock.withLock { self.choices[Self.memoryKey(decoder: decoder, input: code)] }
            let inputs = Self.traditionalized(candidates, enabled: self.lock.withLock { self.storedComposition.isTraditional })
            let ordered = CandidateOrdering.order(
                inputs, previous: (fromIndex == 0 ? previous : nil),
                durableOrder: self.lock.withLock { self.storedDurableOrder },
                firstCandidateIsImmediateMemory: true,
                revision: self.lock.withLock { self.storedRevision })
            self.lock.withLock {
                for (offset, item) in ordered.enumerated() {
                    self.browsedSelections[fromIndex + offset] = item.selection
                }
            }
            return ordered.enumerated().map { offset, item in
                Candidate(index: offset, text: item.text, comment: item.comment)
            }
        }
    }

    public func readCandidatesWithReadings(fromIndex: Int, count: Int) throws -> [ReadingCandidate]? {
        guard fromIndex >= 0, count > 0 else { throw EngineBackendError.operationFailed("读音读取范围无效") }
        let candidates = try readCandidates(fromIndex: fromIndex, count: count)
        return candidates.enumerated().map { offset, item in
            let syllables = item.comment.split(whereSeparator: \.isWhitespace).map(String.init)
            return ReadingCandidate(index: fromIndex + offset, text: item.text,
                                    syllables: syllables.isEmpty ? nil : syllables, comment: item.comment)
        }
    }

    public func wordCompletions(prefix: String, schemaID: String, limit: Int) throws -> [String]? { nil }
    public func wordCompletionSchemas(sourceSchemaID: String) throws -> [String] { [] }
    public func releaseWordCompletions() {}
    public func verifiedHighlightedReading(absoluteIndex: Int, expectedText: String,
                                           physicalLayoutEligible: Bool) throws -> String? { nil }
    public func ambiguitySpellings() throws -> AmbiguitySpellingsReport? { nil }
    public func applyAmbiguitySpelling(expectedInput: String, segment: Range<Int>,
                                       option: String) throws -> AmbiguityApplyOutcome { .unsupported }
    public func restoreAmbiguitySpelling(expectedInput: String, segment: Range<Int>,
                                         expectedOption: String, reducedCode: String) throws -> AmbiguityApplyOutcome { .unsupported }

    public func nextPage() throws -> EngineSnapshot { try page(.nextPage, step: 1) }
    public func previousPage() throws -> EngineSnapshot { try page(.previousPage, step: -1) }

    public func selectT9Pinyin(_ index: Int) throws {
        let options = currentT9PinyinOptions
        guard options.indices.contains(index) else { throw EngineBackendError.operationFailed("读音选项已变化") }
        let revision = lock.withLock { storedComposition.revision }
        let update = try run { try $0.selectT9PinyinSynchronously(at: index, revision: revision) }
        lock.withLock {
            selectedReading = options[index]
            _ = publish(update)
        }
    }

    public func currentSnapshot() -> EngineSnapshot {
        lock.withLock {
            var value = storedSnapshot
            value.committed = ""
            return value
        }
    }

    public func shutdown() {
        let shouldStop = lock.withLock { () -> Bool in
            guard isActive else { return false }
            isActive = false
            return true
        }
        if shouldStop { engine.shutdown() }
    }

    public func beginHostAppearance() -> UUID {
        lock.withLock { storedHostVisible = true }
        return UUID()
    }

    public func resumeSessionForHostAppearance(token: UUID) async -> Bool {
        lock.withLock { storedHostVisible = true }
        return true
    }

    @discardableResult
    public func suspendSessionForHostDisappearance() -> Bool {
        lock.withLock { storedHostVisible = false }
        return false
    }

    public func trimNeuralMemory() {}
    public func setNeuralEnabled(_ enabled: Bool) {}
    public func setNeuralContext(_ text: String) {}

    public var statusSummary: String { "Cayboard 离线九键引擎 · \(engineVersion)" }
    public var engineVersion: String { "Cayboard T9" }
    public var currentT9PinyinOptions: [String] {
        (try? run { try $0.currentT9PinyinOptionsSynchronously() }) ?? []
    }
    public var currentIsTraditional: Bool { lock.withLock { storedComposition.isTraditional } }
    public func optionStates() throws -> [EngineOptionState] { [] }
    public func setOption(_ name: String, value: Bool) throws -> EngineSnapshot {
        if name == "traditionalization" { return try setTraditional(enabled: value) }
        if name == "ascii_mode" { return try setASCII(enabled: value) }
        if name == "physical_suggestions" { return try setPhysicalSuggestions(enabled: value) }
        if name == "punctuation_candidate_commit" { return try setPunctuationCandidateCommit(enabled: value) }
        throw EngineBackendError.operationFailed("输入设置由 Cayboard 设置页统一管理")
    }

    public func setHostVisibility(_ visible: Bool) {
        lock.withLock { storedHostVisible = visible }
    }

    public func clearComposition() {
        guard let update = try? run({ try $0.applySynchronously(.clearComposition) }) else { return }
        lock.withLock { _ = publish(update) }
    }

    private func select(_ selection: CandidateSelection, revision: UInt64) throws -> EngineSnapshot {
        switch try run({ try $0.commitSynchronously(selection) }) {
        case let .complete(text, learning):
            let hostAccepted = onCommit?(text) ?? false
            let cleared = try run { try $0.currentSnapshotSynchronously() }
            let next = lock.withLock { () -> EngineSnapshot in
                choices[Self.memoryKey(decoder: learning.decoderID, input: learning.input)] =
                    RememberedCandidate(text: text, comment: learning.candidate.comment)
                persistChoicesLocked()
                committedTextBuffer = hostAccepted ? "" : text
                return publish(cleared)
            }
            try run { _ = try $0.applySynchronously(.learnCandidate(learning)) }
            return next
        case let .accepted(text):
            let now = try run { try $0.currentSnapshotSynchronously() }
            var value = lock.withLock { Self.map(now, pageSize: self.pageSize, page: self.storedPage) }
            value.committed = text
            lock.withLock { storedSnapshot = value; storedComposition = now.composition; storedRevision = now.composition.revision }
            return value
        case let .partial(update): return lock.withLock { publish(update) }
        case .rejected: throw EngineBackendError.operationFailed("候选已过期，请重新输入")
        }
    }

    private func page(_ command: InputEngineCommand, step: Int) throws -> EngineSnapshot {
        let update = try run { try $0.applySynchronously(command) }
        return lock.withLock {
            storedPage = max(0, storedPage + step)
            return publish(update)
        }
    }

    private func publish(_ update: InputEngineUpdate) -> EngineSnapshot {
        let composition = update.composition
        if composition.input.isEmpty && composition.preedit.isEmpty { selectedReading = "" }
        storedDurableOrder = update.durableCandidateOrder
        storedRevision = composition.revision
        if !composition.hasPreviousPage { storedPage = 0 }
        let key = Self.memoryKey(decoder: composition.decoderID, input: composition.input)
        let previous = choices[key]
        let displayCandidates = Self.traditionalized(composition.candidates, enabled: composition.isTraditional)
        let ordered = CandidateOrdering.order(
            displayCandidates, previous: previous, durableOrder: storedDurableOrder,
            firstCandidateIsImmediateMemory: true, revision: composition.revision)
        let pageCandidates = Array(ordered.prefix(pageSize))
        storedCandidateSelections = pageCandidates.map(\.selection)
        storedComposition = InputComposition(
            revision: composition.revision, decoderID: composition.decoderID,
            input: composition.input, preedit: composition.preedit, candidates: pageCandidates,
            hasNextCandidate: composition.hasNextCandidate,
            hasPreviousPage: composition.hasPreviousPage, hasNextPage: composition.hasNextPage,
            isMaintenanceMode: composition.isMaintenanceMode, isASCII: composition.isASCII,
            isTraditional: composition.isTraditional, isPartialT9: composition.isPartialT9,
            t9PinyinOptions: composition.t9PinyinOptions, t9LeftPanelIdle: composition.t9LeftPanelIdle)
        if composition.input.isEmpty && composition.preedit.isEmpty {
            browsedSelections.removeAll(keepingCapacity: true)
        }
        let orderedUpdate = InputEngineUpdate(composition: storedComposition,
            committedText: update.committedText, candidateLearningEvent: update.candidateLearningEvent,
            durableCandidateOrder: storedDurableOrder)
        storedSnapshot = Self.map(orderedUpdate, pageSize: pageSize, page: storedPage)
        if !update.committedText.isEmpty, onCommit != nil { storedSnapshot.committed = "" }
        storedSnapshot.highlightedSpelling = storedComposition.candidates.first?.comment ?? ""
        storedSnapshot.hidesNumericTransportCode = !composition.input.isEmpty
        if !selectedReading.isEmpty && storedSnapshot.isComposing {
            storedSnapshot.preedit = selectedReading + " " + storedSnapshot.preedit
            storedSnapshot.rawInput = storedSnapshot.preedit
        }
        if !committedTextBuffer.isEmpty {
            storedSnapshot.committed = committedTextBuffer
            committedTextBuffer = ""
        }
        lastError = nil
        return storedSnapshot
    }

    private static func memoryKey(decoder: String, input: String) -> String {
        "last-choice/\(decoder.utf16.count):\(decoder)\(input)"
    }

    private static func outputComment(_ value: String, traditional: Bool) -> String {
        guard traditional else { return value }
        return value
    }

    private static func traditionalized(_ candidates: [InputCandidate], enabled: Bool) -> [InputCandidate] {
        return candidates
    }

    public static func readSchemaDescriptors(sharedDirectory directory: URL) throws -> [KeyboardSchemaDescriptor] {
        let available = [
            KeyboardSchemaDescriptor(id: "t9_pinyin", name: "中文九键", alphabet: "23456789"),
            KeyboardSchemaDescriptor(id: "cayboard_pinyin", name: "中文全拼", alphabet: "abcdefghijklmnopqrstuvwxyz"),
        ].filter { FileManager.default.fileExists(atPath: directory.appendingPathComponent("\($0.id).schema.yaml").path) }
        guard available.contains(where: { $0.id == "t9_pinyin" }) else {
            throw EngineBackendError.setupFailed("Cayboard 九键方案缺少 t9_pinyin.schema.yaml")
        }
        return available
    }

    private func persistChoicesLocked() {
        do {
            try JSONEncoder().encode(choices).write(
                to: userDirectory.appendingPathComponent("last-choice-memory.json"), options: .atomic)
        } catch { lastError = "候选记忆保存失败：\(error.localizedDescription)" }
    }

    private static func readImmediateChoices(userDirectory: URL) throws -> [String: RememberedCandidate] {
        let file = userDirectory.appendingPathComponent("last-choice-memory.json")
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: RememberedCandidate].self, from: data)) ?? [:]
    }

    private func run<T>(_ operation: (NativeCayboardInputEngine) throws -> T) throws -> T {
        if DispatchQueue.getSpecific(key: queueKey) == true { return try operation(engine) }
        return try queue.sync { try operation(engine) }
    }

    private func runIgnoringResult(_ operation: (NativeCayboardInputEngine) -> Void) {
        if DispatchQueue.getSpecific(key: queueKey) == true { operation(engine) }
        else { queue.sync { operation(engine) } }
    }

    private func emptySnapshot(schema: String) -> EngineSnapshot {
        var result = EngineSnapshot()
        result.schemaID = schema
        return result
    }

    private static func command(for key: String) -> InputEngineCommand {
        switch key {
        case "Esc": .clearComposition
        case "\u{8}": .deleteBackward
        case " ": .space
        case "\n": .newline
        default: .insert(key)
        }
    }

    private static func map(_ update: InputEngineUpdate, pageSize: Int, page: Int) -> EngineSnapshot {
        var snapshot = EngineSnapshot()
        snapshot.schemaID = update.composition.decoderID
        snapshot.isAsciiMode = update.composition.isASCII
        snapshot.isFullShape = false
        snapshot.isAsciiPunct = false
        snapshot.preeditSelection = NSRange(location: update.composition.preedit.utf16.count, length: 0)
        snapshot.committed = update.committedText
        snapshot.candidates = update.composition.candidates.enumerated().map { index, item in
            Candidate(index: index, text: item.text, comment: item.comment)
        }
        snapshot.preedit = update.composition.preedit
        snapshot.rawInput = update.composition.input
        snapshot.isComposing = !update.composition.input.isEmpty || !update.composition.preedit.isEmpty
        snapshot.highlightedIndex = 0
        snapshot.pageIndex = page
        snapshot.pageSize = pageSize
        snapshot.isLastPage = !update.composition.hasNextPage
        snapshot.preeditSelStart = 0
        snapshot.preeditSelEnd = update.composition.preedit.utf8.count
        snapshot.preeditCaretByte = update.composition.preedit.utf8.count
        snapshot.hidesNumericTransportCode = update.composition.isPartialT9
        return snapshot
    }
}
