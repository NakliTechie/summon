import Foundation
import SummonCore

/// Detects which AI rungs are available. Never a settings screen — pure detection.
public final class AILadder: @unchecked Sendable {
    public private(set) var rungs: [any ModelRung]

    public init(rungs: [any ModelRung]? = nil) {
        if let rungs {
            self.rungs = rungs
        } else {
            self.rungs = Self.defaultProductionRungs()
        }
    }

    public static func defaultProductionRungs(modelsContainer: URL? = nil) -> [any ModelRung] {
        var list: [any ModelRung] = []
        // L1 first where hardware allows.
        if #available(macOS 26.0, *) {
            list.append(AppleFoundationModelRung())
        } else {
            list.append(UnavailableAppleFoundationModelRung())
        }
        // Experimental user-managed L0 MLX adapter (D7 interim decision).
        do {
            let store = try FileL0WeightStore(container: modelsContainer)
            list.append(L0PackagedModelRung.production(store: store))
        } catch {
            list.append(UnavailableProductionModelRung(
                id: .mlx,
                displayName: "Experimental local MLX",
                reason: "model storage unavailable: \(error.localizedDescription)"
            ))
        }
        return list
    }

    /// Ensure a Tier-1 local-model rung (Ollama / LM Studio) is present, as the
    /// fallback after Apple FM (`preferredRung` decides the order). Needs `core`
    /// for the loopback egress authorization. Idempotent.
    public func ensureLocalModelRung(core: SummonCore) {
        guard !rungs.contains(where: { $0.id == .localServer }) else { return }
        rungs.append(LocalModelRung(core: core))
    }

    public struct StatusRow: Sendable, Hashable, Equatable {
        public let id: ModelRungID
        public let displayName: String
        public let available: Bool
        public let detail: String
    }

    public func status() async -> [StatusRow] {
        var rows: [StatusRow] = []
        for rung in rungs {
            let avail = await rung.availability()
            switch avail {
            case .available:
                rows.append(StatusRow(
                    id: rung.id, displayName: rung.displayName,
                    available: true, detail: "available"
                ))
            case .unavailable(let reason):
                rows.append(StatusRow(
                    id: rung.id, displayName: rung.displayName,
                    available: false, detail: reason
                ))
            }
        }
        return rows
    }

    /// Apple FM first: built in, no extra process, lowest latency. A running local
    /// server is the fallback, because a cold server can take minutes to load its
    /// model (decided 2026-10-30).
    public static let preference: [ModelRungID] = [.appleFM, .localServer, .mlx, .fake]

    public static let appleFMDeadlineSeconds = 25.0

    public func preferredRung() async -> (any ModelRung)? {
        let preference = Self.preference
        for id in preference {
            if let rung = rungs.first(where: { $0.id == id }) {
                let span = UsageLog.span("ai.availability", ["rung": id.rawValue])
                let available = (await rung.availability()).isAvailable
                span.end(["available": String(available)])
                if available { return rung }
            }
        }
        return nil
    }

    /// `logContent: false` keeps the prompt and the answer out of the usage log (only their
    /// lengths go in), for calls built from what is on screen, such as screenshot naming.
    public func complete(prompt: String, logContent: Bool = true) async throws -> ModelCompletion {
        guard let rung = await preferredRung() else {
            UsageLog.record("ai.complete.norung")
            throw ModelRungError.unavailable(.appleFM, "no AI rung available (the MLX rung needs consent and weights)")
        }
        let span = UsageLog.span(
            "ai.complete", ["rung": rung.id.rawValue, "prompt": logContent ? prompt : "(\(prompt.count) characters)"]
        )
        do {
            // Apple FM shares the system's model service, so a busy Mac can leave a call
            // waiting for a minute or more (2026-11-02: 46 s with the spinner turning).
            // Stop waiting at the limit; a local server has its own request timeout.
            let completion = rung.id == .appleFM
                ? try await withDeadline(
                    seconds: Self.appleFMDeadlineSeconds,
                    timeout: ModelRungError.generationFailed(
                        "Apple Foundation Models did not answer within \(Int(Self.appleFMDeadlineSeconds)) s"
                    )
                ) { try await rung.complete(prompt: prompt) }
                : try await rung.complete(prompt: prompt)
            span.end(["answer": logContent ? completion.text : "(\(completion.text.count) characters)"])
            return completion
        } catch {
            // For screen content, the error's type only: its message can echo the prompt.
            if logContent { span.fail(error) } else { span.failWithoutDetail(error) }
            throw error
        }
    }

    /// Best-effort, unguaranteed preload of the preferred rung's model (e.g. on
    /// first keystroke). No latency guarantee for the generating session.
    public func prewarm() async {
        if let rung = await preferredRung() { rung.prewarm() }
    }
}

