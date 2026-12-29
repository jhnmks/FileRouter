import Foundation
import Testing

@testable import FileRouterPlatform

/// Review 2, M8: a slow read must not hold the helper past the limit.
@Suite struct DeadlineTests {
    @Test func slowWorkReturnsTheDefaultAtTheLimit() async {
        let start = ContinuousClock.now
        let value = await Deadline.first(within: 0.2, default: "timeout") {
            Thread.sleep(forTimeInterval: 2)
            return "done"
        }
        let elapsed = ContinuousClock.now - start
        #expect(value == "timeout")
        #expect(elapsed < .seconds(1), "took \(elapsed)")
    }

    @Test func fastWorkReturnsItsValue() async {
        let start = ContinuousClock.now
        let value = await Deadline.first(within: 5, default: 0) { 42 }
        #expect(value == 42)
        #expect(ContinuousClock.now - start < .seconds(1))
    }
}
