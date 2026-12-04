// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KatsubenKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "KatsubenKit", targets: ["KatsubenKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "1.0.0"),
        // VRMKit 0.11 は Swift 6.2 以降（Xcode 26 以降）が要る
        .package(url: "https://github.com/tattn/VRMKit.git", .upToNextMinor(from: "0.11.0")),
    ],
    targets: [
        .target(
            name: "KatsubenKit",
            dependencies: [
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "TTSKit", package: "WhisperKit"),
                .product(name: "VRMRealityKit", package: "VRMKit"),
            ],
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "KatsubenKitTests",
            dependencies: ["KatsubenKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
