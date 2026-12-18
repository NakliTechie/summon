import Foundation

/// W1 opt-in web meta-search (SearXNG). Default OFF. User-owned endpoint only.
public struct WebSearchConfig: Sendable, Hashable, Codable, Equatable {
    public var enabled: Bool
    /// Empty until user sets; after opt-in UI may preset localhost.
    public var baseURL: String
    /// When false (default), only loopback hosts are allowed.
    public var allowNonLoopback: Bool
    public static let `default` = WebSearchConfig(enabled: false, baseURL: "", allowNonLoopback: false)

    public init(enabled: Bool = false, baseURL: String = "", allowNonLoopback: Bool = false) {
        self.enabled = enabled
        self.baseURL = baseURL
        self.allowNonLoopback = allowNonLoopback
    }

    /// Enable web search. The SearXNG base URL stays empty until one is actually set
    /// up (the installer records it); an empty URL uses the keyless Wikipedia floor,
    /// so enabling never points at a SearXNG that isn't running.
    public mutating func enable() {
        enabled = true
    }

    public static func isLoopbackHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "127.0.0.1" || h == "localhost" || h == "::1" || h == "[::1]"
    }

    public static func isAllowedHost(_ url: URL, allowNonLoopback: Bool) -> Bool {
        guard let host = url.host, !host.isEmpty else { return false }
        if isLoopbackHost(host) { return true }
        return allowNonLoopback
    }
}

public struct WebHit: Sendable, Hashable, Codable, Equatable {
    public let title: String
    public let url: String
    public let snippet: String

