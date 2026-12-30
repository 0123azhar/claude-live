import Foundation

/// Decides when the person has finished speaking.
public struct TurnDetector {
    public private(set) var text = ""
    /// Whether the transcript of what was said is final.
    private var isSettled = false
    private var lastChange = 0.0, lastLoud = 0.0, spokenUntil = 0.0
    private var floor: Float = 0.01

    /// Extra seconds to wait before a turn ends, for a call in which sending half a question is expensive.
    private let patience: Double

    public init(patience: Double = 0) { self.patience = patience }

    /// Nothing has been said since the last turn.
    public var isIdle: Bool { normalizedWords(text).isEmpty }

    public mutating func reset() { text = ""; lastLoud = 0 }

    /// `spokenUntil`: when the last word ended, which is about a second before a final transcript arrives.
    public mutating func update(text new: String, spokenUntil end: Double? = nil, isSettled settled: Bool = true, at now: Double) {
        isSettled = settled
        guard new != text || settled else { return }
        spokenUntil = end ?? now
        guard new != text else { return }
        text = new
        lastChange = now
    }

    /// Feeds the microphone level, so a pause in the transcript while sound continues doesn't end the turn.
    public mutating func update(level: Float, at now: Double) {
        // The floor drops quickly and rises slowly, so it follows the background noise and not speech.
        floor = level < floor ? max(level, 0.0005) : min(floor * 1.005, 0.05)
        if level > floor * 4 { lastLoud = now }
    }

    public func finishedText(at now: Double) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedWords(t).isEmpty else { return nil }
        let quiet = now - max(spokenUntil, lastLoud), unchanged = now - lastChange
        // Noise in the room, or a transcript that never becomes final, must not keep them waiting forever.
        return isSettled && quiet >= Self.pause(after: t) + patience || unchanged >= (isSettled ? 2.5 : 3.5) + patience ? t : nil
    }

    /// Waits longer after words that usually mean more is coming.
    static func pause(after text: String) -> Double {
        let unfinished: Set<String> = ["and", "but", "so", "or", "because", "um", "uh", "the", "a", "to", "with", "if", "like", "my", "is"]
        return text.hasSuffix(",") || unfinished.contains(normalizedWords(text).last ?? "") ? 2 : 1.2
    }
}
