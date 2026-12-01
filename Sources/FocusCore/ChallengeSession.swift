import Foundation

/// One run of the typing challenge, from the first step to "passed". The
/// window in the app only shows `current` and forwards what the user does;
/// every rule about getting through is here, so it can be tested.
public struct ChallengeSession {
    /// What the window shows for one step.
    public struct Step: Equatable {
        public let stage: Challenge.Stage
        public let prompt: String
        /// The exact text to type; nil for the free-text purpose step.
        public let target: String?
        public let allowsPaste: Bool
    }

    public enum Advance: Equatable {
        case refused  // the current step is not done; nothing changed
        case next     // moved on to the next step
        case passed   // that was the last step
    }

    private let stages: [Challenge.Stage]
    private let reflection: String
    private let acknowledgement: String
    private var index = 0
    private var purpose = ""

    /// What is in the typing box right now. The window sets it after every edit.
    public var typed = ""
    public private(set) var isPassed = false

    /// Nil when there are no steps: an empty challenge must never count as passed.
    /// The paragraph and the one-off acknowledgement line are picked here, so
    /// they differ for every unblock.
    public init?<Generator: RandomNumberGenerator>(stages: [Challenge.Stage], using generator: inout Generator) {
        guard !stages.isEmpty else { return nil }
        self.stages = stages
        reflection = Reflections.paragraphs.randomElement(using: &generator) ?? ""
        // A random sentence plus a random code, so it cannot be typed from memory.
        let sentence = Challenge.acknowledgements.randomElement(using: &generator) ?? ""
        let code = String((0..<5).compactMap { _ in Challenge.codeAlphabet.randomElement(using: &generator) })
        acknowledgement = "\(sentence) Code: \(code)"
    }

    public init?(stages: [Challenge.Stage]) {
        var generator = SystemRandomNumberGenerator()
        self.init(stages: stages, using: &generator)
    }

    public var current: Step {
        switch stages[index] {
        case .reflect:
            return Step(stage: .reflect, prompt: "Type this reflection exactly to continue:",
                        target: reflection, allowsPaste: false)
        case .purpose:
            return Step(stage: .purpose,
                        prompt: "Before you continue, state your purpose.\n"
                            + "What exactly will you do? (at least \(Challenge.minimumPurposeLength) characters)",
                        target: nil, allowsPaste: true)
        case .acknowledge:
            return Step(stage: .acknowledge,
                        prompt: "You said you want to:\n    \(purpose)\n\n"
                            + "Is that worth revisiting social media right now?\n"
                            + "Type the line below exactly to continue:",
                        target: acknowledgement, allowsPaste: false)
        }
    }

    /// Whether an edit to the typing box may go in. In the typed steps only
    /// the correct next character (or deleting from the end) is accepted; the
    /// purpose step is free text. `range` is in UTF-16 units, as AppKit reports it.
    public func allowsEdit(range: NSRange, replacement: String) -> Bool {
        guard let target = current.target else { return true }
        return Challenge.allowsEdit(typed: typed, range: range, replacement: replacement, target: target)
    }

    /// Whether the current step is done.
    public var canContinue: Bool {
        guard !isPassed else { return false }
        if let target = current.target { return typed == target }
        return Challenge.isPurposeLongEnough(typed)
    }

    /// Move to the next step. Refuses, changing nothing, unless the current
    /// step is done, so "passed" can only be reached through every step.
    public mutating func advance() -> Advance {
        if isPassed { return .passed }
        guard canContinue else { return .refused }
        if stages[index] == .purpose {
            purpose = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        typed = ""
        if index == stages.count - 1 {
            isPassed = true
            return .passed
        }
        index += 1
        return .next
    }
}
