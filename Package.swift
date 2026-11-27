// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SwingTrader",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "SwingTrader", targets: ["SwingTrader"]),
        .library(name: "SwingTraderCore", targets: ["SwingTraderCore"]),
    ],
    targets: [
        .target(name: "SwingTraderCore"),
        .executableTarget(name: "SwingTrader", dependencies: ["SwingTraderCore"]),
        .testTarget(name: "SwingTraderCoreTests", dependencies: ["SwingTraderCore"]),
    ]
)
