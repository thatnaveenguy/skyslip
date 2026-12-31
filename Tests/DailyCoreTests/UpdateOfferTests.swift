import XCTest
@testable import DailyCore

final class UpdateOfferTests: XCTestCase {
    func testReadsTheNotesWithTheirIcons() {
        let offer = UpdateOffer(version: "1.0.12", markdown: """
        ## 1.0.12

        - **Save posts.** Click the bookmark. <!-- icon: bookmark -->
        - **Every shortcut.** Press ?.

        ## 1.0.11

        - **Already here.** x.
        """, installed: "1.0.11")
        XCTAssertNil(offer.notes?.since)
        XCTAssertEqual(offer.notes?.releases.map(\.version), ["1.0.12"])
        XCTAssertEqual(offer.notes?.releases.first?.items, [
            .init(title: "Save posts", text: "Click the bookmark.", icon: "bookmark"),
            .init(title: "Every shortcut", text: "Press ?.", icon: WhatsNew.defaultIcon),
        ])
    }

    private let feed = """
    ## 1.0.13

    - **Faster.** a.

    ## 1.0.12

    - **Tap twice.** b.
    - **Typos.** c.

    ## 1.0.11

    - **Save.** d.
    """

    func testSkippedVersionsAreShownWithTheirLabels() {
        let notes = UpdateOffer(version: "1.0.13", markdown: feed, installed: "1.0.11").notes
        XCTAssertEqual(notes?.releases.map(\.version), ["1.0.13", "1.0.12"])
        XCTAssertEqual(notes?.since, "1.0.11")
        XCTAssertEqual(notes?.more, 0)
        // 1.0.10 had no notes of its own
        XCTAssertEqual(UpdateOffer(version: "1.0.13", markdown: feed, installed: "1.0.10").notes?.releases.count, 3)
    }

    func testAVersionWithoutNotesShowsOnlySkippedOnes() {
        // Labelled, as they aren't the offered version's
        let skipped = UpdateOffer(version: "1.0.14", markdown: feed, installed: "1.0.12").notes
        XCTAssertEqual(skipped?.releases.map(\.version), ["1.0.13"])
        XCTAssertEqual(skipped?.since, "1.0.12")
        // Never notes this Mac already has
        XCTAssertNil(UpdateOffer(version: "1.0.14", markdown: feed, installed: "1.0.13").notes)
    }

    func testABuildWithoutAVersionSeesTheOfferedOne() {
        XCTAssertEqual(UpdateOffer(version: "1.0.13", markdown: feed, installed: "dev").notes?.releases.map(\.version), ["1.0.13"])
    }

    func testManySkippedItemsStopAtTheCap() throws {
        let sheet = try WhatsNew.parse(feed).update(from: "1.0.9", to: "1.0.13", cap: 2)
        XCTAssertEqual(sheet?.releases.map(\.items.count), [1, 1])
        XCTAssertEqual(sheet?.more, 2)
    }

    func testCopiesThatReadOneVersionStillDo() throws {
        // 1.0.12 and 1.0.13 put "## Next" above the feed's notes and show the first version
        XCTAssertEqual(try WhatsNew.parse("## Next\n" + feed).releases.first?.version, "1.0.13")
    }

    func testAVersionWithoutReadableNotesIsStillOffered() {
        for markdown in [nil, "", "Fixes and improvements"] {
            let offer = UpdateOffer(version: "1.0.12", markdown: markdown, installed: "1.0.11")
            XCTAssertEqual(offer.version, "1.0.12")
            XCTAssertNil(offer.notes)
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
