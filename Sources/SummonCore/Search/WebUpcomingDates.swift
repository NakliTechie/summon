import Foundation

/// Upcoming dates in web results, found on the Mac for a "next" or "upcoming" question.
///
/// On 2026-12-18 "when is the next metallica concert?" got "I cannot answer this question" from
/// Apple FM, although a Live Nation snippet listed Jan 28 – 30, 2027 at the Sphere. The prompt held no
/// date, so the model could not tell a past show from the next one; on a rerun with the date it
/// still once picked 19 Nov 2026, a date already past. So the Mac reads the dates: each one with
/// a year, on or after today, earliest first, goes into the prompt with its source, and when the
/// model refuses or fails, the earliest becomes the answer, said to be found on this Mac.
public enum WebUpcomingDates {
    /// One date found in a result's snippet, with the words around it.
    public struct Found: Sendable, Equatable {
        public let date: Date
        public let hit: WebHit
        public let context: String
    }

    /// Questions about what comes next.
    public static func wantsDate(_ question: String) -> Bool {
        question.range(of: #"\b(?:next|upcoming|coming up|forthcoming)\b"#,
                       options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Dates with a year in the snippets, on or after today's date, earliest first; one per result
    /// and day, at most `limit`. A date without a year is left out, because the reader cannot tell
    /// which year the page meant.
    public static func found(
        in hits: [WebHit], snippetCharacters: Int, now: Date, calendar: Calendar = .current, limit: Int = 4
    ) -> [Found] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let today = calendar.startOfDay(for: now)
        var all: [Found] = []
        for hit in hits {
            let snippet = String(hit.snippet.prefix(snippetCharacters))
            let text = snippet as NSString
            var days = Set<Date>()
            for match in detector.matches(in: snippet, range: NSRange(location: 0, length: text.length)) {
                guard let date = match.date else { continue }
                let shown = text.substring(with: match.range)
                guard shown.range(of: #"\b(?:19|20)\d{2}\b"#, options: .regularExpression) != nil,
                      !isAboutThePage(before: match.range, in: text), !isLabelledAsThePage(after: match.range, in: text),
                      let day = statedDay(date, timeZone: match.timeZone, calendar: calendar)
                else { continue }
                guard day >= today, days.insert(day).inserted else { continue }
                all.append(Found(date: day, hit: hit, context: context(around: match.range, in: text)))
            }
        }
        return Array(all.sorted { $0.date < $1.date }.prefix(limit))
    }

    /// The day the source wrote, in this Mac's calendar: "18 December 2026 at 11:30 PM PST" stays
    /// 18 December, though in India that moment falls on the 19th (Codex review of the fix).
    static func statedDay(_ date: Date, timeZone: TimeZone?, calendar: Calendar) -> Date? {
        var source = calendar
        if let timeZone { source.timeZone = timeZone }
        return calendar.date(from: source.dateComponents([.year, .month, .day], from: date))
    }

    /// A date the page gives about itself or its tickets, not the event: published, updated,
    /// posted, on sale, presale, registration or a deadline in the 30 characters before it.
    static func isAboutThePage(before range: NSRange, in text: NSString) -> Bool {
        let start = max(0, range.location - 30)
        let lead = text.substring(with: NSRange(location: start, length: range.location - start))
        return lead.range(
            of: #"\b(?:published|updated|posted|edited|modified|on sale|sale|presale|pre-sale|registration|register|"#
                + #"deadline|copyright|as of|accessed|retrieved)\b[^.]{0,20}$|©[^.]{0,20}$"#,
            options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A page date with its label after it: "20 December 2026 — Updated", "1 Dec 2026 (published)"
    /// (Codex review of the fix).
    static func isLabelledAsThePage(after range: NSRange, in text: NSString) -> Bool {
        let start = range.location + range.length
        let tail = text.substring(with: NSRange(location: start, length: min(30, text.length - start)))
        return tail.range(
            of: #"^[\s,.;:()\[\]|·—–-]{0,4}(?:last\s+)?(?:updated|published|posted|edited|modified|on sale|presale)\b"#,
            options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A refusal the Mac may answer in place of: the model says it cannot answer and names no date
    /// with a year. "The next concert is 28 January 2027. Ticket prices are not listed." is an
    /// answer (Codex review of the fix).
    public static func isRefusal(_ answer: String) -> Bool {
        guard WebAnswerSource.saysSourcesDoNotAnswer(answer) else { return false }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return true }
        let text = answer as NSString
        return !detector.matches(in: answer, range: NSRange(location: 0, length: text.length)).contains {
            text.substring(with: $0.range).range(of: #"\b(?:19|20)\d{2}\b"#, options: .regularExpression) != nil
        }
    }

    /// About 50 characters either side of the date, cut at word edges, on one line.
    static func context(around range: NSRange, in text: NSString) -> String {
        let start = max(0, range.location - 50), end = min(text.length, range.location + range.length + 50)
        var piece = text.substring(with: NSRange(location: start, length: end - start))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if start > 0, let space = piece.firstIndex(of: " ") { piece = "…" + piece[piece.index(after: space)...] }
        if end < text.length, let space = piece.lastIndex(of: " ") { piece = piece[..<space] + "…" }
        return piece.trimmingCharacters(in: .whitespaces)
    }

    /// "18 December 2026", the way the prompt and the card write a day.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "d MMMM yyyy"
        return formatter.string(from: date)
    }

    /// The prompt lines that list the dates, numbered as the sources are.
    public static func promptLines(_ found: [Found], hits: [WebHit]) -> [String] {
        guard !found.isEmpty else { return [] }
        return ["Dates on or after today in the sources, earliest first (a date may be a sale or news date, "
            + "not the event; read its words):"]
            + found.map { item in
                let number = hits.firstIndex(of: item.hit).map { " (source \($0 + 1))" } ?? ""
                return "- \(day(item.date))\(number): \(item.context)"
            }
    }

    /// The answer when the model refuses or fails: the earliest date, its words and its result,
    /// said to be read on this Mac, so it is not taken for the model's reading.
    public static func answerLine(_ found: [Found]) -> String? {
        guard let first = found.first else { return nil }
        let site = URL(string: first.hit.url)?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
        return "Found on this Mac: the earliest date from today in the results is \(day(first.date)), in "
            + "\(first.hit.title)" + (site.map { " (\($0))" } ?? "") + ": \"\(first.context)\". "
            + "Check that it is the event you asked about."
    }
}
