// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "TodayDump",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "TodayDump", targets: ["TodayDump"]),
        .library(name: "TodayDumpCore", targets: ["TodayDumpCore"])
    ],
    targets: [
        .target(
            name: "TodayDumpCore",
            path: "Sources/TodayDumpCore"
        ),
        .executableTarget(
            name: "TodayDump",
            dependencies: ["TodayDumpCore"],
            path: "Sources/TodayDump"
        ),
        .testTarget(
            name: "TodayDumpCoreTests",
            dependencies: ["TodayDumpCore"],
            path: "Tests/TodayDumpCoreTests"
        )
    ]
)
