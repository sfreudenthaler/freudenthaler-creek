import Foundation

// Port of Xtream.kt. Models, the shared URLSession, the API client and pure (unit-tested) parsers.

nonisolated struct Account: Equatable, Sendable {
    let server: String
    let username: String
    let password: String
}

nonisolated struct AccountInfo: Equatable, Sendable {
    let status: String
    /// Epoch ms; nil means it never expires.
    let expiresAt: Int64?
    let maxConnections: Int
    let activeConnections: Int
    /// For example ["m3u8", "ts"]. Empty means the panel didn't say.
    let formats: [String]
}

nonisolated struct Category: Equatable, Hashable, Sendable {
    let id: String
    let name: String
}

nonisolated struct Channel: Equatable, Hashable, Identifiable, Sendable {
    /// stream_id
    let id: Int
    let name: String
    let num: Int
    let icon: String?
    /// epg_channel_id; nil when blank.
    let epgId: String?
    let categoryId: String?
}

/// Error whose message is safe to show the user. It must never contain credentials.
/// [retryable]: the server said it's temporarily failing (5xx), so the same request may work later.
nonisolated struct XtreamError: LocalizedError, Equatable, Sendable {
    let message: String
    var retryable = false
    init(_ message: String, retryable: Bool = false) {
        self.message = message
        self.retryable = retryable
    }
    var errorDescription: String? { message }
}

nonisolated func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

nonisolated enum Http {
    static let userAgent = "BonairTV/0.1"

    /// The shared session: UA header and timeouts. With [insecureTLS] it trusts any certificate (user opt-in, off by default).
    /// No logging, ever: URLs carry credentials.
    static func session(insecureTLS: Bool) -> URLSession {
        let c = URLSessionConfiguration.default
        c.httpAdditionalHeaders = ["User-Agent": userAgent]
        c.timeoutIntervalForRequest = 30
        c.urlCache = nil // API URLs carry the password: nothing goes to the on-disk cache
        return URLSession(configuration: c, delegate: insecureTLS ? TrustAll() : nil, delegateQueue: nil)
    }
}

private nonisolated final class TrustAll: NSObject, URLSessionDelegate, Sendable {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            return (.useCredential, URLCredential(trust: trust))
        }
        return (.performDefaultHandling, nil)
    }
}

/// Normalizes a user-typed server URL: trim, default to https://, drop a trailing "/" and "player_api.php".
nonisolated func normalizeServer(_ input: String) -> String {
    var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if !s.contains("://") { s = "https://" + s }
    if let r = s.range(of: "/player_api.php", options: .caseInsensitive) { s = String(s[..<r.lowerBound]) }
    while s.hasSuffix("/") { s.removeLast() }
    return s
}

/// API client. [account].server is already normalized. Network and parsing run off the main actor.
nonisolated final class Xtream: Sendable {
    let account: Account
    private let session: URLSession

    init(account: Account, session: URLSession) {
        self.account = account
        self.session = session
    }

    /// Throws XtreamError: invalid credentials, expired, "Account <status>", network or TLS.
    func login() async throws -> AccountInfo { try parseAccountInfo(try await api(nil), nowMs: nowMs()) }
    func categories() async throws -> [Category] { parseCategories(try await api("get_live_categories")) }
    func channels() async throws -> [Channel] { parseChannels(try await api("get_live_streams")) }

    /// Always HLS: Apple's player can't play raw .ts.
    func streamURL(_ ch: Channel) -> URL {
        // Safe to unwrap: login() already parsed this server, and the path parts are percent-encoded.
        URL(string: "\(account.server)/live/\(path(account.username))/\(path(account.password))/\(ch.id).m3u8")!
    }

    func xmltvURL() -> URL {
        URL(string: "\(account.server)/xmltv.php?username=\(query(account.username))&password=\(query(account.password))")!
    }

    private func api(_ action: String?) async throws -> Data {
        var q = "username=\(query(account.username))&password=\(query(account.password))"
        if let action { q += "&action=\(action)" }
        guard let url = URL(string: "\(account.server)/player_api.php?\(q)"), url.host != nil else {
            throw XtreamError("Invalid server URL")
        }
        return try await fetch(session, url)
    }
}

private nonisolated let pathAllowed: CharacterSet = {
    var s = CharacterSet.urlPathAllowed
    s.remove("/")
    return s
}()
private nonisolated let queryAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
private nonisolated func path(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: pathAllowed) ?? s }
private nonisolated func query(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? s }

/// GETs [url]. HTTP and network failures become XtreamError with a safe message (no URL). A 5xx is retried (see below).
nonisolated func fetch(_ session: URLSession, _ url: URL, timeout: TimeInterval = 30) async throws -> Data {
    try await retryingServerErrors { try await fetchOnce(session, url, timeout: timeout) }
}