private struct UnavailableProductionModelRung: ModelRung, Sendable {
    let id: ModelRungID
    let displayName: String
    let reason: String

    func availability() async -> RungAvailability {
        .unavailable(reason: reason)
    }

    func complete(prompt: String) async throws -> ModelCompletion {
        throw ModelRungError.unavailable(id, reason)
    }
}

/// Staged AI output (propose-don't-dispose). Never auto-executed.
public struct StagedAIProposal: Sendable, Hashable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let createdAt: Date
    public let rung: ModelRungID
    public let prompt: String
    public let output: String
    public let egressSummary: String
    public var state: State

    public enum State: String, Sendable, Hashable, Codable, Equatable {
        case staged
        case accepted
        case rejected
    }

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        rung: ModelRungID,
        prompt: String,
        output: String,
        egressSummary: String,
        state: State = .staged
    ) {
        self.id = id
        self.createdAt = createdAt
        self.rung = rung
        self.prompt = prompt
        self.output = output
        self.egressSummary = egressSummary
        self.state = state
    }
}

public final class AIStagingStore: @unchecked Sendable {
    private var items: [UUID: StagedAIProposal] = [:]
    private let lock = NSLock()

    public init() {}

    public func stage(_ proposal: StagedAIProposal) {
        lock.lock(); defer { lock.unlock() }
        items[proposal.id] = proposal
    }

    public func get(_ id: UUID) -> StagedAIProposal? {
        lock.lock(); defer { lock.unlock() }
        return items[id]
    }

    public func allStaged() -> [StagedAIProposal] {
        lock.lock(); defer { lock.unlock() }
        return items.values.filter { $0.state == .staged }.sorted { $0.createdAt > $1.createdAt }
    }

    public func accept(_ id: UUID) -> StagedAIProposal? {
        lock.lock(); defer { lock.unlock() }
        guard var p = items[id], p.state == .staged else { return nil }
        p.state = .accepted
        items[id] = p
        return p
    }

    public func reject(_ id: UUID) -> StagedAIProposal? {
        lock.lock(); defer { lock.unlock() }
        guard var p = items[id], p.state == .staged else { return nil }
        p.state = .rejected
        items[id] = p
        return p
    }
}

/// Day-1 AI face: ladder + staging. Journals via SummonCore when present.
/// The two shapes an AI invocation can resolve to (the answer-vs-action split).
public struct AIResponse: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Plain text — displayed read-only; executes nothing, so it is not staged.
        case answer(text: String)
        /// A destructive action — staged for explicit Accept/Reject.
        case staged(proposalID: String)
        /// A safe, reversible action the harness already ran — a truthful result.
        case performed(text: String)
    }
    public let kind: Kind
    public let rung: ModelRungID
    public let egressSummary: String

    public init(kind: Kind, rung: ModelRungID, egressSummary: String) {
        self.kind = kind
        self.rung = rung
        self.egressSummary = egressSummary
    }
}

/// Result of a harness-driven web search + on-device synthesis.
public enum WebSearchOutcome: Sendable, Equatable {
    /// `note` is non-nil when the configured provider failed and the answer came
    /// from the keyless fallback — the surface never presents a fallback as if the
    /// configured provider had answered.
    case answer(text: String, rung: ModelRungID, sources: [WebHit], note: String?)
    case needsConsent(host: String)
    case disabled
    case noResults
}

