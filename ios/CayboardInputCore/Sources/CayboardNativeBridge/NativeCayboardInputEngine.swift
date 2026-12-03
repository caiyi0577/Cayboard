import CayboardInputCore
import CayboardNativeABI
import Foundation

private func nativeErrorBuffer() -> [CChar] { Array(repeating: 0, count: 1024) }

public enum NativeCayboardInputEngineError: Error, LocalizedError, Sendable {
    case initializationFailed(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .initializationFailed(message), let .commandFailed(message): return message
        }
    }
}

public enum NativeCayboardInstallation {
    public static func userID(in engineDirectory: URL) throws -> String {
        let idURL = engineDirectory.appendingPathComponent("installation.id")
        guard let value = try? String(contentsOf: idURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty,
              value.utf8.count < 512,
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
            throw NativeCayboardInputEngineError.initializationFailed("Rime installation metadata is missing")
        }
        return value
    }
}

/// Swift adapter over the scalar C ABI. Native string and candidate storage
/// never escapes a locked call, and no Swift-side struct mirrors C memory.
public final class NativeCayboardInputEngine: CayboardInputEngine, @unchecked Sendable {
    private var native: OpaquePointer?
    private let userID: String
    private let userDataDirectory: URL
    private let sharedDataDirectory: URL
    private let queue = DispatchQueue(label: "com.cayboard.ios.native-engine")
    private let queueKey = DispatchSpecificKey<Bool>()

    /// Run from the host app after installing bundled resources. Dictionary deployment
    /// can take several seconds and must never run while presenting the keyboard.
    public static func prepareRuntime(userDataDirectory: URL, sharedDataDirectory: URL,
                                      userID: String) throws {
        try FileManager.default.createDirectory(at: userDataDirectory, withIntermediateDirectories: true)
        let syncDirectory = userDataDirectory.deletingLastPathComponent().appendingPathComponent("sync", isDirectory: true)
        userID.withCString { id in syncDirectory.path.withCString { path in cayboard_engine_set_user_id(id, path) } }
        var error = nativeErrorBuffer()
        let status = userDataDirectory.path.withCString { userPath in
            sharedDataDirectory.path.withCString { sharedPath in
                error.withUnsafeMutableBufferPointer { buffer in
                    Int32(cayboard_engine_prepare(userPath, sharedPath, buffer.baseAddress!, buffer.count))
                }
            }
        }
        guard status != 0 else {
            let message = String(cString: error)
            throw NativeCayboardInputEngineError.initializationFailed(
                message.isEmpty ? "Unable to prepare offline Cayboard dictionaries" : message
            )
        }
    }

    public init(userDataDirectory: URL, sharedDataDirectory: URL, userID: String) throws {
        queue.setSpecific(key: queueKey, value: true)
        self.userID = userID
        self.userDataDirectory = userDataDirectory
        self.sharedDataDirectory = sharedDataDirectory
        try FileManager.default.createDirectory(at: userDataDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sharedDataDirectory, withIntermediateDirectories: true)
        let syncDirectory = userDataDirectory.deletingLastPathComponent().appendingPathComponent("sync", isDirectory: true)
        userID.withCString { id in syncDirectory.path.withCString { path in cayboard_engine_set_user_id(id, path) } }
        let revision = sharedDataDirectory.deletingLastPathComponent().lastPathComponent
        let buildDirectory = userDataDirectory.appendingPathComponent("builds", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true)
        let requiredBuildFiles = ["t9_pinyin.prism.bin", "cayboard_pinyin.table.bin",
                                  "cayboard_t9_english.prism.bin", "cayboard_t9_english.table.bin",
                                  "t9_pinyin.schema.yaml", "cayboard_pinyin.prism.bin"]
        guard requiredBuildFiles.allSatisfy({ FileManager.default.fileExists(atPath: buildDirectory.appendingPathComponent($0).path) }) else {
            throw NativeCayboardInputEngineError.initializationFailed(
                "Offline dictionaries are not prepared. Open Cayboard to prepare them first."
            )
        }
        var error = nativeErrorBuffer()
        let created = userDataDirectory.path.withCString { userPath in
            sharedDataDirectory.path.withCString { sharedPath in
                error.withUnsafeMutableBufferPointer { buffer in
                    cayboard_engine_create(userPath, sharedPath, buffer.baseAddress!, buffer.count)
                }
            }
        }
        guard let created else {
            let message = String(cString: error)
            throw NativeCayboardInputEngineError.initializationFailed(
                message.isEmpty ? "Unable to create Cayboard native engine" : message
            )
        }
        native = created
    }

