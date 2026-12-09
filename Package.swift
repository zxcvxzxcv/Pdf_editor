// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PdfStudio",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "DocStudioCore", targets: ["DocStudioCore"]),
        .executable(name: "PdfStudio", targets: ["DocStudioApp"]),
        .executable(name: "DocStudioSelfTest", targets: ["DocStudioSelfTest"])
    ],
    targets: [
        .target(
            name: "DocStudioCore",
            linkerSettings: [
                .linkedFramework("PDFKit"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText")
            ]
        ),
        .executableTarget(
            name: "DocStudioApp",
            dependencies: ["DocStudioCore"],
            linkerSettings: [
                .linkedFramework("SwiftUI"),
                .linkedFramework("AppKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .executableTarget(
            name: "DocStudioSelfTest",
            dependencies: ["DocStudioCore"],
            linkerSettings: [
                .linkedFramework("PDFKit"),
                .linkedFramework("AppKit")
            ]
        )
    ]
)
