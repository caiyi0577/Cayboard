import CayboardInputCore
import CayboardNativeABI
import Foundation
import os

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
    private let queue = DispatchQueue(label: "com.cayboard.ios.native-engine")
    private let queueKey = DispatchSpecificKey<Bool>()
    private let log = Logger(subsystem: "com.cayboard", category: "keyboard-engine")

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
        try FileManager.default.createDirectory(at: userDataDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sharedDataDirectory, withIntermediateDirectories: true)
        let syncDirectory = userDataDirectory.deletingLastPathComponent().appendingPathComponent("sync", isDirectory: true)
        userID.withCString { id in syncDirectory.path.withCString { path in cayboard_engine_set_user_id(id, path) } }
        let revision = sharedDataDirectory.deletingLastPathComponent().lastPathComponent
        let buildDirectory = userDataDirectory.appendingPathComponent("builds", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true)
        let requiredBuildFiles = ["t9_pinyin.prism.bin", "cayboard_pinyin.table.bin",
                                  "cayboard_t9_english.prism.bin", "cayboard_t9_english.table.bin",
                                  "t9_pinyin.schema.yaml"]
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
        let destroy = {
            if let native { cayboard_engine_destroy(native) }
            native = nil
        }
        if DispatchQueue.getSpecific(key: queueKey) == true { destroy() }
        else { queue.sync(execute: destroy) }
    }

    public func apply(_ command: InputEngineCommand, editorContext: InputEditorContext) async throws -> InputEngineUpdate {
        try await onQueue { engine in
            if case let .selectCandidate(selection) = command {
                switch try commitLocked(engine, selection, editorContext) {
                case let .complete(text, learning):
                    return InputEngineUpdate(composition: emptyComposition(decoderID: learning.decoderID),
                                             committedText: text, candidateLearningEvent: learning)
                case let .accepted(text):
                    return InputEngineUpdate(composition: snapshot(engine).composition, committedText: text)
                case let .partial(update): return update
                case .rejected: throw NativeCayboardInputEngineError.commandFailed("Candidate selection rejected")
                }
            }

            if case let .learnCandidate(event) = command {
                try learnCandidateLocked(engine, event)
                return snapshot(engine)
            }

            let update = try applyLocked(engine, command, editorContext)
            return update
        }
    }

    public func commit(_ candidate: CandidateSelection, editorContext: InputEditorContext) async throws -> CandidateCommitResult {
        try await onQueue { engine in try commitLocked(engine, candidate, editorContext) }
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
        case .toggleASCII: status = try simple(engine, CAYBOARD_COMMAND_TOGGLE_ASCII, editor, &error)
        case .toggleTraditional: status = try simple(engine, CAYBOARD_COMMAND_TOGGLE_TRADITIONAL, editor, &error)
        case .toggleSymbols: status = try simple(engine, CAYBOARD_COMMAND_TOGGLE_SYMBOLS, editor, &error)
        case .space: status = try simple(engine, CAYBOARD_COMMAND_SPACE, editor, &error)
        case .newline: status = try simple(engine, CAYBOARD_COMMAND_NEWLINE, editor, &error)
        case let .learnCandidate(event):
            try learnCandidateLocked(engine, event)
            status = 1
        }
        guard status != 0 else {
            let message = String(cString: error)
            log.error("Native command failed: \(message, privacy: .public)")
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
            if !message.isEmpty { log.warning("Candidate commit rejected: \(message, privacy: .public)") }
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
        let count = Int(cayboard_engine_candidate_count(engine))
        let candidates = (0..<count).map { index -> InputCandidate in
            let text = string(cayboard_engine_candidate_text(engine, index))
            let comment = string(cayboard_engine_candidate_comment(engine, index))
            let selection: CandidateSelection
            if cayboard_engine_candidate_kind(engine, index) == CAYBOARD_SELECTION_REMEMBERED {
                selection = .remembered(revision: cayboard_engine_candidate_revision(engine, index), text: text, comment: comment)
            } else {
                selection = .engine(revision: cayboard_engine_candidate_revision(engine, index),
                                    index: Int(cayboard_engine_candidate_index(engine, index)),
                                    text: text, comment: comment)
            }
            return InputCandidate(selection: selection, text: text, comment: comment)
        }
        let durableCount = Int(cayboard_engine_candidate_order_count(engine))
        let durable = (0..<durableCount).map { string(cayboard_engine_candidate_order_at(engine, $0)) }
        let decoderID = string(cayboard_engine_decoder_id(engine))
        let input = string(cayboard_engine_input(engine))
        let composition = InputComposition(
            revision: cayboard_engine_revision(engine), decoderID: decoderID,
            input: input, preedit: string(cayboard_engine_preedit(engine)), candidates: candidates,
            hasNextCandidate: cayboard_engine_has_next_candidate(engine) != 0,
            hasPreviousPage: cayboard_engine_has_previous_page(engine) != 0,
            hasNextPage: cayboard_engine_has_next_page(engine) != 0,
            isMaintenanceMode: cayboard_engine_is_maintenance_mode(engine) != 0,
            isASCII: cayboard_engine_is_ascii(engine) != 0,
            isTraditional: cayboard_engine_is_traditional(engine) != 0,
            isPartialT9: cayboard_engine_is_partial_t9(engine) != 0
        )
        let learning: CandidateLearningEvent?
        if cayboard_engine_has_candidate_learning(engine) != 0 {
            let learningDecoder = string(cayboard_engine_learning_decoder_id(engine))
            learning = CandidateLearningEvent(
                decoderID: learningDecoder,
                input: string(cayboard_engine_learning_input(engine)),
                candidate: RememberedCandidate(text: string(cayboard_engine_learning_text(engine)),
                                               comment: string(cayboard_engine_learning_pinyin(engine)).isEmpty
                                                   ? string(cayboard_engine_learning_comment(engine))
                                                   : string(cayboard_engine_learning_pinyin(engine)))
            )
        } else { learning = nil }
        return InputEngineUpdate(composition: composition,
            committedText: string(cayboard_engine_committed_text(engine)),
            candidateLearningEvent: learning, durableCandidateOrder: durable)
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

private func withError<T>(_ error: inout [CChar], _ body: (UnsafeMutableBufferPointer<CChar>) throws -> T) rethrows -> T {
    try error.withUnsafeMutableBufferPointer(body)
}
