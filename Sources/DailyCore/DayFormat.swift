import Foundation
import os

/// Formats a `YYYY-MM-DD` day as a calendar day, the same everywhere (read at
/// noon UTC), in British English.
public enum DayFormat {
    private final class Formatters {
        let parser: DateFormatter
        let weekday: DateFormatter
        let weekdayShort: DateFormatter
        let dayMonth: DateFormatter
        let dayMonthShort: DateFormatter

        init() {
            let utc = TimeZone(identifier: "UTC")
            let enGB = Locale(identifier: "en_GB")

            parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.timeZone = utc
            parser.dateFormat = "yyyy-MM-dd HH:mm"

            func make(_ pattern: String) -> DateFormatter {
                let f = DateFormatter()
                f.locale = enGB
                f.timeZone = utc
                f.setLocalizedDateFormatFromTemplate(pattern)
                return f
            }
            weekday = make("EEEE")
            weekdayShort = make("EEE")
            dayMonth = make("d MMMM")
            dayMonthShort = make("d MMM")
        }
    }

    // DateFormatter isn't thread-safe, so reuse one set behind an unfair lock
    // instead of rebuilding ICU formatters on every SwiftUI render.
    private static let lock = OSAllocatedUnfairLock(uncheckedState: Formatters())

    private static func format(_ day: String, _ formatter: KeyPath<Formatters, DateFormatter>) -> String {
        lock.withLockUnchecked { f in
            guard let date = f.parser.date(from: "\(day) 12:00") else { return day }
            return f[keyPath: formatter].string(from: date)
        }
    }

    /// "Sunday"
    public static func weekday(_ day: String) -> String { format(day, \.weekday) }
    /// "Sat"
    public static func weekdayShort(_ day: String) -> String { format(day, \.weekdayShort) }
    /// "29 November"
    public static func dayMonth(_ day: String) -> String { format(day, \.dayMonth) }
    /// "Sat 28 Nov": a search result's day, small on its row.
    public static func short(_ day: String) -> String { "\(weekdayShort(day)) \(format(day, \.dayMonthShort))" }
    /// The same, with the year when it isn't `today`'s: "Sun 28 Dec 2025".
    public static func short(_ day: String, asOf today: String) -> String {
        day.prefix(4) == today.prefix(4) ? short(day) : "\(short(day)) \(day.prefix(4))"
    }
    /// A link to a day: "Sat" in the week up to `latest`, then "28 Nov", as
    /// the feed can hold several Saturdays.
    public static func link(_ day: String, asOf latest: String) -> String {
        isInWeek(day, upTo: latest) ? weekdayShort(day) : format(day, \.dayMonthShort)
    }
    /// `day` is `latest` or one of the six days before it, so its weekday alone names it.
    public static func isInWeek(_ day: String, upTo latest: String) -> Bool {
        lock.withLockUnchecked { f in
            guard let date = f.parser.date(from: "\(day) 12:00"), let end = f.parser.date(from: "\(latest) 12:00") else { return false }
            return (0..<7 * 86_400).contains(end.timeIntervalSince(date)) // UTC, so every day is 24 hours
        }
    }
}
