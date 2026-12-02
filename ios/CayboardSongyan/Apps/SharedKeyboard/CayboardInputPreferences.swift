import CandidateKit
import CayboardInputCore
import Foundation

public enum KeyboardHeightPreferences {
    public static let presetKey = "keyboard.heightPreset.v1"
    private static var defaults: UserDefaults { UserDefaults(suiteName: CayboardKeyboardSettings.appGroupIdentifier) ?? .standard }

    public static var current: KeyboardHeightPreset {
        let percent = defaults.object(forKey: CayboardKeyboardSettings.keyboardHeightKey) as? Double ?? 32
        let preset: KeyboardHeightPreset = percent < 31 ? .compact : (percent > 34 ? .comfortable : .standard)
        defaults.set(preset.rawValue, forKey: presetKey)
        return preset
    }
}

public enum CandidateTextSizePreferences {
    public static var current: CandidateTextSize {
        let defaults = UserDefaults(suiteName: CayboardKeyboardSettings.appGroupIdentifier) ?? .standard
        let size = defaults.object(forKey: CayboardKeyboardSettings.candidateTextSizeKey) as? Int ?? 19
        switch size {
        case ..<17: .small
        case 17...20: .standard
        case 21: .large
        default: .extraLarge
        }
    }

    public static func refresh() {}
}

public enum CandidateCommentPreferences {
    public static var current: Bool {
        let defaults = UserDefaults(suiteName: CayboardKeyboardSettings.appGroupIdentifier) ?? .standard
        return defaults.object(forKey: CayboardKeyboardSettings.candidateCommentsKey) as? Bool ?? true
    }

    public static func refresh() {}
}

public enum CollapsedCandidateCommentPreferences {
    public static var current: Bool { CandidateCommentPreferences.current }
    public static func refresh() {}
}

public enum KeyGapScalingPreferences {
    public static var current: Bool { true }
    public static func refresh() {}
}
