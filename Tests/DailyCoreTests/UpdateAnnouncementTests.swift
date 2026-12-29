import XCTest
@testable import DailyCore

final class UpdateAnnouncementTests: XCTestCase {
    private func shouldCheck(_ announced: String?, running: String = "1.0.9", lastChecked: String? = nil) -> Bool {
        UpdateAnnouncement.shouldCheck(announced: announced, running: running, lastChecked: lastChecked)
    }

    func testChecksOnlyForANewerVersion() {
        XCTAssertTrue(shouldCheck("1.0.10"), "compared as numbers, not text")
        XCTAssertFalse(shouldCheck("1.0.9"))
        XCTAssertFalse(shouldCheck("1.0.8"), "a feed built before this release")
    }

    func testChecksOnceForEachVersion() {
        XCTAssertFalse(shouldCheck("1.0.10", lastChecked: "1.0.10"))
        XCTAssertTrue(shouldCheck("1.0.11", lastChecked: "1.0.10"))
    }

    func testAMissingOrOddVersionIsLeftToTheDailyCheck() {
        XCTAssertFalse(shouldCheck(nil))
        XCTAssertFalse(shouldCheck(""))
        XCTAssertFalse(shouldCheck("v1.0.10"))
        XCTAssertFalse(shouldCheck("1.0.10", running: "?"))
    }
}
