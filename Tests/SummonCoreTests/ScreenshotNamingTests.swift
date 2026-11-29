import XCTest
@testable import SummonCore

/// Screenshot naming (decided 2026-11-29: automatic, on by default). A name is kept only when
/// every word appears in the screenshot; the capture time always stays in the file name.
final class ScreenshotNamingTests: XCTestCase {
    private let facts = ScreenshotNaming.Facts(
        text: "Zomato\nOrder #4521\nPaneer tikka ₹450\nTotal ₹450",
        labels: [
            .init(identifier: "receipt", confidence: 0.82), .init(identifier: "screenshot", confidence: 0.9),
            .init(identifier: "food", confidence: 0.41), .init(identifier: "document", confidence: 0.2),
        ]
    )

    func testOnByDefaultAndOffOnlyWhenTurnedOff() {
        XCTAssertTrue(ScreenshotNaming.isEnabled(nil))
        XCTAssertTrue(ScreenshotNaming.isEnabled(.bool(true)))
        XCTAssertFalse(ScreenshotNaming.isEnabled(.bool(false)))
    }

    func testTagsAreConfidentReadableAndNotGeneric() {
        XCTAssertEqual(ScreenshotNaming.tags(from: facts.labels), ["receipt", "food"])
        let many = (1...6).map { ScreenshotNaming.Label(identifier: "label_\($0)", confidence: 0.9) }
        XCTAssertEqual(ScreenshotNaming.tags(from: many).count, 3)
        XCTAssertEqual(ScreenshotNaming.tags(from: many).first, "label 1")
    }

    func testATitleIsKeptOnlyWhenTheScreenshotSaysIt() {
        XCTAssertEqual(ScreenshotNaming.groundedTitle("Zomato paneer tikka receipt.", facts: facts), "zomato paneer tikka receipt")
        XCTAssertEqual(ScreenshotNaming.groundedTitle("Zomato dinner order", facts: facts), "zomato order",
                       "a word the screenshot does not show is dropped")
        XCTAssertNil(ScreenshotNaming.groundedTitle("Swiggy receipt", facts: facts), "one grounded word is not a title")
        XCTAssertNil(ScreenshotNaming.groundedTitle("Swiggy dinner party zomato", facts: facts), "less than half grounded")
        XCTAssertNil(ScreenshotNaming.groundedTitle("", facts: facts))
        XCTAssertNil(ScreenshotNaming.groundedTitle("zomato order paneer tikka total receipt food", facts: facts), "over six words")
        XCTAssertNil(ScreenshotNaming.groundedTitle(nil, facts: facts))
    }

    func testTheTitleFallsBackToTheTopTagsThenToNone() {
        XCTAssertEqual(ScreenshotNaming.plan(proposal: "Swiggy bill", facts: facts),
                       ScreenshotNaming.Plan(title: "receipt food", tags: ["receipt", "food"]))
        let bare = ScreenshotNaming.Facts(text: "", labels: [.init(identifier: "screenshot", confidence: 0.9)])
        XCTAssertEqual(ScreenshotNaming.plan(proposal: nil, facts: bare), ScreenshotNaming.Plan(title: nil, tags: []))
    }

    func testGenericLabelsNeverNameOrTagAFile() {
        let page = ScreenshotNaming.Facts(text: "", labels: [
            .init(identifier: "document", confidence: 0.9), .init(identifier: "printed_page", confidence: 0.8),
        ])
        XCTAssertEqual(ScreenshotNaming.plan(proposal: "document printed page", facts: page), ScreenshotNaming.Plan(title: nil, tags: []))
        XCTAssertNil(ScreenshotNaming.groundedTitle("order screenshot", facts: facts), "\"screenshot\" is a generic label")
        XCTAssertFalse(ScreenshotNaming.prompt(for: facts).contains("screenshot,"))
    }

    func testAnIdentifierInCodeGroundsItsWords() {
        let code = ScreenshotNaming.Facts(text: "func testLoginRejectsEmptyPassword() {", labels: [])
        XCTAssertEqual(ScreenshotNaming.groundedTitle("login rejects empty password test", facts: code),
                       "login rejects empty password test")
        XCTAssertEqual(ScreenshotNaming.groundedTitle("testLoginRejectsEmptyPassword", facts: code),
                       "test login rejects empty password")
        let flight = ScreenshotNaming.Facts(text: "IndiGo 6E 2134\nFlight confirmation", labels: [])
        XCTAssertEqual(ScreenshotNaming.groundedTitle("IndiGo flight confirmation", facts: flight), "indigo flight confirmation",
                       "a brand on the screenshot stays one word")
    }

    func testWordsInOtherScriptsAreGroundedToo() {
        let hindi = ScreenshotNaming.Facts(text: "भारत की राजधानी नई दिल्ली", labels: [])
        XCTAssertEqual(ScreenshotNaming.groundedTitle("राजधानी दिल्ली", facts: hindi), "राजधानी दिल्ली")
    }

    func testTheCaptureTimeStaysInTheName() {
        XCTAssertEqual(ScreenshotNaming.stamp(originalName: "Screenshot 2026-11-29 at 18.40.12.png", created: Date()),
                       "2026-11-29 at 18.40.12")
        XCTAssertEqual(ScreenshotNaming.stamp(originalName: "Screenshot 2026-11-29 at 6.40.12 PM.png", created: Date()),
                       "2026-11-29 at 6.40.12 PM")
        let date = Date(timeIntervalSince1970: 0)
        let made = ScreenshotNaming.stamp(originalName: "Bildschirmfoto.png", created: date)
        XCTAssertTrue(made.range(of: #"^\d{4}-\d{2}-\d{2} at \d{2}\.\d{2}\.\d{2}$"#, options: .regularExpression) != nil, made)
    }

    func testTheFileNameHoldsNoPathCharacters() {
        XCTAssertEqual(ScreenshotNaming.fileName(title: "a/b: c", stamp: "2026-11-29 at 18.40.12", pathExtension: "png"),
                       "a-b. c 2026-11-29 at 18.40.12.png")
    }

    func testThePromptAsksForTheScreenshotsOwnWords() {
        let prompt = ScreenshotNaming.prompt(for: facts)
        XCTAssertTrue(prompt.contains("only words"))
        XCTAssertTrue(prompt.contains("Paneer tikka"))
        XCTAssertTrue(prompt.contains("receipt"))
    }
}
