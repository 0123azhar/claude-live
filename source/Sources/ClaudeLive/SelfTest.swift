import AVFoundation
import Combine
import CoreImage
import LiveCore

/// Holds a real call with recordings and a picture in place of the microphone and camera, and with the voice silent:
///   ClaudeLive --selftest picture.jpg question.aiff 3 over:stop.aiff [--light folder | --bridge folder]
/// Each recording is played once the app is listening, or with "over:" while Claude is speaking. "echo:" does the same with Claude's own voice,
/// which must be ignored. A number is a pause in seconds. The test fails unless every other recording is heard as a turn.
enum SelfTest {
    private enum Step { case play(AVAudioFile, over: Bool), pause(Double) }

    @MainActor static func run(_ arguments: [String]) async throws {
        let kind = Conversation.Kind(arguments: arguments) ?? .separate
        let items = arguments.firstIndex { $0.hasPrefix("--") }.map { Array(arguments[..<$0]) } ?? arguments
        guard let picture = CIImage(contentsOf: URL(fileURLWithPath: items[0])) else { throw AppError("No picture at \(items[0]).") }
        var steps: [Step] = try items.dropFirst().map { item in
            if let seconds = Double(item) { return .pause(seconds) }
            let over = item.hasPrefix("over:") || item.hasPrefix("echo:")
            return .play(try AVAudioFile(forReading: URL(fileURLWithPath: over ? String(item.dropFirst(5)) : item)), over: over)
        }
        let echoes = items.filter { $0.hasPrefix("echo:") }.count
        var unheard = steps.filter { if case .play = $0 { true } else { false } }.count - echoes

        let call = Conversation(), begin = Date()
        func note(_ text: String) { print(String(format: "%5.1fs  ", Date().timeIntervalSince(begin)) + text) }
        var playing: AVAudioFile?, playedAt = begin, endedAt = begin, tokens = 0
        call.rehearsal = picture
        call.onTurn = { unheard -= 1; note(String(format: "heard, %.1fs after they stopped: ", Date().timeIntervalSince(endedAt)) + $0) }
        call.onSend = { text, jpegs in
            let sizes = jpegs.compactMap { CIImage(data: $0)?.extent }.map { "\(Int($0.width))×\(Int($0.height))" }
            note("-> \(sizes.isEmpty ? "no picture" : "picture " + sizes.joined(separator: " and ")) | \(text.replacingOccurrences(of: "\n", with: " ⏎ "))")
        }
        var wasSpeaking = false
        let watching: [AnyCancellable] = [
            call.$phase.sink { phase in
                if phase == .speaking, !wasSpeaking { note("Claude starts speaking") }
                if phase == .listening, wasSpeaking { note(playedAt > begin ? String(format: "Claude stops, %.1fs after the last recording began", Date().timeIntervalSince(playedAt)) : "Claude stops") }
                wasSpeaking = phase == .speaking
            },
            call.$card.sink { if let card = $0 { note("on screen: \(card.replacingOccurrences(of: "\n", with: " ⏎ "))") } },
            call.$timers.dropFirst().removeDuplicates { $0.map(\.id) == $1.map(\.id) }.sink { note("timers: \($0.map { "\($0.name) in \(Int($0.ends.timeIntervalSinceNow.rounded()))s" })") },
            call.$isWorking.dropFirst().removeDuplicates().sink { note("session working: \($0)") },
            call.$context.sink { if let use = $0 { tokens = use.tokens; note("memory: \(use.tokens) tokens") } },
        ]
        call.start(kind)

        var since = Date(), phase = call.phase
        let silence = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!
        while Date().timeIntervalSince(begin) < 90 {
            let format = playing?.processingFormat ?? silence, frames = AVAudioFrameCount(format.sampleRate / 20)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            if let file = playing, file.framePosition < file.length {
                try file.read(into: buffer, frameCount: frames)
                endedAt = Date()
            } else {
                buffer.frameLength = frames
                memset(buffer.floatChannelData![0], 0, Int(frames) * MemoryLayout<Float>.size)
                playing = nil
            }
            call.hear(buffer)
            try await Task.sleep(for: .milliseconds(50))
            if call.phase == .off { break }
            if call.phase != phase || playing != nil { phase = call.phase; since = Date(); continue }
            let time = Date().timeIntervalSince(since)
            switch steps.first {
            case .pause(let seconds): if phase == .listening, time >= seconds { steps.removeFirst() }
            case .play(let file, let over):
                // A turn that is still being recognized comes before the next recording.
                let expected = max(0, steps.filter { if case .play = $0 { true } else { false } }.count - echoes)
                if unheard <= expected, phase == (over ? .speaking : .listening), time >= 0.5 { steps.removeFirst(); playing = file; playedAt = Date() }
                if unheard > expected, time > 8 { call.stop() }
            // Work and timers may still have something to say.
            case nil: if phase == .listening, unheard == 0 && time >= 1.5 && !call.isWorking && call.timers.isEmpty || time > 8 { call.stop() }
            }
        }
        watching.forEach { $0.cancel() }
        call.stop()
        print("----\n" + call.log.text())
        let failure = call.problem ?? (unheard > 0 ? "\(unheard) of the recordings weren't heard" : unheard < 0 ? "Claude's own voice was taken for the person's" : !steps.isEmpty ? "it took too long or ended early" : nil)
        print(failure.map { "SELFTEST FAILED: \($0)" } ?? "SELFTEST OK, \(tokens) tokens in Claude's memory at the end")
        exit(failure == nil ? 0 : 1)
    }
}
