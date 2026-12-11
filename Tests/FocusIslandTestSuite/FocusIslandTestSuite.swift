import Foundation

public struct TestRunResult: Sendable {
    public let passed: Int
    public let failed: Int
    public let failures: [String]
}

@MainActor
public enum TokenisleTestSuite {
    public static func runAll() -> TestRunResult {
        let harness = TestHarness()
        TokenisleTestRunner.runTimerStoreTests(harness)
        TokenisleTestRunner.runGeometryTests(harness)
        TokenisleTestRunner.runClassicNotchTests(harness)
        TokenisleTestRunner.runMediaMonitorTests(harness)
        TokenisleTestRunner.runSettingsAndL10nTests(harness)
        TokenisleTestRunner.runPersistenceAndVersionTests(harness)
        TokenisleTestRunner.runUsageProvidersTests(harness)
        TokenisleTestRunner.runCoverageGapTests(harness)
        TokenisleTestRunner.runTokenLedgerTests(harness)
        TokenisleTestRunner.runRenameMigrationTests(harness)
        TokenisleTestRunner.runUpdateCheckTests(harness)
        return TestRunResult(passed: harness.passed, failed: harness.failed, failures: harness.failures)
    }
}
