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
    ],
    targets: [
        .target(
            name: "KatsubenKit",
            dependencies: [
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "TTSKit", package: "WhisperKit"),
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
