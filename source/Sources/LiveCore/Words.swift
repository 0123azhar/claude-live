import Foundation

/// A piece of transcript, with its position in seconds since the microphone started.
public struct Word: Equatable, Sendable {
    public var text: String
    public var start: Double, end: Double
    public init(_ text: String, start: Double, end: Double? = nil) { self.text = text; self.start = start; self.end = end ?? start }
}

public func normalizedWords(_ s: String) -> [String] {
    s.lowercased().replacingOccurrences(of: "’", with: "'")
        .split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
}

/// Tells whether something said in the room is meant for Claude, by its name.
public enum NameGate {
    static let names: Set<String> = ["claude", "claude's", "claud"]
    /// Ordinary words that the name can be misheard as, so they count only after a greeting.
    static let soundAlikes: Set<String> = ["cloud", "clod", "clawed"]
    static let greetings: Set<String> = ["hey", "hi", "hello", "ok", "okay", "thanks", "goodbye", "bye"]

    static func isName(_ i: Int, in words: [String]) -> Bool {
        names.contains(words[i]) || i > 0 && soundAlikes.contains(words[i]) && greetings.contains(words[i - 1])
    }

    /// What was said to Claude: everything from the sentence with its name. Nil if the name wasn't said.
    /// Whatever else was going on in the room before that stays on this Mac.
    public static func addressed(_ text: String) -> String? {
        var start = text.startIndex, from = start
        while from < text.endIndex {
            let end = text[from...].firstIndex { ".!?".contains($0) }.map(text.index(after:)) ?? text.endIndex
            let words = normalizedWords(String(text[start..<end]))
            if words.indices.contains(where: { isName($0, in: words) }) { return text[start...].trimmingCharacters(in: .whitespacesAndNewlines) }
            // "3.5" isn't the end of a sentence.
            if end == text.endIndex || text[end].isWhitespace { start = end }
            from = end
        }
        return nil
    }
}

/// The microphone also hears Claude's voice. This tells that echo apart from the person talking over it.
public enum EchoFilter {
    static let stopWords: Set<String> = ["stop", "wait", "claude", "quiet", "pause", "enough", "slower", "faster"]

    /// The first word of the person talking over Claude, or nil if everything heard is just Claude's own voice.
    /// `onlyStopWords`: in a room with other voices, only a word like "stop" or Claude's name interrupts.
    public static func interruption(in heard: [Word], speaking: String, onlyStopWords: Bool = false) -> Int? {
        let spoken = Set(normalizedWords(speaking))
        let all = heard.enumerated().flatMap { i, w in normalizedWords(w.text).map { ($0, i) } }
        let novel = all.filter { word, _ in !spoken.contains { similar($0, word) } }
        if let stop = novel.first(where: { stopWords.contains($0.0) }) { return stop.1 }
        if onlyStopWords { return nil }
        // Look at the latest words only: a long stretch of echo must not hide a real interruption.
        let recent = all.suffix(6)
        let recentNovel = recent.filter { word, _ in !spoken.contains { similar($0, word) } }
        return recentNovel.count >= 3 && recentNovel.count * 2 > recent.count ? recentNovel.first?.1 : nil
    }

    /// Whether anything heard can't be Claude's own voice.
    public static func hasOtherWords(_ heard: [Word], than speaking: String) -> Bool {
        let spoken = Set(normalizedWords(speaking))
        return heard.flatMap { normalizedWords($0.text) }.contains { word in !spoken.contains { similar($0, word) } }
    }

    /// Allows for small recognition mistakes in the echo.
    static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shortest = min(a.count, b.count)
        guard shortest >= 4, abs(a.count - b.count) <= 2 else { return false }
        return distance(Array(a), Array(b)) <= (shortest >= 7 ? 2 : 1)
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previous = row[0]
            row[0] = i
            for j in 1...b.count {
                let current = row[j]
                row[j] = a[i - 1] == b[j - 1] ? previous : min(previous, row[j], row[j - 1]) + 1
                previous = current
            }
        }
        return row[b.count]
    }
}

/// Short commands the app handles itself, without asking Claude, so they cost nothing.
public enum VoiceCommand: Equatable {
    case hush, endCall, again, slower, faster

    public static func parse(_ text: String, interrupting: Bool) -> VoiceCommand? {
        let all = normalizedWords(text)
        let words = all.indices.filter { !NameGate.isName($0, in: all) && !["please", "ok", "okay", "now"].contains(all[$0]) }.map { all[$0] }
        // "Uh, hang up, you hang up" still means hang up.
        let core = words.filter { !["uh", "um", "just", "can", "could", "you"].contains($0) }.joined(separator: " ")
        if !core.isEmpty, core.replacingOccurrences(of: "hang up", with: "").allSatisfy({ $0 == " " }) { return .endCall }
        // "Thanks, bye. Goodbye!" is a goodbye too.
        let farewell = Set(words).subtracting(["thanks", "thank", "you", "so", "much", "alright", "then", "well"])
        if !farewell.isEmpty, farewell.isSubset(of: ["goodbye", "bye"]) { return .endCall }
        switch core {
        case "repeat", "repeat that", "say that again", "say it again", "again", "come again", "what did say", "what was that", "pardon": return .again
        case "slower", "slow down", "speak slower", "talk slower", "speak more slowly", "a bit slower", "little slower", "a little slower", "too fast": return .slower
        case "faster", "speed up", "speak faster", "talk faster", "a bit faster", "little faster", "a little faster", "too slow": return .faster
        default: break
        }
        switch words.joined(separator: " ") {
        case "stop": return interrupting ? .hush : .endCall
        case "wait", "quiet", "be quiet", "pause", "hold on", "stop talking", "enough", "that's enough": return .hush
        case "stop listening", "stop watching", "stop watching me", "end call", "end the call", "hang up", "goodbye", "bye", "bye bye": return .endCall
        default: return nil
        }
    }
}