    deinit {
        shutdown()
    }

    public func shutdown() {
        let destroy = { [self] in
            guard let handle = native else { return }
            native = nil
            cayboard_engine_destroy(handle)
        }
        if DispatchQueue.getSpecific(key: queueKey) == true { destroy() }
        else { queue.sync(execute: destroy) }
    }

    public func restartSynchronously() throws {
        try onQueueSynchronously { engine in
            cayboard_engine_destroy(engine)
            self.native = nil
            try FileManager.default.createDirectory(at: self.userDataDirectory, withIntermediateDirectories: true)
            let syncDirectory = self.userDataDirectory.deletingLastPathComponent()
                .appendingPathComponent("sync", isDirectory: true)
            self.userID.withCString { id in
                syncDirectory.path.withCString { path in cayboard_engine_set_user_id(id, path) }
            }
            var error = nativeErrorBuffer()
            let created = self.userDataDirectory.path.withCString { userPath in
                self.sharedDataDirectory.path.withCString { sharedPath in
                    error.withUnsafeMutableBufferPointer { buffer in
                        cayboard_engine_create(userPath, sharedPath, buffer.baseAddress!, buffer.count)
                    }
                }
            }
            guard let created else {
                let message = String(cString: error)
                throw NativeCayboardInputEngineError.initializationFailed(
                    message.isEmpty ? "Unable to reopen Cayboard native engine" : message
                )
            }
            self.native = created
        }
    }

    /// Synchronous entry points for legacy synchronous keyboard frontends. Songyan
    /// calls its EngineBackend from its dedicated background engine queue; these
    /// methods then serialize on this engine's own queue without blocking the UI.
    public func applySynchronously(_ command: InputEngineCommand,
                                   editorContext: InputEditorContext = InputEditorContext()) throws -> InputEngineUpdate {
        try onQueueSynchronously { engine in
            if case let .selectCandidate(selection) = command {
                let result = try self.commitLocked(engine, selection, editorContext)
                if case .complete = result { cayboard_engine_acknowledge_commit(engine) }
                switch result {
                case let .complete(text, learning):
                    return InputEngineUpdate(composition: self.emptyComposition(decoderID: learning.decoderID),
                                             committedText: text, candidateLearningEvent: learning)
                case let .accepted(text):
                    return InputEngineUpdate(composition: self.snapshot(engine).composition, committedText: text)
                case let .partial(update): return update
                case .rejected: throw NativeCayboardInputEngineError.commandFailed("Candidate selection rejected")
                }
            }
            if case let .learnCandidate(event) = command {
                try self.learnCandidateLocked(engine, event)
                return self.snapshot(engine)
            }
            return try self.applyLocked(engine, command, editorContext)
        }
    }

    public func commitSynchronously(_ candidate: CandidateSelection,
                                    editorContext: InputEditorContext = InputEditorContext()) throws -> CandidateCommitResult {
        try onQueueSynchronously { engine in
            let result = try self.commitLocked(engine, candidate, editorContext)
            if case .complete = result { cayboard_engine_acknowledge_commit(engine) }
            return result
        }
    }

    public func currentSnapshotSynchronously() throws -> InputEngineUpdate {
        try onQueueSynchronously { self.snapshot($0) }
    }

