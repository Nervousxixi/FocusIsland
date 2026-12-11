import XCTest
import FocusIslandTestSuite

final class FocusIslandXCTests: XCTestCase {
    @MainActor
    func testAllSuites() {
        let result = FocusIslandTestSuite.runAll()
        XCTAssertGreaterThan(result.passed, 0)
        XCTAssertEqual(result.failed, 0, result.failures.joined(separator: "\n"))
    }
}
