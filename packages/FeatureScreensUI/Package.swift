// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let notificationPackages = ["ApiCredentials", "ChatModeTypes", "HiddenChats", "SharedCore", "TelegramContext", "TelegramTheme", "TelegramUtils"]
let notificationsProduct: Product = .library(name: "NotificationsCore", targets: ["NotificationsCore"])
let notifications: [Target] = [
    .target(name: "NotificationsCore", dependencies: ["NotificationRules", "PlatformServices", .product(name: "LoomCore", package: "Loom")] + notificationPackages.map { .product(name: $0, package: $0) }),
    .testTarget(name: "NotificationsCoreTests", dependencies: ["NotificationsCore", "PlatformServices", .product(name: "LoomUI", package: "Loom")] + ["HiddenChats", "SharedCore", "TelegramContext", "TelegramTheme"].map { .product(name: $0, package: $0) }),
]

let package: Package
if portableOnly {
let engine = Context.environment["TELEGRAM_ENGINE"] ?? ""
let engineModules: [Target.Dependency] = ["Postbox", "TelegramCore"].map { .product(name: $0, package: "TelegramEngine") }
let signals: Target.Dependency = .product(name: "SwiftSignalKit", package: "TelegramEngine")
package = Package(
    name: "FeatureScreensUI",
    targets: [
        .target(
            name: "FeatureScreensUI",
            path: "Sources/FeatureScreensUI/Portable"),
        .testTarget(
            name: "FeatureScreensUITests",
            dependencies: ["FeatureScreensUI"],
            path: "Tests/FeatureScreensUITests/Portable"),
        .target(name: "CrashSignalMarker"),
        .executableTarget(
            name: "CrashSignalMarkerChild",
            dependencies: ["CrashSignalMarkerCrashes"],
            path: "Tests/CrashSignalMarkerChild"),
        .target(name: "CrashSignalMarkerCrashes", dependencies: ["CrashSignalMarker"], path: "Tests/CrashSignalMarkerCrashes"),
        .testTarget(name: "CrashSignalMarkerTests", dependencies: ["CrashSignalMarkerChild"]),
    ]
)
if !engine.isEmpty {
package.platforms = [.macOS(.v10_13)]
package.products = [notificationsProduct]
package.dependencies = [.package(name: "TelegramEngine", path: engine)] + (["Localization", "Loom", "PlatformServices"] + notificationPackages).map { .package(name: $0, path: "../" + $0) }
package.targets += notifications
package.targets += [
    .target(name: "AdminLogFacts", dependencies: engineModules),
    .testTarget(name: "AdminLogFactsTests", dependencies: ["AdminLogFacts"] + engineModules),
    .target(name: "AppRecovery", dependencies: ["CrashSignalMarker", signals]),
    .testTarget(name: "AppRecoveryTests", dependencies: ["AppRecovery", "CrashSignalMarkerChild", signals]),
    .target(name: "NotificationRules", dependencies: ["Localization", "PlatformServices", signals] + engineModules),
    .testTarget(name: "NotificationRulesTests", dependencies: ["NotificationRules", "PlatformServices", signals] + engineModules),
]
}
} else {
let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("ChatHistoryModel", "../ChatHistoryModel"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("TelegramMedia", "../TelegramMedia"),
    ("HostedRows", "../HostedRows"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("InputDataUI", "../InputDataUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("LoomTelegramAPI", "../LoomTelegramAPI"),
    ("MediaRecorder", "../MediaRecorder"),
    ("SharedCore", "../SharedCore"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramUtils", "../TelegramUtils"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
]

package = Package(
    name: "FeatureScreensUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "FeatureScreensUI", targets: ["FeatureScreensUI"]),
        notificationsProduct,
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "LockdownMode", path: "../LockdownMode"), .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "RichTextEditor", path: "../../submodules/telegram-ios/submodules/TelegramUI/Components/RichTextEditor"),
        .package(name: "InputView", path: "../InputView"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
        .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "ApiCredentials", path: "../ApiCredentials"),
        .package(name: "HiddenChats", path: "../HiddenChats"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: notifications + [
        .target(
            name: "CrashSignalMarker",
            path: "Sources/CrashSignalMarker"),
        .target(name: "AdminLogFacts", dependencies: ["SharedCore"]),
        .testTarget(name: "AdminLogFactsTests", dependencies: ["AdminLogFacts", "SharedCore"]),
        .target(name: "AppRecovery", dependencies: ["CrashSignalMarker", "SharedCore"]),
        .testTarget(name: "AppRecoveryTests", dependencies: ["AppRecovery", "SharedCore"]),
        .target(name: "NotificationRules", dependencies: ["PlatformServices", "SharedCore"]),
        .testTarget(name: "NotificationRulesTests", dependencies: ["NotificationRules", "PlatformServices", "SharedCore"]),
        .target(
            name: "FeatureScreensUI",
            dependencies: [
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
                .product(name: "LockdownDialogs", package: "LockdownMode"),
                "AdminLogFacts",
                "AppRecovery",
                "NotificationsCore",
                .product(name: "RichTextEditorCore", package: "RichTextEditor"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "InputView", package: "InputView"), .product(name: "PlatformServices", package: "PlatformServices"),
                .product(name: "TelegramEngineBackend", package: "TelegramCoreBackend"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/FeatureScreensUI",
            exclude: ["Loom"],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .target(
            name: "CrashSignalMarkerTestSupport",
            dependencies: ["CrashSignalMarker"],
            path: "Tests/CrashSignalMarkerTestSupport"),
        .testTarget(
            name: "FeatureScreensUITests",
            dependencies: [
                .product(name: "PlatformMac", package: "PlatformMac"), "FeatureScreensUI", .product(name: "InputView", package: "InputView"),
                "CrashSignalMarkerTestSupport",
                .product(name: "AppAnalytics", package: "AppAnalytics"),
                .product(name: "TelegramMedia", package: "TelegramMedia"),
                .product(name: "ChatModeTypes", package: "ChatModeTypes"),
                .product(name: "FeatureNavigation", package: "FeatureNavigation"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LocalAnimations", package: "LocalAnimations"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "MediaRecorder", package: "MediaRecorder"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ],
            path: "Tests/FeatureScreensUITests"),
    ]
)
}
