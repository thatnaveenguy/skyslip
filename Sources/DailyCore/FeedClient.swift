import Foundation

/// Downloads one reply in chunks and always finishes or cancels its task: a
/// task left with an unread body stays in memory for the life of the app.
/// Rejects redirects that downgrade or leave HTTPS, reads only a body the feed
/// could be in, and stops as soon as that body passes `maxBytes`.
///
/// Its state needs no lock: it's set before the task starts, then only touched
/// on the session's serial delegate queue until the continuation resumes.
private final class FeedDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maxBytes: Int
    private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
    private var body = Data()
    private var response: URLResponse?
    /// How it ends when we cancel the task ourselves.
    private var early: Swift.Result<(Data, URLResponse), Error>?

    private init(maxBytes: Int) {
        self.maxBytes = maxBytes
    }

    /// The reply, with an empty body unless it's a 200 over HTTPS.
    static func run(_ request: URLRequest, in session: URLSession, maxBytes: Int) async throws -> (Data, URLResponse) {
        let download = FeedDownload(maxBytes: maxBytes)
        let task = session.dataTask(with: request)
        task.delegate = download
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                download.continuation = $0
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        request.url?.isSafeHTTPS == true ? request : nil
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        self.response = response
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 200, response.url?.isSafeHTTPS == true {
            if response.expectedContentLength > Int64(maxBytes) {
                early = .failure(FeedClient.FetchError.responseTooLarge)
            } else if response.expectedContentLength > 0 {
                body.reserveCapacity(Int(response.expectedContentLength))
            }
        } else if status != 304 {
            // An error page. A 304 has no body, so it's left to finish, which
            // keeps the connection for the next check.
            early = .success((Data(), response))
        }
        completionHandler(early == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard early == nil else { return }
        // Counted after decompression, so a small gzip can't grow past it either.
        guard body.count + data.count <= maxBytes else {
            early = .failure(FeedClient.FetchError.responseTooLarge)
            dataTask.cancel()
            return
        }
        body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let early {
            continuation?.resume(with: early)
        } else if let response, error == nil {
            continuation?.resume(returning: (body, response))
        } else {
            continuation?.resume(throwing: error ?? URLError(.badServerResponse))
        }
        continuation = nil
    }
}

/// Fetches the feed. Sends the ETags seen for its copy so an unchanged feed costs an
/// empty `304 Not Modified`, and keeps the last good copy on disk so the notch still
/// works offline or when the network is slow to come back after wake.
public final class FeedClient: @unchecked Sendable {
    /// Upper bound on `latest.json` (normally ~40 KB), guarding against
    /// unbounded memory/disk usage from a misbehaving server.
    public static let maxResponseBytes = 2 * 1024 * 1024

    public enum FetchError: Error, Equatable {
        case http(Int)
        case insecureURL
        case responseTooLarge
    }

    public struct Result: Equatable, Sendable {
        public let feed: Feed
        /// False when the server said 304, or sent the cached copy's bytes again.
        public let changed: Bool
    }

    /// The longest one check may take, start to finish. The request's own 20 s
    /// timeout restarts with every byte, so a trickling reply could hold up
    /// polling for days. The feed is about 14 KB gzipped, so it still gets
    /// through at 0.25 KB/s, and the check ends well before the next one
    /// (5 minutes at the soonest).
    static let deadline: TimeInterval = 60

    static func sessionConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        config.timeoutIntervalForResource = deadline
        return config
    }

    private static let defaultSession = URLSession(configuration: sessionConfiguration())

    private let url: URL
    private let session: URLSession
    private let preferences: Preferences
    private let cacheFile: URL

    public init(url: URL, preferences: Preferences, cacheDirectory: URL, session: URLSession? = nil) {
        self.url = url
        self.preferences = preferences
        self.session = session ?? Self.defaultSession
        self.cacheFile = cacheDirectory.appendingPathComponent("latest.json")
    }

    /// The copy from the last successful fetch, if any.
    public func cached() -> Feed? {
        guard let data = try? Data(contentsOf: cacheFile) else { return nil }
        return try? Feed.decode(data)
    }

    public func fetch() async throws -> Result {
        #if DEBUG
        if url.isFileURL {
            return Result(feed: try Feed.decode(Data(contentsOf: url)), changed: true)
        }
        #endif

        guard url.isSafeHTTPS else { throw FetchError.insecureURL }

        let cachedFeed = cached()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        if let etag = preferences.etag, cachedFeed != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        // A refused redirect comes back as its own 3xx, and fails the status check below.
        let (data, response) = try await FeedDownload.run(request, in: session, maxBytes: Self.maxResponseBytes)
        guard let finalURL = response.url, finalURL.isSafeHTTPS else {
            throw FetchError.insecureURL
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 304, let cachedFeed {
            return Result(feed: cachedFeed, changed: false)
        }
        guard status == 200 else { throw FetchError.http(status) }

        let feed = try Feed.decode(data)
        let etag = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
        // The same bytes under another ETag: remember both. With no stored ETag
        // the last write may have failed, so the file may not be what's showing.
        if let known = preferences.etag, data == (try? Data(contentsOf: cacheFile)) {
            if let etag { preferences.etag = Self.adding(etag, to: known) }
            return Result(feed: feed, changed: false)
        }

        // Cleared first, so quitting mid-way can't leave the old copy's ETags on the new one.
        preferences.etag = nil
        do {
            try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cacheFile, options: .atomic)
            preferences.etag = etag
        } catch {
            // Don't store an ETag for a copy we couldn't cache on disk.
        }
        return Result(feed: feed, changed: true)
    }

    /// An `If-None-Match` list with `etag` first, then the newest of `known`, 4 at most.
    static func adding(_ etag: String, to known: String) -> String {
        let quoted = #/(?:W/)?"[^"]*"/#
        // One without quotes can't go in a list, so it's kept alone.
        guard etag.wholeMatch(of: quoted) != nil else { return etag }
        let others = known.matches(of: quoted).map { String($0.output) }.filter { $0 != etag }
        return ([etag] + others.prefix(3)).joined(separator: ", ")
    }
}
