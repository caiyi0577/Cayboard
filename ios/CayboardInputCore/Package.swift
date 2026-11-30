// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CayboardInputCore",
    platforms: [.iOS(.v15), .macOS(.v10_15)],
    products: [
        .library(name: "CayboardInputCore", targets: ["CayboardInputCore"]),
        .library(name: "CayboardNativeBridge", targets: ["CayboardNativeBridge"]),
        .library(name: "CayboardKeyboardExtension", targets: ["CayboardKeyboardExtension"]),
    ],
    targets: [
        .target(name: "CayboardInputCore"),
        .systemLibrary(name: "CayboardNativeABI", path: "Sources/CayboardNativeABI"),
        .binaryTarget(
            name: "CayboardNativeEngine",
            path: "Artifacts/CayboardNativeEngine.xcframework"
        ),
        .target(
            name: "CayboardNativeBridge",
            dependencies: ["CayboardInputCore", "CayboardNativeABI", "CayboardNativeEngine"],
            path: "Sources/CayboardNativeBridge",
            linkerSettings: [
                .linkedLibrary("c++"), .linkedLibrary("iconv"), .linkedLibrary("z"),
            ]
        ),
        .target(
            name: "CayboardKeyboardExtension",
            dependencies: ["CayboardInputCore", "CayboardNativeBridge"],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(name: "CayboardInputCoreTests", dependencies: ["CayboardInputCore"]),
    ]
)
