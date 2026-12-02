import Foundation

/// Locates the offline bundle already prepared by Cayboard's host app. Keyboard
/// extensions may read these paths but must never unpack or deploy dictionaries.
public enum CayboardRuntimeResources {
    public struct Directories: Equatable, Sendable {
        public let shared: URL
        public let user: URL
        public let userID: String
        public let revision: String

        public init(shared: URL, user: URL, userID: String, revision: String) {
            self.shared = shared
            self.user = user
            self.userID = userID
            self.revision = revision
        }
    }

    public enum Failure: LocalizedError {
        case appGroupUnavailable
        case bundleNotPrepared
        case invalidInstallationID

        public var errorDescription: String? {
            switch self {
            case .appGroupUnavailable: "无法访问 Cayboard 共享数据，请在系统设置开启完全访问"
            case .bundleNotPrepared: "请先打开 Cayboard 并准备离线九键词库"
            case .invalidInstallationID: "Cayboard 离线安装信息无效"
            }
        }
    }

    public static func locate(groupID: String) throws -> Directories {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
        else { throw Failure.appGroupUnavailable }
        let engineRoot = container.appendingPathComponent("engine", isDirectory: true)
        let root = engineRoot.appendingPathComponent("resources", isDirectory: true)
        guard let revision = try? String(contentsOf: engineRoot.appendingPathComponent("active-bundle"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
              revision.count == 64, revision.allSatisfy({ $0.isHexDigit }),
              let userID = try? String(contentsOf: engineRoot.appendingPathComponent("installation.id"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !userID.isEmpty,
              userID.utf8.count < 512,
              userID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
            throw Failure.bundleNotPrepared
        }
        let shared = root.appendingPathComponent(revision, isDirectory: true)
            .appendingPathComponent("shared", isDirectory: true)
        let user = engineRoot.appendingPathComponent("user", isDirectory: true)
        guard FileManager.default.fileExists(atPath: shared.appendingPathComponent("t9_pinyin.schema.yaml").path),
              FileManager.default.fileExists(atPath: user.appendingPathComponent("builds", isDirectory: true)
                .appendingPathComponent(revision, isDirectory: true)
                .appendingPathComponent("t9_pinyin.prism.bin").path) else { throw Failure.bundleNotPrepared }
        return Directories(shared: shared, user: user, userID: userID, revision: revision)
    }
}
