// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif
let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false

let documents: [Target] = !portableOnly ? [] : [
    .testTarget(
        name: "ChannelSettingsDocumentTests",
        dependencies: [.product(name: "LoomDocumentTesting", package: "LoomTelegram")]),
]

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package: Package
if !portableOnly || hasEngine {
package = Package(
    name: "ChannelSettingsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChannelSettingsUI", targets: ["ChannelSettingsUI"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: documents + [
        .target(
            name: "ChannelSettingsUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomGeometry", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ChannelSettingsUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ChannelSettingsUITests",
            dependencies: [
                "ChannelSettingsUI",
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
            ]),
    ]
)
} else {
package = Package(name: "ChannelSettingsUI", dependencies: [.package(name: "LoomTelegram", path: "../LoomTelegram")], targets: documents)
}
