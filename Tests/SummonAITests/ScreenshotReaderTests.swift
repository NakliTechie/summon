import AppKit
import XCTest
@testable import SummonAI
@testable import SummonCore

/// Answers with its text exactly, as a model's short title would come back (FakeModelRung
/// appends an echo of the prompt, which the grounding check rightly rejects).
/// A rung that records whether it was asked.
private final class AskedRung: ModelRung, @unchecked Sendable {
    let id: ModelRungID = .fake
    let displayName = "AskedRung"
    private(set) var asked = 0
    func availability() async -> RungAvailability { .available }
    func complete(prompt: String) async throws -> ModelCompletion {
        asked += 1
        return ModelCompletion(text: "photo of a receipt", rung: .fake, egressSummary: "")
    }
}

private struct ExactRung: ModelRung, Sendable {
    let id: ModelRungID = .fake
    let displayName = "ExactRung"
    let text: String

    func availability() async -> RungAvailability { .available }

    func complete(prompt: String) async throws -> ModelCompletion {
        ModelCompletion(text: text, rung: .fake, egressSummary: "")
    }
}

/// Apple Vision reads a screenshot on this Mac, and the planner keeps only a title the
/// screenshot's own words support (decided 2026-11-29: automatic screenshot naming).
final class ScreenshotReaderTests: XCTestCase {
    private func renderedScreenshot(_ lines: [String]) throws -> URL {
        let size = NSSize(width: 900, height: 120 + 70 * lines.count)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(
                at: NSPoint(x: 40, y: size.height - 100 - CGFloat(index) * 70),
                withAttributes: [.font: NSFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: NSColor.black]
            )
        }
        image.unlockFocus()
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("summon-shot-\(UUID().uuidString).png")
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testVisionReadsTheTextOnTheScreenshot() throws {
        let url = try renderedScreenshot(["Zomato order receipt", "Paneer tikka 450"])
        let facts = try ScreenshotReader.facts(at: url)
        XCTAssertTrue(facts.text.localizedCaseInsensitiveContains("zomato"), facts.text)
        XCTAssertTrue(facts.text.localizedCaseInsensitiveContains("paneer"), facts.text)
    }

    func testThePlannerKeepsAGroundedTitleAndDropsAMadeUpOne() async throws {
        let facts = ScreenshotNaming.Facts(
            text: "Zomato order receipt\nPaneer tikka 450", labels: [.init(identifier: "receipt", confidence: 0.8)]
        )
        let grounded = SummonAIService(ladder: AILadder(rungs: [ExactRung(text: "Zomato order receipt")]))
        let kept = await grounded.planScreenshotName(facts: facts)
        XCTAssertEqual(kept.title, "zomato order receipt")
        XCTAssertEqual(kept.tags, ["receipt"])

        let madeUp = SummonAIService(ladder: AILadder(rungs: [ExactRung(text: "Swiggy dinner bill")]))
        let dropped = await madeUp.planScreenshotName(facts: facts)
        XCTAssertNil(dropped.title, "a title with words the screenshot does not show is dropped")
        XCTAssertEqual(dropped.tags, ["receipt"], "the tags still apply")

        let empty = await grounded.planScreenshotName(facts: ScreenshotNaming.Facts(text: " ", labels: []))
        XCTAssertEqual(empty, ScreenshotNaming.Plan(title: nil, tags: []), "nothing to read: leave the file alone")
    }

    /// A screenshot with labels but no text gets its tags, and the model is not asked for a title
    /// it could only guess (live, 2026-12-08: "Mac showing battery status" for a text-free image).
    func testAScreenshotWithNoTextIsTaggedWithoutAskingTheModel() async throws {
        let rung = AskedRung()
        let service = SummonAIService(ladder: AILadder(rungs: [rung]))
        let plan = await service.planScreenshotName(facts: ScreenshotNaming.Facts(
            text: " \n", labels: [.init(identifier: "receipt", confidence: 0.8)]
        ))
        XCTAssertEqual(plan, ScreenshotNaming.Plan(title: nil, tags: ["receipt"]))
        XCTAssertEqual(rung.asked, 0)
    }

    /// Live: Vision and the real local model (Apple FM on this Mac) name drawn screenshots.
    /// Gated like the voice live tests: SUMMON_RUN_SCREENSHOT_LIVE=1.
    func testLiveNamesForDrawnScreenshots() async throws {
        guard ProcessInfo.processInfo.environment["SUMMON_RUN_SCREENSHOT_LIVE"] == "1" else {
            throw XCTSkip("set SUMMON_RUN_SCREENSHOT_LIVE=1 to name screenshots with the real model")
        }
        let service = SummonAIService()
        let screens: [[String]] = [
            ["Zomato", "Order #4521 delivered", "Paneer tikka  ₹450", "Total  ₹450"],
            ["Flight confirmation", "IndiGo 6E 2134", "BLR → DEL  12 Dec 2026", "PNR  K7Q2ZX"],
            ["func testLoginRejectsEmptyPassword() {", "  XCTAssertThrowsError(try login(\"\"))", "}"],
        ]
        for lines in screens {
            let facts = try ScreenshotReader.facts(at: try renderedScreenshot(lines))
            let raw: String
            do {
                raw = try await service.ladder.complete(prompt: ScreenshotNaming.prompt(for: facts), logContent: false).text
            } catch {
                raw = "error: \(error)"
            }
            let plan = ScreenshotNaming.plan(proposal: raw, facts: facts)
            print("screenshot-live: \(lines.first ?? "") -> model=\(raw.prefix(80)) | title=\(plan.title ?? "nil") tags=\(plan.tags)")
            if let title = plan.title {
                XCTAssertNotNil(ScreenshotNaming.groundedTitle(title, facts: facts), title)
            }
        }
    }
}
