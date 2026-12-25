import XCTest
@testable import DailyCore

final class BugReportTests: XCTestCase {
    func testTheURLFillsInEveryFieldOfTheBugForm() throws {
        let report = BugReport(appVersion: "0.4.2", macOS: "14.6.1 (23G93)", chip: "Apple silicon", hasNotch: false)
        let url = report.url(repository: URL(string: "https://github.com/owner/repo")!)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))

        XCTAssertEqual(components.host, "github.com")
        XCTAssertEqual(components.path, "/owner/repo/issues/new")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        XCTAssertEqual(query["template"], "bug.yml")
        XCTAssertEqual(query["version"], "0.4.2")
        XCTAssertEqual(query["macos"], "14.6.1 (23G93)")
        XCTAssertEqual(query["mac"], "Apple silicon")
        XCTAssertEqual(query["notch"], "No")
    }

    func testTheFieldIDsMatchTheBugForm() throws {
        // The query names must be the `id`s in .github/ISSUE_TEMPLATE/bug.yml,
        // or GitHub opens the form empty.
        let form = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".github/ISSUE_TEMPLATE/bug.yml")
        let yaml = try String(contentsOf: form, encoding: .utf8)
        for id in ["version", "macos", "mac", "notch"] {
            XCTAssertTrue(yaml.contains("id: \(id)\n"), "bug.yml has no field with id: \(id)")
        }
    }

    func testThisMacIsDescribed() {
        XCTAssertFalse(BugReport.currentMacOS.isEmpty)
        XCTAssertFalse(BugReport.currentMacOS.contains("Version"))
    }
}
