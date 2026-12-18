import Foundation

/// Display strings shared by the menu bar label and the popover.
public enum Formatting {
    /// USD with German separators and a leading dollar sign: `$1.234,50`.
    public static func money(_ usd: Double) -> String {
        "$" + usd.formatted(.number.precision(.fractionLength(2)).grouping(.automatic)
            .locale(Locale(identifier: "de_DE")))
    }

    /// Rounded whole percent, German style with a space: `84 %`.
    public static func percent(_ value: Double) -> String {
        "\(Int(value.rounded())) %"
    }

    /// `HH:mm` in the calendar's time zone.
    public static func clock(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour!, c.minute!)
    }

    private static let weekdays = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]

    /// Reset moment: `HH:mm` when it falls on `now`'s day, otherwise `Mo 09:00`; `–` when unknown.
    public static func reset(_ date: Date?, now: Date, calendar: Calendar) -> String {
        guard let date else { return "–" }
        if calendar.isDate(date, inSameDayAs: now) { return clock(date, calendar: calendar) }
        let weekday = calendar.component(.weekday, from: date) // 1 = Sunday
        return "\(weekdays[weekday - 1]) \(clock(date, calendar: calendar))"
    }

    /// Weekly reset, prominent: `jetzt` when due, `in 40 Min.` under an hour, `in 5 Std.` under a day,
    /// otherwise `21.12. 19:00`; `–` when unknown.
    public static func weeklyReset(_ resetsAt: Date?, now: Date, calendar: Calendar) -> String {
        guard let resetsAt else { return "–" }
        let seconds = resetsAt.timeIntervalSince(now)
        if seconds <= 0 { return "jetzt" }
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        if minutes < 60 { return "in \(minutes) Min." }
        if seconds < 86_400 { return "in \(max(1, Int((seconds / 3600).rounded()))) Std." }
        let c = calendar.dateComponents([.day, .month], from: resetsAt)
        return String(format: "%02d.%02d. ", c.day!, c.month!) + clock(resetsAt, calendar: calendar)
    }

    /// Tile color: Claude accounts in discovery order (2nd one lighter), otherwise the brand color.
    public static func tileColorHex(provider: Provider, claudeIndex: Int) -> String {
        switch provider {
        case .claude: claudeIndex == 1 ? "#E8A07E" : "#D97757"
        case .codex: "#10A37F"
        case .gemini: "#4C8DF6"
        }
    }

    // MARK: Statistics

    /// Segment label of a statistics range: `7 T`, `14 T`, `30 T`, `Gesamt`.
    public static func rangeLabel(_ range: StatsRange) -> String {
        switch range {
        case .d7: "7 T"
        case .d14: "14 T"
        case .d30: "30 T"
        case .all: "Gesamt"
        }
    }

    /// Caption of the total tile: `Gegenwert 14 T`, for `.all` `Gegenwert seit 1. März` (from the first bucket).
    public static func totalLabel(_ range: StatsRange, firstBucket: Date?, calendar: Calendar) -> String {
        guard range == .all else { return "Gegenwert \(rangeLabel(range))" }
        guard let firstBucket else { return "Gegenwert" }
        let c = calendar.dateComponents([.day, .month], from: firstBucket)
        return "Gegenwert seit \(c.day!). \(monthsMedium[c.month! - 1])"
    }

    /// Caption of the most-expensive-day tile: `teuerster Tag · 14.11.`, without a day just `teuerster Tag`.
    public static func maxDayLabel(_ date: Date?, calendar: Calendar) -> String {
        guard let date else { return "teuerster Tag" }
        let c = calendar.dateComponents([.day, .month], from: date)
        return String(format: "teuerster Tag · %02d.%02d.", c.day!, c.month!)
    }

    private static let monthsShort = ["Jan", "Feb", "Mär", "Apr", "Mai", "Jun", "Jul", "Aug", "Sep", "Okt", "Nov", "Dez"]
    private static let monthsMedium = ["Jan.", "Feb.", "März", "Apr.", "Mai", "Juni", "Juli", "Aug.", "Sept.", "Okt.",
                                       "Nov.", "Dez."]
    private static let monthsFull = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September",
                                     "Oktober", "November", "Dezember"]

    /// Axis label for a month bucket: `Mär`.
    public static func monthShort(_ date: Date, calendar: Calendar) -> String {
        monthsShort[calendar.component(.month, from: date) - 1]
    }

    /// Full German month name: `Dezember`.
    public static func monthName(_ date: Date, calendar: Calendar) -> String {
        monthsFull[calendar.component(.month, from: date) - 1]
    }

    /// Tooltip title of a day: `Di 15. Dez`.
    public static func dayTitle(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.weekday, .day, .month], from: date)
        return "\(weekdays[c.weekday! - 1]) \(c.day!). \(monthsShort[c.month! - 1])"
    }

    /// Tooltip title of a month bucket: `Nov 2026`.
    public static func monthTitle(_ date: Date, calendar: Calendar) -> String {
        "\(monthShort(date, calendar: calendar)) \(calendar.component(.year, from: date))"
    }

    /// ISO week number in the calendar's time zone: `46`.
    public static func isoWeek(_ date: Date, calendar: Calendar) -> Int {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        return iso.component(.weekOfYear, from: date)
    }
}