    public func selectT9PinyinSynchronously(at index: Int, revision: UInt64) throws -> InputEngineUpdate {
        try onQueueSynchronously { engine in
            var error = nativeErrorBuffer()
            var update = CayboardInputUpdate()
            let status = try withError(&error) { buffer in
                Int32(cayboard_engine_select_t9_pinyin_utf8(
                    engine, revision, Int32(index), &update, buffer.baseAddress!, buffer.count
                ))
            }
            guard status != 0 else { throw self.commandError(error) }
            return self.snapshot(update)
        }
    }

    public func readCandidatesSynchronously(fromIndex: Int, count: Int) throws -> [InputCandidate] {
        guard fromIndex >= 0, count > 0 else {
            throw NativeCayboardInputEngineError.commandFailed("Invalid read-only candidate range")
        }
        return try onQueueSynchronously { engine in
            var error = nativeErrorBuffer()
            var pointer: UnsafePointer<CayboardInputCandidate>?
            var length = 0
            let status = try withError(&error) { buffer in
                Int32(cayboard_engine_read_candidates(engine, fromIndex, count, &pointer, &length,
                                                      buffer.baseAddress!, buffer.count))
            }
            guard status != 0 else { throw self.commandError(error) }
            guard let pointer, length > 0 else { return [] }
            return (0..<length).map { offset in
                let candidate = pointer.advanced(by: offset).pointee
                let text = string(candidate.text)
                let comment = string(candidate.comment)
                return InputCandidate(
                    selection: .engine(revision: candidate.revision, index: Int(candidate.candidate_index),
                                       text: text, comment: comment),
                    text: text, comment: comment)
            }
        }
    }

    public func setTraditionalSynchronously(enabled: Bool) throws -> InputEngineUpdate {
        try onQueueSynchronously { engine in
            cayboard_engine_set_traditional_mode(engine, enabled ? 1 : 0)
            return self.snapshot(engine)
        }
    }

    public func setPhysicalSuggestionsSynchronously(enabled: Bool) throws -> InputEngineUpdate {
        try onQueueSynchronously { engine in
            cayboard_engine_set_physical_suggestions(engine, enabled ? 1 : 0)
            return self.snapshot(engine)
        }
    }

    public func setPunctuationCandidateCommitSynchronously(enabled: Bool) throws -> InputEngineUpdate {
        try onQueueSynchronously { engine in
            cayboard_engine_set_punctuation_candidate_commit(engine, enabled ? 1 : 0)
            return self.snapshot(engine)
        }
    }

    public func currentT9PinyinOptionsSynchronously() throws -> [String] {
        try onQueueSynchronously { engine in
            var error = nativeErrorBuffer()
            var update = CayboardInputUpdate()
            let status = try withError(&error) { buffer in
                Int32(cayboard_engine_snapshot(engine, &update, buffer.baseAddress!, buffer.count))
            }
            guard status != 0 else { throw self.commandError(error) }
            let count = Int(update.t9_pinyin_option_count)
            guard count > 0, let options = update.t9_pinyin_options else { return [] }
            return (0..<count).map { string(options.advanced(by: $0).pointee) }
        }
    }

    public func setASCIISynchronously(enabled: Bool) throws -> InputEngineUpdate {
        try onQueueSynchronously { engine in
            var error = nativeErrorBuffer()
            let status = try withError(&error) { buffer in
                (enabled ? "1" : "0").withCString { value in
                    Int32(cayboard_engine_apply_utf8(engine, CAYBOARD_COMMAND_SET_ASCII_MODE, value, nil,
                                                     buffer.baseAddress!, buffer.count))
                }
            }
            guard status != 0 else { throw self.commandError(error) }
            return self.snapshot(engine)
        }
    }

    public func selectSchemaSynchronously(_ schemaID: String) throws -> InputEngineUpdate {
        try onQueueSynchronously { engine in
            var error = nativeErrorBuffer()
            let status = try withError(&error) { buffer in
                schemaID.withCString { schema in
                    Int32(cayboard_engine_select_schema_utf8(engine, schema, buffer.baseAddress!, buffer.count))
                }
            }
            guard status != 0 else { throw self.commandError(error) }
            return self.snapshot(engine)
        }
    }

