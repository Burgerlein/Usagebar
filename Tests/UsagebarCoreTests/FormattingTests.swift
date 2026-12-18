import Testing
import Foundation
@testable import UsagebarCore

struct FormattingTests {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        c.firstWeekday = 2
        return c
    }()

    func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        Self.cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    // MARK: money

    @Test func moneyUsesLeadingDollarAndCommaDecimals() {
        #expect(Formatting.money(47.2) == "$47,20")
        #expect(Formatting.money(0) == "$0,00")
        #expect(Formatting.money(8.1) == "$8,10")
    }

    @Test func moneyGroupsThousandsWithDots() {
        #expect(Formatting.money(1234.5) == "$1.234,50")
        #expect(Formatting.money(5184) == "$5.184,00")
    }

    @Test func moneyRoundsToTwoDecimals() {
        #expect(Formatting.money(2.999) == "$3,00")
        #expect(Formatting.money(31.404) == "$31,40")
    }

    // MARK: clock / reset

    @Test func clockIsHoursAndMinutes() {
        #expect(Formatting.clock(date(2026, 12, 18, 9, 5), calendar: Self.cal) == "09:05")
    }

    @Test func resetTodayShowsTimeOnly() {
        let now = date(2026, 12, 18, 12, 35) // Friday
        #expect(Formatting.reset(date(2026, 12, 18, 14, 20), now: now, calendar: Self.cal) == "14:20")
    }

    @Test func resetOtherDayShowsGermanWeekdayWithoutDot() {
        let now = date(2026, 12, 18, 12, 35) // Friday
        #expect(Formatting.reset(date(2026, 12, 21, 9, 0), now: now, calendar: Self.cal) == "Mo 09:00")
        #expect(Formatting.reset(date(2026, 12, 23, 11, 0), now: now, calendar: Self.cal) == "Mi 11:00")
        #expect(Formatting.reset(date(2026, 12, 20, 23, 59), now: now, calendar: Self.cal) == "So 23:59")
        #expect(Formatting.reset(date(2026, 12, 19, 0, 1), now: now, calendar: Self.cal) == "Sa 00:01")
    }

    @Test func resetNilIsDash() {
        #expect(Formatting.reset(nil, now: date(2026, 12, 18), calendar: Self.cal) == "–")
    }

    // MARK: colors

    @Test func claudeColorsFollowDiscoveryOrder() {
        #expect(Formatting.tileColorHex(provider: .claude, claudeIndex: 0) == "#D97757")
        #expect(Formatting.tileColorHex(provider: .claude, claudeIndex: 1) == "#E8A07E")
        #expect(Formatting.tileColorHex(provider: .claude, claudeIndex: 2) == "#D97757")
        #expect(Formatting.tileColorHex(provider: .claude, claudeIndex: 5) == "#D97757")
    }

    @Test func otherProvidersHaveBrandColors() {
        #expect(Formatting.tileColorHex(provider: .codex, claudeIndex: 0) == "#10A37F")
        #expect(Formatting.tileColorHex(provider: .gemini, claudeIndex: 0) == "#4C8DF6")
    }

    // MARK: percent

    @Test func percentIsRoundedInteger() {
        #expect(Formatting.percent(84.4) == "84 %")
        #expect(Formatting.percent(0) == "0 %")
        #expect(Formatting.percent(99.6) == "100 %")
    }
}
