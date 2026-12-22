// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Muro",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Muro updates itself with Sparkle (MIT licence, THIRD_PARTY_NOTICES.md).
        // An exact version, so a new Sparkle never arrives unread.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        .target(
            name: "MuroKit",
            path: "Sources/MuroKit"
        ),
        .executableTarget(
            name: "muro-app",
            dependencies: ["MuroKit", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/MuroApp"
        ),
        .executableTarget(
            name: "muro-engine",
            dependencies: ["MuroKit"],
            path: "Sources/MuroEngine"
        ),
        .executableTarget(
            name: "muro-import",
            dependencies: ["MuroKit"],
            path: "Sources/MuroImport"
        ),
        .executableTarget(
            name: "muro-set",
            dependencies: ["MuroKit"],
            path: "Sources/MuroSet"
        ),
        .executableTarget(
            name: "muro-publish",
            dependencies: ["MuroKit"],
            path: "Sources/MuroPublish"
        ),
        .executableTarget(
            name: "muro-prepare",
            dependencies: ["MuroKit"],
            path: "Sources/MuroPrepare"
        ),
        // Ships inside Muro.app: a picture of a screen saver that has none.
        .executableTarget(
            name: "muro-saver-picture",
            path: "Sources/MuroSaverPicture"
        ),
        .testTarget(
            name: "MuroKitTests",
            dependencies: ["MuroKit"],
            path: "Tests/MuroKitTests"
        )
    ]
)
