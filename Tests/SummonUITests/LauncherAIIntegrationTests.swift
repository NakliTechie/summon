import XCTest
@testable import SummonCore
@testable import SummonUI

final class LauncherAIIntegrationTests: XCTestCase {
    func testAIMissOfferIsRoutableAndPreservesThePrompt() throws {
        let integration = integrationReturningStaged()
        XCTAssertNil(integration.offerResult(for: "two words"))
        XCTAssertNil(integration.offerResult(for: "ai:"))

        let offer = try XCTUnwrap(integration.offerResult(for: "arrange these windows evenly"))
        XCTAssertEqual(offer.payload["action"]?.stringValue, "ai.ask")
        XCTAssertEqual(offer.payload["prompt"]?.stringValue, "arrange these windows evenly")
        XCTAssertEqual(
            ObjectActionGrammar.actions(for: offer).map(\.name),
            ["ai.ask"]
        )
    }

    func testExplicitAIPrefixOffersForShortPrompt() throws {
        let integration = integrationReturningStaged()
        let offer = try XCTUnwrap(integration.offerResult(for: "ask: summarize"))
        XCTAssertEqual(offer.payload["prompt"]?.stringValue, "summarize")
    }

    func testRespondDelegatesAndReturnsVisibleRungAndEgress() async throws {
        let integration = integrationReturningStaged()
        let response = try await integration.respond(prompt: "draft a reply")
        guard case let .staged(proposalID, rung, egress) = response else {
            return XCTFail("expected staged response, got \(response)")
        }
        XCTAssertEqual(proposalID, "proposal-1")
        XCTAssertEqual(rung, "L0")
        XCTAssertEqual(egress, "")
    }

    func testAnswerResponseShowsReadOnlyAnswerAndNeverStages() throws {
        let integration = LauncherAIIntegration { _ in
            .answer(text: "Paris is the capital of France.", rung: "L1", egressSummary: "")
        }
        let panel = LauncherPanelController(
            core: try SummonCore.inMemory(),
            aiIntegration: integration
        )
        panel.runAI(LauncherConfirmation(
            actionName: "ai.ask",
            result: SearchResult(
                id: "ai:fixture",
                title: "Ask local AI",
                kind: .command,
                payload: ["prompt": .string("what is the capital of france")]
            ),
            query: "what is the capital of france",
            requiresUserConfirmation: false
        ))

        pump(until: { !panel.aiAnswerView.answer.isEmpty })

        XCTAssertFalse(panel.aiAnswerView.isHidden)
        XCTAssertEqual(panel.aiAnswerView.answer, "Paris is the capital of France.")
        // The answer shape must never wear the staged Accept/Reject chrome.
        XCTAssertTrue(panel.stagedReviewView.isHidden)
    }

    func testPanelAcceptsOptionalAICompositionWithoutChangingNoAIBuilds() throws {
        let panel = LauncherPanelController(
            core: try SummonCore.inMemory(),
            aiIntegration: integrationReturningStaged()
        )
        XCTAssertNotNil(panel.aiIntegration)
    }

    func testUnavailableAIUsesDesignedDegradedCopy() throws {
        let integration = LauncherAIIntegration { _ in
            throw CoreError.io("raw provider failure")
        }
        let panel = LauncherPanelController(
            core: try SummonCore.inMemory(),
            aiIntegration: integration
        )
        let result = SearchResult(
            id: "ai:fixture",
            title: "Ask local AI",
            kind: .command,
            payload: ["prompt": .string("fixture prompt")]
        )
        panel.runAI(LauncherConfirmation(
            actionName: "ai.ask",
            result: result,
            query: "fixture prompt",
            requiresUserConfirmation: false
        ))

        pump(until: { panel.footerError == L10n.t(.degradedAI) })

        XCTAssertEqual(panel.footerError, L10n.t(.degradedAI))
        XCTAssertFalse(panel.footerError?.contains("raw provider failure") == true)
    }

    func testSearchOfferPresentOnlyWhenSearchIsWired() throws {
        let noSearch = LauncherAIIntegration { _ in .answer(text: "x", rung: "L1", egressSummary: "") }
        XCTAssertNil(noSearch.searchOffer(for: "who wrote 1984"))

        let withSearch = LauncherAIIntegration(
            handler: { _ in .answer(text: "x", rung: "L1", egressSummary: "") },
            searchHandler: { _, _ in .noResults }
        )
        let offer = try XCTUnwrap(withSearch.searchOffer(for: "who wrote 1984"))
        XCTAssertEqual(offer.payload["action"]?.stringValue, "web.search")
    }

