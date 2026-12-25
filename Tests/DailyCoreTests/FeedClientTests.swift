import Foundation
import XCTest
@testable import DailyCore

/// Serves canned responses and records the requests made.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var responses: [(status: Int, headers: [String: String], body: Data, responseURL: URL?, redirectTo: URL?)] = []
    nonisolated(unsafe) static var requests: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        let next = Self.responses.removeFirst()
        let response = HTTPURLResponse(url: next.responseURL ?? request.url!, statusCode: next.status, httpVersion: "HTTP/1.1", headerFields: next.headers)!
        if let target = next.redirectTo {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: next.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class FeedClientTests: XCTestCase {
    private var cache: URL!
    private var preferences: Preferences!
    private var client: FeedClient!
    private let url = URL(string: "https://skyslip.thecuriousengineer.dev/latest.json")!

    override func setUpWithError() throws {
        cache = FileManager.default.temporaryDirectory.appendingPathComponent("daily-\(UUID().uuidString)")
        let suite = "daily-client-\(UUID().uuidString)"
        preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        client = FeedClient(url: url, preferences: preferences, cacheDirectory: cache, session: URLSession(configuration: config))
        StubProtocol.requests = []
        StubProtocol.responses = []
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: cache)
    }

    private func fixture() throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "latest", withExtension: "json", subdirectory: "Fixtures")))
    }

    func testFirstFetchSavesTheFeedAndItsETag() async throws {
        StubProtocol.responses = [(200, ["ETag": "\"abc\""], try fixture(), nil, nil)]
        let result = try await client.fetch()
        XCTAssertTrue(result.changed)
        XCTAssertEqual(result.feed.latest.date, "2026-11-29")
        XCTAssertEqual(preferences.etag, "\"abc\"")
        XCTAssertNil(StubProtocol.requests[0].value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(client.cached()?.latest.date, "2026-11-29", "kept for offline use")
    }

    func testAnUnchangedFeedIsA304AndUsesTheCachedCopy() async throws {
        StubProtocol.responses = [(200, ["ETag": "\"abc\""], try fixture(), nil, nil), (304, [:], Data(), nil, nil)]
        _ = try await client.fetch()
        let second = try await client.fetch()
        XCTAssertFalse(second.changed)
        XCTAssertEqual(second.feed.latest.date, "2026-11-29")
        XCTAssertEqual(StubProtocol.requests[1].value(forHTTPHeaderField: "If-None-Match"), "\"abc\"")
    }

    func testAServerErrorThrowsAndKeepsTheLastGoodCopy() async throws {
        StubProtocol.responses = [(200, ["ETag": "\"abc\""], try fixture(), nil, nil), (503, [:], Data(), nil, nil)]
        _ = try await client.fetch()
        do {
            _ = try await client.fetch()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FeedClient.FetchError, .http(503))
        }
        XCTAssertEqual(client.cached()?.latest.date, "2026-11-29")
    }

    func testCorruptCacheOmitsETagAndRecoversWithFreshFetch() async throws {
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data("not valid json".utf8).write(to: cache.appendingPathComponent("latest.json"))
        preferences.etag = "\"stale\""

        StubProtocol.responses = [(200, ["ETag": "\"fresh\""], try fixture(), nil, nil)]
        let result = try await client.fetch()
        XCTAssertTrue(result.changed)
        XCTAssertNil(StubProtocol.requests[0].value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(preferences.etag, "\"fresh\"")
        XCTAssertEqual(client.cached()?.latest.date, "2026-11-29")
    }

    func testReadsAFileURLDirectlyInDebugOnly() async throws {
        let file = cache.appendingPathComponent("feed.json")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try fixture().write(to: file)
        let local = FeedClient(url: file, preferences: preferences, cacheDirectory: cache)
        #if DEBUG
        let result = try await local.fetch()
        XCTAssertEqual(result.feed.latest.count, 15)
        #else
        do {
            _ = try await local.fetch()
            XCTFail("expected insecureURL in release")
        } catch {
            XCTAssertEqual(error as? FeedClient.FetchError, .insecureURL)
        }
        #endif
    }

    func testRefusesNonHTTPSNetworkURL() async {
        let insecure = FeedClient(
            url: URL(string: "http://skyslip.thecuriousengineer.dev/latest.json")!,
            preferences: preferences,
            cacheDirectory: cache
        )
        do {
            _ = try await insecure.fetch()
            XCTFail("expected insecureURL")
        } catch {
            XCTAssertEqual(error as? FeedClient.FetchError, .insecureURL)
        }
        XCTAssertTrue(StubProtocol.requests.isEmpty)
    }

    func testRefusesRedirectToNonHTTPSURL() async throws {
        let downgraded = URL(string: "http://skyslip.thecuriousengineer.dev/latest.json")!
        StubProtocol.responses = [(302, ["Location": downgraded.absoluteString], Data(), nil, downgraded)]
        do {
            _ = try await client.fetch()
            XCTFail("expected insecureURL")
        } catch {
            XCTAssertEqual(error as? FeedClient.FetchError, .insecureURL)
        }
        XCTAssertEqual(StubProtocol.requests.count, 1, "must not follow redirect to http://")
        XCTAssertNil(client.cached())
    }

    func testRefusesResponseWhoseFinalURLIsNotHTTPS() async throws {
        let downgraded = URL(string: "http://skyslip.thecuriousengineer.dev/latest.json")!
        StubProtocol.responses = [(200, [:], try fixture(), downgraded, nil)]
        do {
            _ = try await client.fetch()
            XCTFail("expected insecureURL")
        } catch {
            XCTAssertEqual(error as? FeedClient.FetchError, .insecureURL)
        }
        XCTAssertNil(client.cached())
    }

    func testRefusesOversizedResponse() async {
        let huge = Data(repeating: 0x20, count: FeedClient.maxResponseBytes + 1)
        StubProtocol.responses = [(200, [:], huge, nil, nil)]
        do {
            _ = try await client.fetch()
            XCTFail("expected responseTooLarge")
        } catch {
            XCTAssertEqual(error as? FeedClient.FetchError, .responseTooLarge)
        }
        XCTAssertNil(client.cached())
    }

    func testFailedCacheWriteClearsETag() async throws {
        // Blocking file where the cache directory should be forces createDirectory/write to fail.
        try Data().write(to: cache)
        preferences.etag = "\"old\""
        StubProtocol.responses = [(200, ["ETag": "\"new\""], try fixture(), nil, nil)]

        let result = try await client.fetch()
        XCTAssertTrue(result.changed)
        XCTAssertNil(preferences.etag)
    }
}
