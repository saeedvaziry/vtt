// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VTT",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .library(name: "TranscribeCpp", targets: ["TranscribeCpp"]),
        .library(name: "VTTCore", targets: ["VTTCore"]),
        .executable(name: "VTT", targets: ["VTTApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        .binaryTarget(
            name: "CTranscribe",
            path: "Vendor/CTranscribe.xcframework"
        ),
        .target(
            name: "TranscribeCpp",
            dependencies: ["CTranscribe"],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedLibrary("z"),
                .linkedFramework("Accelerate"),
                .linkedFramework("Foundation"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
            ]
        ),
        .target(
            name: "VTTCore",
            dependencies: ["TranscribeCpp"],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("Accelerate"),
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .executableTarget(
            name: "VTTApp",
            dependencies: [
                "VTTCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            exclude: [
                "Resources/AppIcon.icns",
            ],
            resources: [
                .copy("Resources/Icons"),
                .copy("Resources/Sounds"),
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks",
                ]),
            ]
        ),
        .testTarget(
            name: "VTTCoreTests",
            dependencies: ["VTTCore"]
        ),
    ]
)
