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

    // MARK: weekly reset

    @Test func weeklyResetNilIsDash() {
        #expect(Formatting.weeklyReset(nil, now: date(2026, 12, 18), calendar: Self.cal) == "–")
    }

    @Test func weeklyResetPastOrNowIsJetzt() {
        let now = date(2026, 12, 18, 12)
        #expect(Formatting.weeklyReset(now, now: now, calendar: Self.cal) == "jetzt")
        #expect(Formatting.weeklyReset(now.addingTimeInterval(-60), now: now, calendar: Self.cal) == "jetzt")
    }

    @Test func weeklyResetUnderAnHourShowsMinutesRoundedUp() {
        let now = date(2026, 12, 18, 12)
        #expect(Formatting.weeklyReset(now.addingTimeInterval(1), now: now, calendar: Self.cal) == "in 1 Min.")
        #expect(Formatting.weeklyReset(now.addingTimeInterval(59 * 60), now: now, calendar: Self.cal) == "in 59 Min.")
        #expect(Formatting.weeklyReset(now.addingTimeInterval(59 * 60 + 10), now: now, calendar: Self.cal) == "in 60 Min.")
    }

    @Test func weeklyResetUnderADayShowsHours() {
        let now = date(2026, 12, 18, 12)
        #expect(Formatting.weeklyReset(now.addingTimeInterval(3600), now: now, calendar: Self.cal) == "in 1 Std.")
        #expect(Formatting.weeklyReset(now.addingTimeInterval(5 * 3600 + 20 * 60), now: now, calendar: Self.cal) == "in 5 Std.")
        #expect(Formatting.weeklyReset(now.addingTimeInterval(23 * 3600 + 10 * 60), now: now, calendar: Self.cal) == "in 23 Std.")
    }

    @Test func weeklyResetFromADayShowsDateAndTime() {
        let now = date(2026, 12, 18, 19)
        #expect(Formatting.weeklyReset(date(2026, 12, 19, 19), now: now, calendar: Self.cal) == "19.12. 19:00")
        #expect(Formatting.weeklyReset(date(2026, 12, 21, 9, 5), now: now, calendar: Self.cal) == "21.12. 09:05")
        #expect(Formatting.weeklyReset(date(2027, 1, 3, 7), now: now, calendar: Self.cal) == "03.01. 07:00")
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

    // MARK: statistics

    @Test func rangeLabelsMatchSegments() {
        #expect(StatsRange.allCases.map(Formatting.rangeLabel) == ["7 T", "14 T", "30 T", "Gesamt"])
    }

    @Test func totalLabelFollowsRange() {
        #expect(Formatting.totalLabel(.d14, firstBucket: date(2026, 12, 5), calendar: Self.cal) == "Gegenwert 14 T")
        #expect(Formatting.totalLabel(.d7, firstBucket: nil, calendar: Self.cal) == "Gegenwert 7 T")
    }

    @Test func totalLabelForAllUsesFirstBucket() {
        #expect(Formatting.totalLabel(.all, firstBucket: date(2026, 3, 1), calendar: Self.cal) == "Gegenwert seit 1. März")
        #expect(Formatting.totalLabel(.all, firstBucket: date(2025, 9, 1), calendar: Self.cal) == "Gegenwert seit 1. Sept.")
        #expect(Formatting.totalLabel(.all, firstBucket: nil, calendar: Self.cal) == "Gegenwert")
    }

    @Test func maxDayLabelIsZeroPaddedDate() {
        #expect(Formatting.maxDayLabel(date(2026, 11, 14), calendar: Self.cal) == "teuerster Tag · 14.11.")
        #expect(Formatting.maxDayLabel(date(2026, 3, 5), calendar: Self.cal) == "teuerster Tag · 05.03.")
        #expect(Formatting.maxDayLabel(nil, calendar: Self.cal) == "teuerster Tag")
    }

    @Test func monthNamesAreGerman() {
        #expect(Formatting.monthShort(date(2026, 3, 1), calendar: Self.cal) == "Mär")
        #expect(Formatting.monthShort(date(2026, 12, 1), calendar: Self.cal) == "Dez")
        #expect(Formatting.monthName(date(2026, 12, 1), calendar: Self.cal) == "Dezember")
        #expect(Formatting.monthTitle(date(2026, 11, 1), calendar: Self.cal) == "Nov 2026")
    }

    @Test func dayTitleHasWeekdayDayAndMonth() {
        #expect(Formatting.dayTitle(date(2026, 12, 15), calendar: Self.cal) == "Di 15. Dez")
    }

    @Test func isoWeekUsesIsoRules() {
        #expect(Formatting.isoWeek(date(2026, 12, 18), calendar: Self.cal) == 51)
        #expect(Formatting.isoWeek(date(2027, 1, 1), calendar: Self.cal) == 53) // Fri 1 Jan 2027 belongs to 2026-W53
        #expect(Formatting.isoWeek(date(2026, 9, 14), calendar: Self.cal) == 38)
    }
}
