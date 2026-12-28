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
        /// The first of the seven days up to `latest`, kept for `isInWeek`.
        var week: (latest: String, start: String)?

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
            guard let date = noon(day) ?? f.parser.date(from: "\(day) 12:00") else { return day }
            return f[keyPath: formatter].string(from: date)
        }
    }

    /// Noon UTC on a well-formed `YYYY-MM-DD`, worked out by hand: a formatter
    /// takes over 100 times as long to read a day as to write it, and search asks
    /// for every result's day on each key. Nil for anything else (other shapes,
    /// days that don't exist, years before the Gregorian calendar), which the
    /// formatter still decides.
    static func noon(_ day: String) -> Date? {
        var digits = 0, length = 0
        for byte in day.utf8 {
            length += 1
            if length == 5 || length == 8 {
                guard byte == UInt8(ascii: "-") else { return nil }
            } else {
                guard length <= 10, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
                digits = digits * 10 + Int(byte - UInt8(ascii: "0"))
            }
        }
        let (year, month, dayOfMonth) = (digits / 10_000, digits / 100 % 100, digits % 100)
        guard length == 10, year >= 1600, (1...12).contains(month), dayOfMonth >= 1 else { return nil }
        let isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let daysInMonth = month == 2 ? (isLeap ? 29 : 28) : [4, 6, 9, 11].contains(month) ? 30 : 31
        guard dayOfMonth <= daysInMonth else { return nil }

        // Years counted from March, so a leap day falls at the end of one.
        // Not timegm: it's wrong for early years, and about nine times the work.
        let marchYear = month > 2 ? year : year - 1
        let leapDays = marchYear / 4 - marchYear / 100 + marchYear / 400
        let dayOfMarchYear = (153 * ((month + 9) % 12) + 2) / 5 + dayOfMonth - 1
        let daysSince1970 = 365 * marchYear + leapDays + dayOfMarchYear - 719_468
        return Date(timeIntervalSince1970: TimeInterval(daysSince1970 * 86_400 + 43_200))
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
    /// `day` is one of the seven up to `latest`, so its weekday alone names it.
    /// A newer one counts too: a bookmark from a day that's held until 9:00 AM
    /// again, after travelling west. Days sort as text, so only `latest` is ever
    /// read as a date, and only when it changes.
    public static func isInWeek(_ day: String, upTo latest: String) -> Bool {
        lock.withLockUnchecked { f in
            if f.week?.latest != latest {
                let start = f.parser.date(from: "\(latest) 12:00").map { String(f.parser.string(from: $0 - 6 * 86_400).prefix(10)) } // UTC, so every day is 24 hours
                f.week = (latest, start ?? latest)
            }
            return day >= f.week!.start
        }
    }
}
