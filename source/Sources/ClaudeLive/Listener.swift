import AVFoundation
import LiveCore
import Speech

/// Turns microphone sound into words, entirely on this Mac. No audio is stored.
final class Listener {
    /// Every word heard since the last `forget`, called on the main queue whenever it changes.
    /// While `isSettled` is false the last words can still change.
    var onWords: ((_ words: [Word], _ isSettled: Bool) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onFailure: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var format: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var resultsTask: Task<Void, Never>?
    private var configObserver: NSObjectProtocol?

    private let lock = NSLock()
    private var framesFed = 0.0
    // Main queue only:
    private var finals: [Word] = []
    private var volatile: [Word] = [] // macOS gives these no times of their own until they are final
    private var cutoff = 0.0
    /// How many of the volatile words to leave out, and whether that still holds once they are final and have times.
    private var skip = 0, skipsFinals = false

    /// Seconds of sound handled so far; word times use the same clock.
    var now: Double { lock.withLock { framesFed } / (format?.sampleRate ?? 16000) }

    func prepare() async throws {
        let supported = await SpeechTranscriber.supportedLocales
        let locale = supported.first { $0.identifier == Locale.current.identifier(.icu).components(separatedBy: "@")[0] } ?? Locale(identifier: "en_US")
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        input = continuation
        self.analyzer = analyzer
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    let isFinal = result.isFinal
                    let words = isFinal ? Self.words(in: result.text, fallback: result.range.start.seconds)
                        : String(result.text.characters).split(whereSeparator: \.isWhitespace).map { Word(String($0), start: result.range.end.seconds) }
                    DispatchQueue.main.async { self?.received(words, isFinal: isFinal) }
                }
            } catch is CancellationError {
            } catch {
                DispatchQueue.main.async { self?.onFailure?("Listening stopped: \(error.localizedDescription)") }
            }
        }
        try await analyzer.start(inputSequence: stream)
    }

    func startMicrophone() throws {
        let node = engine.inputNode
        let micFormat = node.outputFormat(forBus: 0)
        guard micFormat.sampleRate > 0 else { throw AppError("No microphone was found.") }
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 2048, format: micFormat) { [weak self] buffer, _ in self?.feed(buffer) }
        engine.prepare()
        try engine.start()
        if configObserver == nil {
            // Fires when a microphone or speaker is plugged in or removed.
            configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                do { try self?.startMicrophone() } catch { self?.onFailure?("The microphone stopped: \(error.localizedDescription)") }
            }
        }
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let format, let input else { return }
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            given = true
            return buffer
        }
        guard out.frameLength > 0 else { return }
        lock.withLock { framesFed += Double(out.frameLength) }
        input.yield(AnalyzerInput(buffer: out))
        let level = Self.level(of: buffer)
        DispatchQueue.main.async { [weak self] in self?.onLevel?(level) }
    }

    /// Drops everything said before `time`, such as a finished turn or Claude's own voice.
    func forget(before time: Double) {
        cutoff = max(cutoff, time)
        finals.removeAll { $0.start < cutoff }
        skip = volatile.count
        skipsFinals = false
    }

    /// Drops the words given to `onWords` so far, but not what they are just saying, which takes a second to arrive.
    func forgetHeard() { forget(first: finals.count + max(0, volatile.count - skip)) }

    /// Drops the first `count` of the words last given to `onWords`.
    func forget(first count: Int) {
        let done = min(count, finals.count)
        finals.removeFirst(done)
        guard count > done else { return }
        skip += count - done
        skipsFinals = true
    }

    func stop() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        input?.finish()
        input = nil
        resultsTask?.cancel()
        let analyzer = analyzer
        self.analyzer = nil
        Task { await analyzer?.cancelAndFinishNow() }
    }

    private func received(_ words: [Word], isFinal: Bool) {
        if isFinal {
            finals += words.dropFirst(skipsFinals ? skip : 0).filter { $0.start >= cutoff }
            volatile = []; skip = 0; skipsFinals = false
        } else {
            volatile = words
        }
        onWords?(finals + volatile.dropFirst(skip), volatile.count <= skip)
    }

    private static func words(in text: AttributedString, fallback: Double) -> [Word] {
        text.runs.compactMap { run in
            let piece = String(text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
            return piece.isEmpty ? nil : Word(piece, start: run.audioTimeRange?.start.seconds ?? fallback, end: run.audioTimeRange?.end.seconds)
        }
    }

    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        return (sum / Float(buffer.frameLength)).squareRoot()
    }
}

struct AppError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
