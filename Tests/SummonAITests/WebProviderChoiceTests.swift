import XCTest
@testable import SummonAI
@testable import SummonCore

/// Exa is opt-in and keeps its own consent (decided 2026-11-29: privacy is the default).
final class WebProviderChoiceTests: XCTestCase {
    private func service() throws -> (SummonCore, SummonAIService) {
        let core = try SummonCore.inMemory(appSearchPaths: [])
        core.webConfig.enabled = true
        let service = SummonAIService(ladder: .testing(fake: FakeModelRung(cannedText: "ANSWER")), core: core)
        return (core, service)
    }

    func testLocalIsTheDefaultAndExaOnlyOnAnExplicitChoice() throws {
        let (core, service) = try service()
        XCTAssertNil(service.chosenRemoteProvider())
        XCTAssertNil(service.chosenProviderConsentHost())
        _ = try core.dispatch(action: .settingsSet(key: WebSearchProviderChoice.settingsKey, value: .string("exa")), actor: .user)
        let chosen = try XCTUnwrap(service.chosenRemoteProvider())
        XCTAssertTrue(WebSearchProviderChoice.isExaHost(chosen.host), chosen.host)
        XCTAssertEqual(service.chosenProviderConsentHost(), "mcp.exa.ai")
        _ = try core.dispatch(action: .settingsSet(key: WebSearchProviderChoice.settingsKey, value: .string("local")), actor: .user)
        XCTAssertNil(service.chosenRemoteProvider())
    }

    func testAYesForTheLocalProviderNeverSendsAQueryToExa() async throws {
        let (_, service) = try service()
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
        XCTAssertTrue(service.webSearchConsentGranted(host: "mcp.exa.ai"), "both Exa hosts share one consent")
        XCTAssertFalse(service.webSearchConsentGranted())
    }
}
