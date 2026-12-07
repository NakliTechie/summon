import XCTest
@testable import SummonAI
@testable import SummonCore

/// A list or ordinal question reads the Wikipedia article before the model answers; other questions
/// do not, and a failed read leaves the answer to the snippets. No network: the reader is a fake.
final class WebPageReadFlowTests: XCTestCase {
    final class PromptLog: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []
        func append(_ prompt: String) { lock.lock(); stored.append(prompt); lock.unlock() }
        var prompts: [String] { lock.lock(); defer { lock.unlock() }; return stored }
    }

    struct RecordingRung: ModelRung, Sendable {
        let id: ModelRungID = .fake
        let displayName = "RecordingRung"
        let log: PromptLog
        let text: String
        func availability() async -> RungAvailability { .available }
        func complete(prompt: String) async throws -> ModelCompletion {
            log.append(prompt)
            return ModelCompletion(text: text, rung: .fake, egressSummary: "")
        }
    }

    final class FakeReader: WikipediaArticleReading, @unchecked Sendable {
        let host = "en.wikipedia.org"
        var lines: [String]
        var failure: Error?
        private(set) var titles: [String] = []
        init(lines: [String], failure: Error? = nil) {
            self.lines = lines
            self.failure = failure
        }
        func read(title: String, authorization: EgressAuthorization?) async throws -> [String] {
            titles.append(title)
            XCTAssertTrue(authorization?.permits(url: URL(string: "https://\(host)/x")!, purpose: .userWeb) == true)
            if let failure { throw failure }
            return lines
        }
    }

    private let listHit = WebHit(
        title: "List of prime ministers of India",
        url: "https://en.wikipedia.org/wiki/List_of_prime_ministers_of_India",
        snippet: "The prime minister of India is the chief executive."
    )
    private let articleLines = [
        "The prime minister of India is the chief executive of the Government of India and chair of the council.",
        "| Name | Age | Took office | Party",
        "| Jawaharlal Nehru | 57 | 15 August 1947 | INC", "| Gulzarilal Nanda (acting) | 65 | 27 May 1964 | INC",
        "| Lal Bahadur Shastri | 59 | 9 June 1964 | INC", "| Gulzarilal Nanda (acting) | 67 | 11 January 1966 | INC",
        "| Indira Gandhi | 48 | 24 January 1966 | INC",
    ]

    private func service(log: PromptLog, reader: FakeReader, text: String = "Lal Bahadur Shastri") throws
        -> (SummonAIService, SummonCore) {
        let core = try SummonCore.inMemory(appSearchPaths: [])
        core.webConfig.enabled = true
        let service = SummonAIService(ladder: AILadder(rungs: [RecordingRung(log: log, text: text)]), core: core)
        try service.grantWebSearchConsentAlways()
        service.pageReader = reader
        service.fallbackProvider = FakeAuthorizedWebSearchProvider(host: "en.wikipedia.org", hits: [listHit])
        return (service, core)
    }

    func testAnOrdinalQuestionAnswersFromTheArticleTable() async throws {
        let log = PromptLog()
        let reader = FakeReader(lines: articleLines)
        let (service, core) = try service(log: log, reader: reader)
        let provider = FakeAuthorizedWebSearchProvider(host: "127.0.0.1", hits: [
            WebHit(title: "Q&A", url: "https://www.careers360.com/q", snippet: "Indira Gandhi was the third."),
            listHit,
        ])

        let outcome = try await service.searchAndAnswer(query: "who was the third prime minister of India", provider: provider)

        XCTAssertEqual(reader.titles, ["List of prime ministers of India"])
        let prompt = try XCTUnwrap(log.prompts.first)
        XCTAssertTrue(prompt.contains("Page read in full: List of prime ministers of India"), prompt)
        XCTAssertTrue(prompt.contains("| Gulzarilal Nanda (acting) | 65 | 27 May 1964"), prompt)
        XCTAssertTrue(prompt.contains("Counted on this Mac from List of prime ministers of India: the 3rd is Indira Gandhi"), prompt)
        guard case let .answer(text, _, _, _) = outcome else { return XCTFail("expected an answer, got \(outcome)") }
        // The Mac's count replaces the model's prose and names the page it came from.
        XCTAssertEqual(text, "Counted on this Mac from List of prime ministers of India: the 3rd is Indira Gandhi, "
            + "leaving out acting holders; counting Gulzarilal Nanda as well, the 3rd is Lal Bahadur Shastri.")
        let hosts = try core.journal.allEntries().compactMap { entry -> String? in
            if case .egressRequested(_, let host) = entry.action { return host }
            return nil
        }
        XCTAssertEqual(hosts, ["127.0.0.1", "en.wikipedia.org"], "the page read is journaled like the search")
    }

    func testWithoutAWikipediaHitOneWikipediaSearchFindsTheArticle() async throws {
        let log = PromptLog()
        let reader = FakeReader(lines: articleLines)
        let (service, _) = try service(log: log, reader: reader)
        let provider = FakeAuthorizedWebSearchProvider(host: "127.0.0.1", hits: [
            WebHit(title: "Q&A", url: "https://www.careers360.com/q", snippet: "Indira Gandhi was the third."),
        ])

        _ = try await service.searchAndAnswer(query: "who was the third prime minister of India", provider: provider)

        XCTAssertEqual(reader.titles, ["List of prime ministers of India"])
    }

    func testOtherQuestionsDoNotReadAPage() async throws {
        let log = PromptLog()
        let reader = FakeReader(lines: articleLines)
        let (service, core) = try service(log: log, reader: reader, text: "Canberra")
        let provider = FakeAuthorizedWebSearchProvider(host: "127.0.0.1", hits: [listHit])

        _ = try await service.searchAndAnswer(query: "capital of australia", provider: provider)

        XCTAssertTrue(reader.titles.isEmpty)
        XCTAssertFalse(try XCTUnwrap(log.prompts.first).contains("Page read in full"))
        let hosts = try core.journal.allEntries().compactMap { entry -> String? in
            if case .egressRequested(_, let host) = entry.action { return host }
            return nil
        }
        XCTAssertEqual(hosts, ["127.0.0.1"])
    }

    func testAFailedReadStillAnswersFromTheSnippets() async throws {
        let log = PromptLog()
        let reader = FakeReader(lines: [], failure: WebSearchError.network("HTTP 503"))
        let (service, _) = try service(log: log, reader: reader)
        let provider = FakeAuthorizedWebSearchProvider(host: "127.0.0.1", hits: [listHit])

        let outcome = try await service.searchAndAnswer(query: "who was the third prime minister of India", provider: provider)

        guard case .answer = outcome else { return XCTFail("expected an answer, got \(outcome)") }
        XCTAssertFalse(try XCTUnwrap(log.prompts.first).contains("Page read in full"))
    }

    func testAnAnswerNamingNeitherCountedEntryIsReplacedByTheCount() async throws {
        let log = PromptLog()
        let (service, _) = try service(log: log, reader: FakeReader(lines: articleLines), text: "Morarji Desai")
        let provider = FakeAuthorizedWebSearchProvider(host: "127.0.0.1", hits: [listHit])

        let outcome = try await service.searchAndAnswer(query: "who was the third prime minister of India", provider: provider)

        guard case let .answer(text, _, _, _) = outcome else { return XCTFail("expected an answer, got \(outcome)") }
        XCTAssertTrue(text.hasPrefix("Counted on this Mac"), text)
        XCTAssertFalse(text.contains("Morarji"), text)
    }

    func testAnAnswerNamingAnotherEntryOfTheListIsReplacedByTheCount() async throws {
        let log = PromptLog()
        let (service, _) = try service(log: log, reader: FakeReader(lines: articleLines),
                                       text: "The third was Jawaharlal Nehru, not Indira Gandhi.")
        let provider = FakeAuthorizedWebSearchProvider(host: "127.0.0.1", hits: [listHit])

        let outcome = try await service.searchAndAnswer(query: "who was the third prime minister of India", provider: provider)

        guard case let .answer(text, _, _, _) = outcome else { return XCTFail("expected an answer, got \(outcome)") }
        XCTAssertTrue(text.hasPrefix("Counted on this Mac"), text)
        XCTAssertFalse(text.contains("Nehru, not"), text)
    }

    func testAnAnswerDenyingTheCountedEntryIsReplacedByTheCount() async throws {
        let log = PromptLog()
        let (service, _) = try service(log: log, reader: FakeReader(lines: articleLines),
                                       text: "Indira Gandhi wasn\u{2019}t the third prime minister.")
        let provider = FakeAuthorizedWebSearchProvider(host: "127.0.0.1", hits: [listHit])

        let outcome = try await service.searchAndAnswer(query: "who was the third prime minister of India", provider: provider)

        guard case let .answer(text, _, _, _) = outcome else { return XCTFail("expected an answer, got \(outcome)") }
        XCTAssertTrue(text.hasPrefix("Counted on this Mac"), text)
    }
}
