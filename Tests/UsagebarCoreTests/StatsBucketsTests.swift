import Testing
import Foundation
@testable import UsagebarCore

struct StatsBucketsTests {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func date(_ d: Int, _ h: Int = 0) -> Date {
        Self.cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))!
    }

    var starts: [Date] { (14...18).map { date($0) } }

    @Test func hoverInsideABarSelectsThatBar() {
        #expect(StatsBuckets.bucket(containing: date(15, 18), starts: starts) == date(15))
        #expect(StatsBuckets.bucket(containing: date(15, 1), starts: starts) == date(15))
    }

    @Test func hoverOnABucketStartSelectsThatBucket() {
        #expect(StatsBuckets.bucket(containing: date(16), starts: starts) == date(16))
    }

    @Test func hoverBeforeTheFirstBucketSelectsNothing() {
        #expect(StatsBuckets.bucket(containing: date(13, 23), starts: starts) == nil)
        #expect(StatsBuckets.bucket(containing: date(15), starts: []) == nil)
    }

    @Test func hoverInTheLastBucketSelectsIt() {
        #expect(StatsBuckets.bucket(containing: date(18, 20), starts: starts) == date(18))
    }
}
