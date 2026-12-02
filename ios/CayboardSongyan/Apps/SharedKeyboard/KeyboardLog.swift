import OSLog
import UIKit
import os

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
