import Foundation

/// What the notch shows when today's local edition hasn't been released yet
/// (either it isn't published yet, or it's already downloaded and held for 9am).
public struct WaitingStatus: Equatable, Sendable {
    /// Today's local date (`YYYY-MM-DD`) that the reader is waiting for.
    public let waitingForDate: String
    /// True when `waitingForDate` is already in the feed and held until 9:00 AM local.
    public let isHeldForNineAM: Bool
    /// True when the latest visible day is literally yesterday in local time.
    public let isYesterday: Bool

    public init(waitingForDate: String, isHeldForNineAM: Bool, isYesterday: Bool) {
        self.waitingForDate = waitingForDate
        self.isHeldForNineAM = isHeldForNineAM
        self.isYesterday = isYesterday
    }

    /// Short right-side masthead cue: `"Tue · 9:00 AM"` or `"Tue · soon"`.
    public var label: String {
        let short = DayFormat.weekdayShort(waitingForDate)
        return isHeldForNineAM ? "\(short) · 9:00 AM" : "\(short) · soon"
    }
}

/// The result of applying the local 9:00 AM release schedule to a fetched feed.
public struct ReleaseSnapshot: Equatable, Sendable {
    /// The feed limited to days already released in the reader's timezone.
    public let visible: Feed?
    /// The earliest upcoming 9:00 AM local release among held days, if any.
    public let nextRelease: Date?
    /// The earliest held day waiting for its 9:00 AM release, if any.
    public let heldDay: Feed.Day?
    /// Non-nil when the latest visible day is earlier than the reader's local today.
    public let waitingStatus: WaitingStatus?
}

/// When the notch should release a day and get someone's attention. Kept
/// deliberately quiet: an attention-grabbing surface that pops too often
/// becomes noise and gets quit.
public enum PopPolicy {
    /// Local hour when a day's edition releases (9:00 AM). Editions published
    /// earlier (e.g. evening before in the Americas, pre-dawn in Europe, or
    /// 8:45 AM in India) wait until 9:00 AM on their own local calendar date.
    /// Editions published after 9:00 AM local (East of India) release on arrival.
    public static let releaseHour = 9

    /// Polling interval once today's edition is already downloaded (or before
    /// the morning window).
    public static let regularPollInterval: TimeInterval = 30 * 60

    /// Polling interval while waiting for today's edition from 8:45 AM local
    /// onward, so a fresh publish lands within minutes.
    public static let waitingPollInterval: TimeInterval = 5 * 60

    /// Local time when tighter waiting polls begin (8:45 AM), matching the
    /// daily publish run so India downloads today before 9:00 AM.
    public static let morningPollStartHour = 8
    public static let morningPollStartMinute = 45

    /// One-shot pre-9am catch-up target when waiting before 8:45 AM (8:50 AM).
    public static let morningCatchupMinute = 50

    /// The day hasn't been opened (or hidden for the day) yet. Days are
    /// `YYYY-MM-DD`, so comparing the strings compares the dates.
    public static func isUnread(feedDate: String, lastSeen: String?) -> Bool {
        guard let lastSeen else { return true }
        return feedDate > lastSeen
    }

    /// Pop the top story once per day: only for an unread day it hasn't popped for yet.
    public static func shouldPeek(feedDate: String, lastSeen: String?, lastPeeked: String?) -> Bool {
        guard isUnread(feedDate: feedDate, lastSeen: lastSeen) else { return false }
        guard let lastPeeked else { return true }
        return feedDate > lastPeeked
    }