    func testWebSearchAnswerShowsSummaryWithSources() throws {
        let integration = LauncherAIIntegration(
            handler: { _ in .answer(text: "x", rung: "L1", egressSummary: "") },
            searchHandler: { _, _ in
                .answer(
                    text: "Canberra is the capital.",
                    sources: ["Canberra — https://en.wikipedia.org/wiki/Canberra"],
                    rung: "L1"
                )
            }
        )
        let panel = LauncherPanelController(core: try SummonCore.inMemory(), aiIntegration: integration)
        panel.runWebSearch(LauncherConfirmation(
            actionName: "web.search",
            result: SearchResult(
                id: "web:fixture",
                title: "Search the web & answer",
                kind: .command,
                payload: ["prompt": .string("capital of australia")]
            ),
            query: "capital of australia",
            requiresUserConfirmation: false
        ))

        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        XCTAssertFalse(panel.aiAnswerView.isHidden)
        XCTAssertTrue(panel.aiAnswerView.answer.contains("Canberra is the capital."))
        XCTAssertTrue(panel.aiAnswerView.answer.contains("Sources:"))
    }

    func testQuestionQueryOffersBothLocalAndWebSearch() throws {
        let integration = LauncherAIIntegration(
            handler: { _ in .answer(text: "x", rung: "L1", egressSummary: "") },
            searchHandler: { _, _ in .noResults }
        )
        let panel = LauncherPanelController(core: try SummonCore.inMemory(), aiIntegration: integration)
        panel.show(markFirstRunSeen: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        defer { panel.hide() }

        panel.searchField.stringValue = "who wrote 1984?"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))

