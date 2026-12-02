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
    public let t9PinyinOptions: [String]
    public let t9LeftPanelIdle: Bool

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
        isPartialT9: Bool = false,
        t9PinyinOptions: [String] = [],
        t9LeftPanelIdle: Bool = true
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
        self.t9PinyinOptions = t9PinyinOptions
        self.t9LeftPanelIdle = t9LeftPanelIdle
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
    case setPageSize(Int)
    case toggleSymbols
    case setTraditional(Bool)
    case setPunctuationCandidateCommit(Bool)
    case setPhysicalSuggestions(Bool)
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
    case toggleNumbers
    case clearComposition
    case space
    case newline
}

/// Settings shared by the host app and keyboard extension through their App Group.
public enum CayboardKeyboardSettings {
    public static let appGroupIdentifier = "group.com.cayboard.shared"
    public static let settingsChangedNotification = "com.cayboard.settings.changed"
    public static let immediateMemoryKey = "cayboard.ios.immediateMemory"
    public static let durableLearningKey = "cayboard.ios.durableLearning"
    public static let hardwareAssociationDisabledKey = "cayboard.ios.physicalAssociationDisabled"
    public static let traditionalKey = "cayboard.ios.traditional"
    public static let keyboardHeightKey = "cayboard.ios.keyboardHeight"
    public static let keyboardLayoutKey = "cayboard.ios.keyboardLayout"
    public static let englishLayoutKey = "cayboard.ios.englishLayout"
    public static let numberRowKey = "cayboard.ios.numberRow"
    public static let physicalSuggestionsKey = "cayboard.ios.physicalSuggestions"
    public static let punctuationCommitsCandidateKey = "cayboard.ios.punctuationCommitsCandidate"
    public static let physicalAssociationDisabledKey = "disable_hardware_association"
    public static let isASCIIKey = "cayboard.ios.isASCII"
    public static let emojiStyleKey = "cayboard.ios.emojiStyle"
    public static let sideSymbolsT9Key = "side_symbols_t9"
    public static let sideSymbolsNumberKey = "side_symbols_number"
    public static let recentSymbolsKey = "recentSymbols"
    public static let recentEmojisKey = "cayboard.ios.recentEmojis"
    public static let t9SideSymbolsDefault = ["，", "。", "？", "！", "…", "～", "、", "：", "“", "”", "；", "（", "）"]
    public static let defaultToolbarButtonsKey = "cayboard.ios.toolbarButtons"
    public static let defaultToolbarButtons = ["emoji", "clipboard", "translate", "voice"]
    public static let candidateCommentsKey = "cayboard.ios.candidateComments"
    public static let candidatePageSizeKey = "cayboard.ios.candidatePageSize"
    public static let candidateTextSizeKey = "cayboard.ios.candidateTextSize"
    public static let wideCandidateSpacingKey = "wide_candidate_spacing"
    public static let smartPredictionEnabledKey = "cayboard.ios.smartPredictionEnabled"
    public static let punctuationFullWidthKey = "cayboard.ios.punctuationFullWidth"
    public static let punctuationCommitsCandidateKey = "cayboard.ios.punctuationCommitsCandidate"
    public static let settingsURLKey = "cayboard.ios.settingsURL"
    public static let candidateDictionaryDatabase = "user_t9.db"
    public static let candidateDictionaryWal = "user_t9.db-wal"
    public static let candidateDictionaryShm = "user_t9.db-shm"
    public static let candidateDictionaryMigrationKey = "cayboard.ios.candidateDictionaryMigrated"
    public static let appGroupIDKey = "cayboard.ios.appGroupID"
}

public struct KeyboardSymbolCategory: Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let symbols: [String]
    public init(id: String, name: String, symbols: [String]) {
        self.id = id
        self.name = name
        self.symbols = symbols
    }
}

/// The canonical Android symbol catalog is exported into the keyboard bundle by scripts/sync-ios-symbol-catalog.py.
public enum CayboardSymbolCatalog {
    public static func load(from text: String) -> [KeyboardSymbolCategory] {
        var order: [String] = []
        var names: [String: String] = [:]
        var symbols: [String: [String]] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let columns = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard columns.count == 3 else { continue }
            let id = String(columns[0])
            if symbols[id] == nil { order.append(id); symbols[id] = [] }
            names[id] = String(columns[1])
            symbols[id, default: []].append(String(columns[2]))
        }
        return order.compactMap { id in
            guard let name = names[id], let values = symbols[id] else { return nil }
            return KeyboardSymbolCategory(id: id, name: name, symbols: values)
        }
    }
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
            KeyboardKey(title: "1", subtitle: "分词", action: .insert("1")),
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
        [
            KeyboardKey(title: "中/英", action: .toggleLanguage),
            KeyboardKey(title: "空格", action: .space),
            KeyboardKey(title: "123", action: .toggleNumbers),
        ],
    ]

    public static func bottomRow(hasNextCandidate: Bool) -> [KeyboardKey] {
        [
            KeyboardKey(title: "中/英", action: .toggleLanguage),
            KeyboardKey(title: "空格", action: .space),
            KeyboardKey(title: "123", action: .toggleNumbers),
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
        [
            KeyboardKey(title: "ABC", action: .toggleSymbols),
            KeyboardKey(title: "空格", action: .space),
            KeyboardKey(title: "⌫", action: .deleteBackward),
            KeyboardKey(title: "↵", action: .newline),
        ],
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
    func selectT9Pinyin(at index: Int, revision: UInt64) async throws -> InputEngineUpdate
    func setTraditional(enabled: Bool) async throws -> InputEngineUpdate
    func setASCII(enabled: Bool) async throws -> InputEngineUpdate
    func selectSchema(_ schemaID: String) async throws -> InputEngineUpdate
}
