// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Verge",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "Verge", targets: ["Brink"])
    ],
    targets: [
        .executableTarget(
            name: "Brink",
            path: "Sources/Brink",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("IOKit"),
                .linkedFramework("Network")
            ]
        )
    ]
)
