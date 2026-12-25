// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "EmojiCatalog",
    platforms: [.macOS(.v10_13)],
    products: [.library(name: "EmojiCatalog", targets: ["EmojiCatalog"])],
    dependencies: [.package(path: "../Loom"), .package(path: "../SharedCore")],
    targets: [
        .target(name: "EmojiCatalog", dependencies: ["SharedCore", .product(name: "LoomCore", package: "Loom")]),
        .testTarget(name: "EmojiCatalogTests", dependencies: ["EmojiCatalog", "SharedCore", .product(name: "LoomCore", package: "Loom")]),
    ]
)
