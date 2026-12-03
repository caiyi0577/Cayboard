import OSLog
import UIKit
import os

extension Logger {
    static let songyanSubsystem = "app.cayboard.ios"
    static let keyboardExtension = Logger(subsystem: songyanSubsystem, category: "KeyboardExtension")
    static let keyboardController = Logger(subsystem: songyanSubsystem, category: "KeyboardController")
    static let keyboardPadSession = Logger(subsystem: songyanSubsystem, category: "KeyboardPadSession")
    static let keyboardLifecycle = Logger(subsystem: songyanSubsystem, category: "KeyboardLifecycle")
    static let keyboardStall = Logger(subsystem: songyanSubsystem, category: "KeyboardStall")
    static let keyboardTiming = Logger(subsystem: songyanSubsystem, category: "KeyboardTiming")
    static let keyboardStorage = Logger(subsystem: songyanSubsystem, category: "KeyboardStorage")
    static let debugProbe = Logger(subsystem: songyanSubsystem, category: "DebugProbe")
    static let keyboardPreparation = Logger(subsystem: songyanSubsystem, category: "KeyboardPreparation")
    static let scriptAddon = Logger(subsystem: songyanSubsystem, category: "ScriptAddon")
    static let keyboardSave = Logger(subsystem: songyanSubsystem, category: "KeyboardSave")
}

public enum KeyboardLifecycleDiagnostics {
    public static func emit(_ event: String, _ fields: [String: String] = [:]) {}
    public static func measureAsync<T: Sendable>(_ name: String, operation: () async -> T) async -> T {
        await operation()
    }
}

public enum KeyboardReadDiagnostics {
    public static func emit(_ event: String, _ fields: [String: String] = [:]) {}
    public static func measureAsync<T: Sendable>(_ name: String, operation: () async -> T) async -> T {
        await operation()
    }
}

public enum KeyboardLiveObjects {
    public static let controllers = LiveObjectCounter()
    public static let inputViews = LiveObjectCounter()
    public static let panels = LiveObjectCounter()
}

public final class LiveObjectCounter: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    public var value: Int { count.withLock { $0 } }
    public func increment() { count.withLock { $0 += 1 } }
    public func decrement() { count.withLock { $0 -= 1 } }
}

public enum DebugProbe {
    public static let touchRoutingEnabled = false
    public static func touchRouting(point: CGPoint, hit: UIView?, nearKeys: [CGRect], routed: CGRect?) {}
    public static var currentRole: String { "keyboardExtension" }
    public static func engineOp(_ kind: String) -> @Sendable (Bool) -> Void { { _ in } }
    public static func refreshInterval() -> () -> Void { {} }
    public static func writeSnapshot(role: String, _ fields: [String: Any], force: Bool = false) {}
}