        let actions = panel.session.results.compactMap { $0.payload["action"]?.stringValue }
        XCTAssertTrue(actions.contains("ai.ask"), "expected the Ask-local-AI offer; got \(actions)")
        XCTAssertTrue(actions.contains("web.search"), "expected the web-search offer; got \(actions)")
    }

    /// 2026-11-02: Enter pressed while a later keystroke's search was still running
    /// confirmed a row for the older query ("Ho" opened the Home app, not the
    /// question's web search). Enter must wait for the current results instead.
    func testEnterWaitsForTheSearchOfWhatIsInTheField() throws {
        let ran = LockedBox<[String]>([])
        let integration = LauncherAIIntegration(
            handler: { _ in .answer(text: "x", rung: "L1", egressSummary: "") },
            searchHandler: { prompt, _ in
                ran.append(prompt)
                return .answer(text: "Fly.", sources: [], rung: "apple-fm")
            }
        )
        let panel = LauncherPanelController(core: try SummonCore.inMemory(), aiIntegration: integration)
        panel.show(markFirstRunSeen: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        defer { panel.hide() }

        // A short, app-matching query lands first.
        panel.searchField.stringValue = "Ho"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        // The full question is typed and Enter is pressed before its search lands.
        panel.searchField.stringValue = "how to get to france from New York?"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        panel.confirmSelection()
        XCTAssertTrue(ran.value.isEmpty, "Enter did not act on the stale rows")
        XCTAssertTrue(panel.aiAnswerView.isHidden, "nothing was confirmed yet")
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))

        XCTAssertFalse(panel.aiAnswerView.isHidden, "the deferred Enter ran the current query's first offer")
        XCTAssertEqual(panel.aiAnswerView.answer, "x", "it answered the question, not the app row")
    }

    /// Codex review 2026-11-02: Enter, then more typing, must not run the first result of the
    /// later query without another Enter.
    func testATypedKeyAfterEnterWithdrawsTheWaitingEnter() throws {
        let integration = LauncherAIIntegration(
            handler: { _ in .answer(text: "x", rung: "L1", egressSummary: "") },
            searchHandler: { _, _ in .noResults }
        )
        let panel = LauncherPanelController(core: try SummonCore.inMemory(), aiIntegration: integration)
        panel.show(markFirstRunSeen: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        defer { panel.hide() }

        panel.searchField.stringValue = "how to get to france from New York?"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        panel.confirmSelection() // waits for the search
        panel.searchField.stringValue = "how to get to italy from New York?"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        pump(until: { !panel.session.results.isEmpty })
        RunLoop.main.run(until: Date().addingTimeInterval(0.3)) // room for a wrong Enter to land

        XCTAssertTrue(panel.aiAnswerView.isHidden, "no Enter was pressed after the second query")
        XCTAssertFalse(panel.session.results.isEmpty, "its offers are showing, waiting for Enter")
    }

    func testSearchPromotesToPrimaryOnceConsentIsSticky() {
        let handler: @Sendable (String) async throws -> LauncherAIResponse = { _ in
            .answer(text: "x", rung: "L1", egressSummary: "")
        }
        let search: @Sendable (String, String?) async throws -> LauncherWebSearchResponse = { _, _ in
            .noResults
        }
        func firstAction(sticky: Bool) -> String? {
            LauncherAIIntegration(handler: handler, searchHandler: search, consentIsSticky: { sticky })
                .offers(for: "who wrote 1984").first?.payload["action"]?.stringValue
        }
        // Before sticky consent: local first (nothing egresses unasked).
        XCTAssertEqual(firstAction(sticky: false), "ai.ask")
        // After "Always": search is the primary offer — Enter searches directly.
        XCTAssertEqual(firstAction(sticky: true), "web.search")
    }

    func testExplicitDefaultActionPreferenceOverridesAutoPromotion() {
        let handler: @Sendable (String) async throws -> LauncherAIResponse = { _ in
            .answer(text: "x", rung: "L1", egressSummary: "")
        }
        let search: @Sendable (String, String?) async throws -> LauncherWebSearchResponse = { _, _ in
            .noResults
        }
        func firstAction(preference: Bool?, sticky: Bool) -> String? {
            LauncherAIIntegration(
                handler: handler, searchHandler: search,
                consentIsSticky: { sticky }, searchDefaultIsPrimary: { preference }
            ).offers(for: "who wrote 1984").first?.payload["action"]?.stringValue
        }
        // "Web search first" wins even before sticky consent.
        XCTAssertEqual(firstAction(preference: true, sticky: false), "web.search")
        // "Local answer first" wins even after sticky consent.
        XCTAssertEqual(firstAction(preference: false, sticky: true), "ai.ask")
        // "Automatic" (nil) defers to sticky consent — the prior behavior.
        XCTAssertEqual(firstAction(preference: nil, sticky: false), "ai.ask")
        XCTAssertEqual(firstAction(preference: nil, sticky: true), "web.search")
    }

    /// Field-report regression: "set the volume to 30%" was web-searched (and the
    /// web answer falsely claimed it staged). An action-shaped query must ALWAYS
    /// lead with the staging path, even when web search is primary by both sticky
    /// consent and explicit preference. Only questions may lead with search.
    func testActionQueryAlwaysLeadsWithStagingNeverSearch() {
        let handler: @Sendable (String) async throws -> LauncherAIResponse = { _ in
            .answer(text: "x", rung: "L1", egressSummary: "")
        }
        let search: @Sendable (String, String?) async throws -> LauncherWebSearchResponse = { _, _ in
            .noResults
        }
        // Stand-in for SystemReaders.mutatingIntents (SummonAI, not linked in UI tests).
        let isAction: @Sendable (String) -> Bool = {
            let q = $0.lowercased()
            return q.contains("set the volume") || q.contains("make a snippet")
        }
        func firstAction(_ query: String) -> String? {
            LauncherAIIntegration(
                handler: handler, searchHandler: search,
                consentIsSticky: { true },             // search primary by consent…
                searchDefaultIsPrimary: { true },      // …and by explicit preference
                isActionQuery: isAction
            ).offers(for: query).first?.payload["action"]?.stringValue
        }
        // Actions stage, no matter how primary search is.
        XCTAssertEqual(firstAction("set the volume to 30%"), "ai.ask")
        XCTAssertEqual(firstAction("make a snippet called sig"), "ai.ask")
        // Questions still lead with search when search is primary.
        XCTAssertEqual(firstAction("who wrote 1984"), "web.search")
    }

    private func integrationReturningStaged() -> LauncherAIIntegration {
        LauncherAIIntegration { _ in
            .staged(proposalID: "proposal-1", rung: "L0", egressSummary: "")
        }
    }

    /// Runs the main loop until `done` holds or 5 s pass. A fixed short wait failed under heavy
    /// load (load average 20–60 on 2026-11-29) although the code was right.
    private func pump(until done: () -> Bool, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.lock(); defer { lock.unlock() }; return stored }
}

private extension LockedBox where Value == [String] {
    func append(_ item: String) { lock.lock(); stored.append(item); lock.unlock() }
}
