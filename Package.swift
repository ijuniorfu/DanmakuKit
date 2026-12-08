// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "DanmakuKit",
    platforms: [
        .iOS(.v13),
        .tvOS(.v13),
        .macOS(.v10_15),
    ],
    products: [
        .library(name: "DanmakuKit", targets: ["DanmakuKit"]),
    ],
    targets: [
        .target(
            name: "DanmakuKit",
            path: "Sources/DanmakuKit",
            // Placeholders that keep the folders in git; left out so SwiftPM does not warn about unhandled files.
            exclude: ["Assets", "Classes/.gitkeep"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
