import XCTest
@testable import SummonCore

/// Screenshot naming (decided 2026-11-29: automatic, on by default). A name is kept only when
/// every word is in the screenshot's text and no negation between them is lost; Vision's labels
/// become tags, never names; the capture time always stays in the file name.
final class ScreenshotNamingTests: XCTestCase {
    private let facts = ScreenshotNaming.Facts(
        text: "Zomato\nOrder #4521\nPaneer tikka ₹450\nTotal ₹450",
        labels: [
            .init(identifier: "receipt", confidence: 0.82), .init(identifier: "screenshot", confidence: 0.9),
            .init(identifier: "food", confidence: 0.41), .init(identifier: "document", confidence: 0.2),
        ]
    )

    func testOnByDefaultOffWhenTurnedOffAndOffWhenTheStoreFails() {
        struct Broken: Error {}
        XCTAssertTrue(ScreenshotNaming.isEnabled { nil })
        XCTAssertTrue(ScreenshotNaming.isEnabled { .bool(true) })
        XCTAssertFalse(ScreenshotNaming.isEnabled { .bool(false) })
        XCTAssertFalse(ScreenshotNaming.isEnabled { throw Broken() }, "an unreadable store never renames")
    }

    func testTagsAreConfidentReadableAndNotGeneric() {
        XCTAssertEqual(ScreenshotNaming.tags(from: facts.labels), ["receipt", "food"])
        let many = (1...6).map { ScreenshotNaming.Label(identifier: "label_\($0)", confidence: 0.9) }
        XCTAssertEqual(ScreenshotNaming.tags(from: many).count, 3)
        XCTAssertEqual(ScreenshotNaming.tags(from: many).first, "label 1")
        let page = [ScreenshotNaming.Label(identifier: "printed_page", confidence: 0.9)]
        XCTAssertEqual(ScreenshotNaming.tags(from: page), [])
    }

    func testATitleIsKeptOnlyWhenEveryWordIsInTheText() {
        XCTAssertEqual(ScreenshotNaming.groundedTitle("Paneer tikka 450.", facts: facts), "paneer tikka 450")
        XCTAssertNil(ScreenshotNaming.groundedTitle("Zomato paneer tikka", facts: facts), "words from two lines are not one run")
        XCTAssertNil(ScreenshotNaming.groundedTitle("Zomato dinner order", facts: facts), "one word not shown sinks the title")
        XCTAssertNil(ScreenshotNaming.groundedTitle("zomato receipt", facts: facts), "labels are not text")
        XCTAssertNil(ScreenshotNaming.groundedTitle("zomato", facts: facts), "one word is not a title")
        XCTAssertNil(ScreenshotNaming.groundedTitle("Zomato\n\nZomato\n\nZomato", facts: facts), "one word repeated is not a title")
        XCTAssertNil(ScreenshotNaming.groundedTitle("zomato order paneer tikka total 4521 450", facts: facts), "over six words")
        XCTAssertNil(ScreenshotNaming.groundedTitle(nil, facts: facts))
    }

    func testATitleNeverDropsANegation() {
        let notice = ScreenshotNaming.Facts(text: "Payment not received\nInvoice 2291", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("payment received", facts: notice))
        XCTAssertEqual(ScreenshotNaming.groundedTitle("payment not received", facts: notice), "payment not received")
        XCTAssertEqual(ScreenshotNaming.groundedTitle("invoice 2291", facts: notice), "invoice 2291")
        let hindi = ScreenshotNaming.Facts(text: "भुगतान नहीं मिला", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("भुगतान मिला", facts: hindi))
        let split = ScreenshotNaming.Facts(text: "Invoice payment not received", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("invoice payment received", facts: split), "a not between two runs")
        // Codex review of e5de85f: a negation on another line, or a second negation, still counts.
        let across = ScreenshotNaming.Facts(text: "Payment\nnot\nreceived today", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("payment received today", facts: across))
        let twice = ScreenshotNaming.Facts(text: "not paid not received", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("not paid received", facts: twice))
        XCTAssertEqual(ScreenshotNaming.groundedTitle("not paid not received", facts: twice), "not paid not received")
    }

