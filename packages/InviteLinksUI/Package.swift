// swift-tools-version:5.9

import PackageDescription

let loom: Package.Dependency = .package(name: "Loom", path: "../Loom")
let loomTelegram: Package.Dependency = .package(name: "LoomTelegram", path: "../LoomTelegram")
#if os(macOS)
let portableOnly = Context.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

let documents: [Target] = !portableOnly ? [] : [
    .testTarget(
        name: "InviteLinksDocumentTests",
        dependencies: [
            .product(name: "LoomCore", package: "Loom"),
            .product(name: "LoomCompiler", package: "Loom"),
            .product(name: "LoomTools", package: "Loom"),
            .product(name: "LoomTelegram", package: "LoomTelegram"),
        ]),
]

let hasEngine = Context.environment["TELEGRAM_ENGINE"]?.isEmpty == false
let package: Package
if !portableOnly || hasEngine {
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),

]

package = Package(
    name: "InviteLinksUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "InviteLinksUI", targets: ["InviteLinksUI"]),
    ],
    dependencies: [
        loom,
        loomTelegram,
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: documents + [
        .target(
            name: "InviteLinksUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/InviteLinksUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
    ] + (!portableOnly ? [] : [
        .testTarget(
            name: "InviteLinksUITests",
            dependencies: [
                "InviteLinksUI",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "TelegramUtils", package: "TelegramUtils"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
            ]),
    ])
)
} else {
package = Package(name: "InviteLinksUI", dependencies: [loom, loomTelegram], targets: documents)
}
