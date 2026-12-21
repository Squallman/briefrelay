// swift-tools-version: 6.0
//
// BriefRelay is structured as a Swift package so it can be built and tested with
// SwiftPM alone and opened directly in Xcode. See ARCHITECTURE.md §21 for the
// rationale and how the macOS app bundle is produced.

import PackageDescription

let package = Package(
    name: "BriefRelay",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "BriefRelay", targets: ["BriefRelayApp"]),
    ],
    dependencies: [
        // MIT-licensed SQLite toolkit (proposed dependency, see ARCHITECTURE.md §19).
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
    ],
    targets: [
        // Domain types and protocols. No project-specific or third-party dependencies.
        .target(
            name: "BriefRelayCore"
        ),

        // GRDB-backed storage: profile registry, per-profile databases, migrations, repositories.
        .target(
            name: "BriefRelayPersistence",
            dependencies: [
                "BriefRelayCore",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),

        // Service lifecycle: startup sequence, service state, profile runtimes.
        .target(
            name: "BriefRelaySupervisor",
            dependencies: [
                "BriefRelayCore",
                "BriefRelayPersistence",
            ]
        ),

        // Menu bar application and composition root.
        .executableTarget(
            name: "BriefRelayApp",
            dependencies: [
                "BriefRelayCore",
                "BriefRelayPersistence",
                "BriefRelaySupervisor",
            ]
        ),

        // Synthetic fixtures and helpers shared by test targets. Never ships in the app.
        .target(
            name: "BriefRelayTestSupport",
            dependencies: [
                "BriefRelayCore",
                "BriefRelayPersistence",
            ],
            path: "Tests/BriefRelayTestSupport"
        ),

        .testTarget(
            name: "BriefRelayCoreTests",
            dependencies: [
                "BriefRelayCore",
                "BriefRelayTestSupport",
            ]
        ),
        .testTarget(
            name: "BriefRelayPersistenceTests",
            dependencies: [
                "BriefRelayCore",
                "BriefRelayPersistence",
                "BriefRelayTestSupport",
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "BriefRelaySupervisorTests",
            dependencies: [
                "BriefRelayCore",
                "BriefRelayPersistence",
                "BriefRelaySupervisor",
                "BriefRelayTestSupport",
            ]
        ),
    ]
)
