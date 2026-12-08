import Foundation
import SummonCore
import Vision

/// Reads a screenshot with Apple Vision on this Mac: the text it shows (accurate recognition,
/// language detected automatically) and the image labels Vision's classifier gives it.
/// Nothing leaves the Mac.
public enum ScreenshotReader {
    public static func facts(at url: URL) throws -> ScreenshotNaming.Facts {
        let handler = VNImageRequestHandler(url: url)
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = true
        text.automaticallyDetectsLanguage = true
        let classify = VNClassifyImageRequest()
        try handler.perform([text, classify])
        let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let labels = (classify.results ?? [])
            .filter { $0.confidence >= 0.1 }
            .prefix(10)
            .map { ScreenshotNaming.Label(identifier: $0.identifier, confidence: $0.confidence) }
        return ScreenshotNaming.Facts(text: lines.joined(separator: "\n"), labels: Array(labels))
    }
}

extension SummonAIService {
    /// Names one screenshot: Vision's facts, a title from the local model (Apple FM first), and
    /// the grounding check. With no model, or no grounded title, only the tags are kept.
    public func planScreenshotName(facts: ScreenshotNaming.Facts) async -> ScreenshotNaming.Plan {
        guard !facts.isEmpty else { return ScreenshotNaming.Plan(title: nil, tags: []) }
        // With no text there is nothing a title could be grounded in, so the model is not asked.
        guard !facts.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ScreenshotNaming.plan(proposal: nil, facts: facts)
        }
        let span = UsageLog.span("screenshot.name", ["textChars": String(facts.text.count), "labels": String(facts.labels.count)])
        // What a screenshot shows never reaches the usage log (Codex review of badc748).
        let proposal = try? await ladder.complete(prompt: ScreenshotNaming.prompt(for: facts), logContent: false).text
        let plan = ScreenshotNaming.plan(proposal: proposal, facts: facts)
        span.end(["modelAnswered": String(proposal != nil), "titled": String(plan.title != nil), "tags": String(plan.tags.count)])
        return plan
    }
}
