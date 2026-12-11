import XCTest
import TokenisleTestSuite

final class TokenisleXCTests: XCTestCase {
    @MainActor
    func testAllSuites() {
        let result = TokenisleTestSuite.runAll()
        XCTAssertGreaterThan(result.passed, 0)
        XCTAssertEqual(result.failed, 0, result.failures.joined(separator: "\n"))
    }
}
