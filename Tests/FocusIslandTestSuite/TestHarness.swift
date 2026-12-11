import Foundation

/// Counts passing / failing checks for both `FocusIslandTestRunner` and `swift test`.
@MainActor
public final class TestHarness {
    public private(set) var passed = 0
    public private(set) var failed = 0
    public private(set) var failures: [String] = []

    public init() {}

    public func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
        if condition {
            passed += 1
        } else {
            failed += 1
            let message = "FAIL [\(name)] at \(file):\(line)"
            failures.append(message)
            print(message)
        }
    }
}

/// Namespace for the themed test groups. Each `*Tests.swift` file adds one `run…Tests(_:)`.
@MainActor
enum FocusIslandTestRunner {}
