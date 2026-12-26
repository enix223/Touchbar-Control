// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TouchBarControl",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        // Objective-C bridge to Apple's private CoreBrightness / DFRBrightness frameworks.
        .target(
            name: "TouchBarKit",
            path: "Sources/TouchBarKit",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-fobjc-arc"])
            ],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("IOKit")
            ]
        ),
        // Menu-bar app + CLI.
        .executableTarget(
            name: "TouchBarControl",
            dependencies: ["TouchBarKit"],
            path: "Sources/TouchBarControl",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
