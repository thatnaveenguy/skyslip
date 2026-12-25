import Foundation
import XCTest
@testable import DailyCore

final class ReleaseScheduleTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: zone)!
        return cal
    }

    private func utc(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    private func makeFeed(dates: [String]) -> Feed {
        let days = dates.map { date in
            Feed.Day(
                date: date,
                sections: [
                    Feed.Section(
                        heading: "Top story",
                        shades: ["#2C47D8"],
                        ink: "#FFFFFF",
                        items: [
                            Feed.Item(
                                kind: "story",
                                title: "Story for \(date)",
                                gist: "Gist",
                                handle: "author",
                                url: URL(string: "https://x.com/author/status/1")!,
                                extras: []
                            )
                        ]
                    )
                ]
            )
        }
        return Feed(version: 1, days: days)
    }

    // MARK: - Release gate across major timezones

    func testSanFranciscoMondayEveningHoldsTuesdayAndKeepsMondayAsToday() {
        let sf = calendar("America/Los_Angeles")
        let feed = makeFeed(dates: ["2026-12-01", "2026-11-30"])
        // Mon 30 Nov, 8:15 PM PST = Tue 1 Dec, 04:15 UTC
        let now = utc("2026-12-01T04:15:00Z")

        let snap = PopPolicy.releasedFeed(from: feed, at: now, calendar: sf)
        XCTAssertEqual(snap.visible?.days.map(\.date), ["2026-11-30"])
        XCTAssertEqual(snap.heldDay?.date, "2026-12-01")
        XCTAssertEqual(snap.nextRelease, utc("2026-12-01T17:00:00Z"), "Tue 9:00 AM PST")
        XCTAssertNil(snap.waitingStatus, "Monday is still today in SF, so no waiting cue")
    }

    func testNewYorkTuesdayEarlyMorningHoldsTuesdayWithNineAMWaitingCue() {
        let ny = calendar("America/New_York")
        let feed = makeFeed(dates: ["2026-12-01", "2026-11-30"])
        // Tue 1 Dec, 7:30 AM EST = 12:30 UTC
        let now = utc("2026-12-01T12:30:00Z")

        let snap = PopPolicy.releasedFeed(from: feed, at: now, calendar: ny)
        XCTAssertEqual(snap.visible?.days.map(\.date), ["2026-11-30"])
        XCTAssertEqual(snap.nextRelease, utc("2026-12-01T14:00:00Z"), "Tue 9:00 AM EST")
        XCTAssertEqual(snap.waitingStatus, WaitingStatus(waitingForDate: "2026-12-01", isHeldForNineAM: true, isYesterday: true))
        XCTAssertEqual(snap.waitingStatus?.label, "Tue · 9:00 AM")
    }

    func testSanFranciscoTuesdayNineAMReleasesTuesdayAndClearsWaitingCue() {
        let sf = calendar("America/Los_Angeles")
        let feed = makeFeed(dates: ["2026-12-01", "2026-11-30"])
        // Tue 1 Dec, 9:00 AM PST = 17:00 UTC
        let now = utc("2026-12-01T17:00:00Z")

        let snap = PopPolicy.releasedFeed(from: feed, at: now, calendar: sf)
        XCTAssertEqual(snap.visible?.days.map(\.date), ["2026-12-01", "2026-11-30"])
        XCTAssertNil(snap.heldDay)
        XCTAssertNil(snap.nextRelease)
        XCTAssertNil(snap.waitingStatus)
    }

    func testIndiaEarlyMorningBeforePublishShowsSoonCue() {
        let india = calendar("Asia/Kolkata")
        let feed = makeFeed(dates: ["2026-11-30", "2026-11-29"])
        // Tue 1 Dec, 7:30 AM IST = 02:00 UTC
        let now = utc("2026-12-01T02:00:00Z")

        let snap = PopPolicy.releasedFeed(from: feed, at: now, calendar: india)
        XCTAssertEqual(snap.visible?.days.map(\.date), ["2026-11-30", "2026-11-29"])
        XCTAssertNil(snap.heldDay)
        XCTAssertEqual(snap.waitingStatus, WaitingStatus(waitingForDate: "2026-12-01", isHeldForNineAM: false, isYesterday: true))
        XCTAssertEqual(snap.waitingStatus?.label, "Tue · soon")
    }

    func testIndiaAfterEightFortyFiveMergeHoldsUntilNineAMSharp() {
        let india = calendar("Asia/Kolkata")
        let feed = makeFeed(dates: ["2026-12-01", "2026-11-30"])
        // Tue 1 Dec, 8:50 AM IST = 03:20 UTC
        let beforeNine = utc("2026-12-01T03:20:00Z")
        let snapBefore = PopPolicy.releasedFeed(from: feed, at: beforeNine, calendar: india)
        XCTAssertEqual(snapBefore.visible?.days.map(\.date), ["2026-11-30"])
        XCTAssertEqual(snapBefore.nextRelease, utc("2026-12-01T03:30:00Z"), "Tue 9:00 AM IST")
        XCTAssertEqual(snapBefore.waitingStatus?.label, "Tue · 9:00 AM")

        // Tue 1 Dec, 9:00 AM IST = 03:30 UTC
        let atNine = utc("2026-12-01T03:30:00Z")
        let snapAtNine = PopPolicy.releasedFeed(from: feed, at: atNine, calendar: india)
        XCTAssertEqual(snapAtNine.visible?.days.map(\.date), ["2026-12-01", "2026-11-30"])
        XCTAssertNil(snapAtNine.waitingStatus)
    }

    func testLondonBeforeNineAMHoldsTuesday() {
        let london = calendar("Europe/London")
        let feed = makeFeed(dates: ["2026-12-01", "2026-11-30"])
        // Tue 1 Dec, 7:30 AM GMT
        let snap = PopPolicy.releasedFeed(from: feed, at: utc("2026-12-01T07:30:00Z"), calendar: london)
        XCTAssertEqual(snap.visible?.days.map(\.date), ["2026-11-30"])
        XCTAssertEqual(snap.nextRelease, utc("2026-12-01T09:00:00Z"))
        XCTAssertEqual(snap.waitingStatus?.label, "Tue · 9:00 AM")
    }

    func testEastOfIndiaReleasesImmediatelyOnPublish() {
        let feed = makeFeed(dates: ["2026-12-01", "2026-11-30"])
        // Published at 03:20 UTC = 11:20 SGT / 12:20 JST / 14:20 AEDT
        let published = utc("2026-12-01T03:20:00Z")
        for zone in ["Asia/Singapore", "Asia/Tokyo", "Australia/Sydney"] {
            let snap = PopPolicy.releasedFeed(from: feed, at: published, calendar: calendar(zone))
            XCTAssertEqual(snap.visible?.days.map(\.date), ["2026-12-01", "2026-11-30"], zone)
            XCTAssertNil(snap.waitingStatus, zone)
        }
    }

    func testTwoDayGapDoesNotClaimYesterday() {
        let india = calendar("Asia/Kolkata")
        let feed = makeFeed(dates: ["2026-11-30"])
        // Wed 2 Dec, 7:30 AM IST (latest is still Monday, two days ago)
        let now = utc("2026-12-02T02:00:00Z")
        let snap = PopPolicy.releasedFeed(from: feed, at: now, calendar: india)
        XCTAssertEqual(snap.waitingStatus, WaitingStatus(waitingForDate: "2026-12-02", isHeldForNineAM: false, isYesterday: false))
        XCTAssertEqual(snap.waitingStatus?.label, "Wed · soon")
    }

    func testAcrossDaylightSavingSpringForward() {
        // US clocks spring forward at 2:00 AM on 8 March 2026; 9:00 AM EDT = 13:00 UTC.
        let ny = calendar("America/New_York")
        let feed = makeFeed(dates: ["2026-03-08", "2026-03-07"])
        let snap = PopPolicy.releasedFeed(from: feed, at: utc("2026-03-08T03:40:00Z"), calendar: ny)
        XCTAssertEqual(snap.nextRelease, utc("2026-03-08T13:00:00Z"))
    }

    // MARK: - Poll schedule

    func testPollsEvery30MinutesOnceTodayIsFetched() {
        let india = calendar("Asia/Kolkata")
        let now = utc("2026-12-01T03:35:00Z") // 9:05 AM IST
        let next = PopPolicy.nextPollTime(after: now, latestFetchedDay: "2026-12-01", calendar: india)
        XCTAssertEqual(next.date, now.addingTimeInterval(30 * 60))
        XCTAssertFalse(next.isTight)
    }

    func testCapsPreMorningPollAtEightFiftyLocalToCatchPreNinePublish() {
        let india = calendar("Asia/Kolkata")
        // 8:35 AM IST = 03:05 UTC; 30 min later would be 9:05 AM, so cap at 8:50 AM (03:20 UTC).
        let now = utc("2026-12-01T03:05:00Z")
        let next = PopPolicy.nextPollTime(after: now, latestFetchedDay: "2026-11-30", calendar: india)
        XCTAssertEqual(next.date, utc("2026-12-01T03:20:00Z"))
        XCTAssertTrue(next.isTight)
    }

    func testPollsEvery5MinutesWhileWaitingAfterEightFortyFive() {
        let singapore = calendar("Asia/Singapore")
        // 10:00 AM SGT = 02:00 UTC; Tuesday hasn't published yet.
        let now = utc("2026-12-01T02:00:00Z")
        let next = PopPolicy.nextPollTime(after: now, latestFetchedDay: "2026-11-30", calendar: singapore)
        XCTAssertEqual(next.date, now.addingTimeInterval(5 * 60))
        XCTAssertTrue(next.isTight)
    }

    func testNextMidnightIsOneSecondIntoNextLocalDay() {
        let sf = calendar("America/Los_Angeles")
        // Mon 30 Nov, 8:15 PM PST = Tue 1 Dec, 04:15 UTC
        let now = utc("2026-12-01T04:15:00Z")
        // Next local midnight is Tue 1 Dec, 00:00:01 PST = 08:00:01 UTC
        XCTAssertEqual(PopPolicy.nextMidnight(after: now, calendar: sf), utc("2026-12-01T08:00:01Z"))
    }
}
