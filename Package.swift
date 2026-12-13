// swift-tools-version: 6.2
// Nidus — blocks distracting apps and websites for a set time, from the menu
// bar. Sources/Nidus/Core is the blocking engine (no UI); Sources/Nidus/App is
// the menu bar item, its popover, the cards at the top of the screen, and
// Settings.
import PackageDescription

let package = Package(
    name: "Nidus",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(
            name: "Nidus",
            path: "Sources/Nidus",
            // The screenshot/render harness (`--render-surfaces`, `--demo`)
            // is compiled into debug builds and tests only, never into the
            // release app that build-app.sh ships.
            swiftSettings: [.define("NIDUS_RENDERS", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "NidusTests",
            dependencies: ["Nidus"],
            path: "Tests/NidusTests"
        ),
    ]
)
