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
    /// Why we cancelled the task ourselves, if we did.
    private var stopped: Stop?

    private enum Stop { case insecureRedirect, tooLarge, bodyNotNeeded }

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
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let target = request.url, target.isSafeHTTPS else {
            stopped = .insecureRedirect
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        self.response = response
        let status = (response as? HTTPURLResponse)?.statusCode
        if stopped == nil, status == 200, response.url?.isSafeHTTPS == true {
            if response.expectedContentLength > Int64(maxBytes) {
                stopped = .tooLarge
            } else if response.expectedContentLength > 0 {
                body.reserveCapacity(Int(response.expectedContentLength))
            }
        } else if stopped == nil, status != 304 {
            // An error page or a sign-in page. A 304 has no body, so it's left
            // to finish, which keeps the connection for the next check.
            stopped = .bodyNotNeeded
        }
        completionHandler(stopped == nil ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard stopped == nil else { return }
        // Counted after decompression, so a small gzip can't grow past it either.
        guard body.count + data.count <= maxBytes else {
            stopped = .tooLarge
            body = Data()
            dataTask.cancel()
            return
        }
        body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result: Swift.Result<(Data, URLResponse), Error>
        switch (stopped, response) {
        case (.insecureRedirect, _): result = .failure(FeedClient.FetchError.insecureURL)
        case (.tooLarge, _): result = .failure(FeedClient.FetchError.responseTooLarge)
        case (.bodyNotNeeded, let response?): result = .success((Data(), response))
        case (nil, let response?) where error == nil: result = .success((body, response))
        default: result = .failure(error ?? URLError(.badServerResponse))
        }
        continuation?.resume(with: result)
        continuation = nil
    }
}

/// Fetches the feed. Sends the last ETag so an unchanged feed costs an empty
/// `304 Not Modified`, and keeps the last good copy on disk so the notch still
/// works offline or when the network is slow to come back after wake.
public final class FeedClient: @unchecked Sendable {
    /// Upper bound on `latest.json` (normally ~15 KB), guarding against
    /// unbounded memory/disk usage from a misbehaving server.
    public static let maxResponseBytes = 2 * 1024 * 1024

    public enum FetchError: Error, Equatable {
        case http(Int)
        case insecureURL
        case responseTooLarge
    }

    public struct Result: Equatable, Sendable {
        public let feed: Feed
        /// False when the server said 304 and the cached copy was used.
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
        guard Self.fileSize(at: cacheFile).map({ $0 <= Self.maxResponseBytes }) ?? false,
              let data = try? Data(contentsOf: cacheFile),
              data.count <= Self.maxResponseBytes
        else { return nil }
        return try? Feed.decode(data)
    }

    public func fetch() async throws -> Result {
        #if DEBUG
        if url.isFileURL {
            if let size = Self.fileSize(at: url), size > Self.maxResponseBytes {
                throw FetchError.responseTooLarge
            }
            let data = try Data(contentsOf: url)
            guard data.count <= Self.maxResponseBytes else { throw FetchError.responseTooLarge }
            return Result(feed: try Feed.decode(data), changed: true)
        }
        #endif

        guard url.isSafeHTTPS else { throw FetchError.insecureURL }

        let cachedFeed = cached()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        if let etag = preferences.etag, cachedFeed != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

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
        do {
            try FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: cacheFile, options: .atomic)
            preferences.etag = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
        } catch {
            // Don't store an ETag for a copy we couldn't cache on disk.
            preferences.etag = nil
        }
        return Result(feed: feed, changed: true)
    }

    private static func fileSize(at url: URL) -> Int? {
        try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    }
}