    public init(title: String, url: String, snippet: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

public protocol WebSearchProviding: Sendable {
    func search(query: String, limit: Int) async throws -> [WebHit]
}

public enum WebSearchError: Error, Equatable, LocalizedError {
    case disabled
    case invalidBaseURL
    case network(String)
    case decode

    public var errorDescription: String? {
        switch self {
        case .disabled: return "web search is off (opt-in)"
        case .invalidBaseURL: return "invalid SearXNG base URL"
        case .network(let s): return s
        case .decode: return "SearXNG response decode failed"
        }
    }
}

/// A provider `searchAndAnswer` can drive: it exposes its egress host and takes
/// the journaled `.userWeb` authorization the sovereignty gate requires.
public protocol AuthorizedWebSearchProvider: Sendable {
    var host: String { get }
    /// How much of each hit's text the answer prompt keeps. SearXNG and Wikipedia return
    /// one-line snippets; Exa returns page text, so it gets a longer share.
    var promptSnippetCharacters: Int { get }
    func search(query: String, limit: Int, authorization: EgressAuthorization?) async throws -> [WebHit]
}

extension AuthorizedWebSearchProvider {
    public var promptSnippetCharacters: Int { 200 }
}

/// Which web search provider the user chose. Privacy is the default: `.local` keeps the
/// user's own SearXNG (or the keyless Wikipedia floor). `.exa` is an explicit opt-in that
/// sends queries to Exa, a search company, and asks its own consent.
public enum WebSearchProviderChoice: String, Sendable, CaseIterable {
    case local
    case exa

    public static let settingsKey = "web.search.provider"
    public static let exaKeylessHost = "mcp.exa.ai"
    public static let exaKeyedHost = "api.exa.ai"

    public init(setting: String?) {
        self = Self(rawValue: setting ?? "") ?? .local
    }

    public static func isExaHost(_ host: String) -> Bool {
        let lowered = host.lowercased()
        return lowered == exaKeylessHost || lowered == exaKeyedHost
    }

    /// Each provider keeps its own "Always Allow", so a yes for the local provider never covers
    /// Exa. The two Exa hosts are kept apart too: keyless and keyed Exa each ask once, so adding
    /// or removing a key never carries a yes to the other host (Codex review of fc80e16).
    public static func consentKey(forHost host: String?) -> String {
        switch (host ?? "").lowercased() {
        case exaKeylessHost: return "web.search.exa.consentAlways"
        case exaKeyedHost: return "web.search.exa-api.consentAlways"
        default: return "web.search.consentAlways"
        }
    }

    /// The line the consent prompt adds for a provider that keeps or reuses queries.
    /// Source: Exa's privacy policy (updated 29 June 2026), read 29 November 2026.
    public static func disclosure(forHost host: String) -> String? {
        guard isExaHost(host) else { return nil }
        return "Exa is a search company. Its privacy policy says it uses queries to improve "
            + "its products and train its models."
    }
}

/// SearXNG JSON API client (`/search?q=&format=json`).
public struct SearXNGClient: AuthorizedWebSearchProvider, Sendable {
    public let config: WebSearchConfig
    public var session: URLSession

    public var host: String {
        URL(string: config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host ?? ""
    }

    public init(config: WebSearchConfig, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    public func search(
        query: String,
        limit: Int = 8,
        authorization: EgressAuthorization? = nil
    ) async throws -> [WebHit] {
        guard config.enabled else { throw WebSearchError.disabled }
        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let root = URL(string: base), let scheme = root.scheme,
              scheme == "http" || scheme == "https" else {
            throw WebSearchError.invalidBaseURL
        }
        // Loopback-only by default (SSRF mitigation). Set web.search.allowNonLoopback for advanced.
        guard WebSearchConfig.isAllowedHost(root, allowNonLoopback: config.allowNonLoopback) else {
            throw WebSearchError.invalidBaseURL
        }
        var components = URLComponents(
            url: root.appendingPathComponent("search"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components?.url else { throw WebSearchError.invalidBaseURL }
        guard authorization?.permits(url: url, purpose: .userWeb) == true else {
            throw WebSearchError.network("web request lacks matching journaled egress authorization")
        }

        let (data, response) = try await WebRequest.send(URLRequest(url: url), session: session, authorization: authorization)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw WebSearchError.network("HTTP \(http.statusCode)")
        }
        return try Self.parse(data, limit: limit)
    }

    /// SearXNG's JSON: `{"results": [{"title", "url", "content"}]}`. Some engines return
    /// redirect links with no host (`http:///go/v1/…`, seen 2026-12-07); a source row with
    /// such a link cannot open, so those rows are dropped before the limit applies.
    static func parse(_ data: Data, limit: Int) throws -> [WebHit] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["results"] as? [[String: Any]] else {
            throw WebSearchError.decode
        }
        let hits: [WebHit] = results.compactMap { row in
            guard let title = row["title"] as? String,
                  let link = row["url"] as? String,
                  WebHit.isOpenableLink(link) else { return nil }
            let snippet = (row["content"] as? String) ?? ""
            return WebHit(title: title, url: link, snippet: snippet)
        }
        return Array(hits.prefix(limit))
    }
}

extension WebHit {
    /// True when `link` is an http or https URL with a non-empty host.
    static func isOpenableLink(_ link: String) -> Bool {
        guard let components = URLComponents(string: link),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return false }
        return true
    }
}

/// Loopback health probe for the app-owned SearXNG (harden 2026-09-10 F-1/F-9):
/// the lifecycle claims "restored at <url>" only after this answers. It is a
/// real, journaled `user.web` request to a loopback host — the same path a search
/// takes — so the sovereignty inventory and the journal see it like any other.
/// Non-loopback URLs are refused without a request.
public enum WebSearchHealth {
    public static func check(
        baseURL: String,
        core: SummonCore,
        actor: ActorTag = .user,
        timeout: TimeInterval = 3
    ) async -> Bool {
        guard let url = URL(string: baseURL), let rawHost = url.host,
              WebSearchConfig.isLoopbackHost(rawHost) else { return false }
        let host = rawHost.lowercased()
        guard let intent = try? core.dispatch(
            action: .egressRequested(purpose: EgressPurpose.userWeb.rawValue, host: host),
            actor: actor
        ), let entry = try? core.journal.entry(id: intent.envelopeID),
              let authorization = try? NetworkSovereignty.authorize(
                url: url, purpose: .userWeb, actor: actor, journalEntry: entry
              ) else { return false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        let client = SearXNGClient(
            config: WebSearchConfig(enabled: true, baseURL: baseURL),
            session: URLSession(configuration: configuration)
        )
        return (try? await client.search(query: "test", limit: 1, authorization: authorization)) != nil
    }
}

/// Keyless zero-setup search floor (the "pick your poison" default rung):
/// Wikipedia's REST search API. No key, no Docker, no CAPTCHA — but encyclopedic
/// only, no live/current web. HTTPS + journaled `.userWeb` egress, same gate as
/// SearXNG. Current-web tiers (SearXNG self-host, BYO-key) are the upgrades.
public struct WikipediaSearchClient: AuthorizedWebSearchProvider, Sendable {
    public let host: String
    public var session: URLSession

    public init(host: String = "en.wikipedia.org", session: URLSession = .shared) {
        self.host = host
        self.session = session
    }

    public func search(
        query: String,
        limit: Int = 5,
        authorization: EgressAuthorization? = nil
    ) async throws -> [WebHit] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/w/rest.php/v1/search/page"
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(max(1, min(limit, 10)))),
        ]
        guard let url = components.url else { throw WebSearchError.invalidBaseURL }
        guard authorization?.permits(url: url, purpose: .userWeb) == true else {
            throw WebSearchError.network("web request lacks matching journaled egress authorization")
        }
        var request = URLRequest(url: url)
        request.setValue("Summon (macOS launcher; on-device AI)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await WebRequest.send(request, session: session, authorization: authorization)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw WebSearchError.network("HTTP \(http.statusCode)")
        }
        return Self.parse(data, host: host, limit: limit)
    }

    static func parse(_ data: Data, host: String, limit: Int) -> [WebHit] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = object["pages"] as? [[String: Any]] else { return [] }
        return pages.prefix(limit).compactMap { page in
            guard let title = page["title"] as? String else { return nil }
            let key = (page["key"] as? String) ?? title.replacingOccurrences(of: " ", with: "_")
            let description = (page["description"] as? String) ?? ""
            let excerpt = stripHTML((page["excerpt"] as? String) ?? "")
            let snippet = [description, excerpt].filter { !$0.isEmpty }.joined(separator: " — ")
            return WebHit(title: title, url: "https://\(host)/wiki/\(key)", snippet: snippet)
        }
    }

