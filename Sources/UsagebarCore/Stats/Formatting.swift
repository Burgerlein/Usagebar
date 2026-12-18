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

    /// Tile color: Claude accounts in discovery order (2nd one lighter), otherwise the brand color.
    public static func tileColorHex(provider: Provider, claudeIndex: Int) -> String {
        switch provider {
        case .claude: claudeIndex == 1 ? "#E8A07E" : "#D97757"
        case .codex: "#10A37F"
        case .gemini: "#4C8DF6"
        }
    }
}
