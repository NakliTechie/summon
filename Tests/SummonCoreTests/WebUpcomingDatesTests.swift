import XCTest
@testable import SummonCore

/// "When is the next …" (2026-12-18: Apple FM refused although a Live Nation snippet listed the
/// next show). The Mac reads dates with a year, on or after today, earliest first.
final class WebUpcomingDatesTests: XCTestCase {
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 10))!
    private let hits = [
        WebHit(title: "Metallica tour dates 2027 - Songkick", url: "https://www.songkick.com/artists/331163-metallica/calendar",
               snippet: "Past concerts · Metallica Concert Tickets - 2026 Tour Dates Sat 21 Nov. Uncasville, CT, US. "
                   + "Mohegan Sun Arena · Metallica Concert Tickets - 2026 Tour Dates Thu 19 ..."),
        WebHit(title: "M72 World Tour - Wikipedia", url: "https://en.wikipedia.org/wiki/M72_World_Tour",
               snippet: "The Metallica M72 WORLD TOUR starts on May 7, 2027 with a concert at Vancouver's BC Place. "
                   + "The first leg opened on April 27, 2023."),
        WebHit(title: "Metallica - 2026 Tour Dates & Concert Schedule - Live Nation",
               url: "https://www.livenation.com/artist/K8vZ9171G9V/metallica-events",
               snippet: "Metallica · Jan 28 – 30, 2027. Sphere. Las Vegas, NV. Buy Tickets · Jan 28, 2027. Sphere. Las Vegas, NV."),
    ]

    func testOnlyNextQuestionsAsk() {
        XCTAssertTrue(WebUpcomingDates.wantsDate("when is the next metallica concert?"))
        XCTAssertTrue(WebUpcomingDates.wantsDate("Upcoming Coldplay shows"))
        XCTAssertFalse(WebUpcomingDates.wantsDate("when did metallica form?"))
        XCTAssertFalse(WebUpcomingDates.wantsDate("who is the nextgen lead"))
    }

    func testDatesFromTodayWithAYearEarliestFirstOnePerResultAndDay() {
        let found = WebUpcomingDates.found(in: hits, snippetCharacters: 1_000, now: now)
        XCTAssertEqual(found.map { WebUpcomingDates.day($0.date) }, ["28 January 2027", "7 May 2027"],
                       "past dates, dates with no year and the same day twice are left out")
        XCTAssertEqual(found.first?.hit.url, hits[2].url)
        XCTAssertTrue(found.first?.context.contains("Sphere") == true, found.first?.context ?? "")
    }

    func testTodayCountsAndTheSnippetLimitHolds() {
        let today = [WebHit(title: "T", url: "https://t.example", snippet: "Doors open 18 December 2026 at 7pm.")]
        XCTAssertEqual(WebUpcomingDates.found(in: today, snippetCharacters: 1_000, now: now).count, 1)
        XCTAssertEqual(WebUpcomingDates.found(in: [hits[2]], snippetCharacters: 5, now: now).count, 0,
                       "only what the model was shown is read")
    }

    func testThePromptHoldsTodayAndTheDatesWithTheirSources() {
        let found = WebUpcomingDates.found(in: hits, snippetCharacters: 1_000, now: now)
        let prompt = WebEnrich.enrichPrompt(question: "when is the next metallica concert?", hits: hits,
                                            snippetCharacters: 1_000, today: now, upcoming: found)
        XCTAssertTrue(prompt.contains("Today's date is 18 December 2026."))
        XCTAssertTrue(prompt.contains("- 28 January 2027 (source 3): "), prompt)
        XCTAssertTrue(WebEnrich.enrichPrompt(question: "q", hits: hits).contains("Today's date"), "on by default")
        XCTAssertFalse(WebEnrich.enrichPrompt(question: "q", hits: hits, today: nil).contains("Today's date"))
    }

    func testTheMacAnswerNamesTheDateItsWordsAndItsSite() {
        let line = WebUpcomingDates.answerLine(WebUpcomingDates.found(in: hits, snippetCharacters: 1_000, now: now))
        XCTAssertEqual(line?.hasPrefix("Found on this Mac: the earliest date from today in the results is 28 January 2027, in "
            + "Metallica - 2026 Tour Dates & Concert Schedule - Live Nation (livenation.com): \""), true, line ?? "nil")
        XCTAssertNil(WebUpcomingDates.answerLine([]))
    }

    func testTheRefusalFromTheLiveRunIsARefusal() {
        XCTAssertTrue(WebAnswerSource.saysSourcesDoNotAnswer(
            "I cannot answer this question as it is not listed in the provided sources."))
        XCTAssertTrue(WebAnswerSource.saysSourcesDoNotAnswer("I'm unable to answer that from these results."))
        XCTAssertFalse(WebAnswerSource.saysSourcesDoNotAnswer("The next Metallica concert is on 28 January 2027."))
    }

    /// Codex review of the fix.
    func testAnAnswerWithADateIsNotARefusal() {
        XCTAssertFalse(WebUpcomingDates.isRefusal("The next concert is 28 January 2027. Ticket prices are not listed."))
        XCTAssertFalse(WebUpcomingDates.isRefusal("No information about parking is available, but the concert is 28 January 2027."))
        XCTAssertTrue(WebUpcomingDates.isRefusal("I cannot answer this question as it is not listed in the provided sources."))
    }

    func testPageAndSaleDatesAreNotTheEvent() {
        let page = [WebHit(title: "News", url: "https://n.example",
                           snippet: "Updated 20 December 2026. Tickets go on sale 15 January 2027. The concert is 7 May 2027."),
                    WebHit(title: "Blog", url: "https://b.example",
                           snippet: "21 December 2026 — Updated. 22 Dec 2026 (published). The show is 9 May 2027.")]
        XCTAssertEqual(WebUpcomingDates.found(in: page, snippetCharacters: 1_000, now: now).map { WebUpcomingDates.day($0.date) },
                       ["7 May 2027", "9 May 2027"])
    }

    func testADateKeepsTheDayItsSourceWrote() {
        let late = [WebHit(title: "LA", url: "https://la.example", snippet: "Doors open 19 December 2026 at 11:30 PM PST.")]
        XCTAssertEqual(WebUpcomingDates.found(in: late, snippetCharacters: 1_000, now: now).map { WebUpcomingDates.day($0.date) },
                       ["19 December 2026"])
    }
}
