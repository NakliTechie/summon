import Foundation

/// Names and tags a new screenshot from what it shows, on this Mac (decided 2026-11-29:
/// automatic and on by default, amending "propose, don't dispose" for this one feature).
/// Apple Vision reads the text and labels; a local model proposes a short title; this type
/// keeps only a title whose every word appears in the screenshot, so a name never claims
/// something the picture does not show. The capture time stays in the name, so files still
/// sort by when they were taken.
public enum ScreenshotNaming {
    public static let settingsKey = "screenshots.autoName"
    public static let introShownKey = "screenshots.introShown"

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

    /// One Vision image label, such as "document" or "receipt", with its confidence.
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

    /// Whether naming is on: on unless the user turned it off in Settings.
    public static func isEnabled(_ setting: JSONValue?) -> Bool {
        setting?.boolValue ?? true
    }

    /// Vision labels that say nothing about one screenshot (most screenshots of text get
    /// "document" and "printed page"), so they never reach the prompt or become tags.
    static let genericLabels: Set<String> = [
        "screenshot", "text", "material", "structure", "illustrations", "art", "document", "printed page",
        "paper", "handwriting", "screen", "display", "computer", "electronics", "monitor",
    ]

    /// The labels worth naming a file by: not generic, confident enough to show the model.
    static func meaningfulLabels(_ labels: [Label]) -> [Label] {
        labels.filter { !genericLabels.contains(readable($0.identifier)) }
    }

    static func readable(_ identifier: String) -> String {
        identifier.replacingOccurrences(of: "_", with: " ").lowercased()
    }

    /// Finder tags from the labels: confident, readable, not generic, at most three.
    public static func tags(from labels: [Label]) -> [String] {
        var seen = Set<String>()
        return meaningfulLabels(labels)
            .filter { $0.confidence >= 0.35 }
            .sorted { $0.confidence > $1.confidence }
            .map { readable($0.identifier) }
            .filter { seen.insert($0).inserted }
            .prefix(3)
            .map { $0 }
    }

    /// The prompt for the local model: a short title from the screenshot's own words.
    public static func prompt(for facts: Facts) -> String {
        let labels = meaningfulLabels(facts.labels).prefix(5).map { readable($0.identifier) }.joined(separator: ", ")
        return """
        Name this screenshot in 2 to 5 words, so its owner can find it later. Use only words \
        that appear in the text or labels below. Reply with the name only, no quotes, no punctuation.
        Labels: \(labels.isEmpty ? "none" : labels)
        Text in the screenshot:
        \(facts.text.prefix(1_500))
        """
    }

    /// The model's title with every word the screenshot does not show removed, kept when at
    /// least two words and at least half the title remain (at most six words, 60 characters);
    /// otherwise nil. A camelCase word of three or more parts (an identifier such as
    /// "testLoginRejects") counts as its parts; a two-part brand such as "IndiGo" or "iPhone"
    /// stays one word.
    public static func groundedTitle(_ proposal: String?, facts: Facts) -> String? {
        guard let proposal else { return nil }
        let labelWords = meaningfulLabels(facts.labels).map { readable($0.identifier) }.joined(separator: " ")
        let vocabulary = Set(tokens(facts.text + " " + labelWords) + tokens(splittingCamelCase(facts.text)))
        let words = proposal.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            .flatMap { raw -> [String] in
                let parts = tokens(splittingCamelCase(raw))
                return parts.count >= 3 ? parts : [raw.lowercased()]
            }
        guard (1...8).contains(words.count) else { return nil }
        var seen = Set<String>()
        let kept = words.filter { vocabulary.contains($0) && seen.insert($0).inserted }
        guard kept.count >= 2, kept.count * 2 >= words.count, kept.count <= 6 else { return nil }
        let title = kept.joined(separator: " ")
        return title.count <= 60 ? title : nil
    }

    /// The title to use: the grounded model title, else the top two tags, else none.
    public static func plan(proposal: String?, facts: Facts) -> Plan {
        let tags = tags(from: facts.labels)
        let title = groundedTitle(proposal, facts: facts) ?? (tags.isEmpty ? nil : tags.prefix(2).joined(separator: " "))
        return Plan(title: title, tags: tags)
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

    /// Lowercased words in any script; digits count as words.
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// One rename Summon made, kept so it can be undone.
    public struct Rename: Codable, Sendable, Equatable {
        public let from: String
        public let to: String
        public let tags: [String]
        public let at: Date

        public init(from: String, to: String, tags: [String], at: Date) {
            self.from = from
            self.to = to
            self.tags = tags
            self.at = at
        }
    }
}
