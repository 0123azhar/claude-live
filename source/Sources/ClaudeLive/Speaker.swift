import AVFoundation

/// Reads Claude's sentences aloud, in order.
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    /// Called when everything queued has been spoken.
    var onFinished: (() -> Void)?
    private(set) var isSpeaking = false
    /// The sentence being spoken now.
    private(set) var current: String?
    var voiceIdentifier: String?
    /// Steps from the voice's normal pace.
    var pace = 0
    /// For the self-test: everything takes its time but makes no sound.
    var isMuted = false

    private let synthesizer = AVSpeechSynthesizer()
    private var queued = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Voices for the languages this Mac uses, best quality first.
    static let voices: [AVSpeechSynthesisVoice] = {
        let novelty = AVSpeechSynthesisVoice.speechVoices().filter { $0.voiceTraits.contains(.isNoveltyVoice) }.map(\.identifier)
        let here = Locale.current.identifier(.bcp47)
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") && !novelty.contains($0.identifier) && !$0.identifier.contains("eloquence")
                && !$0.identifier.hasPrefix("com.apple.speech.synthesis.voice.") } // the old robot voices, such as Fred
            .sorted { ($0.quality.rawValue, $0.language == here ? 1 : 0, $1.name) > ($1.quality.rawValue, $1.language == here ? 1 : 0, $0.name) }
    }()

    func say(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voiceIdentifier.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? Self.voices.first
        utterance.postUtteranceDelay = 0.05
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate + Float(pace) * 0.04
        if isMuted { utterance.volume = 0 }
        queued += 1
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        queued = 0
        isSpeaking = false
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [self] in if queued > 0 { current = utterance.speechString } }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [self] in
            guard queued > 0 else { return }
            queued -= 1
            if queued == 0 { isSpeaking = false; current = nil; onFinished?() }
        }
    }
}
