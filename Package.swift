// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "blackhole-switch",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "AudioCore", targets: ["AudioCore"]),
        .executable(name: "bh", targets: ["BHCLI"]),
        .executable(name: "BlackHoleSwitch", targets: ["BlackHoleSwitchApp"])
    ],
    targets: [
        .target(
            name: "AudioCore",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox")
            ]
        ),
        .executableTarget(
            name: "BHCLI",
            dependencies: ["AudioCore"],
            linkerSettings: [
                .linkedFramework("AppKit")
            ]
        ),
        .executableTarget(
            name: "BlackHoleSwitchApp",
            dependencies: ["AudioCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
