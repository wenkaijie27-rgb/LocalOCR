// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LocalOCR",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .executable(name: "LocalOCR", targets: ["LocalOCR"]),
        .executable(name: "LocalOCRLite", targets: ["LocalOCRLite"]),
    ],
    targets: [
        .target(
            name: "LocalOCRCore",
            path: "Sources/LocalOCRCore",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Translation"),
                .linkedFramework("NaturalLanguage"),
                .linkedFramework("Security"),
                .linkedFramework("WebKit"),
                .linkedFramework("PDFKit"),
                .linkedLibrary("sqlite3"),
            ]
        ),
        .executableTarget(
            name: "LocalOCR",
            dependencies: ["LocalOCRCore"],
            path: "Sources/LocalOCR",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(
            name: "LocalOCRLite",
            dependencies: ["LocalOCRCore"],
            path: "Sources/LocalOCRLite",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
            ]
        ),
        .testTarget(
            name: "LocalOCRTests",
            dependencies: ["LocalOCRCore"],
            path: "Tests/LocalOCRTests",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
    ]
)
