import Foundation
import FocusIslandTestSuite

// Entry point for `swift run FocusIslandTestRunner`.
MainActor.assumeIsolated {
    let result = FocusIslandTestSuite.runAll()
    print("FocusIslandTestRunner: \(result.passed) passed, \(result.failed) failed")
    if result.failed > 0 { exit(1) }
}
