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
    <p>The prime minister of India is the chief executive of the Government of India and chair of the council.\
    <sup class="mw-ref reference"><a>[1]</a></sup></p>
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

    // Shapes from the real pages Codex named on 2026-12-07 (cut down by hand).

    func testANumberedListCountsByItsNumbersAcrossTables() throws {
        // France: one table per republic, acting holders unnumbered ("—").
        let lines = [
            "| Nº | Portrait | Name (Birth–Death) | Term of office | Time in office",
            "| 1 | Louis-Napoléon Bonaparte (1808–1873) | 20 December 1848 | 2 December 1852 | 3 years",
            "| 1848", "‖",
            "| Nº | Portrait | Name (Birth–Death) | Term of office | Time in office",
            "| 2 | Adolphe Thiers (1797–1877) | 31 August 1871 | 24 May 1873 | 1 year",
            "| Initially a moderate monarchist, named President of France.",
            "| — | Jules Dufaure Acting (1798–1881) | 24 May 1873 | 24 May 1873 | 0 days",
            "| 3 | Patrice de MacMahon (1808–1893) | 24 May 1873 | 30 January 1879 | 5 years",
            "| 4 | Jules Grévy (1807–1891) | 30 January 1879 | 2 December 1887 | 8 years",
        ]
        let france = "List of presidents of France"
        let third = try XCTUnwrap(WebPageRead.count(lines: lines, title: france, question: "third president of france"))
        XCTAssertEqual(third.usual, "Patrice de MacMahon")
        XCTAssertNil(third.withActing)
        let first = try XCTUnwrap(WebPageRead.count(lines: lines, title: france, question: "first president of france"))
        XCTAssertEqual(first.usual, "Louis-Napoléon Bonaparte")
    }

    func testANumberedListNamesTheSamePersonForTwoNumbers() throws {
        let lines = [
            "| No. | Portrait | Name (birth–death) | Term | Party",
            "| 22 | Grover Cleveland (1837–1908) | March 4, 1885 – March 4, 1889 | Democratic",
            "| 23 | Benjamin Harrison (1833–1901) | March 4, 1889 – March 4, 1893 | Republican",
            "| 24 | Grover Cleveland (1837–1908) | March 4, 1893 – March 4, 1897 | Democratic",
        ]
        let title = "List of presidents of the United States"
        func usual(_ question: String) -> String? { WebPageRead.count(lines: lines, title: title, question: question)?.usual }
        XCTAssertEqual(usual("24th president of the united states"), "Grover Cleveland")
        XCTAssertEqual(usual("23rd president of the united states"), "Benjamin Harrison")
    }

    func testNumbersThatRestartGiveNoCount() {
        let lines = [
            "| No. | Name | Term of office", "| 1 | Alpha One | 1 January 1900 | 1 January 1901",
            "| 2 | Beta Two | 1 January 1901 | 1 January 1902", "‖",
            "| No. | Name | Term of office", "| 1 | Gamma Three | 1 January 1950 | 1 January 1951",
            "| 2 | Delta Four | 1 January 1951 | 1 January 1952",
        ]
        XCTAssertNil(WebPageRead.count(lines: lines, title: "List of governors of Somewhere", question: "first governor of somewhere"))
    }

    func testAListThatMarksActingHoldersOnlyByColourGetsNoCount() {
        // India's presidents: V. V. Giri served as acting president, then was elected; no row says "acting".
        let lines = [
            "| Portrait | Name | Term of office | Election",
            "| Rajendra Prasad | 26 January 1950 | 13 May 1962 | 1952",
            "| Sarvepalli Radhakrishnan | 13 May 1962 | 13 May 1967 | 1962",
            "| Zakir Husain | 13 May 1967 | 3 May 1969 | 1967",
            "| V. V. Giri | 3 May 1969 | 20 July 1969 | –",
            "| Mohammad Hidayatullah | 20 July 1969 | 24 August 1969 | –",
            "| V. V. Giri | 24 August 1969 | 24 August 1974 | 1969",
            "| Fakhruddin Ali Ahmed | 24 August 1974 | 11 February 1977 | 1974",
        ]
        XCTAssertNil(WebPageRead.count(lines: lines, title: "List of presidents of India", question: "fifth president of india"))
    }

    func testSummaryTablesWithoutDatesAreNotCounted() throws {
        let lines = Self.pmRows + ["‖",
            "| Name | Party | Length of term", "| Narendra Modi | BJP | 12 years",
            "| Indira Gandhi | INC | 11 years", "| Jawaharlal Nehru | INC | 16 years"]
        let count = try XCTUnwrap(WebPageRead.count(
            lines: lines, title: "List of prime ministers of India", question: "first prime minister of india"))
        XCTAssertEqual(count.usual, "Jawaharlal Nehru")
    }

    func testANavigationBoxWithANestedTableIsDroppedWhole() {
        let html = """
        <table class="navbox"><tr><td><table class="nowraplinks"><tr><td>Inner</td></tr></table></td></tr>
        <tr><td>Outer row after the inner table</td></tr></table>
        <p>Kept paragraph.</p>
        """
        let all = WebPageRead.lines(fromArticleHTML: html).joined(separator: "\n")
        XCTAssertFalse(all.contains("Outer row"), all)
        XCTAssertFalse(all.contains("Inner"), all)
        XCTAssertTrue(all.contains("Kept paragraph."), all)
    }

    // Second Codex round on 2026-12-07.

    func testNumberedMinistriesBesideAnUnnumberedHolderListGiveNoCount() {
        let lines = [
            "| Portrait | Name | Term of office", "| Alpha One | 1 January 1900 | 1 January 1901",
            "| Beta Two | 1 January 1901 | 1 January 1902", "| Gamma Three | 1 January 1902 | 1 January 1903", "‖",
            "| No. | Ministry | Term of office", "| 1 | First ministry | 1 January 1900 | 1 January 1901",
            "| 2 | Second ministry | 1 January 1901 | 1 January 1902", "| 3 | Third ministry | 1 January 1902 | 1 January 1903",
        ]
        // The ministries table names no holders ("Ministry", not "Name…"), so only the holder list counts.
        XCTAssertEqual(WebPageRead.count(lines: lines, title: "List of premiers of Somewhere",
                                         question: "third premier of somewhere")?.usual, "Gamma Three")
        let numberedMinistries = lines.map { $0.replacingOccurrences(of: "| Portrait | Name |", with: "| No. | Portrait | Name |") }
        XCTAssertEqual(WebPageRead.count(lines: numberedMinistries, title: "List of premiers of Somewhere",
                                         question: "third premier of somewhere")?.usual, nil,
                       "holders numbered 1–2 with no numbers in their rows give no number 3")
    }

    func testANameColumnAfterAnotherColumnIsNotRead() {
        let lines = [
            "| No. | Party | Name | Term of office", "| 1 | Labour | Jane Doe | 1 January 1900 | 1 January 1901",
            "| 2 | Liberal | John Roe | 1 January 1901 | 1 January 1902", "| 3 | Labour | Ann Poe | 1 January 1902 | 1 January 1903",
        ]
        XCTAssertNil(WebPageRead.count(lines: lines, title: "List of premiers of Somewhere", question: "third premier of somewhere"))
    }

    func testASummaryWithANameColumnIsNotAListTable() throws {
        // "Name | Office | Since" lists current offices, not holders over time.
        let lines = [
            "| Name | Office | Since", "| Prime minister | Head of government | 1 January 2020",
            "| Deputy | Deputy head | 1 January 2021", "‖",
            "| Name | Term of office", "| Alpha One | 1 January 1900 | 1 January 1901",
            "| Beta Two | 1 January 1901 | 1 January 1902",
        ]
        let first = try XCTUnwrap(WebPageRead.count(
            lines: lines, title: "List of premiers of Somewhere", question: "first premier of somewhere"))
        XCTAssertEqual(first.usual, "Alpha One")
    }

    func testAPortraitPlaceholderIsNotAName() throws {
        let lines = [
            "| No. | Portrait | Name | Term of office", "| 1 | No portrait | Alpha One | 1 January 1900 | 1 January 1901",
            "| 2 | Beta Two | 1 January 1901 | 1 January 1902",
        ]
        let first = try XCTUnwrap(WebPageRead.count(
            lines: lines, title: "List of premiers of Somewhere", question: "first premier of somewhere"))
        XCTAssertEqual(first.usual, "Alpha One")
    }

    func testTablesUnderDifferentNameHeadersGiveNoCount() {
        let lines = [
            "| Name of deputy | Term", "| Gamma Three | 1 January 1900 | 1 January 1901",
            "| Delta Four | 1 January 1901 | 1 January 1902", "‖",
            "| Name (born – died) | Term of office", "| Alpha One | 1 January 1900 | 1 January 1901",
            "| Beta Two | 1 January 1901 | 1 January 1902",
        ]
        XCTAssertNil(WebPageRead.count(lines: lines, title: "List of premiers of Somewhere", question: "first premier of somewhere"))
    }

    func testAContinuationRowNeverGivesALaterCellAsAHolder() throws {
        let lines = [
            "| Name | Term of office | Party", "| Alpha One | 1 January 1900 | 1 January 1904 | Labour",
            "| 1 January 1902 | Labour | Second ministry", "| Beta Two | 1 January 1904 | 1 January 1908 | Liberal",
        ]
        let second = try XCTUnwrap(WebPageRead.count(
            lines: lines, title: "List of premiers of Somewhere", question: "second premier of somewhere"))
        XCTAssertEqual(second.usual, "Beta Two")
    }

    func testAnEraSectionWithOneHolderStillCounts() throws {
        let lines = [
            "| Name | Term of office", "| Alpha One | 1 January 1900 | 1 January 1904", "| Alpha One portrait note", "‖",
            "| Name | Term of office", "| Beta Two | 1 January 1910 | 1 January 1914", "| Gamma Three | 1 January 1914 | 1 January 1918",
        ]
        let second = try XCTUnwrap(WebPageRead.count(
            lines: lines, title: "List of premiers of Somewhere", question: "second premier of somewhere"))
        XCTAssertEqual(second.usual, "Beta Two")
    }
}
