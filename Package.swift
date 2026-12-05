// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LedgerTracker",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "LedgerTracker", targets: ["LedgerTracker"]),
        .library(name: "LedgerCore", targets: ["LedgerCore"]),
    ],
    targets: [
        // Data and ledger logic: no UI, fully tested. Uses the SQLite that ships with macOS (no third-party packages).
        .target(name: "LedgerCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        // The SwiftUI app. scripts/build-app.sh wraps it into "Ledger Tracker.app".
        .executableTarget(name: "LedgerTracker", dependencies: ["LedgerCore"]),
        .testTarget(name: "LedgerCoreTests", dependencies: ["LedgerCore"]),
    ],
    swiftLanguageModes: [.v5]
)
