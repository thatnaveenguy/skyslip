import Foundation

/// Rejects HTTP redirects that downgrade or leave HTTPS.
private final class HTTPSRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _rejectedInsecureRedirect = false

    var rejectedInsecureRedirect: Bool {
        lock.withLock { _rejectedInsecureRedirect }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let target = request.url, target.isSafeHTTPS else {
            lock.withLock { _rejectedInsecureRedirect = true }
            return nil
        }
        return request
    }
}

/// Fetches the feed. Sends the ETags seen for the cached copy so an unchanged feed
/// costs an empty `304 Not Modified`, and keeps the last good copy on disk so the notch still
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
        /// False when the server said 304, or sent the cached copy's bytes again.
        public let changed: Bool
    }

    private static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: config)
    }()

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

        let redirectDelegate = HTTPSRedirectDelegate()
        let (bytes, response) = try await session.bytes(for: request, delegate: redirectDelegate)
        if redirectDelegate.rejectedInsecureRedirect {
            throw FetchError.insecureURL
        }
        guard let finalURL = response.url, finalURL.isSafeHTTPS else {
            throw FetchError.insecureURL
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 304, let cachedFeed {
            return Result(feed: cachedFeed, changed: false)
        }
        guard status == 200 else { throw FetchError.http(status) }

        if response.expectedContentLength > Int64(Self.maxResponseBytes) {
            throw FetchError.responseTooLarge
        }

        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(Int(response.expectedContentLength))
        }
        for try await byte in bytes {
            if data.count >= Self.maxResponseBytes {
                throw FetchError.responseTooLarge
            }
            data.append(byte)
        }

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

    private static func fileSize(at url: URL) -> Int? {
        try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    }
}
