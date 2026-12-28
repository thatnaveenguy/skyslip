import XCTest
@testable import DailyCore

final class UpdateOfferTests: XCTestCase {
    func testReadsTheNotesWithTheirIcons() {
        let offer = UpdateOffer(version: "1.0.12", markdown: """
        - **Save posts.** Click the bookmark. <!-- icon: bookmark -->
        - **Every shortcut.** Press ?.
        """)
        XCTAssertEqual(offer.notes, [
            .init(title: "Save posts", text: "Click the bookmark.", icon: "bookmark"),
            .init(title: "Every shortcut", text: "Press ?.", icon: WhatsNew.defaultIcon),
        ])
    }

    func testAVersionWithoutReadableNotesIsStillOffered() {
        for markdown in [nil, "", "Fixes and improvements"] {
            let offer = UpdateOffer(version: "1.0.12", markdown: markdown)
            XCTAssertEqual(offer.version, "1.0.12")
            XCTAssertEqual(offer.notes, [])
        }
    }

    func testLaterLastsTheDayAndOnlyForThatVersion() {
        let later = UpdateLater(version: "1.0.12", day: "2026-12-28")
        XCTAssertTrue(later.hides("1.0.12", on: "2026-12-28"))
        XCTAssertFalse(later.hides("1.0.12", on: "2026-12-29"))
        XCTAssertFalse(later.hides("1.0.13", on: "2026-12-28"))
    }

    func testPreferencesRememberLaterSkippedAndAnEarlierLaunch() throws {
        let name = "UpdateOfferTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults: defaults)
        XCTAssertNil(preferences.updateLater)
        XCTAssertNil(preferences.skippedUpdate)
        XCTAssertFalse(preferences.hasLaunchedBefore)

        let later = UpdateLater(version: "1.0.12", day: "2026-12-28")
        preferences.updateLater = later
        preferences.skippedUpdate = "1.0.12"
        XCTAssertEqual(Preferences(defaults: defaults).updateLater, later)
        XCTAssertEqual(Preferences(defaults: defaults).skippedUpdate, "1.0.12")
        preferences.updateLater = nil
        XCTAssertNil(preferences.updateLater)

        XCTAssertTrue(preferences.isFirstLaunch())
        XCTAssertTrue(preferences.hasLaunchedBefore)
    }
}
