// swift-tools-version: 6.3

import PackageDescription

let strictSwift: [SwiftSetting] = [
    .unsafeFlags(["-strict-concurrency=complete"]),
]

let package = Package(
    name: "slowprint",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .library(name: "SlowprintCore", targets: ["SlowprintCore"]),
        .library(name: "SlowprintIPP", targets: ["SlowprintIPP"]),
        .library(name: "SlowprintPDF", targets: ["SlowprintPDF"]),
        .library(name: "SlowprintCUPS", targets: ["SlowprintCUPS"]),
        .library(name: "SlowprintEngine", targets: ["SlowprintEngine"]),
        .library(name: "SlowprintAgentControl", targets: ["SlowprintAgentControl"]),
        .library(name: "SlowprintAgentKit", targets: ["SlowprintAgentKit"]),
        .executable(name: "slowprint", targets: ["SlowprintApp"]),
        .executable(name: "slowprint-agent", targets: ["SlowprintAgent"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/apple/swift-nio.git",
            exact: "2.101.3"
        ),
    ],
    targets: [
        .systemLibrary(
            name: "CCUPS",
            path: "Sources/CCUPS"
        ),
        .target(
            name: "SlowprintCore",
            swiftSettings: strictSwift
        ),
        .target(
            name: "SlowprintIPP",
            dependencies: [
                "SlowprintCore",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
            ],
            swiftSettings: strictSwift
        ),
        .target(
            name: "SlowprintPDF",
            dependencies: ["SlowprintCore"],
            swiftSettings: strictSwift
        ),
        .target(
            name: "SlowprintCUPS",
            dependencies: ["SlowprintCore", "CCUPS"],
            swiftSettings: strictSwift
        ),
        .target(
            name: "SlowprintEngine",
            dependencies: [
                "SlowprintCore",
                "SlowprintIPP",
                "SlowprintPDF",
                "SlowprintCUPS",
            ],
            swiftSettings: strictSwift
        ),
        .target(
            name: "SlowprintAgentControl",
            dependencies: ["SlowprintCore", "SlowprintCUPS"],
            swiftSettings: strictSwift
        ),
        .target(
            name: "SlowprintAgentKit",
            dependencies: [
                "SlowprintAgentControl",
                "SlowprintCore",
                "SlowprintCUPS",
                "SlowprintEngine",
                "SlowprintIPP",
                "SlowprintPDF",
            ],
            swiftSettings: strictSwift
        ),
        .executableTarget(
            name: "SlowprintAgent",
            dependencies: [
                "SlowprintAgentControl",
                "SlowprintAgentKit",
                "SlowprintCore",
            ],
            swiftSettings: strictSwift
        ),
        .executableTarget(
            name: "SlowprintApp",
            dependencies: [
                "SlowprintAgentControl",
                "SlowprintCore",
                "SlowprintCUPS",
            ],
            swiftSettings: strictSwift
        ),
        .testTarget(
            name: "SlowprintAppTests",
            dependencies: ["SlowprintApp"],
            swiftSettings: strictSwift
        ),
        .testTarget(
            name: "SlowprintCoreTests",
            dependencies: ["SlowprintCore"],
            swiftSettings: strictSwift
        ),
        .testTarget(
            name: "SlowprintIPPTests",
            dependencies: [
                "SlowprintIPP",
                .product(name: "NIOEmbedded", package: "swift-nio"),
            ],
            swiftSettings: strictSwift
        ),
        .testTarget(
            name: "SlowprintPDFTests",
            dependencies: ["SlowprintPDF"],
            swiftSettings: strictSwift
        ),
        .testTarget(
            name: "SlowprintCUPSTests",
            dependencies: ["SlowprintCUPS"],
            swiftSettings: strictSwift
        ),
        .testTarget(
            name: "SlowprintEngineTests",
            dependencies: [
                "SlowprintCore",
                "SlowprintIPP",
                "SlowprintEngine",
            ],
            swiftSettings: strictSwift
        ),
        .testTarget(
            name: "SlowprintAgentControlTests",
            dependencies: ["SlowprintAgentControl"],
            swiftSettings: strictSwift
        ),
        .testTarget(
            name: "SlowprintAgentKitTests",
            dependencies: [
                "SlowprintAgentKit",
                "SlowprintCore",
                "SlowprintCUPS",
                "SlowprintIPP",
            ],
            swiftSettings: strictSwift
        ),
    ],
    swiftLanguageModes: [.v6]
)