    private func onQueueSynchronously<T>(_ operation: @escaping (OpaquePointer) throws -> T) throws -> T {
        let perform = { [self] () throws -> T in
            guard let native else {
                throw NativeCayboardInputEngineError.commandFailed("Engine was destroyed")
            }
            return try operation(native)
        }
        if DispatchQueue.getSpecific(key: queueKey) == true { return try perform() }
        return try queue.sync(execute: perform)
    }

    public func apply(_ command: InputEngineCommand, editorContext: InputEditorContext) async throws -> InputEngineUpdate {
        try await onQueue { engine in
            if case let .selectCandidate(selection) = command {
                let result = try self.commitLocked(engine, selection, editorContext)
                if case .complete = result { cayboard_engine_acknowledge_commit(engine) }
                switch result {
                case let .complete(text, learning):
                    return InputEngineUpdate(composition: self.emptyComposition(decoderID: learning.decoderID),
                                             committedText: text, candidateLearningEvent: learning)
                case let .accepted(text):
                    return InputEngineUpdate(composition: self.snapshot(engine).composition, committedText: text)
                case let .partial(update): return update
                case .rejected: throw NativeCayboardInputEngineError.commandFailed("Candidate selection rejected")
                }
            }

            if case let .learnCandidate(event) = command {
                try self.learnCandidateLocked(engine, event)
                return self.snapshot(engine)
            }

            let update = try self.applyLocked(engine, command, editorContext)
            return update
        }
    }

    public func commit(_ candidate: CandidateSelection, editorContext: InputEditorContext) async throws -> CandidateCommitResult {
        try await onQueue { engine in
            let result = try self.commitLocked(engine, candidate, editorContext)
            if case .complete = result { cayboard_engine_acknowledge_commit(engine) }
            return result
        }
    }

    public func currentSnapshot() async throws -> InputEngineUpdate {
        try await onQueue { engine in self.snapshot(engine) }
    }

    public func selectT9Pinyin(at index: Int, revision: UInt64) async throws -> InputEngineUpdate {
        try await onQueue { engine in
            var error = nativeErrorBuffer()
            var update = CayboardInputUpdate()
            let status = try withError(&error) { buffer in
                Int32(cayboard_engine_select_t9_pinyin_utf8(
                    engine, revision, Int32(index), &update, buffer.baseAddress!, buffer.count
                ))
            }
            guard status != 0 else { throw self.commandError(error) }
            return self.snapshot(update)
        }
    }

    public func readCandidates(fromIndex: Int, count: Int) async throws -> [InputCandidate] {
        guard fromIndex >= 0, count > 0 else {
            throw NativeCayboardInputEngineError.commandFailed("Invalid read-only candidate range")
        }
        return try await onQueue { engine in
            var error = nativeErrorBuffer()
            var pointer: UnsafePointer<CayboardInputCandidate>?
            var length = 0
            let status = try withError(&error) { buffer in
                Int32(cayboard_engine_read_candidates(engine, fromIndex, count, &pointer, &length,
                                                      buffer.baseAddress!, buffer.count))
            }
            guard status != 0 else { throw self.commandError(error) }
            guard let pointer, length > 0 else { return [] }
            return (0..<length).map { offset in
                let candidate = pointer.advanced(by: offset).pointee
                let text = string(candidate.text)
                let comment = string(candidate.comment)
                return InputCandidate(
                    selection: .engine(revision: candidate.revision, index: Int(candidate.candidate_index),
                                       text: text, comment: comment),
                    text: text, comment: comment)
            }
        }
    }

    public func setTraditional(enabled: Bool) async throws -> InputEngineUpdate {
        try await onQueue { engine in
            try self.setTraditionalSynchronously(enabled: enabled)
        }
    }

