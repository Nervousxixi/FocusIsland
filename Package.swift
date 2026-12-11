// swift-tools-version: 5.10
import PackageDescription
import Foundation

// Optional build flag: the Grok Bot usage platform (Cursor dashboard API, browser PKCE sign-in,
// keychain tokens) is compiled in only when `TOKENISLE_GROKBOT=1` is set, e.g.
// `TOKENISLE_GROKBOT=1 swift test` or `TOKENISLE_GROKBOT=1 bash scripts/build_app.sh`.
// Unset, empty or `0` (the default) compiles it out completely (same rules as
// `scripts/build_app.sh`). The flag's earlier names, `FOCUSISLAND_GROKBOT` and `LUMEN_GROKBOT`,
// are still read as fallbacks (in that order) so old build commands keep working.
let grokBotEnabled: Bool = {
    let env = ProcessInfo.processInfo.environment
    func value(_ name: String) -> String? {
        let v = (env[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return v.isEmpty ? nil : v
    }
    let raw = value("TOKENISLE_GROKBOT") ?? value("FOCUSISLAND_GROKBOT") ?? value("LUMEN_GROKBOT") ?? ""
    return !(raw.isEmpty || raw == "0" || raw == "false" || raw == "no" || raw == "off")
}()

let featureSettings: [SwiftSetting] = grokBotEnabled ? [.define("TOKENISLE_GROKBOT")] : []

// Source directories still carry the pre-rename names (Sources/FocusIsland*, Tests/FocusIsland*);
// the targets and modules are Tokenisle*. The `path:` values are the only place that knows.
let package = Package(
    name: "Tokenisle",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "TokenisleCore",
            targets: ["TokenisleCore"]
        ),
        .executable(
            name: "Tokenisle",
            targets: ["Tokenisle"]
        )
    ],
    targets: [
        .target(
            name: "TokenisleCore",
            path: "Sources/FocusIslandCore",
            swiftSettings: featureSettings
        ),
        .executableTarget(
            name: "Tokenisle",
            dependencies: ["TokenisleCore"],
            path: "Sources/FocusIsland",
            swiftSettings: featureSettings
        ),
        .target(
            name: "TokenisleTestSuite",
            dependencies: ["TokenisleCore"],
            path: "Tests/FocusIslandTestSuite",
            swiftSettings: featureSettings
        ),
        .executableTarget(
            name: "TokenisleTestRunner",
            dependencies: ["TokenisleTestSuite"],
            path: "Tests/FocusIslandTestRunner",
            swiftSettings: featureSettings
        ),
        .testTarget(
            name: "TokenisleXCTests",
            dependencies: ["TokenisleTestSuite"],
            path: "Tests/FocusIslandXCTests",
            swiftSettings: featureSettings
        )
    ]
)
