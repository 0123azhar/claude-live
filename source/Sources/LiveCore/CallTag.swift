import Foundation

/// What Claude can have the app do, by writing a tag in its reply. Tags are never spoken or shown.
/// There is deliberately none to turn the camera on: only the person may.
public enum CallTag: Equatable {
    case cameraOff
    /// Send a sharp new picture.
    case look
    /// Put text on the person's screen.
    case show(String)
    case timer(seconds: Int, name: String)
    case timersOff
    /// Hand a job to the Claude Code session that the call belongs to.
    case task(String)

    /// What to say when a reply is nothing but this tag, so that they aren't left in silence.
    public var confirmation: String? {
        switch self {
        case .cameraOff: "Your camera is off."
        case .look: nil // the answer follows
        case .show: "It's on your screen."
        case .timer(_, let name): name.isEmpty ? "Your timer is running." : "Your \(name) timer is running."
        case .timersOff: "Your timers are off."
        case .task: "I'm on it."
        }
    }

    /// From what stands between the brackets, or nil if that isn't a tag.
    init?(_ inside: String) {
        let parts = inside.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let value = parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
        switch (parts[0].trimmingCharacters(in: .whitespaces).lowercased(), value.isEmpty) {
        case ("camera off", true): self = .cameraOff
        case ("look", true): self = .look
        case ("show", false): self = .show(value)
        case ("task", false): self = .task(value)
        case ("timer", false):
            if value.lowercased() == "off" { self = .timersOff; return }
            var rest = Substring(value), seconds = 0
            let part = #/(\d{1,5})\s*(h|hr|hours?|m|mins?|minutes?|s|secs?|seconds?)\b[\s,]*/#.ignoresCase()
            while let m = rest.prefixMatch(of: part), let n = Int(m.1) {
                seconds += n * (m.2.lowercased().hasPrefix("h") ? 3600 : m.2.lowercased().hasPrefix("m") ? 60 : 1)
                rest = rest[m.range.upperBound...]
            }
            guard (1...86400).contains(seconds) else { return nil }
            self = .timer(seconds: seconds, name: rest.trimmingCharacters(in: .whitespacesAndNewlines))
        default: return nil
        }
    }
}

/// Takes the tags out of a sentence. Brackets that aren't a tag stay in the text.
public func takeTags(_ sentence: String) -> (text: String, tags: [CallTag]) {
    var text = "", tags: [CallTag] = [], rest = Substring(sentence)
    while let open = rest.firstIndex(of: "[") {
        let inside = rest.index(after: open)
        // A reply that was cut short leaves its last tag open.
        let close = closingBracket(in: rest[inside...]) ?? rest.endIndex
        if let tag = CallTag(String(rest[inside..<close])) {
            tags.append(tag)
            text += rest[..<open] + " "
            rest = close == rest.endIndex ? "" : rest[rest.index(after: close)...]
        } else {
            text += rest[..<inside]
            rest = rest[inside...]
        }
    }
    guard !tags.isEmpty else { return (sentence, []) }
    return ((text + rest).split(whereSeparator: \.isWhitespace).joined(separator: " "), tags)
}

private func closingBracket(in text: Substring) -> String.Index? {
    var depth = 0
    return text.indices.first { i in
        if text[i] == "[" { depth += 1 }
        if text[i] == "]" { depth -= 1 }
        return depth < 0
    }
}
