/// Engine-owned candidate identity. Stale references are rejected by the adapter.
public enum CandidateSelection: Hashable, Sendable {
    case engine(revision: UInt64, index: Int, text: String, comment: String)
    case remembered(revision: UInt64, text: String, comment: String)
}

public struct InputCandidate: Equatable, Identifiable, Sendable {
    public let selection: CandidateSelection
    public let text: String
    public let comment: String

    public var id: CandidateSelection { selection }

    public init(selection: CandidateSelection, text: String, comment: String = "") {
        self.selection = selection
        self.text = text
        self.comment = comment
    }
}

public struct InputComposition: Equatable, Sendable {
    public let revision: UInt64
    public let decoderID: String
    public let input: String
    public let preedit: String
    public let candidates: [InputCandidate]
    public let hasNextCandidate: Bool
    public let hasPreviousPage: Bool
    public let hasNextPage: Bool
    public let isMaintenanceMode: Bool
    public let isASCII: Bool
    public let isTraditional: Bool
    public let isPartialT9: Bool

    public init(
        revision: UInt64,
        decoderID: String = "",
        input: String,
        preedit: String,
        candidates: [InputCandidate],
        hasNextCandidate: Bool = false,
        hasPreviousPage: Bool = false,
        hasNextPage: Bool = false,
        isMaintenanceMode: Bool = false,
        isASCII: Bool = false,
        isTraditional: Bool = false,
        isPartialT9: Bool = false
    ) {
        self.revision = revision
        self.decoderID = decoderID
        self.input = input
        self.preedit = preedit
        self.candidates = candidates
        self.hasNextCandidate = hasNextCandidate
        self.hasPreviousPage = hasPreviousPage
        self.hasNextPage = hasNextPage
        self.isMaintenanceMode = isMaintenanceMode
        self.isASCII = isASCII
        self.isTraditional = isTraditional
        self.isPartialT9 = isPartialT9
    }

    public func candidateSelection(at index: Int) -> CandidateSelection? {
        guard candidates.indices.contains(index) else { return nil }
        return candidates[index].selection
    }
}

/// Commands describe user actions without exposing Android key codes or UIKit types.
public enum InputEngineCommand: Equatable, Sendable {
    case refresh
    /// The view sends the encoded key (including a T9 digit) as entered; decoding stays in the engine.
    case insert(String)
    case deleteBackward
    case nextCandidate
    case selectCandidate(CandidateSelection)
    case previousPage
    case nextPage
    case commitComposition
    case clearComposition
    case toggleASCII
    case toggleTraditional
    case toggleSymbols
    case space
    case newline
    case learnCandidate(CandidateLearningEvent)
}

public struct CandidateLearningEvent: Equatable, Sendable {
    public let decoderID: String
    public let input: String
    public let candidate: RememberedCandidate

    public init(decoderID: String, input: String, candidate: RememberedCandidate) {
        self.decoderID = decoderID
        self.input = input
        self.candidate = candidate
    }
}

public enum CandidateCommitResult: Equatable, Sendable {
    case complete(committedText: String, learning: CandidateLearningEvent)
    case accepted(committedText: String)
    case partial(update: InputEngineUpdate)
    case rejected
}

public struct InputEditorContext: Equatable, Sendable {
    public let textBeforeCursor: String
    public let textAfterCursor: String

    public init(
        textBeforeCursor: String = "",
        textAfterCursor: String = ""
    ) {
        self.textBeforeCursor = textBeforeCursor
        self.textAfterCursor = textAfterCursor
    }
}

public enum KeyboardKeyAction: Hashable, Sendable {
    case insert(String)
    case deleteBackward
    case nextCandidate
    case nextInputMode
    case toggleLanguage
    case toggleSymbols
    case space
    case newline
}

public struct KeyboardKey: Equatable, Identifiable, Sendable {
    public let title: String
    public let subtitle: String
    public let action: KeyboardKeyAction

    public var id: KeyboardKeyAction { action }

    public init(title: String, subtitle: String = "", action: KeyboardKeyAction) {
        self.title = title
        self.subtitle = subtitle
        self.action = action
    }
}

/// Initial Chinese nine-key surface. The engine receives the numeric code unchanged.
public enum NineKeyLayout {
    public static let rows: [[KeyboardKey]] = [
        [
            KeyboardKey(title: "1", subtitle: "，。?!", action: .insert("1")),
            KeyboardKey(title: "2", subtitle: "ABC", action: .insert("2")),
            KeyboardKey(title: "3", subtitle: "DEF", action: .insert("3")),
        ],
        [
            KeyboardKey(title: "4", subtitle: "GHI", action: .insert("4")),
            KeyboardKey(title: "5", subtitle: "JKL", action: .insert("5")),
            KeyboardKey(title: "6", subtitle: "MNO", action: .insert("6")),
        ],
        [
            KeyboardKey(title: "7", subtitle: "PQRS", action: .insert("7")),
            KeyboardKey(title: "8", subtitle: "TUV", action: .insert("8")),
            KeyboardKey(title: "9", subtitle: "WXYZ", action: .insert("9")),
        ],
        bottomRow(hasNextCandidate: false),
    ]

    public static func bottomRow(hasNextCandidate: Bool) -> [KeyboardKey] {
        [
            KeyboardKey(title: "?123", action: .toggleSymbols),
            KeyboardKey(title: "中/英", action: .toggleLanguage),
            KeyboardKey(title: "0", subtitle: hasNextCandidate ? "下一项" : "",
                        action: hasNextCandidate ? .nextCandidate : .insert("0")),
            KeyboardKey(title: "空格", action: .space),
            KeyboardKey(title: "⌫", action: .deleteBackward),
            KeyboardKey(title: "↵", action: .newline),
        ]
    }
}

public enum SymbolsKeyboardLayout {
    public static let rows: [[KeyboardKey]] = [
        ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"].map {
            KeyboardKey(title: $0, action: .insert($0))
        },
        ["@", "#", "$", "%", "&", "-", "+", "(", ")", "/"].map {
            KeyboardKey(title: $0, action: .insert($0))
        },
        ["*", "\"", "'", ":", ";", "!", "?", "，", "。"].map {
            KeyboardKey(title: $0, action: .insert($0))
        },
        NineKeyLayout.bottomRow(hasNextCandidate: false).map { key in
            key.action == .toggleSymbols ? KeyboardKey(title: "ABC", action: .toggleSymbols) : key
        },
    ]
}

/// Commit text is separate from composing text so the iOS adapter updates its text proxy once.
public struct InputEngineUpdate: Equatable, Sendable {
    public let composition: InputComposition
    public let committedText: String
    public let candidateLearningEvent: CandidateLearningEvent?
    /// Durable T9 dictionary order supplied by the native decoder. The first
    /// candidate is still owned by the immediate memory layer; this list only
    /// ranks the remaining candidates.
    public let durableCandidateOrder: [String]

    public init(
        composition: InputComposition,
        committedText: String = "",
        candidateLearningEvent: CandidateLearningEvent? = nil,
        durableCandidateOrder: [String] = []
    ) {
        self.composition = composition
        self.committedText = committedText
        self.candidateLearningEvent = candidateLearningEvent
        self.durableCandidateOrder = durableCandidateOrder
    }
}

/// Implementations serialize commands because Rime sessions and the T9 processor are stateful.
public protocol CayboardInputEngine: Sendable {
    func apply(_ command: InputEngineCommand, editorContext: InputEditorContext) async throws -> InputEngineUpdate
    func commit(_ candidate: CandidateSelection, editorContext: InputEditorContext) async throws -> CandidateCommitResult
}
