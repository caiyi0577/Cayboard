// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LayoutKit",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS(.v15), .macOS(.v10_15)],
    products: [.library(name: "LayoutKit", targets: ["LayoutKit"])],
    targets: [
        .target(name: "LayoutKit", resources: [.process("Resources")]),
        .testTarget(name: "LayoutKitTests", dependencies: ["LayoutKit"], resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