    static func stripHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Exa's web search, used only when the user picks Exa (`WebSearchProviderChoice.exa`).
/// Keyless by default: one JSON-RPC `tools/call` of `web_search_exa` to Exa's hosted MCP
/// endpoint, which needs no account and has a free rate limit. With the user's API key
/// (kept in Keychain) it calls Exa's search API instead, which allows more searches.
/// Exa returns page text, not one-line snippets, so the answer has more to work from.
public struct ExaSearchClient: AuthorizedWebSearchProvider, Sendable {
    public let apiKey: String?
    public var session: URLSession

    public init(apiKey: String? = nil, session: URLSession = .shared) {
        let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.session = session
    }

    public var host: String {
        apiKey == nil ? WebSearchProviderChoice.exaKeylessHost : WebSearchProviderChoice.exaKeyedHost
    }

    public var promptSnippetCharacters: Int { 1_000 }

    public func search(
        query: String,
        limit: Int = 5,
        authorization: EgressAuthorization? = nil
    ) async throws -> [WebHit] {
        let count = max(1, min(limit, 10))
        let url: URL
        let body: [String: Any]
        if apiKey == nil {
            url = URL(string: "https://\(WebSearchProviderChoice.exaKeylessHost)/mcp")!
            body = [
                "jsonrpc": "2.0", "id": 1, "method": "tools/call",
                "params": ["name": "web_search_exa", "arguments": ["query": query, "numResults": count]],
            ]
        } else {
            url = URL(string: "https://\(WebSearchProviderChoice.exaKeyedHost)/search")!
            body = ["query": query, "numResults": count, "contents": ["text": ["maxCharacters": 3_000]]]
        }
        guard authorization?.permits(url: url, purpose: .userWeb) == true else {
            throw WebSearchError.network("web request lacks matching journaled egress authorization")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let apiKey { request.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await WebRequest.send(request, session: session, authorization: authorization)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw WebSearchError.network(Self.statusMessage(http.statusCode, keyed: apiKey != nil))
        }
        return apiKey == nil ? try Self.parseKeyless(data, limit: count) : try Self.parseKeyed(data, limit: count)
    }

    static func statusMessage(_ status: Int, keyed: Bool) -> String {
        switch status {
        case 429:
            return keyed
                ? "Exa: the search limit for this API key is used up (HTTP 429)"
                : "Exa: the free search limit is used up; add an Exa API key in Settings or try later (HTTP 429)"
        case 401, 403:
            return keyed
                ? "Exa refused the API key (HTTP \(status))"
                : "Exa refused the keyless request (HTTP \(status)); its keyless search needs a direct IPv4 connection"
        default:
            return "Exa: HTTP \(status)"
        }
    }

    /// The hosted endpoint answers as server-sent events or plain JSON. A stream may carry other
    /// messages (notifications, progress) before the reply, so each event is parsed on its own
    /// and the reply is the one with this request's JSON-RPC id (1). The tool's text holds one
    /// block per result, each starting with `Title:`, `URL:`, `Published:` and `Author:` lines.
    static func parseKeyless(_ data: Data, limit: Int) throws -> [WebHit] {
        guard let raw = String(bytes: data, encoding: .utf8) else { throw WebSearchError.decode }
        guard let object = replyObject(in: raw) else { throw WebSearchError.decode }
        if let error = object["error"] as? [String: Any] {
            throw WebSearchError.network("Exa: \((error["message"] as? String) ?? "request failed")")
        }
        guard let result = object["result"] as? [String: Any],
              let content = result["content"] as? [[String: Any]] else { throw WebSearchError.decode }
        let text = content.compactMap { $0["text"] as? String }.joined(separator: "\n\n---\n\n")
        if result["isError"] as? Bool == true { throw WebSearchError.network("Exa: \(text.prefix(200))") }
        let hits = resultBlocks(in: text).compactMap(Self.hit(fromBlock:))
        return Array(hits.prefix(limit))
    }

    /// The JSON-RPC reply to request 1: plain JSON, or the matching event of an SSE stream
    /// (events end at a blank line; an event's `data:` lines join with newlines).
    static func replyObject(in raw: String) -> [String: Any]? {
        func object(_ text: String) -> [String: Any]? {
            (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        }
        // Plain JSON is the whole reply, so a missing id is accepted there; inside a stream only
        // the event carrying id 1 is this request's reply (Codex review of fc80e16).
        func isReply(_ candidate: [String: Any], requireID: Bool) -> Bool {
            guard candidate["result"] != nil || candidate["error"] != nil else { return false }
            if let id = candidate["id"] as? Int { return id == 1 }
            return !requireID && candidate["id"] == nil
        }
        if let plain = object(raw), isReply(plain, requireID: false) { return plain }
        let events = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        for event in events {
            let payload = event.split(separator: "\n", omittingEmptySubsequences: false)
                .filter { $0.hasPrefix("data:") }
                .map { line -> String in
                    let value = line.dropFirst(5)
                    return String(value.first == " " ? value.dropFirst() : value)
                }
                .joined(separator: "\n")
            if !payload.isEmpty, let candidate = object(payload), isReply(candidate, requireID: true) { return candidate }
        }
        return nil
    }

    /// Splits the tool text into one block per result. A `---` line separates results only when a
    /// `Title:` line follows it, because page text itself can hold `---` rules.
    static func resultBlocks(in text: String) -> [String] {
        var blocks: [[Substring]] = [[]]
        var pendingRule = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { pendingRule = true; continue }
            if pendingRule {
                if trimmed.isEmpty { continue }
                if line.hasPrefix("Title: ") { blocks.append([]) } else { blocks[blocks.count - 1].append("---") }
                pendingRule = false
            }
            blocks[blocks.count - 1].append(line)
        }
        return blocks.map { $0.joined(separator: "\n") }.filter { !$0.isEmpty }
    }

    static func hit(fromBlock block: String) -> WebHit? {
        var title: String?
        var url: String?
        var body: [Substring] = []
        for line in block.split(separator: "\n", omittingEmptySubsequences: false) {
            if title == nil, line.hasPrefix("Title: ") { title = String(line.dropFirst(7)); continue }
            if url == nil, line.hasPrefix("URL: ") { url = String(line.dropFirst(5)); continue }
            if body.isEmpty, line.hasPrefix("Published: ") || line.hasPrefix("Author: ") || line == "Highlights:" {
                continue
            }
            body.append(line)
        }
        guard let title, let url, !url.isEmpty else { return nil }
        let snippet = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return WebHit(title: title, url: url, snippet: snippet)
    }

    /// Exa's search API: `{"results": [{"title", "url", "text"}]}`.
    static func parseKeyed(_ data: Data, limit: Int) throws -> [WebHit] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["results"] as? [[String: Any]] else { throw WebSearchError.decode }
        return results.prefix(limit).compactMap { row in
            guard let url = row["url"] as? String else { return nil }
            let title = (row["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url
            return WebHit(title: title, url: url, snippet: (row["text"] as? String) ?? "")
        }
    }
}

/// Sends one web request under its journaled authorization. Redirects are followed only to a
/// URL the same authorization covers, on the original scheme and port (so HTTPS never drops to
/// HTTP), and the final response URL is checked again, so a query never reaches a host the
/// journal did not record (Codex reviews of 4d56a29 and fc80e16).
enum WebRequest {
    /// The authorization covers `url`, and `url` keeps the scheme and port of `origin`.
    static func allowed(_ url: URL, origin: URL, authorization: EgressAuthorization) -> Bool {
        authorization.permits(url: url, purpose: authorization.purpose)
            && url.scheme?.lowercased() == origin.scheme?.lowercased()
            && url.port == origin.port
    }

    static func send(
        _ request: URLRequest, session: URLSession, authorization: EgressAuthorization?
    ) async throws -> (Data, URLResponse) {
        guard let authorization, let url = request.url,
              authorization.permits(url: url, purpose: authorization.purpose) else {
            throw WebSearchError.network("web request lacks matching journaled egress authorization")
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(
                for: request, delegate: AuthorizedRedirects(authorization, origin: url)
            )
        } catch {
            throw WebSearchError.network(error.localizedDescription)
        }
        if let final = response.url, !allowed(final, origin: url, authorization: authorization) {
            throw WebSearchError.network("web response came from \(final.host ?? "an unknown host"), which was not authorized")
        }
        return (data, response)
    }
}

/// Refuses a redirect the authorization does not cover; the task then ends with the 3xx response.
final class AuthorizedRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let authorization: EgressAuthorization
    let origin: URL

    init(_ authorization: EgressAuthorization, origin: URL) {
        self.authorization = authorization
        self.origin = origin
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let url = request.url, WebRequest.allowed(url, origin: origin, authorization: authorization) else {
            return completionHandler(nil)
        }
        completionHandler(request)
    }
}

/// Test double — no network.
public struct FakeWebSearchProvider: WebSearchProviding, Sendable {
    public var hits: [WebHit]