    public func setASCII(enabled: Bool) async throws -> InputEngineUpdate {
        try await onQueue { engine in
            var error = nativeErrorBuffer()
            let status = try withError(&error) { buffer in
                (enabled ? "1" : "0").withCString { value in
                    Int32(cayboard_engine_apply_utf8(engine, CAYBOARD_COMMAND_SET_ASCII_MODE, value, nil,
                                                     buffer.baseAddress!, buffer.count))
                }
            }
            guard status != 0 else { throw self.commandError(error) }
            return self.snapshot(engine)
        }
    }

    public func selectSchema(_ schemaID: String) async throws -> InputEngineUpdate {
        try await onQueue { engine in
            var error = nativeErrorBuffer()
            let status = try withError(&error) { buffer in
                schemaID.withCString { schema in
                    Int32(cayboard_engine_select_schema_utf8(engine, schema, buffer.baseAddress!, buffer.count))
                }
            }
            guard status != 0 else { throw self.commandError(error) }
            return self.snapshot(engine)
        }
    }

    private func onQueue<T: Sendable>(
        _ operation: @escaping @Sendable (OpaquePointer) throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            queue.async { [self] in
                guard let native else {
                    continuation.resume(throwing: NativeCayboardInputEngineError.commandFailed("Engine was destroyed"))
                    return
                }
                do { continuation.resume(returning: try operation(native)) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func applyLocked(_ engine: OpaquePointer, _ command: InputEngineCommand,
                             _ editor: InputEditorContext) throws -> InputEngineUpdate {
        var error = nativeErrorBuffer()
        let status: Int32
        switch command {
        case .refresh: status = try simple(engine, CAYBOARD_COMMAND_REFRESH, editor, &error)
        case let .insert(text):
            status = try withError(&error) { buffer in
                editor.textBeforeCursor.withCString { before in
                    text.withCString { value in
                        Int32(cayboard_engine_apply_utf8(engine, CAYBOARD_COMMAND_INSERT, value, before,
                                                         buffer.baseAddress!, buffer.count))
                    }
                }
            }
        case .deleteBackward: status = try simple(engine, CAYBOARD_COMMAND_DELETE_BACKWARD, editor, &error)
        case .nextCandidate: status = try simple(engine, CAYBOARD_COMMAND_NEXT_CANDIDATE, editor, &error)
        case .selectCandidate:
            throw NativeCayboardInputEngineError.commandFailed("Candidate selection must use commit")
        case .previousPage: status = try simple(engine, CAYBOARD_COMMAND_PREVIOUS_PAGE, editor, &error)
        case .nextPage: status = try simple(engine, CAYBOARD_COMMAND_NEXT_PAGE, editor, &error)
        case .commitComposition: status = try simple(engine, CAYBOARD_COMMAND_COMMIT, editor, &error)
        case .clearComposition: status = try simple(engine, CAYBOARD_COMMAND_CLEAR, editor, &error)
        case .toggleASCII:
            status = try withError(&error) { buffer in
                ("1").withCString { value in
                    Int32(cayboard_engine_apply_utf8(engine, CAYBOARD_COMMAND_SET_ASCII_MODE, value, nil,
                                                     buffer.baseAddress!, buffer.count))
                }
            }
        case .toggleTraditional: status = try simple(engine, CAYBOARD_COMMAND_TOGGLE_TRADITIONAL, editor, &error)
        case let .setTraditional(enabled):
            status = try withError(&error) { buffer in
                (enabled ? "1" : "0").withCString { value in
                    Int32(cayboard_engine_apply_utf8(engine, CAYBOARD_COMMAND_SET_TRADITIONAL_MODE,
                                                     value, nil, buffer.baseAddress!, buffer.count))
                }
            }
        case let .setPunctuationCandidateCommit(enabled):
            status = try withError(&error) { buffer in
                (enabled ? "1" : "0").withCString { value in
                    Int32(cayboard_engine_apply_utf8(engine, CAYBOARD_COMMAND_SET_PUNCTUATION_CANDIDATE_COMMIT,
                                                     value, nil, buffer.baseAddress!, buffer.count))
                }
            }
        case let .setPhysicalSuggestions(enabled):
            status = try withError(&error) { buffer in
                (enabled ? "1" : "0").withCString { value in
                    Int32(cayboard_engine_apply_utf8(engine, CAYBOARD_COMMAND_SET_PHYSICAL_SUGGESTIONS,
                                                     value, nil, buffer.baseAddress!, buffer.count))
                }
            }
        case let .setPageSize(size):
            status = try withError(&error) { buffer in
                String(size).withCString { value in
                    Int32(cayboard_engine_apply_utf8(engine, CAYBOARD_COMMAND_SET_PAGE_SIZE, value, nil,
                                                     buffer.baseAddress!, buffer.count))
                }
            }
        case .toggleSymbols: status = try simple(engine, CAYBOARD_COMMAND_TOGGLE_SYMBOLS, editor, &error)
        case .space: status = try simple(engine, CAYBOARD_COMMAND_SPACE, editor, &error)
        case .newline: status = try simple(engine, CAYBOARD_COMMAND_NEWLINE, editor, &error)
        case let .learnCandidate(event):
            try learnCandidateLocked(engine, event)
            status = 1
        }
        guard status != 0 else {
            let message = String(cString: error)
            NSLog("Cayboard native command failed: %@", message)
            throw commandError(error)
        }
        return snapshot(engine)
    }

    private func learnCandidateLocked(_ engine: OpaquePointer, _ event: CandidateLearningEvent) throws {
        var error = nativeErrorBuffer()
        let status = try withError(&error) { buffer in
            event.decoderID.withCString { decoder in event.input.withCString { input in
                event.candidate.text.withCString { text in event.candidate.comment.withCString { comment in
                    event.candidate.comment.withCString { pinyin in
                        Int32(cayboard_engine_learn_candidate_utf8(engine, decoder, input, text, comment,
                                                                  pinyin, buffer.baseAddress!, buffer.count))
                    }
                } }
            } }
        }
        guard status != 0 else { throw commandError(error) }
    }

    private func simple(_ engine: OpaquePointer, _ command: CayboardCommand,
                        _ editor: InputEditorContext, _ error: inout [CChar]) throws -> Int32 {
        try withError(&error) { buffer in
            editor.textBeforeCursor.withCString { before in
                    Int32(cayboard_engine_apply_utf8(engine, command, nil, before,
                                                     buffer.baseAddress!, buffer.count))
            }
        }
    }

    private func commitLocked(_ engine: OpaquePointer, _ selection: CandidateSelection,
                              _ editor: InputEditorContext) throws -> CandidateCommitResult {
        var error = nativeErrorBuffer()
        let status = try withError(&error) { buffer in
            editor.textBeforeCursor.withCString { before in
                switch selection {
                case let .engine(revision, index, text, comment):
                    text.withCString { candidateText in comment.withCString { candidateComment in
                    Int32(cayboard_engine_commit_utf8(engine, CAYBOARD_SELECTION_ENGINE, revision,
                        Int32(index), candidateText, candidateComment, before,
                        buffer.baseAddress!, buffer.count))
                    } }
                case let .remembered(selectionRevision, text, comment):
                    text.withCString { value in comment.withCString { annotation in
                        Int32(cayboard_engine_commit_utf8(engine, CAYBOARD_SELECTION_REMEMBERED, selectionRevision,
                            -1, value, annotation, before, buffer.baseAddress!, buffer.count))
                    } }
                }
            }
        }
        guard status != 0 else {
            let message = String(cString: error)
            if !message.isEmpty { NSLog("Cayboard candidate commit rejected: %@", message) }
            return .rejected
        }
        let update = snapshot(engine)
        if status == 2 { return .partial(update: update) }
        if let learning = update.candidateLearningEvent {
            return .complete(committedText: update.committedText, learning: learning)
        }
        return .accepted(committedText: update.committedText)
    }

    private func snapshot(_ engine: OpaquePointer) -> InputEngineUpdate {
        var error = nativeErrorBuffer()
        var update = CayboardInputUpdate()
        guard let result = try? withError(&error, { buffer in
            Int32(cayboard_engine_snapshot(engine, &update, buffer.baseAddress!, buffer.count))
        }), result != 0 else {
            return InputEngineUpdate(composition: emptyComposition(decoderID: ""))
        }
        return snapshot(update)
    }

    private func snapshot(_ update: CayboardInputUpdate) -> InputEngineUpdate {
        let count = Int(update.candidate_count)
        let candidates = (0..<count).map { index -> InputCandidate in
            let nativeCandidate = update.candidates!.advanced(by: index).pointee
            let text = string(nativeCandidate.text)
            let comment = string(nativeCandidate.comment)
            let selection: CandidateSelection
            if nativeCandidate.selection_kind == CAYBOARD_SELECTION_REMEMBERED {
                selection = .remembered(revision: nativeCandidate.revision, text: text, comment: comment)
            } else {
                selection = .engine(revision: nativeCandidate.revision,
                                    index: Int(nativeCandidate.candidate_index),
                                    text: text, comment: comment)
            }
            return InputCandidate(selection: selection, text: text, comment: comment)
        }
        let durableCount = Int(update.candidate_order_count)
        let durable = (0..<durableCount).map { string(update.candidate_order!.advanced(by: $0).pointee) }
        let pinyinCount = Int(update.t9_pinyin_option_count)
        let pinyinOptions = (0..<pinyinCount).map { string(update.t9_pinyin_options!.advanced(by: $0).pointee) }
        let decoderID = string(update.decoder_id)
        let input = string(update.input)
        let composition = InputComposition(
            revision: update.revision, decoderID: decoderID,
            input: input, preedit: string(update.preedit), candidates: candidates,
            hasNextCandidate: update.has_next_candidate != 0,
            hasPreviousPage: update.has_previous_page != 0,
            hasNextPage: update.has_next_page != 0,
            isMaintenanceMode: update.is_maintenance_mode != 0,
            isASCII: update.is_ascii != 0,
            isTraditional: update.is_traditional != 0,
            isPartialT9: update.is_partial_t9 != 0,
            t9PinyinOptions: pinyinOptions,
            t9LeftPanelIdle: update.t9_left_panel_idle != 0
        )
        let learning: CandidateLearningEvent?
        if update.has_candidate_learning_event != 0 {
            let learningDecoder = string(update.learning_decoder_id)
            learning = CandidateLearningEvent(
                decoderID: learningDecoder,
                input: string(update.learning_input),
                candidate: RememberedCandidate(text: string(update.learning_text),
                                               comment: string(update.learning_pinyin).isEmpty
                                                   ? string(update.learning_comment)
                                                   : string(update.learning_pinyin))
            )
        } else { learning = nil }
        return InputEngineUpdate(composition: composition,
            committedText: string(update.committed_text),
            candidateLearningEvent: learning, durableCandidateOrder: durable)
    }

    public func acknowledgeCommit() async {
        try? await onQueue { engine in
            cayboard_engine_acknowledge_commit(engine)
            return ()
        }
    }

    private func emptyComposition(decoderID: String) -> InputComposition {
        InputComposition(revision: 0, decoderID: decoderID, input: "", preedit: "", candidates: [])
    }

    private func commandError(_ error: [CChar]) -> NativeCayboardInputEngineError {
        let message = String(cString: error)
        return .commandFailed(message.isEmpty ? "Cayboard native command failed" : message)
    }
}

private func string(_ pointer: UnsafePointer<CChar>?) -> String { pointer.map(String.init(cString:)) ?? "" }

private func withError<T>(
    _ error: inout [CChar],
    _ body: (inout UnsafeMutableBufferPointer<CChar>) throws -> T
) rethrows -> T {
    try error.withUnsafeMutableBufferPointer(body)
}
