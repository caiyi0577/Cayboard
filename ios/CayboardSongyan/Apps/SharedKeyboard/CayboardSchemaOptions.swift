import CayboardInputCore
import KeyboardCore

/// The Cayboard native bridge owns its schema options and currently exposes no
/// schema-defined UI switches. Keep the Songyan view contract while returning
/// no fabricated options for this engine.
enum SchemaOptionCapabilities {
    struct MenuEntry: Equatable {
        let name: String
        let title: String
        let subtitle: String?
    }

    static func menuEntries(_ options: [EngineOptionState]) -> [MenuEntry] { [] }
}

enum ScriptStateLabels {
    static func label(for state: BuiltinScriptState) -> String {
        switch state {
        case .simplified: "简体"
        case .traditional: "繁體"
        case .taiwan: "臺灣"
        case .hongKong: "香港"
        }
    }
}
