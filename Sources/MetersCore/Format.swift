import Foundation

/// the strings the panel and the command line share
public enum Format {
    /// "79%"
    public static func percent(_ used: Double) -> String {
        "\(Int((min(max(used, 0), 1) * 100).rounded()))%"
    }

    /// "now", "38m", "4h 12m" under a day; "Wed 13:00" under a week; "2 Dec" beyond; "" when unknown
    public static func reset(_ date: Date?, now: Date = Date()) -> String {
        guard let date = date.map(minute) else { return "" }
        let seconds = date.timeIntervalSince(now)
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return hoursMinutes(seconds) }
        if seconds < 7 * 86_400 { return weekdayTime.string(from: date) }
        return dayMonth.string(from: date)
    }

    /// an expiry: "13:00" within a day, else "26 Dec"
    public static func until(_ date: Date, now: Date = Date()) -> String {
        let date = minute(date)
        return date.timeIntervalSince(now) < 86_400 ? time.string(from: date) : dayMonth.string(from: date)
    }

    /// "Wednesday 2 December at 13:00"
    public static func resetLong(_ date: Date) -> String {
        let date = minute(date)
        return "\(longDay.string(from: date)) at \(time.string(from: date))"
    }

    static func timeOfRead(_ date: Date) -> String { time.string(from: date) }

    /// "<1m", "14m", "1h 5m"
    public static func elapsed(since start: Date, now: Date = Date()) -> String {
        let seconds = max(now.timeIntervalSince(start), 0)
        if seconds < 60 { return "<1m" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        return hoursMinutes(seconds)
    }

    /// the nearest whole minute
    private static func minute(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded() * 60)
    }

    private static func hoursMinutes(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds / 3600)
        let minutes = Int(seconds.truncatingRemainder(dividingBy: 3600) / 60)
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_CA")
        f.dateFormat = format
        return f
    }

    private static let weekdayTime = formatter("EEE HH:mm")
    private static let dayMonth = formatter("d MMM")
    private static let longDay = formatter("EEEE d MMMM")
    private static let time = formatter("HH:mm")
}

extension UsageWindow {
    /// fraction of the window's time gone, 0...1; nil without both a length and a reset time
    public func elapsed(now: Date = Date()) -> Double? {
        guard let length, length > 0, let resetsAt else { return nil }
        return min(max(1 - resetsAt.timeIntervalSince(now) / length, 0), 1)
    }
}
