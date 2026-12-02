import CryptoKit
import CayboardInputCore
import CayboardNativeBridge
import Foundation

public enum OfflineResourceInstallerError: Error, LocalizedError {
    case appGroupUnavailable
    case bundledArchiveMissing
    case invalidArchive(String)
    case invalidManifest
    case checksumMismatch(String)

    public var errorDescription: String? {
        switch self {
        case .appGroupUnavailable: return "Cayboard App Group is unavailable"
        case .bundledArchiveMissing: return "Offline nine-key resources are missing from the app"
        case let .invalidArchive(message): return "Invalid offline resource archive: \(message)"
        case .invalidManifest: return "Offline resource manifest is invalid"
        case let .checksumMismatch(path): return "Offline resource checksum mismatch: \(path)"
        }
    }
}

public struct OfflineResourceInstaller {
    public static let appGroupIdentifier = CayboardKeyboardSettings.appGroupIdentifier

    private typealias FileDigest = (digest: String, size: UInt64)

    public init() {}

    /// Exact paths consumed by both the host deployer and the keyboard extension.
    /// These are resolved only after the user has explicitly prepared the offline
    /// dictionary bundle in the host app.
    public func cayboardRuntimeDirectories() throws -> (shared: URL, user: URL, userID: String) {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier
        ) else { throw OfflineResourceInstallerError.appGroupUnavailable }
        let root = container.appendingPathComponent("engine", isDirectory: true)
        guard let revision = try? String(
            contentsOf: root.appendingPathComponent("active-bundle"), encoding: .utf8
        ).trimmingCharacters(in: .whitespacesAndNewlines), !revision.isEmpty,
        isPrepared() else {
            throw OfflineResourceInstallerError.invalidManifest
        }
        let shared = root.appendingPathComponent("resources", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true)
            .appendingPathComponent("shared", isDirectory: true)
        let user = root.appendingPathComponent("user", isDirectory: true)
        return (shared, user, try NativeCayboardInstallation.userID(in: root))
    }

    public static func bundleSizeDescription(bundle: Bundle = .main) -> String {
        guard let archive = bundle.url(forResource: "CayboardNineKeyResources", withExtension: "zip"),
              let size = try? archive.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            return "离线九键拼音词库与 OpenCC 转换数据"
        }
        return String(format: "离线九键拼音词库 · %.0f MiB", Double(size) / 1_048_576)
    }

    /// Checks the published installation without re-hashing the 767 MiB resource
    /// package on every app launch. The bundle is fully verified while installing.
    public func isPrepared(bundle: Bundle = .main) -> Bool {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier
        ),
        let bundledRevisionURL = bundle.url(forResource: "bundle", withExtension: "revision"),
        let bundledRevision = try? String(contentsOf: bundledRevisionURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
        !bundledRevision.isEmpty else { return false }

        let engineRoot = container.appendingPathComponent("engine", isDirectory: true)
        let resourcesRoot = engineRoot.appendingPathComponent("resources", isDirectory: true)
        let userDirectory = engineRoot.appendingPathComponent("user", isDirectory: true)
        guard let activeRevision = try? String(
            contentsOf: engineRoot.appendingPathComponent("active-bundle"), encoding: .utf8
        ).trimmingCharacters(in: .whitespacesAndNewlines),
        activeRevision == bundledRevision,
        (try? NativeCayboardInstallation.userID(in: engineRoot)) != nil,
        validateInstalledBundle(resourcesRoot.appendingPathComponent(activeRevision, isDirectory: true),
                                revision: activeRevision, verifyFileContents: false),
        validatedBuild(userDirectory, revision: activeRevision) != nil else { return false }
        return true
    }

    /// Installs into a versioned directory and publishes the active version only
    /// after extraction, manifest verification, and Rime deployment all succeed.
    public func installAndPrepare(bundle: Bundle = .main) throws {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier
        ) else { throw OfflineResourceInstallerError.appGroupUnavailable }
        guard let archive = bundle.url(forResource: "CayboardNineKeyResources", withExtension: "zip") else {
            throw OfflineResourceInstallerError.bundledArchiveMissing
        }

        let engineRoot = container.appendingPathComponent("engine", isDirectory: true)
        let resourcesRoot = engineRoot.appendingPathComponent("resources", isDirectory: true)
        let userDirectory = engineRoot.appendingPathComponent("user", isDirectory: true)
        let installedIDURL = engineRoot.appendingPathComponent("installation.id")
        let installedID = try? String(contentsOf: installedIDURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try FileManager.default.createDirectory(at: resourcesRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)

        guard let bundledRevisionURL = bundle.url(forResource: "bundle", withExtension: "revision"),
              let bundledRevision = try? String(contentsOf: bundledRevisionURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !bundledRevision.isEmpty else {
            throw OfflineResourceInstallerError.invalidManifest
        }
        if isPrepared(bundle: bundle), installedID?.isEmpty == false {
            return
        }

        let staging = resourcesRoot.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            let extracted = try extractStoredZip(archive, to: staging)
            let manifestURL = staging.appendingPathComponent("bundle.manifest")
            let revisionURL = staging.appendingPathComponent("bundle.revision")
            let manifest = try Data(contentsOf: manifestURL)
            let revision = SHA256.hash(data: manifest).map { String(format: "%02x", $0) }.joined()
            let declaredRevision = try String(contentsOf: revisionURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard revision == declaredRevision, revision == bundledRevision else {
                throw OfflineResourceInstallerError.invalidManifest
            }
            try verify(manifest: manifest, extracted: extracted)

            let destination = resourcesRoot.appendingPathComponent(revision, isDirectory: true)
            var movedIntoDestination = false
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: staging)
            } else {
                try FileManager.default.moveItem(at: staging, to: destination)
                movedIntoDestination = true
            }
            let buildDirectory = userDirectory.appendingPathComponent("builds", isDirectory: true)
                .appendingPathComponent(revision, isDirectory: true)
            try FileManager.default.createDirectory(at: buildDirectory.deletingLastPathComponent(),
                                                   withIntermediateDirectories: true)
            let hadPreviousBuild = FileManager.default.fileExists(atPath: buildDirectory.path)
            let proposedID = installedID.flatMap { $0.isEmpty ? nil : $0 } ?? "cayboard-ios"
            do {
                try NativeCayboardInputEngine.prepareRuntime(
                    userDataDirectory: userDirectory,
                    sharedDataDirectory: destination.appendingPathComponent("shared", isDirectory: true),
                    userID: proposedID
                )
                guard validatedBuild(userDirectory, revision: revision) != nil else {
                    throw OfflineResourceInstallerError.invalidArchive("Rime did not produce a valid dictionary build")
                }
            } catch {
                if !hadPreviousBuild { try? FileManager.default.removeItem(at: buildDirectory) }
                if movedIntoDestination { try? FileManager.default.removeItem(at: destination) }
                throw error
            }
            let actualID = try NativeCayboardInstallation.userID(in: engineRoot)
            try Data((actualID + "\n").utf8).write(to: installedIDURL, options: .atomic)
            let pointer = engineRoot.appendingPathComponent("active-bundle")
            try Data((revision + "\n").utf8).write(to: pointer, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private func validatedBuild(_ userDirectory: URL, revision: String) -> URL? {
        let build = userDirectory.appendingPathComponent("builds", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true)
        let required = ["t9_pinyin.prism.bin", "cayboard_pinyin.prism.bin", "cayboard_pinyin.table.bin",
                       "cayboard_t9_english.prism.bin", "cayboard_t9_english.table.bin", "t9_pinyin.schema.yaml",
                       "cayboard_t9_english.schema.yaml"]
        guard required.allSatisfy({ FileManager.default.fileExists(atPath: build.appendingPathComponent($0).path) })
        else { return nil }
        return build
    }

    private func validateInstalledBundle(_ directory: URL, revision: String,
                                         verifyFileContents: Bool = true) -> Bool {
        guard let manifest = try? Data(contentsOf: directory.appendingPathComponent("bundle.manifest")),
              let declared = try? String(contentsOf: directory.appendingPathComponent("bundle.revision"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
              declared == revision,
              SHA256.hash(data: manifest).map({ String(format: "%02x", $0) }).joined() == revision,
              let text = String(data: manifest, encoding: .utf8) else { return false }
        var entries: [String: (digest: String, size: Int)] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, fields[0].count == 64, let size = Int(fields[1]), size >= 0,
                  validRelativePath(String(fields[2])), entries[String(fields[2])] == nil else { return false }
            entries[String(fields[2])] = (String(fields[0]), size)
        }
        for (path, entry) in entries {
            let fileURL = directory.appendingPathComponent(path)
            if !verifyFileContents {
                guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true, values.fileSize == entry.size else { return false }
                continue
            }
            guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return false }
            var hasher = SHA256()
            var size = 0
            do {
                while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                    size += chunk.count
                    hasher.update(data: chunk)
                }
                try handle.close()
            } catch {
                try? handle.close()
                return false
            }
            guard size == entry.size,
                  hasher.finalize().map({ String(format: "%02x", $0) }).joined() == entry.digest else {
                return false
            }
        }
        return !entries.isEmpty
    }

    private func verify(manifest: Data, extracted: [String: FileDigest]) throws {
        guard let text = String(data: manifest, encoding: .utf8) else {
            throw OfflineResourceInstallerError.invalidManifest
        }
        var declared: [String: FileDigest] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3,
                  fields[0].count == 64,
                  let size = UInt64(fields[1]),
                  declared[String(fields[2])] == nil else {
                throw OfflineResourceInstallerError.invalidManifest
            }
            declared[String(fields[2])] = (String(fields[0]), size)
        }
        guard declared.count == extracted.count else {
            throw OfflineResourceInstallerError.invalidManifest
        }
        for (path, actual) in extracted {
            guard let expected = declared[path],
                  expected.digest == actual.digest, expected.size == actual.size else {
                throw OfflineResourceInstallerError.checksumMismatch(path)
            }
        }
    }

    /// The build task deliberately emits ZIP entries with method STORED. This
    /// small reader streams them to disk and rejects paths and compression modes
    /// that could escape the App Group or inflate unexpectedly.
    private func extractStoredZip(_ archive: URL, to destination: URL) throws -> [String: FileDigest] {
        let handle = try FileHandle(forReadingFrom: archive)
        defer { try? handle.close() }
        var extracted: [String: FileDigest] = [:]
        var localFiles: [String: (size: UInt64, crc: UInt32, offset: UInt64)] = [:]
        var entryCount = 0
        var centralDirectorySignature: UInt32?
        var totalBytes: UInt64 = 0

        while let signature = try readUInt32(handle) {
            if signature == 0x02014b50 {
                centralDirectorySignature = signature
                break
            }
            guard signature == 0x04034b50 else {
                throw OfflineResourceInstallerError.invalidArchive("unexpected ZIP header")
            }
            _ = try readUInt16(handle) // version needed
            let flags = try required(readUInt16(handle))
            let method = try required(readUInt16(handle))
            _ = try readUInt16(handle) // modified time
            _ = try readUInt16(handle) // modified date
            let crc = try required(readUInt32(handle))
            let compressedSize = UInt64(try required(readUInt32(handle)))
            let uncompressedSize = UInt64(try required(readUInt32(handle)))
            let nameLength = Int(try required(readUInt16(handle)))
            let extraLength = Int(try required(readUInt16(handle)))
            guard method == 0, flags & 0x0009 == 0, compressedSize == uncompressedSize,
                  nameLength > 0, uncompressedSize <= 1_073_741_824 else {
                throw OfflineResourceInstallerError.invalidArchive("unsupported ZIP entry")
            }
            guard let nameData = try handle.read(upToCount: nameLength), nameData.count == nameLength,
                  let path = String(data: nameData, encoding: .utf8), validRelativePath(path),
                  localFiles[path] == nil, entryCount < 2048 else {
                throw OfflineResourceInstallerError.invalidArchive("unsafe or duplicate path")
            }
            entryCount += 1
            let localOffset = handle.offsetInFile - UInt64(30 + nameLength)
            if extraLength > 0 { try skip(extraLength, handle) }
            totalBytes += uncompressedSize
            guard totalBytes <= 1_073_741_824 else {
                throw OfflineResourceInstallerError.invalidArchive("archive exceeds size limit")
            }

            let output = destination.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: output.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            FileManager.default.createFile(atPath: output.path, contents: nil)
            let writer = try FileHandle(forWritingTo: output)
            var hasher = SHA256()
            var remaining = uncompressedSize
            do {
                while remaining > 0 {
                    let count = Int(min(remaining, 65_536))
                    guard let chunk = try handle.read(upToCount: count), chunk.count == count else {
                        throw OfflineResourceInstallerError.invalidArchive("truncated ZIP entry")
                    }
                    try writer.write(contentsOf: chunk)
                    hasher.update(data: chunk)
                    remaining -= UInt64(count)
                }
                try writer.close()
            } catch {
                try? writer.close()
                throw error
            }
            if path != "bundle.manifest" && path != "bundle.revision" {
                extracted[path] = (
                    hasher.finalize().map { String(format: "%02x", $0) }.joined(),
                    uncompressedSize
                )
            }
            localFiles[path] = (uncompressedSize, crc, localOffset)
        }
        guard var signature = centralDirectorySignature else {
            throw OfflineResourceInstallerError.invalidArchive("missing ZIP central directory")
        }
        var centralFiles = Set<String>()
        while signature == 0x02014b50 {
            _ = try required(readUInt16(handle)) // version made by
            _ = try required(readUInt16(handle)) // version needed
            let flags = try required(readUInt16(handle))
            let method = try required(readUInt16(handle))
            _ = try required(readUInt16(handle)) // modified time
            _ = try required(readUInt16(handle)) // modified date
            let crc = try required(readUInt32(handle))
            let compressedSize = UInt64(try required(readUInt32(handle)))
            let uncompressedSize = UInt64(try required(readUInt32(handle)))
            let nameLength = Int(try required(readUInt16(handle)))
            let extraLength = Int(try required(readUInt16(handle)))
            let commentLength = Int(try required(readUInt16(handle)))
            let diskNumber = try required(readUInt16(handle))
            _ = try required(readUInt16(handle)) // internal attributes
            _ = try required(readUInt32(handle)) // external attributes
            let localOffset = UInt64(try required(readUInt32(handle)))
            guard flags & 0x0009 == 0, method == 0, compressedSize == uncompressedSize,
                  diskNumber == 0, nameLength > 0,
                  let nameData = try handle.read(upToCount: nameLength), nameData.count == nameLength,
                  let path = String(data: nameData, encoding: .utf8), validRelativePath(path),
                  centralFiles.insert(path).inserted,
                  let local = localFiles[path], local.size == uncompressedSize,
                  local.crc == crc, local.offset == localOffset else {
                throw OfflineResourceInstallerError.invalidArchive("central directory entry mismatch")
            }
            if extraLength + commentLength > 0 { try skip(extraLength + commentLength, handle) }
            signature = try required(readUInt32(handle))
        }
        guard signature == 0x06054b50 else {
            throw OfflineResourceInstallerError.invalidArchive("missing ZIP end record")
        }
        let diskNumber = try required(readUInt16(handle))
        let centralDisk = try required(readUInt16(handle))
        let entriesOnDisk = try required(readUInt16(handle))
        let totalEntries = try required(readUInt16(handle))
        _ = try required(readUInt32(handle)) // central directory size
        _ = try required(readUInt32(handle)) // central directory offset
        let commentLength = Int(try required(readUInt16(handle)))
        if commentLength > 0 { try skip(commentLength, handle) }
        let endOffset = try handle.seekToEnd()
        guard diskNumber == 0, centralDisk == 0,
              entriesOnDisk == totalEntries,
              Int(totalEntries) == centralFiles.count,
              centralFiles == Set(localFiles.keys),
              handle.offsetInFile == endOffset else {
            throw OfflineResourceInstallerError.invalidArchive("invalid ZIP end record")
        }
        return extracted
    }

    private func validRelativePath(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") &&
            path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && $0 != "." && $0 != ".."
            }
    }

    private func readUInt16(_ handle: FileHandle) throws -> UInt16? {
        guard let data = try handle.read(upToCount: 2) else { return nil }
        guard data.count == 2 else { throw OfflineResourceInstallerError.invalidArchive("truncated header") }
        return UInt16(data[0]) | (UInt16(data[1]) << 8)
    }

    private func readUInt32(_ handle: FileHandle) throws -> UInt32? {
        guard let data = try handle.read(upToCount: 4) else { return nil }
        guard data.count == 4 else { throw OfflineResourceInstallerError.invalidArchive("truncated header") }
        return UInt32(data[0]) | (UInt32(data[1]) << 8) | (UInt32(data[2]) << 16) | (UInt32(data[3]) << 24)
    }

    private func required<T>(_ value: T?) throws -> T {
        guard let value else { throw OfflineResourceInstallerError.invalidArchive("truncated header") }
        return value
    }

    private func skip(_ count: Int, _ handle: FileHandle) throws {
        try handle.seek(toOffset: handle.offsetInFile + UInt64(count))
    }
}