public final class SummonAIService: @unchecked Sendable {
    public let ladder: AILadder
    public let staging: AIStagingStore
    public let core: SummonCore?
    /// Keyless floor used when the configured provider fails. Injectable so tests
    /// never reach the network; production keeps the Wikipedia client.
    public var fallbackProvider: any AuthorizedWebSearchProvider = WikipediaSearchClient()
    /// Reads one Wikipedia article for list and ordinal questions (`WebPageRead`). Injectable so
    /// tests never reach the network.
    public var pageReader: any WikipediaArticleReading = WikipediaArticleReader()
    /// Where the optional Exa API key lives; tests point it at an item that never exists.
    public var exaKeychain = KeychainSecret.exaAPIKey

    public init(
        ladder: AILadder = AILadder(),
        staging: AIStagingStore = AIStagingStore(),
        core: SummonCore? = nil
    ) {
        self.ladder = ladder
        self.staging = staging
        self.core = core
    }

    /// Production service: installs the Tier-1 local-model rung (Ollama / LM Studio),
    /// preferred over Apple FM. Use everywhere the shipping app/CLI builds AI; tests
    /// construct `SummonAIService(core:)` directly to keep their own ladders.
    public static func production(core: SummonCore) -> SummonAIService {
        let service = SummonAIService(core: core)
        service.ladder.ensureLocalModelRung(core: core)
        return service
    }

    public func completeAndStage(
        prompt: String,
        actor: ActorTag = .user
    ) async throws -> StagedAIProposal {
        let completion = try await ladder.complete(prompt: prompt)
        let proposal = StagedAIProposal(
            rung: completion.rung,
            prompt: prompt,
            output: completion.text,
            egressSummary: completion.egressSummary
        )
        if let core {
            try core.staged.migrate()
            try core.staged.upsert(PersistedStagedProposal(
                id: proposal.id.uuidString,
                createdAt: proposal.createdAt,
                rung: completion.rung.rawValue,
                prompt: prompt,
                output: completion.text,
                egressSummary: completion.egressSummary,
                state: "staged"
            ))
            do {
                _ = try core.dispatch(
                    action: .settingsSet(
                        key: "ai.lastInvocation",
                        value: .object([
                            "rung": .string(completion.rung.rawValue),
                            "egress": .string(completion.egressSummary),
                            "proposalID": .string(proposal.id.uuidString),
                            "promptChars": .number(Double(prompt.count)),
                        ])
                    ),
                    actor: actor
                )
            } catch let dispatchError {
                do {
                    try core.staged.delete(id: proposal.id.uuidString)
                } catch let rollbackError {
                    throw CoreError.store(
                        "AI invocation audit failed: \(dispatchError.localizedDescription); "
                            + "proposal rollback failed: \(rollbackError.localizedDescription)"
                    )
                }
                throw dispatchError
            }
        } else {
            staging.stage(proposal)
        }
        return proposal
    }

    /// Answer path of the answer-vs-action split. With no tools wired, every model
    /// completion is a plain answer: it executes nothing, so it is NOT staged — it
    /// is returned for read-only display. The invocation is still journaled as an
    /// audit. When tool-use lands (Chunk D), a model tool call routes to the staged
    /// action path (`completeAndStage`) instead.
    public func respond(
        prompt: String,
        actor: ActorTag = .user
    ) async throws -> AIResponse {
        // Action commands are harness-driven: parse the typed action deterministically,
        // then do the safe thing or stage the destructive one. The model is never
        // asked to act, so it can never fail to call a tool or claim it did.
        if let action = SummonActionParser.parse(prompt) {
            return try performOrStage(action, prompt: prompt, actor: actor)
        }
        // A clearly-unsupported action command gets a deterministic, honest decline —
        // the model is not asked, so it can't offer to "help" with what Summon can't do.
        if let reason = SummonActionParser.declineReason(prompt) {
            return AIResponse(kind: .answer(text: reason), rung: .appleFM, egressSummary: "")
        }
        let completion = try await ladder.complete(prompt: prompt)
        if let core {
            _ = try core.dispatch(
                action: .settingsSet(
                    key: "ai.lastInvocation",
                    value: .object([
                        "rung": .string(completion.rung.rawValue),
                        "egress": .string(completion.egressSummary),
                        "kind": .string("answer"),
                        "promptChars": .number(Double(prompt.count)),
                    ])
                ),
                actor: actor
            )
        }
        return AIResponse(
            kind: .answer(text: completion.text),
            rung: completion.rung,
            egressSummary: completion.egressSummary
        )
    }