    public init(hits: [WebHit] = [
        WebHit(title: "Example", url: "https://example.com", snippet: "Example domain"),
    ]) {
        self.hits = hits
    }

    public func search(query: String, limit: Int) async throws -> [WebHit] {
        _ = query
        return Array(hits.prefix(limit))
    }
}

/// Authorized test double — no network; carries a host for the egress journal.
public struct FakeAuthorizedWebSearchProvider: AuthorizedWebSearchProvider, Sendable {
    public let host: String
    public var hits: [WebHit]
    /// When set, every search throws this instead of returning hits — a
    /// configured provider that is down or misbehaving.
    public var failure: WebSearchError?

    public init(
        host: String = "example.com",
        hits: [WebHit] = [WebHit(title: "Example", url: "https://example.com", snippet: "Example domain")],
        failure: WebSearchError? = nil
    ) {
        self.host = host
        self.hits = hits
        self.failure = failure
    }

    public func search(
        query: String,
        limit: Int,
        authorization: EgressAuthorization?
    ) async throws -> [WebHit] {
        _ = (query, authorization)
        if let failure { throw failure }
        return Array(hits.prefix(limit))
    }
}

public enum WebEnrich {
    /// Clean a natural-language question into a bare search query — strips
    /// conversational lead-ins that pollute keyword search (e.g. Wikipedia
    /// returned no results for "quick, what is quantum computing").
    public static func searchQuery(from question: String) -> String {
        var query = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = [
            "tell me about ", "what do you know about ", "quick, ", "quick ",
            "can you explain ", "explain ", "please ", "hey, ", "so, ", "so ",
        ]
        var lowered = query.lowercased()
        var changed = true
        while changed {
            changed = false
            for prefix in prefixes where lowered.hasPrefix(prefix) {
                query = String(query.dropFirst(prefix.count))
                lowered = query.lowercased()
                changed = true
                break
            }
        }
        return query.isEmpty ? question : query
    }