    /// Formats `date` as `YYYY-MM-DD` in `calendar`'s timezone.
    public static func localDayString(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day else { return "" }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// `YYYY-MM-DD` at 9:00 AM in `calendar`'s timezone.
    public static func releaseTime(for day: String, calendar: Calendar = .current) -> Date? {
        guard let parts = parseDay(day) else { return nil }
        return calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: releaseHour, minute: 0, second: 0))
    }

    /// True once `now` has reached `day` at 9:00 AM in `calendar`'s timezone.
    /// Malformed dates default to released so bad data never hides the feed.
    public static func isReleased(_ day: String, at now: Date, calendar: Calendar = .current) -> Bool {
        guard let release = releaseTime(for: day, calendar: calendar) else { return true }
        return now >= release
    }

    /// Filters a fetched feed to days already released in `calendar`'s timezone,
    /// returning the next scheduled release time and any waiting status cue.
    public static func releasedFeed(from feed: Feed, at now: Date, calendar: Calendar = .current) -> ReleaseSnapshot {
        var released: [Feed.Day] = []
        var held: [Feed.Day] = []
        for day in feed.days {
            if isReleased(day.date, at: now, calendar: calendar) {
                released.append(day)
            } else {
                held.append(day)
            }
        }
        // `feed.days` is newest-first, so `held.last` is the earliest upcoming day.
        let earliestHeld = held.last
        let nextRelease = earliestHeld.flatMap { releaseTime(for: $0.date, calendar: calendar) }
        let visible = released.isEmpty ? nil : Feed(version: feed.version, days: released)
        let status = visible.flatMap {
            waitingStatus(visibleLatest: $0.latest.date, heldDay: earliestHeld?.date, at: now, calendar: calendar)
        }
        return ReleaseSnapshot(visible: visible, nextRelease: nextRelease, heldDay: earliestHeld, waitingStatus: status)
    }

    /// Non-nil when the newest visible edition is older than the reader's local
    /// calendar date (e.g. Tuesday morning before Tuesday's edition releases).
    public static func waitingStatus(visibleLatest: String, heldDay: String?, at now: Date, calendar: Calendar = .current) -> WaitingStatus? {
        let today = localDayString(for: now, calendar: calendar)
        guard !today.isEmpty, visibleLatest < today else { return nil }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now).map { localDayString(for: $0, calendar: calendar) }
        return WaitingStatus(
            waitingForDate: today,
            isHeldForNineAM: heldDay == today,
            isYesterday: visibleLatest == yesterday
        )
    }

    /// When the background timer should next poll `latest.json`.
    /// - Once today's edition is already fetched: every 30 minutes (picks up edits).
    /// - Waiting for today before 8:45 AM local: every 30 minutes, capped at 8:50 AM
    ///   so a publish just before 9am is downloaded in time for the 9:00 AM pop.
    /// - Waiting for today from 8:45 AM local onward: every 5 minutes until it lands.
    public static func nextPollTime(after now: Date, latestFetchedDay: String?, calendar: Calendar = .current) -> (date: Date, isTight: Bool) {
        let today = localDayString(for: now, calendar: calendar)
        if let latestFetchedDay, !today.isEmpty, latestFetchedDay >= today {
            return (now.addingTimeInterval(regularPollInterval), false)
        }

        let comps = calendar.dateComponents([.year, .month, .day], from: now)
        let start = calendar.date(from: DateComponents(
            year: comps.year, month: comps.month, day: comps.day,
            hour: morningPollStartHour, minute: morningPollStartMinute, second: 0
        ))
        let catchup = calendar.date(from: DateComponents(
            year: comps.year, month: comps.month, day: comps.day,
            hour: morningPollStartHour, minute: morningCatchupMinute, second: 0
        ))

        if let start, now >= start {
            return (now.addingTimeInterval(waitingPollInterval), true)
        }
        let regular = now.addingTimeInterval(regularPollInterval)
        if let catchup, catchup > now, catchup < regular {
            return (catchup, true)
        }
        return (regular, false)
    }

    /// One second past next local midnight, so an awake Mac updates `waitingStatus`
    /// when the calendar date rolls over.
    public static func nextMidnight(after now: Date, calendar: Calendar = .current) -> Date? {
        let startOfToday = calendar.startOfDay(for: now)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) else { return nil }
        return tomorrow.addingTimeInterval(1)
    }

    private static func parseDay(_ day: String) -> (year: Int, month: Int, day: Int)? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }
}