    /// Codex review of fe39a1d: the words must keep the screenshot's order, so roles survive.
    func testATitleKeepsTheScreenshotsWordOrder() {
        let paid = ScreenshotNaming.Facts(text: "Bob paid Alice ₹500", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Alice paid Bob", facts: paid))
        XCTAssertEqual(ScreenshotNaming.groundedTitle("Bob paid Alice", facts: paid), "bob paid alice")
        let lines = ScreenshotNaming.Facts(text: "Flight confirmation\nIndiGo 6E 2134", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("IndiGo flight confirmation", facts: lines), "runs must keep reading order")
        // Codex review of 0dfb4cb: a lone word may only lead, so this order is no longer kept.
        XCTAssertNil(ScreenshotNaming.groundedTitle("flight confirmation indigo", facts: lines), "a lone word never trails")
    }

    func testLabelsTagButNeverName() {
        XCTAssertEqual(ScreenshotNaming.plan(proposal: "Swiggy bill", facts: facts),
                       ScreenshotNaming.Plan(title: nil, tags: ["receipt", "food"]))
        XCTAssertFalse(ScreenshotNaming.prompt(for: facts).contains("receipt"), "labels stay out of the prompt")
    }

    func testAnIdentifierInCodeGroundsItsWordsAndABrandStaysWhole() {
        let code = ScreenshotNaming.Facts(text: "func testLoginRejectsEmptyPassword() {", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("login rejects empty password test", facts: code), "reordered")
        XCTAssertEqual(ScreenshotNaming.groundedTitle("testLoginRejectsEmptyPassword", facts: code),
                       "test login rejects empty password")
        let flight = ScreenshotNaming.Facts(text: "IndiGo 6E 2134\nFlight confirmation", labels: [])
        XCTAssertEqual(ScreenshotNaming.groundedTitle("IndiGo 6E 2134", facts: flight), "indigo 6e 2134")
    }

    func testWordsInOtherScriptsAreGroundedToo() {
        let hindi = ScreenshotNaming.Facts(text: "भारत की राजधानी नई दिल्ली", labels: [])
        XCTAssertEqual(ScreenshotNaming.groundedTitle("राजधानी नई दिल्ली", facts: hindi), "राजधानी नई दिल्ली")
        XCTAssertNil(ScreenshotNaming.groundedTitle("राजधानी दिल्ली", facts: hindi), "two one-word runs are not a title")
    }

    /// Codex review of 2d7b34b: loose single words can reverse roles, and a run can drop the
    /// negation right in front of it.
    func testLooseWordsNeverReverseRolesAndARunKeepsItsNegation() {
        let accounts = ScreenshotNaming.Facts(text: "Alice account\nBob paid Alice\nBob account", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Alice paid Bob", facts: accounts))
        let late = ScreenshotNaming.Facts(text: "Payment not received today", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("received today", facts: late), "the not in front of the run")
        let after = ScreenshotNaming.Facts(text: "भुगतान मिला नहीं", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("भुगतान मिला", facts: after), "the negation right after the run")
        let build = ScreenshotNaming.Facts(text: "summon — main\nSwift build log", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("summon swift build", facts: build), "two lines")
        XCTAssertEqual(ScreenshotNaming.groundedTitle("swift build log", facts: build), "swift build log")
    }

    /// Codex review of 0dfb4cb: a nearby negation, a contraction, a trailing lone word and a
    /// misplaced "screenshot" each misstated the screenshot.
    func testNegationsNearARunContractionsAndLoneWordsAreCaught() {
        let yet = ScreenshotNaming.Facts(text: "Payment not yet received today", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("received today", facts: yet), "a not two words before")
        let wrapped = ScreenshotNaming.Facts(text: "Payment has not\nbeen received today", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("been received today", facts: wrapped), "a not at the end of the line before")
        let hasnt = ScreenshotNaming.Facts(text: "Payment hasn\u{2019}t been received today", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Payment received today", facts: hasnt))
        XCTAssertNil(ScreenshotNaming.groundedTitle("been received today", facts: hasnt))
        let plain = ScreenshotNaming.Facts(text: "Payment hasnt been received today", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("been received today", facts: plain), "OCR without the apostrophe")
        let paid = ScreenshotNaming.Facts(text: "Alice paid invoice 123.\nBob paid Alice.", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Alice paid Bob", facts: paid), "a later lone word swaps roles")
        let not = ScreenshotNaming.Facts(text: "not", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("not screenshot", facts: not))
        let chat = ScreenshotNaming.Facts(text: "WhatsApp\nChats Calls Updates", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("screenshot WhatsApp", facts: chat), "an added screenshot only ends the title")
        let shownWord = ScreenshotNaming.Facts(text: "summon\nScreenshots folder", labels: [])
        XCTAssertEqual(ScreenshotNaming.groundedTitle("Summon screenshot", facts: shownWord), "summon screenshot",
                       "a trailing screenshot is free even when the text shows the word")
    }

    /// Codex reviews of 0e6a9a8 and 033acdf: a far negation on the run's line, words joined
    /// from two places, the plural "screenshots", other forms of fail, and "≠".
    func testAFarNegationMidSentenceJoinsAndPluralsAreCaught() {
        let far = ScreenshotNaming.Facts(text: "Order has not in fact been delivered today", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("delivered today", facts: far))
        let both = ScreenshotNaming.Facts(text: "Alice paid Bob\nBob paid Alice", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Alice paid Alice", facts: both))
        XCTAssertEqual(ScreenshotNaming.groundedTitle("Bob paid Alice", facts: both), "bob paid alice")
        let bank = ScreenshotNaming.Facts(text: "Bank", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Bank screenshots", facts: bank))
        XCTAssertEqual(ScreenshotNaming.groundedTitle("Bank screenshot", facts: bank), "bank screenshot")
        let heading = ScreenshotNaming.Facts(text: "Zomato\nOrder #4521\nPaneer tikka", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Zomato paneer tikka", facts: heading), "a heading and a line are two runs")
        let separate = ScreenshotNaming.Facts(text: "Alice\npaid Bob\nBob\npaid Alice", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Alice paid Alice", facts: separate))
        // Codex review of 033acdf: other forms of fail, and symbols that say not.
        let fail = ScreenshotNaming.Facts(text: "Order will fail to arrive today", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("arrive today", facts: fail))
        let unequal = ScreenshotNaming.Facts(text: "Balance ≠ zero\nCheck != done", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Balance zero", facts: unequal))
        XCTAssertNil(ScreenshotNaming.groundedTitle("check done", facts: unequal))
        XCTAssertNil(ScreenshotNaming.groundedTitle("balance not zero", facts: unequal), "a symbol is not the word not")
        let jsx = ScreenshotNaming.Facts(text: "<div>Payment <>received</></div>", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Payment not received", facts: jsx), "Codex review of db26f15")
        for symbol in ["!=", "≠", "<>"] {
            let same = ScreenshotNaming.Facts(text: "Balance \(symbol) zero", labels: [])
            XCTAssertNil(ScreenshotNaming.groundedTitle("Balance \(symbol) zero", facts: same), "Codex review of b53ff80: \(symbol)")
        }
        // Codex review of 053dc5b.
        let saved = ScreenshotNaming.Facts(text: "No\nScreenshot saved", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("saved screenshot", facts: saved), "the No across the line break")
        let neither = ScreenshotNaming.Facts(text: "Neither Alice nor Bob paid", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Bob paid", facts: neither))
        let nowhere = ScreenshotNaming.Facts(text: "Nowhere was payment received", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("payment received", facts: nowhere), "Codex review of a3bdaf9")
        let flag = ScreenshotNaming.Facts(text: "Success: false", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Success screenshot", facts: flag), "Codex review of 3164d3a")
        let angle = ScreenshotNaming.Facts(text: "Balance <> zero", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("balance zero", facts: angle))
    }

    /// Codex review of 2d7b34b: long text of one repeated word stays fast.
    func testLongRepetitiveTextStaysFast() {
        let text = Array(repeating: "a b", count: 1_500).joined(separator: " ")
        let facts = ScreenshotNaming.Facts(text: text, labels: [])
        let start = Date()
        XCTAssertNil(ScreenshotNaming.groundedTitle("a b a z b a", facts: facts))
        XCTAssertNil(ScreenshotNaming.groundedTitle("a a b b", facts: facts))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testScreenshotIsAFreeWordButNeverTheWholeTitle() {
        let chat = ScreenshotNaming.Facts(text: "WhatsApp\nChats Calls Updates", labels: [])
        XCTAssertEqual(ScreenshotNaming.groundedTitle("WhatsApp screenshot", facts: chat), "whatsapp screenshot")
        XCTAssertNil(ScreenshotNaming.groundedTitle("Screenshot of WhatsApp", facts: chat), "of is not in the text")
        XCTAssertNil(ScreenshotNaming.groundedTitle("screenshot screenshots", facts: chat), "nothing from the text")
        XCTAssertNil(ScreenshotNaming.groundedTitle("WhatsApp screenshot window", facts: chat), "window is not in the text")
        let shown = ScreenshotNaming.Facts(text: "Screenshot not received today", labels: [])
        XCTAssertNil(ScreenshotNaming.groundedTitle("Screenshot received today", facts: shown),
                     "a screenshot the text shows is grounded, so the not between counts")
    }

    func testADocumentIsNamedByItsWholeHeadingWhenTheModelAgrees() {
        let gift = ScreenshotNaming.Facts(
            text: "Gift Letter\nI, John Doe, am giving my daughter Jane Doe 25,000\nThis is a gift and does not need to be repaid",
            labels: [])
        XCTAssertEqual(ScreenshotNaming.plan(proposal: "John Doe Gift Letter", facts: gift).title, "gift letter",
                       "the heading wins over a name joined from two lines")
        let w2 = ScreenshotNaming.Facts(text: "Form W-2 Wage and Tax Statement 2025\nEmployer: Acme Corp", labels: [])
        XCTAssertEqual(ScreenshotNaming.plan(proposal: "Acme Corp W-2", facts: w2).title,
                       "form w-2 wage and tax statement 2025", "a form number agrees, punctuation kept")
        let loan = ScreenshotNaming.Facts(text: "Uniform Residential Loan Application (Form 1003)\nBorrower: Jane Doe", labels: [])
        XCTAssertEqual(ScreenshotNaming.plan(proposal: "Jane Doe loan application", facts: loan).title,
                       "uniform residential loan application (form 1003)")
        let invoice = ScreenshotNaming.Facts(text: "ACME TRADERS\nTAX INVOICE\nInvoice No. 0412", labels: [])
        XCTAssertEqual(ScreenshotNaming.plan(proposal: "Tax invoice", facts: invoice).title, "tax invoice",
                       "the heading may sit below a letterhead")
    }

    func testAHeadingNeedsTheModelATypeWordTheTopAndNoNegation() {
        let gift = ScreenshotNaming.Facts(text: "Gift Letter\nSigned 3 Nov", labels: [])
        XCTAssertNil(ScreenshotNaming.documentHeading("Holiday photo", facts: gift), "the model must agree")
        XCTAssertNil(ScreenshotNaming.documentHeading("a of the", facts: gift), "small words never agree")
        let portal = ScreenshotNaming.Facts(text: "Portal\nDownload the invoice below\nAccount overview", labels: [])
        XCTAssertNil(ScreenshotNaming.documentHeading("download status", facts: portal),
                     "agreement on a word that is not the document's kind")
        let wide = ScreenshotNaming.Facts(text: "Invoice " + String(repeating: "界", count: 52), labels: [])
        XCTAssertNil(ScreenshotNaming.documentHeading("invoice", facts: wide), "over 150 bytes")
        let cjk = (0..<6).map { String(repeating: $0 % 2 == 0 ? "界" : "国", count: 9) }.joined(separator: " ")
        XCTAssertNil(ScreenshotNaming.groundedTitle(cjk, facts: .init(text: cjk, labels: [])),
                     "59 characters but 167 bytes")
        let control = ScreenshotNaming.Facts(text: "Tax\u{0000}\u{200B} Invoice", labels: [])
        XCTAssertEqual(ScreenshotNaming.documentHeading("tax invoice", facts: control), "tax invoice",
                       "control and format characters are dropped")
        let tabbed = ScreenshotNaming.Facts(text: "Tax\tInvoice", labels: [])
        XCTAssertEqual(ScreenshotNaming.documentHeading("tax invoice", facts: tabbed), "tax invoice", "a tab keeps words apart")
        XCTAssertNil(ScreenshotNaming.documentHeading(nil, facts: gift))
        let chat = ScreenshotNaming.Facts(text: "WhatsApp\nChats Calls Updates", labels: [])
        XCTAssertNil(ScreenshotNaming.documentHeading("WhatsApp chats", facts: chat), "no document word")
        let deep = ScreenshotNaming.Facts(text: "Inbox\nToday\nMeeting at 4\nQuarterly report attached", labels: [])
        XCTAssertNil(ScreenshotNaming.documentHeading("Quarterly report", facts: deep), "below the top three lines is body text")
        let denied = ScreenshotNaming.Facts(text: "Not a valid invoice\nTotal 450", labels: [])
        XCTAssertNil(ScreenshotNaming.documentHeading("valid invoice", facts: denied), "a negation on the line")
        let broken = ScreenshotNaming.Facts(text: "This is not\nTax Invoice\nTotal 450", labels: [])
        XCTAssertNil(ScreenshotNaming.documentHeading("Tax invoice", facts: broken), "a negation just across the break")
        let after = ScreenshotNaming.Facts(text: "Tax Invoice\nnot issued\nTotal 450", labels: [])
        XCTAssertNil(ScreenshotNaming.documentHeading("Tax invoice", facts: after), "a negation just after the break")
        let long = ScreenshotNaming.Facts(
            text: "Statement of account for the period from one November to thirty November", labels: [])
        XCTAssertNil(ScreenshotNaming.documentHeading("statement of account", facts: long), "over ten words")
        XCTAssertEqual(ScreenshotNaming.plan(proposal: "WhatsApp screenshot", facts: chat).title, "whatsapp screenshot",
                       "with no heading the grounded title stands")
    }

    func testTheCaptureTimeStaysInTheName() {
        XCTAssertEqual(ScreenshotNaming.stamp(originalName: "Screenshot 2026-11-29 at 18.40.12.png", created: Date()),
                       "2026-11-29 at 18.40.12")
        XCTAssertEqual(ScreenshotNaming.stamp(originalName: "Screenshot 2026-11-29 at 6.40.12 PM.png", created: Date()),
                       "2026-11-29 at 6.40.12 PM")
        let made = ScreenshotNaming.stamp(originalName: "Bildschirmfoto.png", created: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(made.range(of: #"^\d{4}-\d{2}-\d{2} at \d{2}\.\d{2}\.\d{2}$"#, options: .regularExpression) != nil, made)
    }

    func testTheFileNameHoldsNoPathCharacters() {
        XCTAssertEqual(ScreenshotNaming.fileName(title: "a/b: c", stamp: "2026-11-29 at 18.40.12", pathExtension: "png"),
                       "a-b. c 2026-11-29 at 18.40.12.png")
    }

    /// Codex review of badc748: a file is followed by identity, not path.
    func testAFileKeepsItsIdentityAcrossARenameAndAnotherFileDoesNot() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("summon-identity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("a.png")
        try Data("a".utf8).write(to: first)
        let identity = try XCTUnwrap(ScreenshotNaming.FileIdentity.of(first))
        let renamed = folder.appendingPathComponent("b.png")
        try FileManager.default.moveItem(at: first, to: renamed)
        XCTAssertEqual(ScreenshotNaming.FileIdentity.of(renamed), identity)
        try Data("other".utf8).write(to: first)
        XCTAssertNotEqual(ScreenshotNaming.FileIdentity.of(first), identity, "a new file at the old path is another file")
        XCTAssertNil(ScreenshotNaming.FileIdentity.of(folder), "a folder is not a screenshot")
    }

    /// Codex review of badc748: the rename log keeps 30 days and at most 300 entries.
    func testTheRenameLogStaysSmall() throws {
        let identity = ScreenshotNaming.FileIdentity(device: 1, inode: 2)
        let now = Date()
        func entry(_ age: TimeInterval) -> ScreenshotNaming.Rename {
            .init(from: "/a", to: "/b", tags: [], identity: identity, at: now.addingTimeInterval(-age))
        }
        var log = Data()
        log = ScreenshotNaming.trimmedLog(log, adding: entry(40 * 24 * 3600), now: now.addingTimeInterval(-40 * 24 * 3600))
        for _ in 0..<310 { log = ScreenshotNaming.trimmedLog(log, adding: entry(60), now: now) }
        let lines = log.split(separator: 0x0A)
        XCTAssertEqual(lines.count, 300)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let oldest = try decoder.decode(ScreenshotNaming.Rename.self, from: Data(try XCTUnwrap(lines.first)))
        XCTAssertGreaterThan(oldest.at, now.addingTimeInterval(-24 * 3600), "the 40-day-old entry is gone")
    }
}
