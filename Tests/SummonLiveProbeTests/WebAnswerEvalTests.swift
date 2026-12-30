import Foundation
import XCTest
import SummonAI
@testable import SummonCore

/// The model's part of the 1,000-question web-answer set, scored without hand labels. Each
/// question's captured results go through `answerFromHits` exactly as in the app, with "today"
/// set to the capture day, on this Mac's on-device model. Opt-in (`make eval-web-answers`,
/// about 45 minutes): it needs the model and a quiet machine for its timings, so `make verify`
/// skips it.
///
/// Scored for each "next" question whose results hold an upcoming date (the Mac found one):
/// - answered: the card names a date with a year, from the model or found on the Mac;
/// - upcoming: every dated year the model's own answer names is on or after the capture day;
/// - sourced: the model's date is one of the dates found in the results;
/// - earliest: the model's date is the earliest found;
/// - refused: the model refused, so the Mac's date was shown.
/// Controls are scored for staying untouched: the Mac never answers in their place.
final class WebAnswerEvalTests: XCTestCase {
    struct Row: Decodable {
        let id: Int
        let question: String
        let kind: String
        let captured: String
        let hits: [WebHit]
    }

    func testWebAnswerSet() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SUMMON_RUN_WEB_EVAL"] == "1",
                          "eval: set SUMMON_RUN_WEB_EVAL=1 (make eval-web-answers)")
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("fixtures/web-answers")
        let newest = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("results-") && $0.hasSuffix(".jsonl") }.sorted().last
        let file = try XCTUnwrap(newest, "no captured results")
        let limit = Int(ProcessInfo.processInfo.environment["SUMMON_WEB_EVAL_LIMIT"] ?? "") ?? .max
        let rows = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            .split(separator: "\n").prefix(limit)
            .map { try JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
        let service = SummonAIService()
        let calendar = Calendar.current
        let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        var counts: [String: Int] = [:]
        var millis: [Double] = []
        var report: [[String: String]] = []
        for row in rows {
            let hits = Array(row.hits.filter { WebHit.isOpenableLink($0.url) }.prefix(5))
            guard !hits.isEmpty else { counts["noResults", default: 0] += 1; continue }
            let now = ISO8601DateFormatter().date(from: row.captured) ?? Date()
            let found = WebUpcomingDates.wantsDate(row.question)
                ? WebUpcomingDates.found(in: hits, snippetCharacters: 1_000, now: now) : []
            let start = Date()
            let answer = await service.answerFromHits(query: row.question, hits: hits, snippetCharacters: 1_000, now: now)
            millis.append(Date().timeIntervalSince(start) * 1_000)
            var verdict = "control"
            if row.kind == "control" {
                counts["controls", default: 0] += 1
                if answer.foundOnMac { counts["controlsAnsweredByMac", default: 0] += 1; verdict = "control-mac" }
            } else if found.isEmpty {
                counts["nextWithoutDates", default: 0] += 1
                verdict = "no-dates"
            } else {
                counts["nextWithDates", default: 0] += 1
                if answer.foundOnMac {
                    counts["refusedMacAnswered", default: 0] += 1
                    verdict = "mac"
                } else {
                    let text = answer.text as NSString
                    let days = detector.matches(in: answer.text, range: NSRange(location: 0, length: text.length))
                        .filter { text.substring(with: $0.range).range(of: #"\b(?:19|20)\d{2}\b"#, options: .regularExpression) != nil }
                        .compactMap { $0.date.map { calendar.startOfDay(for: $0) } }
                    if days.isEmpty {
                        counts["noDateAnswer", default: 0] += 1
                        verdict = "no-date"
                    } else {
                        counts["answered", default: 0] += 1
                        let today = calendar.startOfDay(for: now)
                        let foundDays = Set(found.map(\.date))
                        if days.allSatisfy({ $0 >= today }) { counts["upcoming", default: 0] += 1 }
                        if days.contains(where: foundDays.contains) { counts["sourced", default: 0] += 1 }
                        if days.first == found.first?.date { counts["earliest", default: 0] += 1 }
                        verdict = days.allSatisfy({ $0 >= today }) ? "dated" : "past-date"
                    }
                }
            }
            report.append(["id": String(row.id), "kind": row.kind, "verdict": verdict, "question": row.question,
                           "answer": String(answer.text.prefix(300)), "ms": String(Int(millis.last ?? 0))])
            if row.id % 50 == 0 { print("web-eval\tprogress\t\(row.id)") }
        }
        let sorted = millis.sorted()
        let pick = { (q: Double) in sorted.isEmpty ? 0 : Int(sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))]) }
        let summary = counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        print("web-eval\tSUMMARY\t\(summary)\tp50ms=\(pick(0.5))\tp90ms=\(pick(0.9))\tload=\(ProcessInfo.processInfo.loadAverage)")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("summon-web-eval.json")
        try JSONSerialization.data(withJSONObject: ["summary": counts, "p50ms": pick(0.5), "p90ms": pick(0.9),
                                                    "rows": report], options: [.prettyPrinted, .sortedKeys]).write(to: out)
        print("web-eval\treport\t\(out.path)")
        XCTAssertEqual(counts["controlsAnsweredByMac", default: 0], 0, "the Mac never answers a control")
    }
}

private extension ProcessInfo {
    var loadAverage: String {
        var load = [Double](repeating: 0, count: 3)
        return getloadavg(&load, 3) == 3 ? String(format: "%.1f", load[0]) : "?"
    }
}
