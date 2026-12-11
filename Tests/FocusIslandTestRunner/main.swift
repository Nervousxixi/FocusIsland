import Foundation
import TokenisleTestSuite

// Entry point for `swift run TokenisleTestRunner`.
MainActor.assumeIsolated {
    let result = TokenisleTestSuite.runAll()
    print("TokenisleTestRunner: \(result.passed) passed, \(result.failed) failed")
    if result.failed > 0 { exit(1) }
}
