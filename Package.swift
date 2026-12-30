// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Hush",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Hush", targets: ["Hush"])
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.9.0")
    ],
    targets: [
        .executableTarget(
            name: "Hush",
            dependencies: [
                .product(name: "WhisperKit", package: "WhisperKit")
            ],
            path: "Sources/Hush",
            resources: [
                .process("Themes/EditorialVinyl/Fonts")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("Accelerate"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreServices")
            ]
        ),
        .testTarget(
            name: "HushTests",
            dependencies: ["Hush"],
            path: "Tests/HushTests"
        )
    ]
)
