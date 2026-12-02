import SkinKit
import SwiftUI
import UIKit

enum CayboardKeyboardSkin {
    static let id = "cayboard-fixed"
    private final class ImageCache: @unchecked Sendable {
        private let lock = NSLock()
        private var images: [String: UIImage] = [:]

        func image(for key: String, load: () -> UIImage?) -> UIImage? {
            lock.lock()
            defer { lock.unlock() }
            if let image = images[key] { return image }
            guard let image = load() else { return nil }
            images[key] = image
            return image
        }
    }
    private static let imageCache = ImageCache()

    static func definition() -> SkinDefinition {
        var skin = SkinDefinition(id: id, name: "Cayboard")
        skin.typography.weight = "medium"
        skin.typography.keySize = 22
        skin.typography.secondarySize = 10
        skin.typography.candidateSize = 21
        skin.keycap.cornerRadius = 5
        skin.keycap.borderWidth = 0
        skin.keycap.shadow = "none"
        skin.spacing.visualInsetX = 1
        skin.spacing.visualInsetY = 2

        let colors = [
        "panel": "#1E1E1E", "key": "#353E42", "control": "#353E42",
            "accent": "#B8D5E0", "accentText": "#26313B", "text": "#EDEEEF",
            "secondaryText": "#B8C1C5", "selected": "#455A60", "pressed": "#353E42",
            "border": "#353E42",
        ]
        var dark = SkinDefinition.Variant()
        dark.colors = colors
        skin.variants.dark = dark
        skin.variants.light = dark
        return skin
    }

    static func image(role: String, pressed: Bool) -> UIImage? {
        let sourceRole: String
        switch role {
        case "key", "pressed": sourceRole = "key"
        case "control", "accent": sourceRole = "control"
        case "delete": sourceRole = "delete"
        default: return nil
        }
        let variant = sourceRole == "key" ? 1 : (sourceRole == "delete" ? 2 : 3)
        let isPressed = pressed || role == "pressed"
        let cacheKey = "\(variant)-\(isPressed ? 1 : 0)"
        return imageCache.image(for: cacheKey) {
            guard let url = Bundle.main.url(forResource: "anjian", withExtension: "png"),
                let data = try? Data(contentsOf: url),
                let atlas = UIImage(data: data, scale: 1)?.cgImage,
                let tile = atlas.cropping(to: CGRect(x: variant * 130, y: isPressed ? 150 : 0, width: 110, height: 120))
            else { return nil }
            return UIImage(cgImage: tile, scale: 3, orientation: .up)
        }
    }

    static let capInsets = EdgeInsets(top: 50.0 / 3.0, leading: 35.0 / 3.0,
                                      bottom: 50.0 / 3.0, trailing: 35.0 / 3.0)
}
