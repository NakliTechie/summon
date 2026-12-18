import Foundation

/// Names the web result a model's answer came from, worked out on the Mac rather than
/// trusted to the model. On 2026-11-15 Apple FM answered "who was the third prime minister of
/// India" from a Careers360 Q&A snippet and named no source, although the prompt asked it to.
///
/// The answer's distinctive words (not in the question, not stop words) are matched against
/// each result's title and snippet. The result stating most of them is named; when none states
/// any, the card says so, so an answer from the model's memory is not mistaken for a sourced one.
public enum WebAnswerSource {
    /// `preferred` is a page read in full (`WebPageRead`): it is named whenever it states the answer,
    /// because the answer was told to come from it, even when a snippet matches as well.
    public static func line(answer: String, question: String, hits: [WebHit], preferred: WebHit? = nil) -> String? {
        guard !hits.isEmpty || preferred != nil, !saysSourcesDoNotAnswer(answer) else { return nil }
        let asked = Set(words(question))
        let distinctive = Set(words(answer)).subtracting(asked).subtracting(stopWords)
        guard !distinctive.isEmpty else { return nil }
        if let preferred, distinctive.intersection(Set(words(preferred.title + " " + preferred.snippet))).count * 2
            >= distinctive.count {
            return name(preferred)
        }
        let hits = (preferred.map { [$0] } ?? []) + hits
        // Most distinctive words first; on a tie, most of the answer's words in all (so "Alice won the
        // race" goes to the result saying she won, not the one saying she withdrew). The named result
        // must state at least half the distinctive words.
        let answerWords = Set(words(answer)).subtracting(stopWords)
        var best: (index: Int, score: Int, overall: Int)?
        for (index, hit) in hits.enumerated() {
            let stated = Set(words(hit.title + " " + hit.snippet))
            let score = distinctive.intersection(stated).count
            let overall = answerWords.intersection(stated).count
            guard score > 0 else { continue }
            if best.map({ score > $0.score || (score == $0.score && overall > $0.overall) }) ?? true {
                best = (index, score, overall)
            }
        }
        guard let best, best.score * 2 >= distinctive.count else {
            return "No result above states this answer; check it before relying on it."
        }
        return name(hits[best.index])
    }

    private static func name(_ hit: WebHit) -> String {
        let site = URL(string: hit.url)?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
        return "From: \(hit.title)" + (site.map { " (\($0))" } ?? "")
    }

    /// "The sources do not say …" or "I cannot answer this question": there is no answer to
    /// attribute. The second form came from Apple FM on 2026-12-18 ("I cannot answer this question
    /// as it is not listed in the provided sources") and got the "No result above" line instead.
    public static func saysSourcesDoNotAnswer(_ answer: String) -> Bool {
        answer.range(
            of: #"\b(?:sources?|results?)\b[^.]{0,40}\b(?:do not|don't|does not|doesn't|did not|cannot|can't)\s+"#
                + #"(?:\w+\s+){0,2}(?:answer|say|mention|state|contain|include|provide|specify|give|tell)\b"#
                + #"|\b(?:cannot|can't|can ?not|unable to|am not able to)\s+(?:\w+\s+){0,1}answer\b"#
                + #"|\bno (?:information|answer|mention)\b|\bnot (?:mentioned|stated|answered|listed)\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    private static func words(_ text: String) -> [String] {
        SmartPasteGrounding.normalized(text).split(separator: " ").map(String.init).filter { $0.count >= 3 || $0.first?.isNumber == true }
    }

    private static let stopWords: Set<String> = [
        "the", "and", "was", "were", "are", "is", "has", "had", "have", "his", "her", "she", "him", "they", "their",
        "this", "that", "with", "for", "from", "but", "not", "who", "what", "which", "when", "where", "also",
        "been", "being", "its", "into", "than", "then", "there", "these", "those", "about", "after", "before",
        "source", "sources", "result", "results", "according", "answer", "question", "information", "provided",
        "mentioned", "states", "stated", "says", "said",
    ]
}
