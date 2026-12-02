import Foundation
import OSLog
import os
import UIKit
import CayboardInputCore
import KeyboardCore
import LayoutKit
import AppearanceKit
import CandidateKit
import SkinKit
import QuickContentKit
import OSLog

/// Small App Group boundary shared by Songyan's keyboard UI and Cayboard's host app.
/// It deliberately owns preferences and keyboard presentation data only; the engine and
/// all deployed dictionaries remain Cayboard's native runtime.
public enum KeyboardRecipeStore {
    public static let groupID = CayboardKeyboardSettings.appGroupIdentifier
    private static let writeAccess = OSAllocatedUnfairLock(initialState: false)
    public static var canWriteSharedContainer: Bool {
        get { writeAccess.withLock { $0 } }
        set { writeAccess.withLock { $0 = newValue } }
    }
    public static func sharedDefaults() -> UserDefaults? { UserDefaults(suiteName: groupID) }
    public static func sharedContainerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }
    public static func readRoot() throws -> URL {
        guard let url = sharedContainerURL() else { throw SharedContainerError.unavailable }
        return url
    }
    public static func root() throws -> URL { try readRoot() }
    public static func probedStoreDirectory(sharedName: String, localName: String, label: String) -> (url: URL, isShared: Bool) {
        if let root = sharedContainerURL() {
            return (root.appendingPathComponent(sharedName, isDirectory: true), true)
        }
        return (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(localName, isDirectory: true), false)
    }
    public static func recordNeedsInputModeSwitchKey(_ needed: Bool) {
        sharedDefaults()?.set(needed, forKey: "keyboard.needsInputModeSwitchKey")
    }
    public static func promotePrivateChoices() {}

    public enum StoreError: LocalizedError {
        case unavailable
        public var errorDescription: String? { "无法访问 Cayboard 共享数据" }
    }

    public enum ResourceKind: Sendable { case userDictionary, userScheme }
}

public enum SharedPreferences {
    private static let session = OSAllocatedUnfairLock<[String: Any]>(uncheckedState: [:])
    public static func object(forKey key: String, in store: UserDefaults) -> Any? {
        session.withLockUnchecked { $0[key] } ?? store.object(forKey: key)
    }
    public static func set(_ value: Any, forKey key: String, in store: UserDefaults) {
        session.withLockUnchecked { $0[key] = nil }
        store.set(value, forKey: key)
    }
    public static func remove(forKey key: String, in store: UserDefaults) {
        session.withLockUnchecked { $0[key] = nil }
        store.removeObject(forKey: key)
    }
}

public enum SharedContainerError: Error { case unavailable }

public enum UserDefaultsAppSettings {
    public static let selectedLayoutKey = "keyboard.selectedLayout.v1"
}

public enum KeyboardResourceReadQueue {
    private static let queue = DispatchQueue(label: "com.cayboard.keyboard.resource-read", qos: .utility)
    public static func async<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try body()) }
                catch { continuation.resume(throwing: error) }
            }
        }
    }
}

public enum KeyboardSystemRequirements {
    public static func requiresKeyboardSwitchEntry() -> Bool {
        KeyboardRecipeStore.sharedDefaults()?.bool(forKey: "keyboard.needsInputModeSwitchKey") ?? true
    }
    public static func recordNeedsInputModeSwitchKey(_ needed: Bool) {
        KeyboardRecipeStore.recordNeedsInputModeSwitchKey(needed)
    }
}

public enum KeyboardPresenceStamp {
    public static func recordFullAccessSeen() {}
}

extension Logger {
    static let keyboardExtension = Logger(subsystem: "com.cayboard.ios", category: "KeyboardExtension")
    static let keyboardController = Logger(subsystem: "com.cayboard.ios", category: "KeyboardController")
    static let keyboardPadSession = Logger(subsystem: "com.cayboard.ios", category: "KeyboardPadSession")
    static let keyboardLifecycle = Logger(subsystem: "com.cayboard.ios", category: "KeyboardLifecycle")
    static let keyboardStall = Logger(subsystem: "com.cayboard.ios", category: "KeyboardStall")
    static let keyboardTiming = Logger(subsystem: "com.cayboard.ios", category: "KeyboardTiming")
    static let keyboardStorage = Logger(subsystem: "com.cayboard.ios", category: "KeyboardStorage")
    static let debugProbe = Logger(subsystem: "com.cayboard.ios", category: "DebugProbe")
}

public enum KeyboardStallReport {
    @MainActor public static func appeared() {}
    @MainActor public static func begin(_ kind: String) -> () -> Void { {} }
}

public enum CayboardIOSLayoutSettings {
    private static var defaults: UserDefaults { UserDefaults(suiteName: CayboardKeyboardSettings.appGroupIdentifier) ?? .standard }

    public static func currentLayout() -> KeyboardLayoutKind {
        defaults.string(forKey: CayboardKeyboardSettings.keyboardLayoutKey) == "qwerty" ? .qwerty26 : .phone9
    }

    public static func registry() -> LayoutRegistry {
        (try? LayoutRegistry()) ?? (try! LayoutRegistry(layouts: BuiltinLayouts.all))
    }

    public static func selectedLayoutID() -> String {
        defaults.string(forKey: "keyboard.selectedLayoutDefinitionID") ?? "phone9"
    }

    public static func saveSelectedLayout(_ id: String) {
        defaults.set(id, forKey: "keyboard.selectedLayoutDefinitionID")
    }

    public static func keyboardChanged(_ change: KeyboardSelectionChange) {
        defaults.set(change.layout == .qwerty26 ? "qwerty" : "t9", forKey: CayboardKeyboardSettings.keyboardLayoutKey)
        KeyboardPadSession.persistLayout(change.layout)
    }
}

public enum HostAppLink {
    public static let settingsURL = URL(string: "cayboard://settings")
    @MainActor public static func open(
        _ url: URL, from responder: UIResponder?, completion: @escaping @MainActor (Bool) -> Void
    ) {
        var next = responder
        while let current = next {
            if let application = current as? UIApplication {
                application.open(url, options: [:]) { accepted in
                    Task { @MainActor in completion(accepted) }
                }
                return
            }
            next = current.next
        }
        completion(false)
    }
}

public final class EngineOwnershipCoordinator {
    @MainActor public static let shared = EngineOwnershipCoordinator()
    @MainActor private var stops: [UUID: () async -> Void] = [:]

    @MainActor
    public func claim(_ id: UUID, start: @escaping () async -> Void, stop: @escaping () async -> Void) {
        let previous = stops[id]
        stops[id] = stop
        Task {
            await previous?()
            await start()
        }
    }

    @MainActor
    public func release(_ id: UUID) {
        guard let stop = stops.removeValue(forKey: id) else { return }
        Task { await stop() }
    }
}

public enum ProductionInputAvailability {
    public static let fallbackInputMethodName = "中文九键"
    public static let runtimeUnconfiguredSchemeName = "Cayboard"
}
