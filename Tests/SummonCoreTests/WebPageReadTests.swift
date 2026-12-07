import XCTest
@testable import SummonCore

final class WebPageReadTests: XCTestCase {
    func testListAndOrdinalQuestionsWantThePage() {
        for question in [
            "who was the third prime minister of India", "list of tallest buildings", "how many moons does mars have",
            "who was the 5th president of france", "the kings of england in order",
        ] {
            XCTAssertTrue(WebPageRead.wantsPage(question), question)
        }
        for question in ["capital of australia", "what is quantum computing", "weather in mumbai"] {
            XCTAssertFalse(WebPageRead.wantsPage(question), question)
        }
    }

    func testArticleTitlePrefersAListArticleOnWikipedia() {
        let hits = [
            WebHit(title: "Q&A", url: "https://www.careers360.com/q/third-pm", snippet: ""),
            WebHit(title: "Indira Gandhi", url: "https://en.wikipedia.org/wiki/Indira_Gandhi", snippet: ""),
            WebHit(title: "Portrait", url: "https://en.wikipedia.org/wiki/File:Nehru.jpg", snippet: ""),
            WebHit(title: "List", url: "https://en.wikipedia.org/wiki/List_of_prime_ministers_of_India", snippet: ""),
        ]
        XCTAssertEqual(WebPageRead.articleTitle(in: hits), "List of prime ministers of India")
        XCTAssertEqual(WebPageRead.articleTitle(in: Array(hits.prefix(3))), "Indira Gandhi")
        XCTAssertNil(WebPageRead.articleTitle(in: [hits[0], hits[2]]))
    }

    /// The shape of Parsoid HTML that broke the first version: source newlines between cells,
    /// lists inside a cell, a one-cell row, a data-mw attribute holding "<br />", footnote markers,
    /// and a navigation table.
    static let article = """
    <html><body>
    <table class="sidebar nomobile"><tr><td>Sidebar link</td></tr></table>
    <p>The prime minister of India is the chief executive of the Government of India and chair of the council.<sup class="mw-ref reference"><a>[1]</a></sup></p>
    <table class="wikitable">
    <tr><th>Party</th><th>Prime ministers of India</th></tr>
    <tr><td>INC</td><td>7</td></tr>
    <tr><td>BJP</td><td>2</td></tr>
    </table>
    <table class="wikitable plainrowheaders">
    <tr><th>Name</th>
      <th>Term</th></tr>
    <tr><th scope="row">Jawaharlal Nehru<br/><span data-mw='{"wt":"MP<br />Phulpur"}'>(1889–1964)</span></th>
      <td>15 August 1947</td><td><ul><li>External Affairs</li><li>Defence</li></ul></td></tr>
    <tr><td>Nehru II</td></tr>
    <tr><th>Gulzarilal Nanda (acting)</th><td>27 May 1964</td></tr>
    <tr><th>Lal Bahadur Shastri</th><td>9 June 1964</td></tr>
    <tr><th>Gulzarilal Nanda (acting)</th><td>11 January 1966</td></tr>
    <tr><th>Indira Gandhi</th><td>24 January 1966</td></tr>
    </table>
    <table class="navbox"><tr><td>Navigation box text</td></tr></table>
    </body></html>
    """

    func testLinesKeepEachTableRowOnOneLine() {
        let lines = WebPageRead.lines(fromArticleHTML: Self.article)
        XCTAssertTrue(lines.contains("| Jawaharlal Nehru (1889–1964) | 15 August 1947 | External Affairs Defence"), "\(lines)")
        XCTAssertTrue(lines.contains("| Nehru II"), "\(lines)")
        XCTAssertTrue(lines.contains("| Gulzarilal Nanda (acting) | 27 May 1964"), "\(lines)")
        let all = lines.joined(separator: "\n")
        XCTAssertFalse(all.contains("[1]"), "footnote markers are dropped")
        XCTAssertFalse(all.contains("Navigation box"), "navigation boxes are dropped")
        XCTAssertFalse(all.contains("Sidebar"), "sidebars are dropped")
        XCTAssertFalse(all.contains("Phulpur"), "data-mw attribute text never leaks into the page text")
    }

