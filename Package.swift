// swift-tools-version: 5.10
import PackageDescription
import Foundation

// Optional build flag: the Grok Bot usage platform (Cursor dashboard API, browser PKCE sign-in,
// keychain tokens) is compiled in only when `FOCUSISLAND_GROKBOT=1` is set, e.g.
// `FOCUSISLAND_GROKBOT=1 swift test` or `FOCUSISLAND_GROKBOT=1 bash scripts/build_app.sh`.
// Unset, empty or `0` (the default) compiles it out completely (same rules as
// `scripts/build_app.sh`). `LUMEN_GROKBOT`, the flag's name before the app was renamed, is still
// read as a fallback so old build commands keep working.
let grokBotEnabled: Bool = {
    let env = ProcessInfo.processInfo.environment
    func value(_ name: String) -> String? {
        let v = (env[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return v.isEmpty ? nil : v
    }
    let raw = value("FOCUSISLAND_GROKBOT") ?? value("LUMEN_GROKBOT") ?? ""
    return !(raw.isEmpty || raw == "0" || raw == "false" || raw == "no" || raw == "off")
}()

let featureSettings: [SwiftSetting] = grokBotEnabled ? [.define("FOCUSISLAND_GROKBOT")] : []

let package = Package(
    name: "FocusIsland",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "FocusIslandCore",
            targets: ["FocusIslandCore"]
        ),
        .executable(
            name: "FocusIsland",
            targets: ["FocusIsland"]
        )
    ],
    targets: [
        .target(
            name: "FocusIslandCore",
            path: "Sources/FocusIslandCore",
            swiftSettings: featureSettings
        ),
        .executableTarget(
            name: "FocusIsland",
            dependencies: ["FocusIslandCore"],
            path: "Sources/FocusIsland",
            swiftSettings: featureSettings
        ),
        .target(
            name: "FocusIslandTestSuite",
            dependencies: ["FocusIslandCore"],
            path: "Tests/FocusIslandTestSuite",
            swiftSettings: featureSettings
        ),
        .executableTarget(
            name: "FocusIslandTestRunner",
            dependencies: ["FocusIslandTestSuite"],
            path: "Tests/FocusIslandTestRunner",
            swiftSettings: featureSettings
        ),
        .testTarget(
            name: "FocusIslandXCTests",
            dependencies: ["FocusIslandTestSuite"],
            path: "Tests/FocusIslandXCTests",
            swiftSettings: featureSettings
        )
    ]
)
