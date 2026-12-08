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
        Name this screenshot in 2 to 5 words, so its owner can find it later. Copy the words \
        exactly as they appear in the text below, in the same order; start with the app, site \
        or product name when the text shows one. Do not add words of your own, and keep words \
        such as "not" that change the meaning. Reply with the name only, no quotes, no punctuation.
        Text in the screenshot:
        \(facts.text.prefix(1_500))
        """
    }

    /// Words that turn a phrase around; a title may not skip one that sits between its words.
    static let negations: Set<String> = [
        "not", "no", "never", "none", "nothing", "nobody", "without", "failed", "cannot", "unable",
        "cant", "isnt", "wasnt", "didnt", "dont", "doesnt", "wont", "hasnt", "havent", "hadnt",
        "arent", "werent", "couldnt", "shouldnt", "wouldnt", "nahi", "nahin", "नहीं", "न", "मत",
    ]

    /// A negation word: one of `negations`, or any word ending in "n't" ("hasn't", "aren't";
    /// Codex review of 0dfb4cb).
    static func isNegation(_ word: String) -> Bool {
        negations.contains(word) || word.hasSuffix("n't")
    }

    /// Words true of every screenshot, so a title may end with one the text need not show
    /// ("whatsapp screenshot"). Anywhere else in the title it is grounded like any other word,
    /// so it cannot hide a negation (Codex reviews of 2d7b34b and 0dfb4cb).
    static let freeWords: Set<String> = ["screenshot", "screenshots"]

    /// The model's title, kept only when the screenshot says it: 2 to 6 words, two of them
    /// different, that appear, in order and next to each other, on one line of its text, or as
    /// two such runs in reading order where one has at least two words ("indigo" + "flight
    /// confirmation"). Any negation in the text between the two runs, on any line, or directly
    /// before or after a run, rejects the title. So word order, roles and negation survive
    /// ("Bob paid Alice" never becomes "Alice paid Bob"; Codex reviews of fe39a1d, e5de85f and
    /// 2d7b34b), and Vision's labels never count. "screenshot" may end the title without the text
    /// showing it, but never makes the whole title. Otherwise nil.
    public static func groundedTitle(_ proposal: String?, facts: Facts) -> String? {
        guard let proposal else { return nil }
        let title = words(proposal)
        // At least two different words, so a repeated word ("emergic emergic emergic") is no title.
        guard (2...6).contains(title.count), Set(title).count >= 2 else { return nil }
        let lines = facts.text.components(separatedBy: .newlines).map(words).filter { !$0.isEmpty }
        // A free word may only end the title, never right after a negation ("not screenshot";
        // Codex review of 0dfb4cb). Anywhere else it is grounded like any other word.
        var grounded = title
        if let last = title.last, freeWords.contains(last) {
            grounded.removeLast()
            guard let before = grounded.last, !isNegation(before) else { return nil }
        }
        guard spansInOrder(grounded, lines: lines) else { return nil }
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

    /// Words before and after a run, on its line, in which a negation rejects the run, so a run
    /// never drops the "not" in front of it ("received today" from "not yet received today").
    static let negationReachBefore = 3
    static let negationReachAfter = 2

    /// The title is one run (contiguous, so every word between is in the title), or two runs in
    /// reading order with no negation anywhere in the text between them. Of two runs, one has at
    /// least two words, and a one-word run comes first and starts its line, as an app or site
    /// name does ("indigo" + "flight confirmation"), so a later lone word never swaps roles
    /// ("Alice paid" + "Bob"; Codex review of 0dfb4cb). A run with a negation within
    /// `negationReachBefore` words before it or `negationReachAfter` after it does not count.
    /// Negations are counted once up front, so long text stays fast (Codex review of 2d7b34b).
    static func spansInOrder(_ title: [String], lines: [[String]]) -> Bool {
        guard !title.isEmpty else { return false }
        let flat = lines.flatMap { $0 }
        var lineStart: [Int] = []
        var offset = 0
        for line in lines { lineStart.append(offset); offset += line.count }
        // negationsBefore[i]: how many negations sit in flat[0..<i].
        var negationsBefore = [0]
        for word in flat { negationsBefore.append(negationsBefore.last! + (isNegation(word) ? 1 : 0)) }
        func negationIn(_ from: Int, _ to: Int) -> Bool {
            let low = max(0, from), high = min(flat.count, to)
            return low < high && negationsBefore[high] != negationsBefore[low]
        }
        // Where a run starts in the whole text, leaving out any with a negation near it; with
        // `lineStartOnly`, only runs that start their line.
        func starts(of run: [String], lineStartOnly: Bool = false) -> [Int] {
            occurrences(of: run, in: lines)
                .filter { !lineStartOnly || $0.start == 0 }
                .filter { place in
                    // The reach stays on the run's line, plus the one word next to it across a
                    // line break (a sentence wrapped onto the next line).
                    let start = lineStart[place.line] + place.start, end = start + run.count
                    let lineEnd = lineStart[place.line] + lines[place.line].count
                    let before = min(start - 1, max(lineStart[place.line], start - negationReachBefore))
                    let after = max(end + 1, min(lineEnd, end + negationReachAfter))
                    return !negationIn(before, start) && !negationIn(end, after)
                }
                .map { lineStart[$0.line] + $0.start }
        }
        if !starts(of: title).isEmpty { return true }
        for cut in 1..<title.count {
            let head = Array(title[..<cut]), tail = Array(title[cut...])
            guard tail.count >= 2 else { continue }
            let headEnds = starts(of: head, lineStartOnly: head.count == 1).map { $0 + head.count }
            guard !headEnds.isEmpty else { continue }
            for tailStart in starts(of: tail) {
                // The latest head that ends at or before the tail starts leaves the shortest gap.
                var low = 0, high = headEnds.count
                while low < high {
                    let mid = (low + high) / 2
                    if headEnds[mid] <= tailStart { low = mid + 1 } else { high = mid }
                }
                guard low > 0 else { continue }
                if !negationIn(headEnds[low - 1], tailStart) { return true }
            }
        }
        return false
    }

    /// Words as names use them: lowercased, any script, digits count, an apostrophe stays inside
    /// a word; a camelCase word of three or more parts (an identifier such as
    /// "testLoginRejects") becomes its parts, while a two-part brand such as "IndiGo" or
    /// "iPhone" stays one word. Titles and screenshot text go through the same rule.
    static func words(_ text: String) -> [String] {
        let wordCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'"))
        return text.replacingOccurrences(of: "’", with: "'").components(separatedBy: wordCharacters.inverted)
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
