import Foundation

/// How a message should let Claude see. A picture costs tokens when it is sent and again in every later turn,
/// so most messages go without one, and the app decides that on this Mac.
public enum Look: Equatable {
    case none
    /// A small picture: who and what is there.
    case glance
    /// There may be something to read or inspect.
    case closely

    static let seeing: Set<String> = ["see", "look", "looks", "looking", "watch", "showing", "this", "these", "holding", "hold", "wearing", "wear",
                                      "colour", "color", "camera", "picture", "face", "hair", "outfit", "hand", "hands", "finger", "fingers",
                                      "behind", "background", "guess", "notice", "pointing"]
    static let reading: Set<String> = ["read", "label", "written", "writing", "handwriting", "text", "barcode", "qr", "scan", "serial", "ingredients", "expiry",
                                       "expire", "expires", "receipt", "document", "page", "sign", "translate", "closer", "closely", "zoom", "sharper", "details"]

    /// Words that point at something in the call's own window. They rarely mean something in front of the camera.
    static let pointing: Set<String> = ["cursor", "pointer", "mouse", "arrow", "here", "there", "that", "where", "click", "button", "icon", "highlighted", "selected"]

    /// `viewChanged`: the picture is clearly different from the last one Claude got.
    public init(for text: String, viewChanged: Bool) {
        let words = normalizedWords(text), set = Set(words)
        let asksWhatItSays = zip(words, words.dropFirst()).contains { ["this", "it", "that", "there"].contains($0) && ["say", "says"].contains($1) }
        if asksWhatItSays || !set.isDisjoint(with: Self.reading) { self = .closely }
        else if viewChanged || !set.isDisjoint(with: Self.seeing) { self = .glance }
        else { self = .none }
    }

    /// Whether the words could be about what the mouse is on.
    public static func isPointing(_ text: String) -> Bool {
        Look(for: text, viewChanged: false) != .none || !pointing.isDisjoint(with: normalizedWords(text))
    }
}