    /// Do-safe / stage-destructive. A reversible action runs immediately (actor
    /// `.user`) and returns a truthful result; a destructive one is staged for
    /// Accept. The harness performs and reports — the model never claims it acted.
    private func performOrStage(
        _ action: CoreAction,
        prompt: String,
        actor: ActorTag
    ) throws -> AIResponse {
        if DestructiveGuard.isDestructive(action) {
            let id = try stageAction(action, prompt: prompt, actor: actor)
            return AIResponse(kind: .staged(proposalID: id), rung: .appleFM, egressSummary: "")
        }
        guard let core else {
            return AIResponse(
                kind: .answer(text: "That action isn't available in this build."),
                rung: .appleFM, egressSummary: ""
            )
        }
        let result = try core.dispatch(action: action, actor: actor)
        switch result.outcome {
        case .applied:
            return AIResponse(
                kind: .performed(text: Self.performedSummary(action)),
                rung: .appleFM, egressSummary: ""
            )
        case .rejected(let reason):
            return AIResponse(
                kind: .answer(text: "Couldn't do that: \(reason)"),
                rung: .appleFM, egressSummary: ""
            )
        case .staged(let proposalID):
            return AIResponse(kind: .staged(proposalID: proposalID), rung: .appleFM, egressSummary: "")
        }
    }

    /// Stages a destructive action as an agent-rung proposal (the amber Accept path),
    /// journals it, notifies observers, and rolls back if the audit write fails.
    private func stageAction(_ action: CoreAction, prompt: String, actor: ActorTag) throws -> String {
        guard let core else {
            let proposal = StagedAIProposal(
                rung: .appleFM, prompt: prompt,
                output: (try? SchemaGate().reviewedText(for: action)) ?? action.name,
                egressSummary: ""
            )
            staging.stage(proposal)
            return proposal.id.uuidString
        }
        try core.staged.migrate()
        let reviewedText = try SchemaGate().reviewedText(for: action)
        let proposalID = UUID().uuidString
        try core.staged.upsert(PersistedStagedProposal(
            id: proposalID, rung: "agent", prompt: prompt,
            output: reviewedText, egressSummary: "local-stage", state: "staged"
        ))
        do {
            _ = try core.dispatch(
                action: .settingsSet(key: "ai.lastInvocation", value: .object([
                    "kind": .string("staged-action"),
                    "action": .string(action.name),
                    "proposalID": .string(proposalID),
                ])),
                actor: actor
            )
        } catch {
            try? core.staged.delete(id: proposalID)
            throw error
        }
        NotificationCenter.default.post(
            name: .summonStagedProposalDidChange, object: nil,
            userInfo: ["proposalID": proposalID]
        )
        return proposalID
    }

    /// Truthful past-tense summary of an action the harness just applied.
    static func performedSummary(_ action: CoreAction) -> String {
        switch action {
        case .moduleRun(_, _, let path, let payload):
            if let path, path.contains("set-volume/"), let level = path.split(separator: "/").last {
                return "Volume set to \(level)%."
            }
            if case .string(let title) = payload["title"] { return title }
            return "Done."
        case .snippetUpsert(_, let name, _, _):
            return "Snippet “\(name)” saved."
        case .quicklinkUpsert(_, let name, _, _):
            return "Quicklink “\(name)” saved."
        default:
            return "Done."
        }
    }

    // MARK: - Web search (harness-driven: consent → egress-gated fetch → RAG)

    /// The user's explicit default-action preference for a question:
    /// true = web-search-first, false = local-answer-first, nil = auto (defer to
    /// sticky consent). Backs `LauncherAIIntegration.searchIsPrimary`.
    public func searchDefaultIsPrimary() -> Bool? {
        guard let core, let value = (try? core.settings.get("search.defaultAction")) ?? nil else {
            return nil
        }
        switch value.stringValue {
        case "search": return true
        case "local": return false
        default: return nil
        }
    }

    /// Preload the model ahead of a likely request (wired to first keystroke).
    public func prewarm() async {
        await ladder.prewarm()
    }

