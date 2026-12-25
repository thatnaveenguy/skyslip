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

/// Sends its body piece by piece, with a gap between, until it's done or stopped,
/// and remembers each task weakly.
final class ChunkedProtocol: URLProtocol, @unchecked Sendable {
    struct Reply {
        var status = 200
        /// Without a `Content-Type`, URLSession holds the headers back until it can guess one from the body.
        var headers = ["Content-Type": "application/json"]
        var chunks: [Data] = []
        var gap: TimeInterval = 0
    }
    final class WeakTask { weak var task: URLSessionTask?; init(_ task: URLSessionTask?) { self.task = task } }

    nonisolated(unsafe) static var reply = Reply()
    nonisolated(unsafe) static var sent = 0
    nonisolated(unsafe) static var tasks: [WeakTask] = []
    private static let queue = DispatchQueue(label: "chunked-protocol")
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let reply = Self.reply
        Self.tasks.append(WeakTask(task))
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // A gap first, so a reply refused on its headers is stopped before its body.
        send(reply.chunks[...], gap: reply.gap)
    }

    private func send(_ chunks: ArraySlice<Data>, gap: TimeInterval) {
        Self.queue.asyncAfter(deadline: .now() + gap) { [self] in
            guard !stopped else { return }
            guard let next = chunks.first else {
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            Self.sent += 1
            client?.urlProtocol(self, didLoad: next)
            send(chunks.dropFirst(), gap: gap)
        }
    }

    override func stopLoading() { Self.queue.async { self.stopped = true } }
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

    // MARK: How a request ends

    private func chunkedClient(_ reply: ChunkedProtocol.Reply, deadline: TimeInterval? = nil) -> FeedClient {
        ChunkedProtocol.reply = reply
        ChunkedProtocol.sent = 0
        ChunkedProtocol.tasks = []
        let config = FeedClient.sessionConfiguration()
        config.protocolClasses = [ChunkedProtocol.self]
        if let deadline { config.timeoutIntervalForResource = deadline }
        return FeedClient(url: url, preferences: preferences, cacheDirectory: cache, session: URLSession(configuration: config))
    }

    private func error(from client: FeedClient) async -> Error? {
        do {
            _ = try await client.fetch()
            return nil
        } catch {
            return error
        }
    }

    func testPutsAChunkedBodyBackTogether() async throws {
        let body = try fixture()
        let chunks = stride(from: 0, to: body.count, by: 1000).map { body.subdata(in: $0..<min($0 + 1000, body.count)) }
        let result = try await chunkedClient(.init(chunks: chunks)).fetch()
        XCTAssertEqual(result.feed, try Feed.decode(body))
        XCTAssertEqual(try Data(contentsOf: cache.appendingPathComponent("latest.json")), body)
    }

    func testNoTaskOutlivesItsCheck() async throws {
        let unchanged = chunkedClient(.init(chunks: [try fixture()]))
        _ = try await unchanged.fetch()
        ChunkedProtocol.reply = .init(status: 304)
        for _ in 0..<5 { _ = try await unchanged.fetch() }
        ChunkedProtocol.reply = .init(status: 503, chunks: [Data("busy".utf8)])
        for _ in 0..<5 { _ = await error(from: unchanged) }

        XCTAssertEqual(ChunkedProtocol.tasks.count, 11)
        let giveUp = Date().addingTimeInterval(5)
        while ChunkedProtocol.tasks.contains(where: { $0.task != nil }), Date() < giveUp {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(ChunkedProtocol.tasks.filter { $0.task != nil }.count, 0, "a finished check stays in memory")
    }

    func testStopsAnOversizedBodyWhileItDownloads() async {
        // 20 MB with no Content-Length, 256 KB at a time.
        let chunk = Data(repeating: 0x20, count: 256 * 1024)
        let client = chunkedClient(.init(chunks: Array(repeating: chunk, count: 80), gap: 0.01))
        let error = await error(from: client)
        XCTAssertEqual(error as? FeedClient.FetchError, .responseTooLarge)
        XCTAssertLessThan(ChunkedProtocol.sent, 40, "must stop near the cap, not at the end")
    }

    func testRefusesAnOversizedContentLengthBeforeTheBody() async {
        let reply = ChunkedProtocol.Reply(headers: ["Content-Type": "application/json", "Content-Length": "\(FeedClient.maxResponseBytes + 1)"], chunks: [Data(count: 1000)], gap: 0.5)
        let error = await error(from: chunkedClient(reply))
        XCTAssertEqual(error as? FeedClient.FetchError, .responseTooLarge)
        XCTAssertEqual(ChunkedProtocol.sent, 0)
    }

    func testDoesNotDownloadAnErrorPage() async {
        let error = await error(from: chunkedClient(.init(status: 500, chunks: [Data(count: 1000)], gap: 0.5)))
        XCTAssertEqual(error as? FeedClient.FetchError, .http(500))
        XCTAssertEqual(ChunkedProtocol.sent, 0)
    }

    func testATricklingReplyEndsAtTheDeadline() async {
        XCTAssertEqual(FeedClient.sessionConfiguration().timeoutIntervalForResource, FeedClient.deadline)
        let trickle = ChunkedProtocol.Reply(chunks: Array(repeating: Data([0x20]), count: 100), gap: 0.1)
        let started = Date()
        let error = await error(from: chunkedClient(trickle, deadline: 1))
        XCTAssertEqual((error as? URLError)?.code, .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testCancellingACheckStopsItsDownload() async throws {
        let client = chunkedClient(.init(chunks: Array(repeating: Data([0x20]), count: 100), gap: 0.1))
        let check = Task { try await client.fetch() }
        try await Task.sleep(for: .milliseconds(300))
        check.cancel()
        let started = Date()
        let result = await check.result
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual(($0 as? URLError)?.code, .cancelled) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testACheckCancelledBeforeItStartsStillEnds() async {
        let client = chunkedClient(.init(chunks: Array(repeating: Data([0x20]), count: 100), gap: 0.1))
        let check = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await client.fetch()
        }
        check.cancel()
        let result = await check.result
        XCTAssertThrowsError(try result.get())
    }
}
