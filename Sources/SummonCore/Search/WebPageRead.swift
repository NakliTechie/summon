import Foundation

/// Reads one Wikipedia article for a list or ordinal question, so the answer comes from the
/// article's own numbered table instead of 200-character search snippets.
///
/// On 2026-11-15 "who was the third prime minister of India" was answered "Indira Gandhi" from a
/// Careers360 Q&A snippet. The Wikipedia list numbers the prime ministers and marks Gulzarilal
/// Nanda's two acting terms, which is what decides the answer. Search snippets never carry that.
///
/// The harness decides to read the page, before generation: consent is checked up front and the
/// request is journaled like every other web request. The model is never handed a fetch tool.
public enum WebPageRead {
    /// Questions about a position in a list, or about a list itself.
    public static func wantsPage(_ question: String) -> Bool {
        question.range(
            of: #"\b(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth|"#
                + #"thirteenth|fourteenth|fifteenth|sixteenth|seventeenth|eighteenth|nineteenth|twentieth|"#
                + #"\d+(?:st|nd|rd|th)|list(?:s)? of|how many|in order)\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    /// The Wikipedia article title among the hits: the first hit on a Wikipedia article page,
    /// preferring a "List of …" article.
    public static func articleTitle(in hits: [WebHit]) -> String? {
        let titles = hits.compactMap { hit -> String? in
            guard let url = URL(string: hit.url), let host = url.host?.lowercased(),
                  host == "wikipedia.org" || host.hasSuffix(".wikipedia.org"),
                  url.path.hasPrefix("/wiki/") else { return nil }
            let key = String(url.path.dropFirst("/wiki/".count))
            guard !key.isEmpty, !key.contains(":") else { return nil }
            return (key.removingPercentEncoding ?? key).replacingOccurrences(of: "_", with: " ")
        }
        return titles.first { $0.lowercased().hasPrefix("list of ") } ?? titles.first
    }

    /// The article's text as lines: one line per paragraph, list item or heading, and one per
    /// table row, starting "| " with its cells joined by " | ". Footnote markers, styles and navigation boxes
    /// are dropped.
    public static func lines(fromArticleHTML html: String) -> [String] {
        // Source newlines are layout, not text, and Parsoid's data-mw attributes hold raw "<br />"
        // that would end a tag early.
        var text = html.replacingOccurrences(of: #"\sdata-mw='[^']*'|\sdata-mw="[^"]*""#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let drop = [
            #"<style[\s\S]*?</style>"#, #"<script[\s\S]*?</script>"#,
            #"<sup[^>]*class="[^"]*reference[^"]*"[\s\S]*?</sup>"#,
            #"<table[^>]*class="[^"]*(?:navbox|sidebar|infobox|metadata|ambox)[^"]*"[\s\S]*?</table>"#,
            #"<span[^>]*class="[^"]*(?:mw-editsection|sortkey)[^"]*"[\s\S]*?</span>"#,
        ]
        for pattern in drop {
            text = text.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        // Two tables with nothing between them must not merge into one list.
        text = text.replacingOccurrences(of: #"<table[^>]*>"#, with: "\n\(tableStart)\n", options: [.regularExpression, .caseInsensitive])
        text = flattenTableRows(text)
        let breaks: [(String, String)] = [
            (#"<br[^>]*>"#, " "), (#"<(?:p|li|h[1-6]|caption|dd|dt)[^>]*>"#, "\n"), (#"</(?:p|li|h[1-6]|caption|dd|dt)>"#, "\n"),
        ]
        for (pattern, replacement) in breaks {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = decodeEntities(text)
        return text.split(separator: "\n").compactMap { raw in
            var line = raw.replacingOccurrences(of: #"[\t\p{Zs}]+"#, with: " ", options: .regularExpression)
            line = line.replacingOccurrences(of: #"(?:\s*\|\s*)+$"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"(?:\s*\|\s*){2,}"#, with: " | ", options: .regularExpression)
            line = line.trimmingCharacters(in: .whitespaces)
            return line.isEmpty ? nil : line
        }
    }

    /// A line of its own where each table starts; `excerpt` ends the current table there.
    public static let tableStart = "‖"

    /// Puts each table row on one line, cells joined by " | ", whatever the cells hold (lists and
    /// paragraphs inside a cell would otherwise split the row).
    static func flattenTableRows(_ html: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<tr[^>]*>([\s\S]*?)</tr>"#, options: [.caseInsensitive])
        else { return html }
        let source = html as NSString
        var out = ""
        var last = 0
        for match in regex.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            out += source.substring(with: NSRange(location: last, length: match.range.location - last))
            var row = source.substring(with: match.range(at: 1))
            row = row.replacingOccurrences(of: #"</t[dh]>"#, with: " | ", options: [.regularExpression, .caseInsensitive])
            row = row.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            row = row.replacingOccurrences(of: #"^[\s|]+"#, with: "", options: .regularExpression)
            out += "\n| " + row + "\n"
            last = match.range.location + match.range.length
        }
        out += source.substring(from: last)
        return out
    }

    /// The part of the article the prompt can hold: the lead paragraph, then the article's main
    /// table, from its first row (an ordinal counts from the top) up to `budget`
    /// characters. An article without tables gives its best-matching lines in page order.
    public static func excerpt(lines: [String], question: String, budget: Int = 4_000) -> String {
        let keys = keywords(question)
        func score(_ line: String) -> Int {
            let words = Set(tokens(line))
            return keys.filter { words.contains($0) }.count
        }
        let (tables, lead) = split(lines)

        var out: [String] = []
        var used = 0
        func add(_ line: String) -> Bool {
            let cost = line.count + 1
            guard used + cost <= budget else { return false }
            out.append(line)
            used += cost
            return true
        }
        if let lead { _ = add(String(lead.prefix(500))) }
        if let table = mainTable(tables, score: score) {
            // A row's first cells name the entry and its dates; later cells (ministries, notes)
            // would crowd out the rows an ordinal counts through.
            for row in table where !add(String(row.prefix(180))) { break }
        } else {
            let ranked = lines.enumerated().map { ($0.offset, score($0.element)) }
                .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
            var keep = Set<Int>()
            var size = used
            for (index, _) in ranked {
                let cost = min(lines[index].count, 400) + 1
                if size + cost > budget { continue }
                keep.insert(index)
                size += cost
            }
            for index in keep.sorted() { _ = add(String(lines[index].prefix(400))) }
        }
        return out.joined(separator: "\n")
    }

    /// The article's tables (runs of three or more rows) and its lead paragraph.
    static func split(_ lines: [String]) -> (tables: [[String]], lead: String?) {
        var tables: [[String]] = []
        var current: [String] = []
        var lead: String?
        for line in lines {
            if line.hasPrefix("| ") {
                current.append(line)
                continue
            }
            if current.count >= 3 { tables.append(current) }
            current = []
            if line != tableStart, lead == nil, line.count >= 80 { lead = line }
        }
        if current.count >= 3 { tables.append(current) }
        return (tables, lead)
    }

    /// The longest table is the article's main list (a "List of" page carries summary tables too,
    /// whose headers can match the question better); keyword matches break a tie.
    static func mainTable(_ tables: [[String]], score: (String) -> Int) -> [String]? {
        tables.max { a, b in
            let sa = a.prefix(40).map(score).reduce(0, +), sb = b.prefix(40).map(score).reduce(0, +)
            return a.count < b.count || (a.count == b.count && sa < sb)
        }
    }

    /// The position an ordinal question asks for: "third" → 3, "21st" → 21.
    public static func ordinal(in question: String) -> Int? {
        let words = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
                     "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth",
                     "eighteenth", "nineteenth", "twentieth"]
        for token in tokens(question) {
            if let index = words.firstIndex(of: token) { return index + 1 }
            if token.range(of: #"^\d+(?:st|nd|rd|th)$"#, options: .regularExpression) != nil,
               let n = Int(token.prefix { $0.isNumber }), n > 0 { return n }
        }
        return nil
    }

    /// For an ordinal question, the entry at that position counted from the main table on the Mac,
    /// both without and with acting or interim holders when they differ. The model is not trusted to
    /// count: on 2026-12-07 Apple FM, given the table and told how to count, still answered "the
    /// third prime minister of India is Lal Bahadur Shastri, with the exception of the Wikipedia page
    /// that lists him as acting prime minister".
    ///
    /// Only a "List of" article whose title holds the question's words is counted, so a count is
    /// never taken from a table about something else. An entry row has at least four cells (rows
    /// with fewer continue another column's rowspan, such as a head of state's term); its name is
    /// the first cell up to the first bracket. A name on several rows is one entry, at its first
    /// position.
    public static func count(lines: [String], title: String, question: String) -> WebPageCount? {
        guard let n = ordinal(in: question), titleMatches(title, question: question) else { return nil }
        let keys = keywords(question)
        let (tables, _) = split(lines)
        guard let table = mainTable(tables, score: { line in
            let words = Set(tokens(line))
            return keys.filter { words.contains($0) }.count
        }) else { return nil }
        var entries: [(name: String, acting: Bool)] = []
        var seen = Set<String>()
        for row in table.dropFirst() {
            let cells = row.dropFirst(2).components(separatedBy: " | ")
            guard cells.count >= 4, let first = cells.first else { continue }
            let acting = first.range(of: #"\b(?:acting|interim|caretaker)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            let name = String(first.prefix { $0 != "(" && $0 != "[" }).trimmingCharacters(in: .whitespaces)
            guard name.count >= 3, name.first?.isLetter == true, !seen.contains(name.lowercased()) else { continue }
            seen.insert(name.lowercased())
            entries.append((name, acting))
        }
        let usual = entries.filter { !$0.acting }
        guard n <= usual.count else { return nil }
        let withActing = n <= entries.count && entries[n - 1].name != usual[n - 1].name ? entries[n - 1].name : nil
        return WebPageCount(position: n, usual: usual[n - 1].name, withActing: withActing,
                            acting: entries.filter(\.acting).map(\.name), page: title)
    }

    /// A "List of" article whose title holds every content word of the question ("prime minister"
    /// matches "prime ministers").
    static func titleMatches(_ title: String, question: String) -> Bool {
        let titleWords = tokens(title)
        guard title.lowercased().hasPrefix("list of ") else { return false }
        let ordinals: Set<String> = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth",
                                     "ninth", "tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth",
                                     "sixteenth", "seventeenth", "eighteenth", "nineteenth", "twentieth"]
        let keys = keywords(question).filter {
            !ordinals.contains($0) && $0.range(of: #"^\d+(?:st|nd|rd|th)$"#, options: .regularExpression) == nil
        }
        return !keys.isEmpty && keys.allSatisfy { key in titleWords.contains { $0.hasPrefix(key) || key.hasPrefix($0) && $0.count >= 4 } }
    }

    static func keywords(_ question: String) -> [String] {
        let stop: Set<String> = [
            "who", "what", "which", "when", "where", "was", "were", "is", "are", "the", "of", "a", "an", "in",
            "to", "list", "how", "many", "did", "does", "do", "order", "and", "for", "on", "by",
        ]
        return Array(Set(tokens(question).filter { !stop.contains($0) && $0.count > 1 }))
    }

    private static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func decodeEntities(_ text: String) -> String {
        var out = text
        for (entity, value) in [("&nbsp;", " "), ("&#160;", " "), ("&quot;", "\""), ("&#39;", "'"),
                                ("&#039;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&ndash;", "–"),
                                ("&mdash;", "—"), ("&amp;", "&")] {
            out = out.replacingOccurrences(of: entity, with: value)
        }
        return out
    }
}

/// Reads an article as text lines through the journaled egress gate. Injectable so tests never
/// reach the network.
public protocol WikipediaArticleReading: Sendable {
    var host: String { get }
    func read(title: String, authorization: EgressAuthorization?) async throws -> [String]
}

/// Fetches a Wikipedia article's HTML through the journaled egress gate.
public struct WikipediaArticleReader: WikipediaArticleReading, Sendable {
    public let host: String
    public var session: URLSession

    public init(host: String = "en.wikipedia.org", session: URLSession = .shared) {
        self.host = host
        self.session = session
    }

    /// The article at `title` as text lines (`WebPageRead.lines`).
    public func read(title: String, authorization: EgressAuthorization?) async throws -> [String] {
        let key = title.replacingOccurrences(of: " ", with: "_")
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        guard let encoded = key.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://\(host)/w/rest.php/v1/page/\(encoded)/html") else {
            throw WebSearchError.invalidBaseURL
        }
        guard authorization?.permits(url: url, purpose: .userWeb) == true else {
            throw WebSearchError.network("web request lacks matching journaled egress authorization")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Summon (macOS launcher; on-device AI)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await WebRequest.send(request, session: session, authorization: authorization)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw WebSearchError.network("HTTP \(http.statusCode)")
        }
        return WebPageRead.lines(fromArticleHTML: String(decoding: data, as: UTF8.self))
    }
}

/// An ordinal answer counted on the Mac from a list article's rows (`WebPageRead.count`).
public struct WebPageCount: Sendable, Equatable {
    public let position: Int
    /// The entry at `position` leaving out acting and interim holders.
    public let usual: String
    /// The entry at `position` counting them, when it differs.
    public let withActing: String?
    public let acting: [String]
    public let page: String

    public var names: [String] { [usual] + (withActing.map { [$0] } ?? []) }

    /// The checked line the answer card shows.
    public var line: String {
        let n = position
        let nth = "\(n)" + ((11...13).contains(n % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th")
        guard let withActing else { return "Counted on this Mac from \(page): number \(n) is \(usual)." }
        return "Counted on this Mac from \(page): the \(nth) is \(usual), leaving out acting holders; "
            + "counting \(acting.joined(separator: ", ")) as well, the \(nth) is \(withActing)."
    }
}