/// Runs [op] up to [tries] times while it throws a retryable XtreamError (5xx), [pause] apart: an overloaded panel's
/// nginx turns away most requests, not all (seen 2026-11-30: ~1 in 4 got through, however they were spaced).
nonisolated func retryingServerErrors<T>(
    tries: Int = 8, pause: Duration = .milliseconds(500), _ op: () async throws -> T
) async throws -> T {
    for _ in 1..<tries {
        do { return try await op() } catch let e as XtreamError where e.retryable {}
        try await Task.sleep(for: pause)
    }
    return try await op()
}

private nonisolated func fetchOnce(_ session: URLSession, _ url: URL, timeout: TimeInterval) async throws -> Data {
    var req = URLRequest(url: url)
    req.timeoutInterval = timeout
    let data: Data
    let response: URLResponse
    do {
        (data, response) = try await session.data(for: req)
    } catch let e as URLError {
        throw e.code == .cancelled ? CancellationError() : XtreamError(message(for: e))
    }
    let code = (response as? HTTPURLResponse)?.statusCode ?? 200
    switch code {
    case 200..<300: return data
    case 401, 403: throw XtreamError("Invalid username or password")
    default: throw XtreamError("Server error \(code)", retryable: (500..<600).contains(code))
    }
}

private nonisolated func message(for e: URLError) -> String {
    switch e.code {
    case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
         .serverCertificateNotYetValid, .secureConnectionFailed:
        "Secure connection failed: the server's certificate isn't trusted. Turn on 'Allow invalid certificates' if you trust this server."
    case .cannotFindHost: "Server not found"
    case .timedOut: "Server timed out"
    default: "Network error (\(e.code.rawValue))"
    }
}

// MARK: pure parsers, unit-tested

nonisolated func parseAccountInfo(_ body: Data, nowMs: Int64) throws -> AccountInfo {
    // blank, HTML, [] ... all mean bad credentials
    guard let root = (try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed)) as? [String: Any],
          let user = root["user_info"] as? [String: Any],
          int(user, "auth", 0) == 1
    else { throw XtreamError("Invalid username or password") }
    let status = str(user, "status") ?? ""
    if status.caseInsensitiveCompare("Active") != .orderedSame {
        throw XtreamError("Account \(status.isEmpty ? "inactive" : status)")
    }
    // Unix seconds; 0 treated as "never" too, since no real account expired in 1970.
    let expiresAt = str(user, "exp_date").flatMap { Int64($0) }.flatMap { $0 > 0 ? $0 * 1000 : nil }
    if let expiresAt, expiresAt < nowMs { throw XtreamError("Account expired") }
    let formats = (user["allowed_output_formats"] as? [Any])?
        .map { "\($0)".trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty } ?? []
    return AccountInfo(
        status: status,
        expiresAt: expiresAt,
        maxConnections: int(user, "max_connections", 1),
        activeConnections: int(user, "active_cons", 0),
        formats: formats
    )
}

nonisolated func parseCategories(_ body: Data) -> [Category] {
    jsonArray(body).compactMap { o in
        guard let id = str(o, "category_id") else { return nil }
        return Category(id: id, name: str(o, "category_name") ?? id)
    }
}

nonisolated func parseChannels(_ body: Data) -> [Channel] {
    jsonArray(body).compactMap { o in
        guard let id = str(o, "stream_id").flatMap({ Int($0) }) else { return nil }
        return Channel(
            id: id,
            name: str(o, "name") ?? "",
            num: int(o, "num", 0),
            icon: str(o, "stream_icon"),
            epgId: str(o, "epg_channel_id"),
            categoryId: str(o, "category_id")
        )
    }
}

/// Panels send [], {}, false or HTML on error/empty; anything that isn't an array of objects is an empty list.
private nonisolated func jsonArray(_ body: Data) -> [[String: Any]] {
    let a = (try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed)) as? [Any]
    return a?.compactMap { $0 as? [String: Any] } ?? []
}

/// String or number as a trimmed string; nil for missing, null, "" or "null".
private nonisolated func str(_ o: [String: Any], _ key: String) -> String? {
    let s: String
    switch o[key] {
    case let v as String: s = v.trimmingCharacters(in: .whitespaces)
    case let v as NSNumber: s = v.stringValue
    default: return nil
    }
    return s.isEmpty || s == "null" ? nil : s
}

/// Int from a number or numeric string (org.json optInt semantics), else [fallback].
private nonisolated func int(_ o: [String: Any], _ key: String, _ fallback: Int) -> Int {
    guard let s = str(o, key) else { return fallback }
    // Int(exactly:) is nil for out-of-range values (e.g. 1e20) where Int(_:) would trap.
    return Int(s) ?? Double(s).flatMap { Int(exactly: $0.rounded(.towardZero)) } ?? fallback
}