    /// "Always Allow" for the provider at `host`. Exa keeps its own consent, so a yes given
    /// for the local provider never sends a query to Exa.
    public func webSearchConsentGranted(host: String? = nil) -> Bool {
        guard let core,
              let value = (try? core.settings.get(WebSearchProviderChoice.consentKey(forHost: host))) ?? nil
        else { return false }
        return value.boolValue == true
    }

    public func grantWebSearchConsentAlways(host: String? = nil, actor: ActorTag = .user) throws {
        guard let core else { return }
        _ = try core.dispatch(
            action: .settingsSet(key: WebSearchProviderChoice.consentKey(forHost: host), value: .bool(true)),
            actor: actor
        )
    }

    /// The provider the user chose in Settings: Exa only on an explicit opt-in, else nil
    /// (the caller resolves the local SearXNG or the Wikipedia floor).
    /// Throws when Exa is chosen and its saved key cannot be read, rather than quietly
    /// switching to keyless Exa (Codex review of 4d56a29).
    public func chosenRemoteProvider() throws -> (any AuthorizedWebSearchProvider)? {
        guard chosenProviderConsentHost() != nil else { return nil }
        let key: String?
        do {
            key = try exaKeychain.read()
        } catch {
            throw WebSearchError.network("Exa: Summon could not read the Exa API key from Keychain (\(error.localizedDescription))")
        }
        return ExaSearchClient(apiKey: key)
    }

    /// The host whose consent applies to the chosen provider: keyed or keyless Exa, or nil for
    /// local. Cheap enough to ask on every keystroke: the key check reads no secret, so it never
    /// prompts. An unreadable Keychain counts as keyless here; the search itself then throws.
    public func chosenProviderConsentHost() -> String? {
        guard let core else { return nil }
        let setting = ((try? core.settings.get(WebSearchProviderChoice.settingsKey)) ?? nil)?.stringValue
        guard WebSearchProviderChoice(setting: setting) == .exa else { return nil }
        return (try? exaKeychain.exists()) == true
            ? WebSearchProviderChoice.exaKeyedHost : WebSearchProviderChoice.exaKeylessHost
    }

    /// Answer a query by searching the web and synthesizing on-device (the
    /// Google-style summary). Harness-driven: consent is checked up front — no
    /// mid-generation prompt — egress is journaled per call, and only the query
    /// leaves; the answer is composed locally from the returned passages.
    public func searchAndAnswer(
        query: String,
        provider: AuthorizedWebSearchProvider,
        allowOnce: Bool = false,
        actor: ActorTag = .user
    ) async throws -> WebSearchOutcome {
        guard let core, core.webConfig.enabled else { return .disabled }
        // Exa needs both the Settings choice and its own consent; stale consent alone never reaches
        // it (Codex review of fc80e16).
        if WebSearchProviderChoice.isExaHost(provider.host), chosenProviderConsentHost() == nil {
            throw WebSearchError.network("Exa: Exa is not the web search provider in Settings")
        }
        guard allowOnce || webSearchConsentGranted(host: provider.host) else {
            return .needsConsent(host: provider.host)
        }
        let host = provider.host.lowercased()
        guard !host.isEmpty, let url = URL(string: "https://\(host)/") else { return .disabled }

        let intent = try core.dispatch(
            action: .egressRequested(purpose: EgressPurpose.userWeb.rawValue, host: host),
            actor: actor
        )
        guard let entry = try core.journal.entry(id: intent.envelopeID) else {
            throw CoreError.journal("web egress intent missing after dispatch")
        }
        let authorization = try NetworkSovereignty.authorize(
            url: url, purpose: .userWeb, actor: actor, journalEntry: entry
        )
        let searchQuery = WebEnrich.searchQuery(from: query)
        // The search takes about a second; warm the model for the answer meanwhile.
        await ladder.prewarm()
        let hits: [WebHit]
        var note: String?
        let searchSpan = UsageLog.span("web.search", ["host": host, "query": searchQuery])
        do {
            hits = try await provider.search(query: searchQuery, limit: 5, authorization: authorization)
            searchSpan.end(["hits": String(hits.count)])
        } catch let primaryError {
            searchSpan.fail(primaryError)
            // A configured SearXNG that is down or misconfigured must never dead-end
            // web search — fall back to the keyless floor, and say so: the caller
            // must be able to tell a fallback answer from the configured provider's.
            guard host != fallbackProvider.host.lowercased() else { throw primaryError }
            // Exa's consent covers Exa only: when it fails, stop with its error rather than send the
            // query to the local floor, which has its own consent (Codex review of 4d56a29).
            guard !WebSearchProviderChoice.isExaHost(host) else { throw primaryError }
            let fallbackSpan = UsageLog.span("web.search.fallback", ["host": fallbackProvider.host])
            do {
                hits = try await fallbackSearch(query: searchQuery, actor: actor)
                fallbackSpan.end(["hits": String(hits.count)])
            } catch {
                fallbackSpan.fail(error)
                throw error
            }
            note = "configured web search provider \(provider.host) failed "
                + "(\(primaryError.localizedDescription)); answered from \(fallbackProvider.host) instead"
        }
        guard !hits.isEmpty else { return .noResults }
        // A list or ordinal question reads the matching Wikipedia article, so the answer comes from
        // its numbered table. Wikipedia sits under the local search consent; with Exa chosen, that
        // consent must be granted on its own, because Exa's consent covers Exa only.
        var page: WebHit?
        var count: WebPageCount?
        if WebPageRead.wantsPage(query),
           !WebSearchProviderChoice.isExaHost(host) || webSearchConsentGranted(host: nil),
           let read = await readPage(question: query, searchQuery: searchQuery, hits: hits, actor: actor) {
            (page, count) = (read.page, read.count)
        }
        let snippetCharacters = note == nil ? provider.promptSnippetCharacters : fallbackProvider.promptSnippetCharacters
        let answer = await answerFromHits(query: query, hits: hits, snippetCharacters: snippetCharacters,
                                          page: page, count: count, now: Date())
        return .answer(text: answer.text, rung: answer.rung, sources: hits, note: note)
    }

