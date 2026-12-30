import XCTest
@testable import SummonCore

/// The 1,000-question web-answer set (2026-12-18): 850 "next" or "upcoming" questions and 150
/// controls, with the top search results captured once from SearXNG
/// (`scripts/web-answer-corpus.py`). This test needs no network and no model: it runs the
/// Mac's own part of the answer over every captured result. The model's part is scored by the
/// opt-in eval in `SummonLiveProbeTests/WebAnswerEvalTests.swift`.
final class WebAnswerCorpusTests: XCTestCase {
    struct Row: Decodable {
        let id: Int
        let question: String
        let kind: String
        let captured: String
        let hits: [WebHit]
    }

    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("fixtures/web-answers")

    /// The newest captured results file, each row's hits cut as Summon cuts them: links that
    /// cannot open dropped, then the top 5.
    static func rows() throws -> [Row] {
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("results-") && $0.hasSuffix(".jsonl") }.sorted()
        guard let newest = files.last else { throw XCTSkip("no captured results in fixtures/web-answers") }
        let text = try String(contentsOf: folder.appendingPathComponent(newest), encoding: .utf8)
        return try text.split(separator: "\n").map { line in
            let row = try JSONDecoder().decode(Row.self, from: Data(line.utf8))
            let hits = row.hits.filter { WebHit.isOpenableLink($0.url) }.prefix(5)
            return Row(id: row.id, question: row.question, kind: row.kind, captured: row.captured, hits: Array(hits))
        }
    }

    static func capturedDate(_ row: Row) -> Date {
        ISO8601DateFormatter().date(from: row.captured) ?? Date.distantPast
    }

    func testTheSetIsWholeAndEveryQuestionIsRoutedByItsKind() throws {
        let rows = try Self.rows()
        XCTAssertEqual(rows.count, 1_000, "capture incomplete: rerun scripts/web-answer-corpus.py capture")
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        for row in rows {
            XCTAssertEqual(WebUpcomingDates.wantsDate(row.question), row.kind == "next", "\(row.id): \(row.question)")
        }
    }

    /// Every date the Mac finds is on or after the capture day, comes from a result the model was
    /// shown, carries the words around it, and is listed earliest first; the prompt states the
    /// capture day; the Mac's fallback answer exists exactly when a date was found.
    func testEveryFoundDateIsUpcomingSourcedAndListed() throws {
        let calendar = Calendar.current
        var withDates = 0
        for row in try Self.rows() where row.kind == "next" {
            let now = Self.capturedDate(row)
            let found = WebUpcomingDates.found(in: row.hits, snippetCharacters: 1_000, now: now)
            if !found.isEmpty { withDates += 1 }
            XCTAssertLessThanOrEqual(found.count, 4)
            XCTAssertEqual(found.map(\.date), found.map(\.date).sorted(), "\(row.id)")
            for item in found {
                XCTAssertGreaterThanOrEqual(item.date, calendar.startOfDay(for: now), "\(row.id): \(item.context)")
                XCTAssertTrue(row.hits.contains(item.hit), "\(row.id)")
                let words = item.context.replacingOccurrences(of: "…", with: " ").split(separator: " ")
                let snippet = item.hit.snippet.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                for word in words { XCTAssertTrue(snippet.contains(word), "\(row.id): \(word)") }
            }
            let prompt = WebEnrich.enrichPrompt(question: row.question, hits: row.hits, snippetCharacters: 1_000,
                                                today: now, upcoming: found)
            XCTAssertTrue(prompt.contains("Today's date is \(WebUpcomingDates.day(now))."), "\(row.id)")
            for item in found { XCTAssertTrue(prompt.contains("- \(WebUpcomingDates.day(item.date))"), "\(row.id)") }
            XCTAssertEqual(WebUpcomingDates.answerLine(found) != nil, !found.isEmpty)
        }
        // Recorded on the capture: a change here means the date reader changed. Update it on purpose.
        let baseline = try JSONDecoder().decode([String: Int].self,
                                                from: Data(contentsOf: Self.folder.appendingPathComponent("baseline.json")))
        XCTAssertEqual(withDates, baseline["nextQuestionsWithDates"], "date reader changed; update baseline.json on purpose")
    }

    func testTheWholeSetRunsQuickly() throws {
        let rows = try Self.rows()
        let start = Date()
        for row in rows { _ = WebUpcomingDates.found(in: row.hits, snippetCharacters: 1_000, now: Self.capturedDate(row)) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 20, "1,000 rows of date reading")
    }
}
