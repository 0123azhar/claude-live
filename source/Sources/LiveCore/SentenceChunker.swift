import Foundation

/// Splits streamed text into sentences, so speech can start before the whole reply has arrived. A tag in brackets is never split.
public struct SentenceChunker {
    private var buffer = ""
    /// Shorter pieces ("Dr.", "Hi!") are joined to what follows.
    private let minimum = 12

    public init() {}

    public mutating func add(_ text: String) -> [String] {
        buffer += text
        var out: [String] = []
        while let cut = nextCut() {
            out.append(buffer[..<cut].trimmingCharacters(in: .whitespacesAndNewlines))
            buffer = String(buffer[cut...])
        }
        return out
    }

    public mutating func flush() -> String? {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return rest.isEmpty ? nil : rest
    }

    private func nextCut() -> String.Index? {
        var i = buffer.startIndex, depth = 0
        while i < buffer.endIndex {
            let next = buffer.index(after: i)
            if buffer[i] == "[" { depth += 1 } else if buffer[i] == "]" { depth = max(0, depth - 1) }
            if depth == 0, next < buffer.endIndex, ".!?\n".contains(buffer[i]), buffer[i] == "\n" || buffer[next].isWhitespace,
               buffer[..<next].trimmingCharacters(in: .whitespacesAndNewlines).count >= minimum {
                return next
            }
            i = next
        }
        return nil
    }
}