    /// The answer to a web question from its results, after the search: the model's answer with
    /// its source named on the Mac, a count worked out on the Mac, or, for a "next" question the
    /// model refuses or fails, the earliest upcoming date found on the Mac. Separate from the
    /// search so the 1,000-question eval scores exactly this step on captured results.
    public func answerFromHits(
        query: String, hits: [WebHit], snippetCharacters: Int,
        page: WebHit? = nil, count: WebPageCount? = nil, now: Date
    ) async -> (text: String, rung: ModelRungID, foundOnMac: Bool) {
        // For a "next" question the Mac reads the dates on or after today from the snippets the
        // model sees, so the model is given them and a refusal or failure still gets the earliest.
        let upcoming = WebUpcomingDates.wantsDate(query)
            ? WebUpcomingDates.found(in: hits, snippetCharacters: snippetCharacters, now: now) : []
        // Synthesize an answer on-device when a model is available; otherwise return
        // the results themselves so web search still works without Apple Intelligence
        // (the on-device model is optional — the fetch already succeeded).
        if let completion = try? await ladder.complete(
            prompt: WebEnrich.enrichPrompt(
                question: query, hits: hits, snippetCharacters: snippetCharacters, page: page,
                today: now, upcoming: upcoming
            )
        ) {
            if WebUpcomingDates.isRefusal(completion.text), let line = WebUpcomingDates.answerLine(upcoming) {
                return (line, completion.rung, true)
            }
            // Name the result the answer came from, checked on the Mac; the model is not trusted to cite.
            let source = WebAnswerSource.line(answer: completion.text, question: query, hits: hits, preferred: page)
            var text = source.map { completion.text + "\n\n" + $0 } ?? completion.text
            // A count worked out on the Mac replaces the model's prose: no check of the prose can tell
            // "Indira Gandhi was the fourth" from "Indira Gandhi was the third". The count line names
            // the page it came from.
            if let count { text = count.line }
            return (text, completion.rung, false)
        }
        if let line = WebUpcomingDates.answerLine(upcoming) { return (line, .mlx, true) }
        return ("On-device answer synthesis is unavailable on this Mac — showing the top web results:", .mlx, false)
    }

