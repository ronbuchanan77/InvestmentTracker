// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "InvestmentTracker",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "InvestmentTracker", targets: ["InvestmentTracker"]),
        .library(name: "InvestmentTrackerCore", targets: ["InvestmentTrackerCore"]),
    ],
    targets: [
        // Data and ledger logic: no UI, fully tested. Uses the SQLite that ships with macOS (no third-party packages).
        .target(name: "InvestmentTrackerCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        // The SwiftUI app. scripts/build-app.sh wraps it into "Investment Tracker.app".
        .executableTarget(name: "InvestmentTracker", dependencies: ["InvestmentTrackerCore"]),
        .testTarget(name: "InvestmentTrackerCoreTests", dependencies: ["InvestmentTrackerCore"]),
        // The app's own state and its real pages, on scratch ledgers. Any window they need is hidden.
        .testTarget(name: "InvestmentTrackerTests", dependencies: ["InvestmentTracker", "InvestmentTrackerCore"]),
    ],
    swiftLanguageModes: [.v5]
)
