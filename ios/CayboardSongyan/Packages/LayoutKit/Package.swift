// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LayoutKit",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v15), .macOS(.v10_15)],
    products: [.library(name: "LayoutKit", targets: ["LayoutKit"])],
    targets: [
        .target(
            name: "LayoutKit",
            exclude: ["Resources/Resources"],
            resources: [.process("Resources/Localizable.xcstrings")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
