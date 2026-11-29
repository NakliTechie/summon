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
        XCTAssertEqual(WebSearchProviderChoice.consentKey(forHost: "API.EXA.AI"), "web.search.exa.consentAlways")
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
}
