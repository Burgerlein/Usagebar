// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Usagebar",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "UsagebarCore", targets: ["UsagebarCore"]),
        .executable(name: "Usagebar", targets: ["Usagebar"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "UsagebarCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
            resources: [.process("Pricing/prices.json")]
        ),
        .executableTarget(name: "Usagebar", dependencies: ["UsagebarCore"]),
        .testTarget(name: "UsagebarCoreTests", dependencies: ["UsagebarCore"], exclude: ["Fixtures"]),
    ]
)
