// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kite",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "KiteCore", targets: ["KiteCore"]),
        .executable(name: "Kite", targets: ["Kite"])
    ],
    targets: [
        .target(
            name: "KiteCore",
            path: "Sources/Kite",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "Kite",
            dependencies: ["KiteCore"],
            path: "Sources/KiteApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "KiteTests",
            dependencies: ["KiteCore"],
            path: "Tests/KiteTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
