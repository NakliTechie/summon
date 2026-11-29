import AppKit
import Foundation
import SummonCore

extension LauncherPanelController {
    func startSpinner(_ mode: OrbSpinnerView.Mode) {
        answerGeneration &+= 1
        aiAnswerView.clear()
        showingSpinner = true
        orbSpinner.start(mode)
        applyLayout(animated: true)
    }

    func stopSpinner() {
        showingSpinner = false
        orbSpinner.stop()
    }

    /// Invoke the local AI for the confirmed "Ask local AI" offer. A plain-text
    /// answer is shown read-only (answer shape); a machine action is staged for
    /// Accept/Reject (staged shape). Nothing here auto-executes.
    func runAI(_ confirmation: LauncherConfirmation) {
        guard let aiIntegration else {
            footerError = "AI is unavailable in this build"
            applyLayout(animated: false)
            return
        }
        let prompt = confirmation.result.payload["prompt"]?.stringValue ?? confirmation.query
        footerError = "Thinking on-device…"
        startSpinner(.thinking)
        let span = UsageLog.span("launcher.ai", ["prompt": prompt])

        let operation = Task.detached(priority: .userInitiated) {
            try await aiIntegration.respond(prompt: prompt)
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let response = try await operation.value
                self.stopSpinner()
                span.end(Self.usageFields(response))
                switch response {
                case let .answer(text, rung, egress):
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.footerError = "No answer for that"
                        self.applyLayout(animated: true)
                    } else {
                        self.presentAIAnswer(text: text, rung: rung, egress: egress)
                        // Local answer is on screen fast; if the user has already
                        // opted into web egress, quietly refine it against the web.
                        self.augmentAnswerWithWeb(prompt: prompt, localText: text, localRung: rung)
                    }
                case let .staged(_, rung, egress):
                    self.refreshStagedStrip()
                    let e = egress.isEmpty ? "nothing left this Mac" : egress
                    self.footerError = "Staged via \(rung) · \(e)"
                    self.applyLayout(animated: true)
                case let .performed(text):
                    // A safe action the harness ran — show the truthful result.
                    self.presentAIAnswer(text: text, rung: "done", egress: "nothing left this Mac")
                }
            } catch {
                span.fail(error)
                self.stopSpinner()
                self.footerError = L10n.t(.degradedAI)
                self.applyLayout(animated: true)
            }
        }
    }

    /// After the fast on-device answer lands, refine it against the web in
    /// parallel — but only when the user has already granted sticky ("Always
    /// Allow") web consent, so nothing egresses without that one-time opt-in.
    /// A newer/current web-grounded answer replaces the local text and adds its
    /// sources; anything short of a real web answer leaves the local answer alone.
    func augmentAnswerWithWeb(prompt: String, localText: String, localRung: String) {
        guard let ai = aiIntegration, ai.searchAvailable, ai.webConsentIsSticky else { return }
        let generation = answerGeneration
        showWebSearchStatus("Checking the web…")
        applyLayout(animated: true)
        let span = UsageLog.span("launcher.web.refine", ["prompt": prompt])

        let operation = Task.detached(priority: .userInitiated) {
            try await ai.search(prompt: prompt)
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let response: LauncherWebSearchResponse?
            do {
                response = try await operation.value
                span.end(response.map(Self.usageFields) ?? [:])
            } catch {
                span.fail(error)
                response = nil
            }
            // The user moved on (dismissed, or asked something else) — drop it.
            guard self.answerGeneration == generation else { return }
            self.showWebSearchStatus(nil)
            guard case let .answer(webText, sources, rung)? = response,
                  !webText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                // No usable web answer: keep the local one exactly as shown.
                self.applyLayout(animated: true)
                return
            }
            self.presentAIAnswer(
                text: webText,
                rung: "\(localRung) → \(rung) · web-grounded",
                egress: "query sent to the web",
                sources: sources
            )
        }
    }

    /// Show a read-only answer. It replaces the offer row and carries no Accept gate.
    func presentAIAnswer(text: String, rung: String, egress: String, sources: [String] = []) {
        let egressNote = egress.isEmpty ? "nothing left this Mac" : egress
        session.applyResults(searchField.stringValue, [])
        aiAnswerView.display(title: "Answer · \(rung) · \(egressNote)", answer: text, sources: sources)
        // Grow the card to fit the answer (capped; scrolls beyond the cap).
        let fitted = aiAnswerView.fittingHeight(forWidth: panelWidth - 32)
        answerBandHeight = min(maxAnswerBandHeight, max(72, fitted))
        footerError = nil
        applyLayout(animated: true)
        // After the layout animation settles, log what the card draws.
        if UsageLog.isEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, !self.aiAnswerView.isHidden else { return }
                UsageLog.record("launcher.answer.drawn", self.aiAnswerView.drawnState())
            }
        }
    }

    func dismissAIAnswer() {
        aiAnswerView.clear()
        footerError = nil
        applyLayout(animated: true)
    }

    @objc func copyAnswer() {
        do {
            try stagedTextWriter(aiAnswerView.answer)
            footerError = "Copied"
        } catch {
            footerError = "Copy failed: \(error.localizedDescription)"
        }
        applyLayout(animated: true)
    }

    /// Copy the answer and dismiss the launcher so focus returns to the prior app
    /// for an immediate ⌘V. (Direct auto-paste is a deferred follow-up.)
    @objc func insertAnswer() {
        try? stagedTextWriter(aiAnswerView.answer)
        hide()
    }

    /// Search the web and answer (harness-driven). First use asks consent; on a
    /// grounded result the read-only answer card shows the summary + its sources.
    /// `approvedHost` is the host the user just allowed in the consent prompt; the search uses
    /// that approval only if the same host still answers (the provider can change meanwhile).
    func runWebSearch(_ confirmation: LauncherConfirmation, approvedHost: String? = nil) {
        guard let aiIntegration else {
            footerError = "AI is unavailable in this build"
            applyLayout(animated: false)
            return
        }
        let prompt = confirmation.result.payload["prompt"]?.stringValue ?? confirmation.query
        footerError = "Searching the web…"
        startSpinner(.searching)
        let span = UsageLog.span("launcher.web", ["prompt": prompt, "allowOnce": String(approvedHost != nil)])

        let operation = Task.detached(priority: .userInitiated) {
            try await aiIntegration.search(prompt: prompt, approvedHost: approvedHost)
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let response = try await operation.value
                self.stopSpinner()
                span.end(Self.usageFields(response))
                switch response {
                case let .answer(text, sources, rung):
                    self.presentAIAnswer(text: text, rung: "\(rung) · web", egress: "query sent to the web", sources: sources)
                case let .needsConsent(host):
                    self.promptWebConsent(host: host, confirmation: confirmation)
                case .noResults:
                    self.footerError = "No web results for that"
                    self.applyLayout(animated: true)
                case .unavailable:
                    self.footerError = "Web search is unavailable"
                    self.applyLayout(animated: true)
                }
            } catch {
                span.fail(error)
                self.stopSpinner()
                // Exa's own errors (free limit used up, key refused) say what to do; show them as is.
                let exaReason = (error as? LocalizedError)?.errorDescription.flatMap { $0.hasPrefix("Exa") ? $0 : nil }
                self.footerError = exaReason ?? L10n.t(.degradedAI)
                self.applyLayout(animated: true)
            }
        }
    }

    static func usageFields(_ response: LauncherAIResponse) -> [String: String] {
        switch response {
        case let .answer(text, rung, egress): return ["kind": "answer", "rung": rung, "egress": egress, "answer": text]
        case let .staged(id, rung, egress): return ["kind": "staged", "rung": rung, "egress": egress, "proposal": id]
        case let .performed(text): return ["kind": "performed", "answer": text]
        }
    }

    static func usageFields(_ response: LauncherWebSearchResponse) -> [String: String] {
        switch response {
        case let .answer(text, sources, rung):
            return ["kind": "answer", "rung": rung, "answer": text, "sources": sources.joined(separator: " | ")]
        case let .needsConsent(host): return ["kind": "needsConsent", "host": host]
        case .noResults: return ["kind": "noResults"]
        case .unavailable: return ["kind": "unavailable"]
        }
    }

    private func promptWebConsent(host: String, confirmation: LauncherConfirmation) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Search the web?"
        alert.informativeText = "Your query will be sent to \(host). "
            + "The answer is composed on this Mac — nothing else leaves."
            + (WebSearchProviderChoice.disclosure(forHost: host).map { "\n\n" + $0 } ?? "")
        alert.addButton(withTitle: "Always Allow")
        alert.addButton(withTitle: "Allow Once")
        alert.addButton(withTitle: "Don't Allow")
        switch withResignHideSuppressed({ alert.runModal() }) {
        case .alertFirstButtonReturn:
            aiIntegration?.grantSearchConsent(always: true, host: host)
            runWebSearch(confirmation, approvedHost: host)
        case .alertSecondButtonReturn:
            runWebSearch(confirmation, approvedHost: host)
        default:
            footerError = "Web search declined"
            applyLayout(animated: true)
        }
    }
}
