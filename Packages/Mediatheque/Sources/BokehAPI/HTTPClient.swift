// Médiathèque
// SPDX-License-Identifier: MIT
// See LICENSE in the project root for the full license text and copyright notice.

import Foundation

/// Transport to the portal. It carries the web session (`PHPSESSID` cookie),
/// which is enough for the `/api/user/*` JSON API as well as the account pages.
public actor HTTPClient {
    public static let villejuifBaseURL = URL(string: "https://mediatheque.villejuif.fr")!

    public nonisolated let baseURL: URL
    private let session: URLSession
    /// The session's cookies (`PHPSESSID`, BunkerWeb's). Shared with the image loader, so that images
    /// from the portal are sent the same cookies as its pages, as in a browser.
    public nonisolated let cookieStorage: HTTPCookieStorage
    private let userAgent: String
    private let solveChallenge: ChallengeSolver
    /// Pause before the single retry of a read the overloaded portal turned away.
    private let busyRetryDelay: Duration
    /// Shared by the requests that hit the challenge at the same time, so it's solved only once.
    private var pendingChallenge: Task<Void, Error>?
    /// Bumped by each solved challenge: a request sent before the last solve only needs a replay.
    private var challengeGeneration = 0

    /// Solves the BunkerWeb challenge at the given URL and returns the cookies to keep.
    public typealias ChallengeSolver = @Sendable (
        _ url: URL, _ userAgent: String, _ cookies: [HTTPCookie]
    ) async throws -> [HTTPCookie]

    /// `configuration` is ephemeral by default (session cookie in memory only); tests pass one
    /// whose `protocolClasses` answer with captured pages instead of the network.
    public init(
        baseURL: URL = HTTPClient.villejuifBaseURL,
        userAgent: String = HTTPClient.defaultUserAgent,
        configuration: URLSessionConfiguration = .ephemeral,
        busyRetryDelay: Duration = .milliseconds(1500),
        solveChallenge: @escaping ChallengeSolver = { url, userAgent, cookies in
            try await BunkerWebChallenge.solve(url: url, userAgent: userAgent, cookies: cookies)
        }
    ) {
        self.baseURL = baseURL
        self.userAgent = userAgent
        self.busyRetryDelay = busyRetryDelay
        self.solveChallenge = solveChallenge
        // We keep the in-memory storage of the ephemeral configuration:
        // a hand-made `HTTPCookieStorage()` instance doesn't retain any cookie.
        let cookieStorage = configuration.httpCookieStorage ?? HTTPCookieStorage()
        configuration.httpCookieAcceptPolicy = .always
        // Some pages (the agenda) take close to 20 s when the portal is under load.
        configuration.timeoutIntervalForRequest = 30
        // The portal handles a session's requests one at a time and runs short of database
        // connections under load: a few connections are enough and spare it bursts.
        configuration.httpMaximumConnectionsPerHost = 3
        configuration.httpAdditionalHeaders = [
            "User-Agent": userAgent,
            "Accept-Language": "fr-FR,fr;q=0.9"
        ]
        self.cookieStorage = cookieStorage
        session = URLSession(configuration: configuration)
    }

    /// Safari's own: the portal tunes its pages to the browser it recognizes.
    public static let defaultUserAgent = SafariUserAgent.current

    // MARK: Requests

    public func data(for endpoint: Endpoint) async throws -> Data {
        do {
            return try await attempt(endpoint)
        } catch BokehError.serverBusy where endpoint.method == .get {
            // Load spikes are short: one more try after a pause, with jitter so that the requests
            // turned away together don't all come back at the same moment. Never for a POST,
            // which may have been carried out.
            try await Task.sleep(for: busyRetryDelay * Double.random(in: 1...1.5))
            return try await attempt(endpoint)
        }
    }

    private func attempt(_ endpoint: Endpoint) async throws -> Data {
        let generation = challengeGeneration
        var (data, http) = try await response(for: endpoint)
        if let challengeURL = Self.challengeURL(of: http) {
            // BunkerWeb wants to check we're a browser: solve it (unless another request
            // already did while this one was in flight), then replay the request once.
            if generation == challengeGeneration {
                try await passChallenge(at: challengeURL)
            }
            (data, http) = try await response(for: endpoint)
            if Self.challengeURL(of: http) != nil { throw BokehError.challengeFailed }
        }
        if http.url?.path.hasPrefix("/auth/login") == true, endpoint.pathSegments.first != "auth" {
            // A protected page redirected us to sign-in.
            throw BokehError.unauthorized
        }
        if BokehError.isServerBusy(status: http.statusCode, body: data) {
            throw BokehError.serverBusy
        }
        guard (200..<400).contains(http.statusCode) else {
            throw BokehError.http(status: http.statusCode)
        }
        if http.mimeType == "application/json" || endpoint.isAjax, let error = BokehError.from(json: data) {
            throw error
        }
        return data
    }

    public func decode<T: Decodable & Sendable>(_ type: T.Type, from endpoint: Endpoint) async throws -> T {
        let data = try await data(for: endpoint)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw BokehError.unexpectedFormat("\(T.self) : \(error)")
        }
    }

    public func string(for endpoint: Endpoint) async throws -> String {
        let data = try await data(for: endpoint)
        return String(decoding: data, as: UTF8.self)
    }

    private func response(for endpoint: Endpoint) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request(for: endpoint))
        guard let http = response as? HTTPURLResponse else {
            throw BokehError.unexpectedFormat("réponse non HTTP")
        }
        return (data, http)
    }

    // MARK: BunkerWeb challenge

    /// The challenge page the request was redirected to, if any.
    private static func challengeURL(of response: HTTPURLResponse) -> URL? {
        guard let url = response.url, url.path() == BunkerWebChallenge.path else { return nil }
        return url
    }

    private func passChallenge(at url: URL) async throws {
        if let pendingChallenge {
            return try await pendingChallenge.value
        }
        let task = Task { [cookieStorage, userAgent, solveChallenge, baseURL] in
            let cookies = try await solveChallenge(url, userAgent, cookieStorage.cookies(for: baseURL) ?? [])
            cookieStorage.setCookies(cookies, for: baseURL, mainDocumentURL: nil)
        }
        pendingChallenge = task
        defer { pendingChallenge = nil }
        try await task.value
        challengeGeneration += 1
    }

    // MARK: Session

    /// Web session cookies, to inject into a `WKWebView` for digital SSO.
    public func sessionCookies() -> [HTTPCookie] {
        cookieStorage.cookies(for: baseURL) ?? []
    }

    public var hasSessionCookie: Bool {
        sessionCookies().contains { $0.name == "PHPSESSID" }
    }

    public func clearSession() {
        cookieStorage.cookies?.forEach(cookieStorage.deleteCookie)
    }

    // MARK: Construction

    nonisolated func request(for endpoint: Endpoint) -> URLRequest {
        var request = URLRequest(url: endpoint.url(relativeTo: baseURL))
        request.httpMethod = endpoint.method.rawValue
        if endpoint.isAjax {
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        }
        if endpoint.method == .post {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue(baseURL.absoluteString, forHTTPHeaderField: "Origin")
            request.httpBody = Data(Self.formEncoded(endpoint.form).utf8)
        }
        return request
    }

    static func formEncoded(_ fields: [Endpoint.FormField]) -> String {
        fields
            .map { "\(formEscape($0.name))=\(formEscape($0.value))" }
            .joined(separator: "&")
    }

    private static func formEscape(_ string: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")
        return (string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string)
            .replacingOccurrences(of: "%20", with: "+")
    }
}
