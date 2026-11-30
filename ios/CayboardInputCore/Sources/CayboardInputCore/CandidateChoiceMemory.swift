import Foundation

public struct RememberedCandidate: Codable, Equatable, Sendable {
    public let text: String
    public let comment: String

    public init(text: String, comment: String = "") {
        self.text = text
        self.comment = comment
    }
}

/// Persists the last accepted choice for each decoder and raw input code.
/// Pass a file URL inside the keyboard's App Group container on iOS.
public actor CandidateChoiceMemory {
    private struct Snapshot: Codable {
        var version = 1
        var choices: [String: RememberedCandidate] = [:]
    }

    private let fileURL: URL?
    private var snapshot: Snapshot

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(Snapshot.self, from: data),
           decoded.version == 1 {
            snapshot = decoded
        } else {
            snapshot = Snapshot()
        }
    }

    public func previous(decoderID: String, input: String) -> RememberedCandidate? {
        guard !decoderID.isEmpty, !input.isEmpty else { return nil }
        return snapshot.choices[key(decoderID: decoderID, input: input)]
    }

    public func order(
        _ candidates: [InputCandidate],
        decoderID: String,
        input: String,
        durableOrder: [String],
        enabled: Bool,
        firstCandidateIsImmediateMemory: Bool = true,
        durableOrderEnabled: Bool = true,
        revision: UInt64 = 0
    ) -> [InputCandidate] {
        guard !decoderID.isEmpty, !input.isEmpty else { return candidates }
        let remembered = snapshot.choices[key(decoderID: decoderID, input: input)]
        let immediateFirst = enabled && firstCandidateIsImmediateMemory
        let previous = immediateFirst ? remembered : (candidates.first.map {
            RememberedCandidate(text: $0.text, comment: $0.comment)
        })
        return CandidateOrdering.order(
            candidates,
            previous: previous,
            durableOrder: durableOrderEnabled ? durableOrder : [],
            firstCandidateIsImmediateMemory: immediateFirst,
            revision: revision
        )
    }

    public func arrange(
        _ candidates: [InputCandidate],
        decoderID: String,
        input: String,
        enabled: Bool
    ) -> [InputCandidate] {
        guard enabled, !decoderID.isEmpty, !input.isEmpty else { return candidates }
        let remembered = snapshot.choices[key(decoderID: decoderID, input: input)]
        return CandidateOrdering.order(
            candidates,
            previous: remembered,
            durableOrder: [],
            firstCandidateIsImmediateMemory: true,
            revision: 0
        )
    }

    @discardableResult
    public func remember(
        decoderID: String,
        input: String,
        candidate: RememberedCandidate
    ) -> Bool {
        guard !decoderID.isEmpty, !input.isEmpty, !candidate.text.isEmpty else { return false }
        snapshot.choices[key(decoderID: decoderID, input: input)] = candidate
        return persist()
    }

    @discardableResult
    public func learn(_ event: CandidateLearningEvent) -> Bool {
        remember(decoderID: event.decoderID, input: event.input, candidate: event.candidate)
    }

    private func key(decoderID: String, input: String) -> String {
        "last-choice/\(decoderID.utf16.count):\(decoderID)\(input)"
    }

    private func persist() -> Bool {
        guard let fileURL else { return false }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

/// Keeps the immediate-memory choice first and applies durable dictionary order to the tail.
public enum CandidateOrdering {
    public static func order(
        _ candidates: [InputCandidate],
        previous: RememberedCandidate?,
        durableOrder: [String],
        firstCandidateIsImmediateMemory: Bool = true,
        revision: UInt64 = 0
    ) -> [InputCandidate] {
        guard previous != nil || !durableOrder.isEmpty else { return candidates }

        let first: InputCandidate?
        if firstCandidateIsImmediateMemory, let previous {
            first = candidates.first { $0.text == previous.text && $0.comment == previous.comment }
                ?? InputCandidate(
                    selection: .remembered(revision: revision, text: previous.text, comment: previous.comment),
                    text: previous.text,
                    comment: previous.comment
                )
        } else {
            first = candidates.first
        }
        guard let first else { return candidates }

        let remaining = candidates.filter { $0.text != first.text || $0.comment != first.comment }
        let tailOrder = durableOrder.filter { $0 != first.text }
        let ranks = Dictionary(
            tailOrder.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { min($0, $1) }
        )
        let orderedTail = remaining.enumerated().sorted { lhs, rhs in
            let leftRank = ranks[lhs.element.text] ?? Int.max
            let rightRank = ranks[rhs.element.text] ?? Int.max
            return leftRank == rightRank ? lhs.offset < rhs.offset : leftRank < rightRank
        }.map(\.element)
        return [first] + orderedTail
    }
}
