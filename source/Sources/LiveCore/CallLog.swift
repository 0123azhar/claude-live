import Foundation

/// What was said in a call. It is kept in memory only, until the next call starts.
public struct CallLog: Equatable {
    public enum Speaker: String { case you = "You", claude = "Claude" }
    private struct Line: Equatable { let speaker: Speaker; var text: String }
    private var lines: [Line] = []

    public init() {}
    public var isEmpty: Bool { lines.isEmpty }

    public mutating func add(_ speaker: Speaker, _ text: String) {
        if speaker == .claude, lines.last?.speaker == .claude { lines[lines.count - 1].text += " " + text } else { lines.append(Line(speaker: speaker, text: text)) }
    }

    /// They paused and then carried on: the same words come again with the rest.
    public mutating func takeBackQuestion() {
        if lines.last?.speaker == .you { lines.removeLast() }
    }

    /// The call as text. A longer one than `limit` characters keeps its end.
    public func text(limit: Int = .max) -> String {
        var kept: [String] = [], count = 0
        for line in lines.reversed() {
            let row = "\(line.speaker.rawValue): \(line.text)"
            count += row.count + 1
            guard count <= limit || kept.isEmpty else { return "(The start is left out.)\n" + kept.reversed().joined(separator: "\n") }
            kept.append(row)
        }
        return kept.reversed().joined(separator: "\n")
    }
}
