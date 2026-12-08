import Foundation

/// Names and tags a new screenshot from what it shows, on this Mac (decided 2026-11-29:
/// automatic and on by default, amending "propose, don't dispose" for this one feature).
/// Apple Vision reads the text and labels; a local model proposes a short title. A title is
/// kept only when every word is in the screenshot's own text and no negation between those
/// words is lost, so a name never claims something the picture does not say. Vision's image
/// labels become Finder tags, never names. The capture time stays in the file name, so files
/// still sort by when they were taken.
public enum ScreenshotNaming {
    public static let settingsKey = "screenshots.autoName"
    public static let introShownKey = "screenshots.introShown"
    /// Posted by Settings when the switch changes; `userInfo["enabled"]` is the new value.
    public static let settingChanged = Notification.Name("tech.nakli.Summon.screenshotNamingChanged")

    /// What Vision found in one screenshot.
    public struct Facts: Sendable, Equatable {
        public let text: String
        public let labels: [Label]

        public init(text: String, labels: [Label]) {
            self.text = text
            self.labels = labels
        }

        public var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && labels.isEmpty }
    }

    /// One Vision image label, such as "receipt", with its confidence.
    public struct Label: Sendable, Equatable {
        public let identifier: String
        public let confidence: Float

        public init(identifier: String, confidence: Float) {
            self.identifier = identifier
            self.confidence = confidence
        }
    }

    /// The name and tags chosen for one screenshot; a nil title leaves the name as it is.
    public struct Plan: Sendable, Equatable {
        public let title: String?
        public let tags: [String]

        public init(title: String?, tags: [String]) {
            self.title = title
            self.tags = tags
        }
    }

    /// On unless the user turned it off. A failed settings read counts as off, so an
    /// unreadable store never renames a file (Codex review of badc748).
    public static func isEnabled(_ read: () throws -> JSONValue?) -> Bool {
        do {
            return try read()?.boolValue ?? true
        } catch {
            return false
        }
    }

    /// Vision labels that say nothing about one screenshot (most screenshots of text get
    /// "document" and "printed page"), so they never become tags.
    static let genericLabels: Set<String> = [
        "screenshot", "text", "material", "structure", "illustrations", "art", "document", "printed page",
        "paper", "handwriting", "screen", "display", "computer", "electronics", "monitor",
    ]

    static func readable(_ identifier: String) -> String {
        identifier.replacingOccurrences(of: "_", with: " ").lowercased()
    }

    /// Finder tags from the labels: confident, readable, not generic, at most three.
    public static func tags(from labels: [Label]) -> [String] {
        var seen = Set<String>()
        return labels
            .filter { $0.confidence >= 0.35 }
            .sorted { $0.confidence > $1.confidence }
            .map { readable($0.identifier) }
            .filter { !genericLabels.contains($0) && seen.insert($0).inserted }
            .prefix(3)
            .map { $0 }
    }

    /// The prompt for the local model: a short title in the screenshot's own words.
    public static func prompt(for facts: Facts) -> String {
        """
        Name this screenshot in 2 to 5 words, so its owner can find it later. Copy words that \
        stand next to each other on one line of the text below, exactly as written, keeping \
        words such as "not" that change the meaning; or give the app, site or product name the \
        text shows, followed by the word screenshot. Do not add other words of your own. Reply \
        with the name only, no quotes, no punctuation.
        Text in the screenshot:
        \(facts.text.prefix(1_500))
        """
    }

    /// Words that turn a phrase around; a title may not skip one that sits between its words.
    static let negations: Set<String> = [
        "not", "no", "never", "none", "nothing", "nobody", "nowhere", "neither", "nor", "false", "without", "cannot", "unable",
        "fail", "fails", "failed", "failing", "failure",
        "cant", "isnt", "wasnt", "didnt", "dont", "doesnt", "wont", "hasnt", "havent", "hadnt",
        "arent", "werent", "couldnt", "shouldnt", "wouldnt", "nahi", "nahin", "नहीं", "न", "मत",
    ]

    /// What "≠", "!=" and "<>" become in `words`: a word no model title contains.
    static let unequalMark = "unequalmark"

    /// A negation word: one of `negations`, the marker for "≠", or any word ending in "n't"
    /// ("hasn't", "aren't"; Codex review of 0dfb4cb).
    static func isNegation(_ word: String) -> Bool {
        negations.contains(word) || word == unequalMark || word.hasSuffix("n't")
    }

    /// Words true of every screenshot, so a title may end with one the text need not show
    /// ("whatsapp screenshot"). Anywhere else in the title it is grounded like any other word,
    /// so it cannot hide a negation (Codex reviews of 2d7b34b and 0dfb4cb).
    static let freeWords: Set<String> = ["screenshot"]

    /// The model's title, kept only when the screenshot says it: 2 to 6 words, two of them
    /// different, that appear in order and next to each other on one line of its text, with no
    /// negation elsewhere on that line or right across a line break. So word order, roles and
    /// negation survive ("Bob paid Alice" never becomes "Alice paid Bob"), and Vision's labels
    /// never count. "screenshot" may end the title without the text showing it, but never makes
    /// the whole title. Otherwise nil.
    public static func groundedTitle(_ proposal: String?, facts: Facts) -> String? {
        guard let proposal else { return nil }
        let title = words(proposal)
        // At least two different words, so a repeated word ("emergic emergic emergic") is no title.
        // A title holding "≠", "!=" or "<>" is no name (Codex review of b53ff80).
        guard (2...6).contains(title.count), Set(title).count >= 2, !title.contains(unequalMark) else { return nil }
        let lines = facts.text.components(separatedBy: .newlines).map(words).filter { !$0.isEmpty }
        // A free word may only end the title, never right after a negation ("not screenshot";
        // Codex review of 0dfb4cb). Anywhere else it is grounded like any other word.
        var grounded = title
        if let last = title.last, freeWords.contains(last) {
            grounded.removeLast()
            guard let before = grounded.last, !isNegation(before) else { return nil }
        }
        guard appearsAsOneRun(grounded, lines: lines) else { return nil }
        let joined = title.joined(separator: " ")
        return joined.count <= 60 ? joined : nil
    }

    /// Where `run` appears as consecutive words: (line, start) pairs in reading order.
    static func occurrences(of run: [String], in lines: [[String]]) -> [(line: Int, start: Int)] {
        var found: [(Int, Int)] = []
        for (index, line) in lines.enumerated() where line.count >= run.count {
            for start in 0...(line.count - run.count) where Array(line[start..<(start + run.count)]) == run {
                found.append((index, start))
            }
        }
        return found
    }

    /// The title is one run: words next to each other, in order, on one line of the text, so
    /// every word between is in the title. A run whose line holds a negation outside the run,
    /// or whose line has one as the word just across either line break, does not count, so a run never
    /// drops a "not" before or after it ("delivered today" from "has not in fact been
    /// delivered today"). Titles joined from two places in the text were dropped after four
    /// Codex review rounds (fe39a1d to 033acdf) each found a join that misstated the
    /// screenshot, and on 8 live screenshots every kept title was one run.
    static func appearsAsOneRun(_ title: [String], lines: [[String]]) -> Bool {
        guard !title.isEmpty else { return false }
        for place in occurrences(of: title, in: lines) {
            let line = lines[place.line], end = place.start + title.count
            let outside = line[..<place.start] + line[end...]
            if outside.contains(where: isNegation) { continue }
            // The words across the line breaks count wherever the run sits, so a free word or a
            // label at the line's edge never hides them ("No / Screenshot saved"; Codex review of 053dc5b).
            if place.line > 0, lines[place.line - 1].last.map(isNegation) == true { continue }
            if place.line + 1 < lines.count, lines[place.line + 1].first.map(isNegation) == true { continue }
            return true
        }
        return false
    }

    /// Words as names use them: lowercased, any script, digits count, an apostrophe stays inside
    /// a word; a camelCase word of three or more parts (an identifier such as
    /// "testLoginRejects") becomes its parts, while a two-part brand such as "IndiGo" or
    /// "iPhone" stays one word. Titles and screenshot text go through the same rule.
    static func words(_ text: String) -> [String] {
        let wordCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'"))
        // "≠", "!=" and "<>" may say "not equal", so each becomes a negation marker that blocks a
        // run and that no title word matches; read as "not", "<>" in code would ground a false
        // "not" (Codex reviews of 033acdf, 053dc5b and db26f15).
        return text.replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "≠", with: " \(unequalMark) ").replacingOccurrences(of: "!=", with: " \(unequalMark) ")
            .replacingOccurrences(of: "<>", with: " \(unequalMark) ")
            .components(separatedBy: wordCharacters.inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
            .flatMap { raw -> [String] in
                let parts = splittingCamelCase(raw).components(separatedBy: " ").filter { !$0.isEmpty }
                return parts.count >= 3 ? parts.map { $0.lowercased() } : [raw.lowercased()]
            }
    }

    /// The grounded model title (or none) and the tags from Vision's labels.
    public static func plan(proposal: String?, facts: Facts) -> Plan {
        Plan(title: groundedTitle(proposal, facts: facts), tags: tags(from: facts.labels))
    }

    /// The capture time from macOS's own name ("2026-11-29 at 18.40.12", with " PM" on a
    /// 12-hour clock), else one built from the creation date.
    public static func stamp(originalName: String, created: Date) -> String {
        let pattern = #"\d{4}-\d{2}-\d{2} at \d{1,2}\.\d{2}\.\d{2}( ?[AP]M)?"#
        if let range = originalName.range(of: pattern, options: .regularExpression) {
            return String(originalName[range])
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return formatter.string(from: created)
    }

    /// "<title> <stamp>.<ext>", with characters a file name cannot hold removed.
    public static func fileName(title: String, stamp: String, pathExtension: String) -> String {
        let base = "\(title) \(stamp)".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        return pathExtension.isEmpty ? base : "\(base).\(pathExtension)"
    }

    /// "testLoginRejectsEmptyPassword" also as "test Login Rejects Empty Password", so a title
    /// may use the words of an identifier shown in code.
    static func splittingCamelCase(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<=[a-z0-9])(?=[A-Z])"#, with: " ", options: .regularExpression)
    }

    /// A file's device and inode: the same file across a rename on one volume, and a different
    /// one when another file takes its path.
    public struct FileIdentity: Codable, Sendable, Hashable {
        public let device: UInt64
        public let inode: UInt64

        public init(device: UInt64, inode: UInt64) {
            self.device = device
            self.inode = inode
        }

        public static func of(_ url: URL) -> FileIdentity? {
            var info = stat()
            guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
            return FileIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino))
        }
    }

    /// One rename Summon made, kept so it can be undone.
    public struct Rename: Codable, Sendable, Equatable {
        public let from: String
        public let to: String
        public let tags: [String]
        public let identity: FileIdentity
        public let at: Date

        public init(from: String, to: String, tags: [String], identity: FileIdentity, at: Date) {
            self.from = from
            self.to = to
            self.tags = tags
            self.identity = identity
            self.at = at
        }
    }

    /// The rename log after adding `entry`: the last 30 days, at most 300 entries, so it stays
    /// small (Codex review of badc748). Lines that do not decode are dropped.
    public static func trimmedLog(_ existing: Data, adding entry: Rename, now: Date) -> Data {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let cutoff = now.addingTimeInterval(-30 * 24 * 3600)
        let kept = existing.split(separator: 0x0A)
            .compactMap { try? decoder.decode(Rename.self, from: Data($0)) }
            .filter { $0.at >= cutoff }
            .suffix(299) + [entry]
        var out = Data()
        for rename in kept {
            guard let line = try? encoder.encode(rename) else { continue }
            out.append(line)
            out.append(0x0A)
        }
        return out
    }
}