    /// Build a prompt for L1/L0 from hits + question.
    /// `page` is an article read in full for a list or ordinal question (`WebPageRead`); it goes
    /// first, with its own numbering, because it is the fuller source.
    /// `today` (now, unless a test fixes it) goes into the prompt, so "next" and "latest" can be read
    /// against it; nil leaves it out. `upcoming` lists
    /// the dates the Mac found for a "next" question (`WebUpcomingDates`).
    public static func enrichPrompt(
        question: String, hits: [WebHit], snippetCharacters: Int = 200, page: WebHit? = nil,
        today: Date? = Date(), upcoming: [WebUpcomingDates.Found] = []
    ) -> String {
        var lines = [
            "Answer the question using only the sources below. Be concise.",
            "If a source says the answer depends on how something is counted (an acting or interim "
                + "holder, for example), or two sources disagree, say so in one sentence.",
            "You are ONLY answering a question from web results. You cannot perform, "
                + "stage, set, change, create, open, or do anything on this Mac, and you "
                + "must NEVER claim you did or that anything was staged. If the sources "
                + "do not answer the question, say so plainly.",
        ]
        if let today { lines.append("Today's date is \(WebUpcomingDates.day(today)).") }
        lines.append("Question: \(question)")
        if let page {
            lines.append("Page read in full: \(page.title) — \(page.url)")
            lines.append("Count \"first\", \"second\" or \"how many\" from this page's rows, top to bottom; the same "
                + "name on several rows is one entry. Rows marked acting or interim are left out of the usual "
                + "count: when one comes before your answer, give the answer both ways in one sentence (without "
                + "and with the acting holder). A line starting \"Counted on this Mac\" was worked out from these rows: "
                + "answer with it, and when it gives two answers, give both. Name the page in your answer.")
            lines.append(page.snippet)
        }
        lines.append("Sources:")
        for (i, h) in hits.enumerated() {
            lines.append("\(i + 1). \(h.title) — \(h.url)\n   \(h.snippet.prefix(snippetCharacters))")
        }
        lines += WebUpcomingDates.promptLines(upcoming, hits: hits)
        return lines.joined(separator: "\n")
    }

    public static func formatHitsOnly(_ hits: [WebHit]) -> String {
        hits.enumerated().map { i, h in
            "\(i + 1). \(h.title)\n   \(h.url)\n   \(h.snippet.prefix(160))"
        }.joined(separator: "\n")
    }
}
