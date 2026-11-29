import XCTest
@testable import SummonAI
@testable import SummonCore

/// Exa is opt-in and keeps its own consent (decided 2026-11-29: privacy is the default).
final class WebProviderChoiceTests: XCTestCase {
    private func service() throws -> (SummonCore, SummonAIService) {
        let core = try SummonCore.inMemory(appSearchPaths: [])
        core.webConfig.enabled = true
        let service = SummonAIService(ladder: .testing(fake: FakeModelRung(cannedText: "ANSWER")), core: core)
        // Never the real Exa key: the test must not depend on this Mac's Keychain (Codex review of 4226abf).
        service.exaKeychain = KeychainSecret(service: "tech.nakli.Summon.tests", account: "absent-\(UUID().uuidString)")
        return (core, service)
    }

    func testLocalIsTheDefaultAndExaOnlyOnAnExplicitChoice() throws {
        let (core, service) = try service()
        XCTAssertNil(try service.chosenRemoteProvider())
        XCTAssertNil(service.chosenProviderConsentHost())
        _ = try core.dispatch(action: .settingsSet(key: WebSearchProviderChoice.settingsKey, value: .string("exa")), actor: .user)
        let chosen = try XCTUnwrap(try service.chosenRemoteProvider())
        XCTAssertTrue(WebSearchProviderChoice.isExaHost(chosen.host), chosen.host)
        XCTAssertEqual(service.chosenProviderConsentHost(), "mcp.exa.ai")
        _ = try core.dispatch(action: .settingsSet(key: WebSearchProviderChoice.settingsKey, value: .string("local")), actor: .user)
        XCTAssertNil(try service.chosenRemoteProvider())
    }

    private func choose(_ choice: WebSearchProviderChoice, in core: SummonCore) throws {
        _ = try core.dispatch(
            action: .settingsSet(key: WebSearchProviderChoice.settingsKey, value: .string(choice.rawValue)), actor: .user
        )
    }

    func testAYesForTheLocalProviderNeverSendsAQueryToExa() async throws {
        let (core, service) = try service()
        try choose(.exa, in: core)
        try service.grantWebSearchConsentAlways()
        XCTAssertTrue(service.webSearchConsentGranted())
        XCTAssertFalse(service.webSearchConsentGranted(host: "mcp.exa.ai"))
        let exa = FakeAuthorizedWebSearchProvider(
            host: "mcp.exa.ai", hits: [WebHit(title: "T", url: "https://example.com", snippet: "s")]
        )
        let outcome = try await service.searchAndAnswer(query: "capital of australia", provider: exa)
        guard case let .needsConsent(host) = outcome else { return XCTFail("expected consent, got \(outcome)") }
        XCTAssertEqual(host, "mcp.exa.ai")

        try service.grantWebSearchConsentAlways(host: "mcp.exa.ai")
        guard case .answer = try await service.searchAndAnswer(query: "capital of australia", provider: exa) else {
            return XCTFail("expected an answer once Exa has its own consent")
        }
    }

    func testAYesForExaDoesNotCoverTheLocalProvider() throws {
        let (_, service) = try service()
        try service.grantWebSearchConsentAlways(host: "api.exa.ai")
        XCTAssertTrue(service.webSearchConsentGranted(host: "api.exa.ai"))
        XCTAssertFalse(service.webSearchConsentGranted(host: "mcp.exa.ai"), "keyless Exa asks again after the key goes")
        XCTAssertFalse(service.webSearchConsentGranted())
    }

    /// Codex review of 4d56a29: Exa's consent covers Exa only, so a failed Exa search stops
    /// with Exa's error and never moves on to the Wikipedia floor.
    func testAFailedExaSearchDoesNotFallBackToTheLocalFloor() async throws {
        let (core, service) = try service()
        try choose(.exa, in: core)
        try service.grantWebSearchConsentAlways(host: "mcp.exa.ai")
        service.fallbackProvider = FakeAuthorizedWebSearchProvider(
            host: "en.wikipedia.org", hits: [WebHit(title: "Floor", url: "https://en.wikipedia.org/wiki/F", snippet: "s")]
        )
        let exa = FakeAuthorizedWebSearchProvider(host: "mcp.exa.ai", hits: [], failure: .network("Exa: HTTP 429"))
        do {
            let outcome = try await service.searchAndAnswer(query: "capital of australia", provider: exa)
            XCTFail("expected Exa's error, got \(outcome)")
        } catch {
            XCTAssertEqual(error as? WebSearchError, .network("Exa: HTTP 429"))
        }
    }

    /// Codex review of fc80e16: consent left over from an earlier Exa choice never reaches Exa
    /// once Settings is back on the local provider.
    func testStaleExaConsentAloneNeverReachesExa() async throws {
        let (core, service) = try service()
        try service.grantWebSearchConsentAlways(host: "mcp.exa.ai")
        try choose(.local, in: core)
        let exa = FakeAuthorizedWebSearchProvider(
            host: "mcp.exa.ai", hits: [WebHit(title: "T", url: "https://example.com", snippet: "s")]
        )
        do {
            let outcome = try await service.searchAndAnswer(query: "q", provider: exa, allowOnce: true)
            XCTFail("expected a refusal, got \(outcome)")
        } catch {
            XCTAssertEqual(error as? WebSearchError, .network("Exa: Exa is not the web search provider in Settings"))
        }
    }
}