    func testExcerptTakesTheLeadThenTheMainTableInOrder() {
        let lines = WebPageRead.lines(fromArticleHTML: Self.article)
        let excerpt = WebPageRead.excerpt(lines: lines, question: "who was the third prime minister of India")
        XCTAssertTrue(excerpt.hasPrefix("The prime minister of India is the chief executive"), excerpt)
        XCTAssertFalse(excerpt.contains("| INC"), "the summary table loses to the longer main list: \(excerpt)")
        let order = ["Jawaharlal Nehru", "Gulzarilal Nanda (acting) | 27 May", "Lal Bahadur Shastri",
                     "Gulzarilal Nanda (acting) | 11 January", "Indira Gandhi"]
        let positions = order.compactMap { excerpt.range(of: $0)?.lowerBound }
        XCTAssertEqual(positions.count, order.count, excerpt)
        XCTAssertEqual(positions, positions.sorted(), "rows keep the article's order")
    }

    func testExcerptStaysWithinItsBudget() {
        let rows = (1...500).map { "| Entry number \($0) | some date | some place" }
        let excerpt = WebPageRead.excerpt(lines: ["A lead paragraph that is long enough to be taken as the lead of the article."] + rows,
                                          question: "who was the tenth entry", budget: 1_000)
        XCTAssertLessThanOrEqual(excerpt.count, 1_000)
        XCTAssertTrue(excerpt.contains("Entry number 1 "), excerpt)
    }

    func testOrdinalWordsAndNumbers() {
        XCTAssertEqual(WebPageRead.ordinal(in: "who was the third prime minister"), 3)
        XCTAssertEqual(WebPageRead.ordinal(in: "the 21st president"), 21)
        XCTAssertNil(WebPageRead.ordinal(in: "list of prime ministers"))
    }

    private static let pmRows = [
        "The prime minister of India is the chief executive of the Government of India and chair of the council.",
        "| Name | Age | Took office | Left office | Party",
        "| Jawaharlal Nehru (1889–1964) | 57 | 15 August 1947 | 27 May 1964 | INC",
        "| Rajendra Prasad (1950–1962)",
        "| Gulzarilal Nanda (acting) (1898–1998) | 65 | 27 May 1964 | 9 June 1964 | INC",
        "| Lal Bahadur Shastri (1904–1966) | 59 | 9 June 1964 | 11 January 1966 | INC",
        "| Gulzarilal Nanda (acting) (1898–1998) | 67 | 11 January 1966 | 24 January 1966 | INC",
        "| Indira Gandhi (1917–1984) | 48 | 24 January 1966 | 24 March 1977 | INC",
        "| Morarji Desai (1896–1995) | 81 | 24 March 1977 | 28 July 1979 | JP",
        "| Indira Gandhi (1917–1984) | 62 | 14 January 1980 | 31 October 1984 | INC",
    ]

    func testCountGivesBothAnswersWhenAnActingHolderComesFirst() throws {
        let count = try XCTUnwrap(WebPageRead.count(
            lines: Self.pmRows, title: "List of prime ministers of India", question: "who was the third prime minister of India"))
        XCTAssertEqual(count.usual, "Indira Gandhi")
        XCTAssertEqual(count.withActing, "Lal Bahadur Shastri")
        XCTAssertEqual(count.acting, ["Gulzarilal Nanda"])
        XCTAssertEqual(count.line, "Counted on this Mac from List of prime ministers of India: the 3rd is Indira Gandhi, "
            + "leaving out acting holders; counting Gulzarilal Nanda as well, the 3rd is Lal Bahadur Shastri.")
    }

    func testCountSkipsContinuationRowsAndRepeatsAndAgreesWhenNoActingHolderIsBefore() throws {
        let first = try XCTUnwrap(WebPageRead.count(
            lines: Self.pmRows, title: "List of prime ministers of India", question: "the first prime minister of india"))
        XCTAssertEqual(first.usual, "Jawaharlal Nehru")
        XCTAssertNil(first.withActing)
        // Indira Gandhi's second term is not a new entry; Rajendra Prasad's one-cell row is not an entry.
        let fourth = try XCTUnwrap(WebPageRead.count(
            lines: Self.pmRows, title: "List of prime ministers of India", question: "4th prime minister of india"))
        XCTAssertEqual(fourth.usual, "Morarji Desai")
        XCTAssertEqual(fourth.withActing, "Indira Gandhi")
        XCTAssertNil(WebPageRead.count(
            lines: Self.pmRows, title: "List of prime ministers of India", question: "the tenth prime minister of india"),
            "past the end of the table there is no count")
    }

    func testCountNeedsAListArticleAboutTheQuestion() {
        XCTAssertNil(WebPageRead.count(lines: Self.pmRows, title: "Indira Gandhi", question: "third prime minister of india"))
        XCTAssertNil(WebPageRead.count(
            lines: Self.pmRows, title: "List of presidents of India", question: "third prime minister of india"))
        XCTAssertNotNil(WebPageRead.count(
            lines: Self.pmRows, title: "List of prime ministers of India", question: "third prime minister of india"))
    }
}
