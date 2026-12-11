import Foundation

public struct TestRunResult: Sendable {
    public let passed: Int
    public let failed: Int
    public let failures: [String]
}

@MainActor
public enum FocusIslandTestSuite {
    public static func runAll() -> TestRunResult {
        let harness = TestHarness()
        FocusIslandTestRunner.runTimerStoreTests(harness)
        FocusIslandTestRunner.runGeometryTests(harness)
        FocusIslandTestRunner.runClassicNotchTests(harness)
        FocusIslandTestRunner.runMediaMonitorTests(harness)
        FocusIslandTestRunner.runSettingsAndL10nTests(harness)
        FocusIslandTestRunner.runPersistenceAndVersionTests(harness)
        FocusIslandTestRunner.runUsageProvidersTests(harness)
        FocusIslandTestRunner.runCoverageGapTests(harness)
        FocusIslandTestRunner.runTokenLedgerTests(harness)
        return TestRunResult(passed: harness.passed, failed: harness.failed, failures: harness.failures)
    }
}
