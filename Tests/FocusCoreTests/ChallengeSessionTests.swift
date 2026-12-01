import XCTest
@testable import FocusCore

/// A repeatable source of "randomness" (splitmix64), so tests know which
/// paragraph and code a session picked.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

final class ChallengeSessionTests: XCTestCase {
    private let full: [Challenge.Stage] = [.reflect, .purpose, .acknowledge]
    private let purposeText = "reply to Sam about the invoice"

    private func session(_ stages: [Challenge.Stage], seed: UInt64 = 1) -> ChallengeSession {
        var generator = SeededGenerator(seed: seed)
        return ChallengeSession(stages: stages, using: &generator)!
    }

    /// What a user who does the step properly would have in the typing box.
    private func honestInput(_ session: ChallengeSession) -> String {
        session.current.target ?? purposeText
    }

    // ---- the steps as shown ---------------------------------------------------------

    func testAChallengeNeedsAtLeastOneStep() {
        XCTAssertNil(ChallengeSession(stages: []))
    }

    func testReflectStepAsksForOneOfTheParagraphsWithoutPaste() {
        let step = session([.reflect]).current
        XCTAssertEqual(step.stage, .reflect)
        XCTAssertTrue(Reflections.paragraphs.contains(step.target ?? ""))
        XCTAssertFalse(step.allowsPaste)
        XCTAssertEqual(step.prompt, "Type this reflection exactly to continue:")
    }

    func testPurposeStepIsFreeTextAndAllowsPaste() {
        let step = session([.purpose, .acknowledge]).current
        XCTAssertEqual(step.stage, .purpose)
        XCTAssertNil(step.target)
        XCTAssertTrue(step.allowsPaste)
        XCTAssertTrue(step.prompt.contains("at least 20 characters"))
    }

    func testAcknowledgementIsAKnownSentencePlusAFiveCharacterCode() throws {
        var session = session([.purpose, .acknowledge])
        session.typed = purposeText
        XCTAssertEqual(session.advance(), .next)
        let step = session.current
        XCTAssertEqual(step.stage, .acknowledge)
        XCTAssertFalse(step.allowsPaste)
        let parts = try XCTUnwrap(step.target).components(separatedBy: " Code: ")
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(Challenge.acknowledgements.contains(parts[0]), parts[0])
        XCTAssertEqual(parts[1].count, 5)
        XCTAssertTrue(parts[1].allSatisfy { "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".contains($0) }, parts[1])
    }

    func testTheSameRandomnessGivesTheSameTextsAndDifferentRandomnessDifferentCodes() {
        func targets(seed: UInt64) -> [String] {
            var session = session(full, seed: seed)
            var seen: [String] = []
            while !session.isPassed {
                seen.append(session.current.target ?? "")
                session.typed = honestInput(session)
                _ = session.advance()
            }
            return seen
        }
        XCTAssertEqual(targets(seed: 7), targets(seed: 7))
        let codes = Set((1...20).map { targets(seed: $0)[2].suffix(5) })
        XCTAssertGreaterThan(codes.count, 15, "the code must change from one unblock to the next")
    }

    func testThePurposeIsCarriedIntoTheAcknowledgementTrimmed() {
        var session = session([.purpose, .acknowledge])
        session.typed = "  \(purposeText)\n"
        XCTAssertEqual(session.advance(), .next)
        XCTAssertTrue(session.current.prompt.hasPrefix("You said you want to:\n    \(purposeText)\n"),
                      session.current.prompt)
    }

    // ---- nothing is passed without doing every step ------------------------------------

    func testAnHonestRunPassesOnlyAfterTheLastStep() {
        var session = session(full)
        for expected in [ChallengeSession.Advance.next, .next, .passed] {
            XCTAssertFalse(session.isPassed)
            XCTAssertFalse(session.canContinue)
            session.typed = honestInput(session)
            XCTAssertTrue(session.canContinue)
            XCTAssertEqual(session.advance(), expected)
            XCTAssertEqual(session.typed, "", "the box is cleared for the next step")
        }
        XCTAssertTrue(session.isPassed)
    }

    func testAdvanceIsRefusedUntilTheStepIsDone() {
        var session = session(full)
        let paragraph = session.current.target!
        for attempt in ["", String(paragraph.dropLast()), paragraph + " ", paragraph.lowercased()] {
            session.typed = attempt
            XCTAssertFalse(session.canContinue, attempt)
            XCTAssertEqual(session.advance(), .refused, attempt)
            XCTAssertEqual(session.current.stage, .reflect)
            XCTAssertEqual(session.typed, attempt, "a refused advance changes nothing")
        }
        session.typed = paragraph
        XCTAssertEqual(session.advance(), .next)

        session.typed = "too short"
        XCTAssertEqual(session.advance(), .refused)
        XCTAssertEqual(session.current.stage, .purpose)
    }

    func testNoStepCanBeSkippedHoweverOftenAdvanceIsCalled() {
        // For every step in every stage list the app uses: do all the other
        // steps properly, leave this one undone, and hammer advance().
        let lists: [[Challenge.Stage]] = [full, [.purpose, .acknowledge], [.reflect]]
        for stages in lists {
            for skipped in stages.indices {
                var session = session(stages)
                for _ in 0..<(stages.count * 3) {
                    let index = stages.firstIndex(of: session.current.stage)!
                    session.typed = index == skipped ? "" : honestInput(session)
                    _ = session.advance()
                }
                XCTAssertFalse(session.isPassed, "\(stages) passed without step \(skipped)")
                XCTAssertEqual(session.current.stage, stages[skipped])
            }
        }
    }

    func testTextTypedForOneStepDoesNotCountForTheNext() {
        var session = session([.reflect, .acknowledge])
        session.typed = honestInput(session)
        XCTAssertEqual(session.advance(), .next)
        XCTAssertEqual(session.advance(), .refused)
        XCTAssertFalse(session.isPassed)
    }

    // ---- typing ---------------------------------------------------------------------------

    func testTypedStepsAcceptOnlyTheCorrectNextCharacter() {
        var session = session([.reflect])
        let paragraph = session.current.target!
        let first = String(paragraph.prefix(1))
        XCTAssertTrue(session.allowsEdit(range: NSRange(location: 0, length: 0), replacement: first))
        XCTAssertFalse(session.allowsEdit(range: NSRange(location: 0, length: 0), replacement: "~"))
        XCTAssertFalse(session.allowsEdit(range: NSRange(location: 0, length: 0), replacement: paragraph),
                       "a paste of the whole text")
        session.typed = first
        XCTAssertTrue(session.allowsEdit(range: NSRange(location: 0, length: 1), replacement: ""))
    }

    func testThePurposeStepAcceptsAnyEdit() {
        let session = session([.purpose, .acknowledge])
        XCTAssertTrue(session.allowsEdit(range: NSRange(location: 0, length: 0), replacement: "pasted text"))
    }
}