    /// Keyless-floor fallback for when the configured provider (SearXNG) is
    /// unreachable — re-authorizes the fallback host's egress, then searches.
    private func fallbackSearch(query: String, actor: ActorTag) async throws -> [WebHit] {
        guard let authorization = try authorizeWeb(host: fallbackProvider.host, actor: actor) else { return [] }
        return try await fallbackProvider.search(query: query, limit: 5, authorization: authorization)
    }

    /// Journals a `.userWeb` egress intent for `host` and returns the authorization for it.
    private func authorizeWeb(host rawHost: String, actor: ActorTag) throws -> EgressAuthorization? {
        guard let core else { return nil }
        let host = rawHost.lowercased()
        guard !host.isEmpty, let url = URL(string: "https://\(host)/") else { return nil }
        let intent = try core.dispatch(
            action: .egressRequested(purpose: EgressPurpose.userWeb.rawValue, host: host),
            actor: actor
        )
        guard let entry = try core.journal.entry(id: intent.envelopeID) else { return nil }
        return try NetworkSovereignty.authorize(url: url, purpose: .userWeb, actor: actor, journalEntry: entry)
    }

    /// The Wikipedia article for a list or ordinal question, cut to what the prompt can hold, as a
    /// hit the source line can name. A Wikipedia hit among the results is used; otherwise one
    /// Wikipedia search finds the article. Any failure leaves the answer to the snippets.
    private func readPage(
        question: String, searchQuery: String, hits: [WebHit], actor: ActorTag
    ) async -> (page: WebHit, count: WebPageCount?)? {
        let span = UsageLog.span("web.page", ["host": pageReader.host])
        do {
            var title = WebPageRead.articleTitle(in: hits)
            if title == nil, fallbackProvider.host.lowercased() == pageReader.host.lowercased() {
                title = WebPageRead.articleTitle(in: try await fallbackSearch(query: searchQuery, actor: actor))
            }
            guard let title else {
                span.end(["read": "no article"])
                return nil
            }
            guard let authorization = try authorizeWeb(host: pageReader.host, actor: actor) else {
                span.end(["read": "not authorized"])
                return nil
            }
            let lines = try await pageReader.read(title: title, authorization: authorization)
            let excerpt = WebPageRead.excerpt(lines: lines, question: question)
            guard !excerpt.isEmpty else {
                span.end(["read": "empty", "title": title])
                return nil
            }
            // The count goes first, so the model reads it before the rows it was taken from.
            let count = WebPageRead.count(lines: lines, title: title, question: question)
            let text = count.map { $0.line + "\n" + excerpt } ?? excerpt
            span.end(["title": title, "chars": String(text.count), "counted": count == nil ? "no" : "yes"])
            let key = title.replacingOccurrences(of: " ", with: "_")
            return (WebHit(title: title, url: "https://\(pageReader.host)/wiki/\(key)", snippet: text), count)
        } catch {
            span.fail(error)
            return nil
        }
    }

    public func accept(id: UUID, actor: ActorTag = .user) throws -> StagedAIProposal? {
        if let core {
            guard let persisted = try core.staged.get(id.uuidString),
                  persisted.state == "staged" else { return nil }
            try core.acceptStagedTextProposal(
                id: id.uuidString,
                reviewedOutput: persisted.output,
                actor: actor
            )
            return Self.proposal(from: persisted, state: .accepted)
        }
        return staging.accept(id)
    }

    public func reject(id: UUID, actor: ActorTag = .user) throws -> StagedAIProposal? {
        if let core {
            guard let persisted = try core.staged.get(id.uuidString),
                  persisted.state == "staged" else { return nil }
            try core.rejectStagedProposal(id: id.uuidString, actor: actor)
            return Self.proposal(from: persisted, state: .rejected)
        }
        return staging.reject(id)
    }

    private static func proposal(
        from persisted: PersistedStagedProposal,
        state: StagedAIProposal.State
    ) -> StagedAIProposal? {
        guard let id = UUID(uuidString: persisted.id),
              let rung = ModelRungID(rawValue: persisted.rung) else {
            return nil
        }
        return StagedAIProposal(
            id: id,
            createdAt: persisted.createdAt,
            rung: rung,
            prompt: persisted.prompt,
            output: persisted.output,
            egressSummary: persisted.egressSummary,
            state: state
        )
    }
}
