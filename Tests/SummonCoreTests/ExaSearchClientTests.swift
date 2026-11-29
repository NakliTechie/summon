import XCTest
@testable import SummonCore

/// Exa as an opt-in web search provider (decided 2026-11-29: privacy is the default).
/// The keyless fixture copies the shape of a live `tools/call` reply read on 2026-11-29.
final class ExaSearchClientTests: XCTestCase {
    private static let block1 = "Title: List of prime ministers of India\n"
        + "URL: https://en.wikipedia.org/wiki/List_of_prime_ministers_of_India\n"
        + "Published: 2026-10-09T07:20:14.000Z\nAuthor: N/A\nHighlights:\n"
        + "India has had 14 prime ministers.\n\n| Gulzarilal Nanda (acting) | 27 May 1964 |"
    private static let block2 = "Title: Former Prime Ministers | Prime Minister of India\n"
        + "URL: https://www.pmindia.gov.in/en/former_pms/\nPublished: N/A\nAuthor: N/A\n"
        + "### Smt. Indira Gandhi\n\nJanuary 24, 1966 - March 24, 1977"

    private func sse(_ text: String) throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "result": ["content": [["type": "text", "text": text]]],
        ])
        let line = try XCTUnwrap(String(bytes: json, encoding: .utf8))
        return Data(("event: message\ndata: " + line + "\n\n").utf8)
    }

    func testKeylessReplySplitsIntoOneHitPerResult() throws {
        let hits = try ExaSearchClient.parseKeyless(sse(Self.block1 + "\n\n---\n\n" + Self.block2), limit: 5)
        XCTAssertEqual(hits.map(\.title), ["List of prime ministers of India", "Former Prime Ministers | Prime Minister of India"])
        XCTAssertEqual(hits[1].url, "https://www.pmindia.gov.in/en/former_pms/")
        XCTAssertTrue(hits[0].snippet.hasPrefix("India has had 14 prime ministers."), hits[0].snippet)
        XCTAssertTrue(hits[0].snippet.contains("Nanda (acting)"))
        XCTAssertFalse(hits[0].snippet.contains("Published:"))
        XCTAssertEqual(try ExaSearchClient.parseKeyless(sse(Self.block1 + "\n\n---\n\n" + Self.block2), limit: 1).count, 1)
    }

    func testKeylessReplyAlsoReadsPlainJSON() throws {
        let json = try JSONSerialization.data(withJSONObject: [
            "result": ["content": [["type": "text", "text": Self.block2]]],
        ])
        XCTAssertEqual(try ExaSearchClient.parseKeyless(json, limit: 5).count, 1)
    }

    func testKeylessErrorsSayExa() throws {
        let rpcError = try JSONSerialization.data(withJSONObject: ["error": ["code": -32000, "message": "rate limited"]])
        XCTAssertThrowsError(try ExaSearchClient.parseKeyless(rpcError, limit: 5)) { error in
            XCTAssertEqual(error as? WebSearchError, .network("Exa: rate limited"))
        }
        let toolError = try JSONSerialization.data(withJSONObject: [
            "result": ["isError": true, "content": [["type": "text", "text": "bad query"]]],
        ])
        XCTAssertThrowsError(try ExaSearchClient.parseKeyless(toolError, limit: 5))
        XCTAssertThrowsError(try ExaSearchClient.parseKeyless(Data("<html>".utf8), limit: 5)) { error in
            XCTAssertEqual(error as? WebSearchError, .decode)
        }
        XCTAssertTrue(ExaSearchClient.statusMessage(429, keyed: false).contains("add an Exa API key"))
        XCTAssertTrue(ExaSearchClient.statusMessage(403, keyed: false).contains("IPv4"))
        XCTAssertTrue(ExaSearchClient.statusMessage(401, keyed: true).contains("refused the API key"))
    }

    func testKeyedReplyReadsResults() throws {
        let json = try JSONSerialization.data(withJSONObject: ["results": [
            ["title": "Canberra", "url": "https://example.com/c", "text": "Capital of Australia."],
            ["title": "", "url": "https://example.com/untitled"],
            ["title": "No URL"],
        ]])
        let hits = try ExaSearchClient.parseKeyed(json, limit: 5)
        XCTAssertEqual(hits.map(\.title), ["Canberra", "https://example.com/untitled"])
        XCTAssertEqual(hits[0].snippet, "Capital of Australia.")
    }

    func testAKeyMovesExaToItsSearchAPI() {
        XCTAssertEqual(ExaSearchClient().host, "mcp.exa.ai")
        XCTAssertEqual(ExaSearchClient(apiKey: "  ").host, "mcp.exa.ai", "a blank key is no key")
        XCTAssertEqual(ExaSearchClient(apiKey: "k").host, "api.exa.ai")
        XCTAssertEqual(ExaSearchClient().promptSnippetCharacters, 1_000)
        XCTAssertEqual(WikipediaSearchClient().promptSnippetCharacters, 200)
    }

    func testExaRefusesARequestWithoutJournaledAuthorization() async {
        do {
            _ = try await ExaSearchClient().search(query: "test", limit: 1, authorization: nil)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? WebSearchError, .network("web request lacks matching journaled egress authorization"))
        }
    }

    func testExaKeepsItsOwnConsentAndDisclosure() {
        XCTAssertEqual(WebSearchProviderChoice.consentKey(forHost: nil), "web.search.consentAlways")
        XCTAssertEqual(WebSearchProviderChoice.consentKey(forHost: "127.0.0.1"), "web.search.consentAlways")
        XCTAssertEqual(WebSearchProviderChoice.consentKey(forHost: "mcp.exa.ai"), "web.search.exa.consentAlways")
        XCTAssertEqual(WebSearchProviderChoice.consentKey(forHost: "API.EXA.AI"), "web.search.exa-api.consentAlways")
        XCTAssertNil(WebSearchProviderChoice.disclosure(forHost: "en.wikipedia.org"))
        XCTAssertTrue(WebSearchProviderChoice.disclosure(forHost: "mcp.exa.ai")?.contains("train its models") == true)
        XCTAssertEqual(WebSearchProviderChoice(setting: nil), .local, "privacy is the default")
        XCTAssertEqual(WebSearchProviderChoice(setting: "bogus"), .local)
        XCTAssertEqual(WebSearchProviderChoice(setting: "exa"), .exa)
    }

    func testThePromptKeepsTheProvidersShareOfEachHit() {
        let hit = WebHit(title: "T", url: "https://example.com", snippet: String(repeating: "a", count: 1_500))
        let short = WebEnrich.enrichPrompt(question: "q", hits: [hit])
        let long = WebEnrich.enrichPrompt(question: "q", hits: [hit], snippetCharacters: 1_000)
        XCTAssertTrue(short.contains(String(repeating: "a", count: 200)))
        XCTAssertFalse(short.contains(String(repeating: "a", count: 201)))
        XCTAssertTrue(long.contains(String(repeating: "a", count: 1_000)))
        XCTAssertFalse(long.contains(String(repeating: "a", count: 1_001)))
    }

    /// Codex review of 4d56a29: a stream may carry other messages before the reply.
    func testOnlyTheReplyEventIsRead() throws {
        let note = #"{"jsonrpc":"2.0","method":"notifications/progress","params":{"progress":1}}"#
        let other = #"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"Title: Wrong\nURL: https://x.test"}]}}"#
        let reply = try XCTUnwrap(String(bytes: JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "result": ["content": [["type": "text", "text": Self.block2]]],
        ]), encoding: .utf8))
        let stream = "event: message\ndata: \(note)\n\nevent: message\ndata: \(other)\n\nevent: message\ndata: \(reply)\n\n"
        let hits = try ExaSearchClient.parseKeyless(Data(stream.utf8), limit: 5)
        XCTAssertEqual(hits.map(\.title), ["Former Prime Ministers | Prime Minister of India"])
    }

    /// A `---` rule inside page text is not a result boundary.
    func testARuleInsidePageTextStaysInTheSnippet() {
        let text = Self.block1 + "\n\n---\n\nMore of the same page.\n\n---\n\n" + Self.block2
        let blocks = ExaSearchClient.resultBlocks(in: text)
        XCTAssertEqual(blocks.count, 2)
        let first = ExaSearchClient.hit(fromBlock: blocks[0])
        XCTAssertTrue(first?.snippet.contains("More of the same page.") == true, first?.snippet ?? "")
    }

    /// Codex review of 4d56a29: a redirect to a host the journal did not record is refused.
    func testARedirectToAnotherHostIsRefused() throws {
        let core = try SummonCore.inMemory(appSearchPaths: [])
        let result = try core.dispatch(
            action: .egressRequested(purpose: EgressPurpose.userWeb.rawValue, host: "mcp.exa.ai"), actor: .user
        )
        let entry = try XCTUnwrap(core.journal.entry(id: result.envelopeID))
        let audit = FileManager.default.temporaryDirectory.appendingPathComponent("summon-exa-audit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: audit) }
        let authorization = try NetworkSovereignty.authorize(
            url: try XCTUnwrap(URL(string: "https://mcp.exa.ai/mcp")), purpose: .userWeb, actor: .user,
            journalEntry: entry, auditLogURL: audit
        )
        let guardian = AuthorizedRedirects(authorization, origin: try XCTUnwrap(URL(string: "https://mcp.exa.ai/mcp")))
        let task = URLSession.shared.dataTask(with: try XCTUnwrap(URL(string: "https://mcp.exa.ai/mcp")))
        let response = try XCTUnwrap(HTTPURLResponse(
            url: try XCTUnwrap(URL(string: "https://mcp.exa.ai/mcp")), statusCode: 302, httpVersion: nil, headerFields: nil
        ))
        var followed: [URLRequest?] = []
        for target in ["https://elsewhere.example/steal", "https://mcp.exa.ai/mcp/v2"] {
            guardian.urlSession(
                URLSession.shared, task: task, willPerformHTTPRedirection: response,
                newRequest: URLRequest(url: try XCTUnwrap(URL(string: target)))
            ) { followed.append($0) }
        }
        task.cancel()
        XCTAssertNil(followed[0] as URLRequest?, "cross-host redirect refused")
        XCTAssertEqual(followed[1]?.url?.host, "mcp.exa.ai", "same-host redirect followed")
    }

    /// Codex review of fc80e16: a redirect keeps the original scheme and port.
    func testARedirectThatDropsToHTTPIsRefused() throws {
        let core = try SummonCore.inMemory(appSearchPaths: [])
        let result = try core.dispatch(
            action: .egressRequested(purpose: EgressPurpose.userWeb.rawValue, host: "mcp.exa.ai"), actor: .user
        )
        let entry = try XCTUnwrap(core.journal.entry(id: result.envelopeID))
        let audit = FileManager.default.temporaryDirectory.appendingPathComponent("summon-exa-audit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: audit) }
        let origin = try XCTUnwrap(URL(string: "https://mcp.exa.ai/mcp"))
        let authorization = try NetworkSovereignty.authorize(
            url: origin, purpose: .userWeb, actor: .user, journalEntry: entry, auditLogURL: audit
        )
        func allowed(_ text: String) throws -> Bool {
            WebRequest.allowed(try XCTUnwrap(URL(string: text)), origin: origin, authorization: authorization)
        }
        XCTAssertTrue(try allowed("https://mcp.exa.ai/mcp/v2"))
        XCTAssertFalse(try allowed("http://mcp.exa.ai/mcp"), "HTTPS never drops to HTTP")
        XCTAssertFalse(try allowed("https://mcp.exa.ai:8443/mcp"), "the port stays")
        XCTAssertFalse(try allowed("https://elsewhere.example/mcp"))
    }

    /// Codex review of fc80e16: inside a stream, an id-less result is not this request's reply.
    func testAnIdlessStreamEventIsNotTheReply() throws {
        let stray = #"{"jsonrpc":"2.0","result":{"content":[{"type":"text","text":"Title: Stray\nURL: https://x.test"}]}}"#
        let reply = try XCTUnwrap(String(bytes: JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "result": ["content": [["type": "text", "text": Self.block2]]],
        ]), encoding: .utf8))
        let stream = "event: message\ndata: \(stray)\n\nevent: message\ndata: \(reply)\n\n"
        XCTAssertEqual(try ExaSearchClient.parseKeyless(Data(stream.utf8), limit: 5).first?.title,
                       "Former Prime Ministers | Prime Minister of India")
    }
}
