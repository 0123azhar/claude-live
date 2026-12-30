import CoreImage
import FoundationModels
import LiveCore
import Vision

/// What this Mac can make out in a picture by itself. No tokens are used, and the picture stays on the Mac.
enum Eyes {
    /// Whether macOS has its models ready. Before that an answer could take minutes, so nobody waits for one.
    @MainActor private(set) static var canRead = false, canDescribe = false

    /// Printed text and codes, or nil if there are none. Unlike `describe`, it gets small print right.
    static func read(_ image: CIImage) async -> String? {
        async let text = try? RecognizeTextRequest().perform(on: image)
        async let codes = try? DetectBarcodesRequest().perform(on: image)
        let lines = (await text ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.3 }.map(\.string)
        let found = (lines + (await codes ?? []).compactMap(\.payloadString).map { "Code: \($0)" }).joined(separator: " / ")
        return found.isEmpty ? nil : found.count > 900 ? found.prefix(900) + "…" : found
    }

    /// One sentence from the Mac's own model about what matters for `question`, or nil if this Mac doesn't have one.
    static func describe(_ image: CIImage, for question: String) async -> String? {
        guard #available(macOS 27.0, *), let session = describer() else { return nil }
        let reply = try? await session.respond(options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 70)) {
            "They said: \(question)"
            Attachment(image)
        }
        return reply?.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The first use by a new build can take macOS two minutes, and later ones a moment. So it is done before it's needed.
    static func warmUp(describing: Bool) async {
        let blank = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
        async let reading = read(blank)
        if describing, await describe(blank, for: "What do you see?") != nil { await MainActor.run { canDescribe = true } }
        _ = await reading
        await MainActor.run { canRead = true }
    }

    @available(macOS 27.0, *)
    private static func describer() -> LanguageModelSession? {
        let model = SystemLanguageModel.default
        guard model.isAvailable, model.capabilities.contains(.vision) else { return nil }
        return LanguageModelSession(model: model, instructions: """
        You are the eyes of an assistant that can't see the picture. In one short sentence, say what is visible that matters for what the person said. \
        State only what you can see. If there is writing, say where it is but don't quote it. Don't answer the person.
        """)
    }
}

/// Runs `work` but gives up waiting after `seconds`, so a slow system model never holds up the call.
func within<T>(_ seconds: Double, _ work: @escaping () async -> T?) async -> T? {
    await withCheckedContinuation { continuation in
        let first = FirstAnswer(continuation)
        Task.detached { first.finish(await work()) }
        Task.detached { try? await Task.sleep(for: .seconds(seconds)); first.finish(nil) }
    }
}

private final class FirstAnswer<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<T?, Never>?
    init(_ waiting: CheckedContinuation<T?, Never>) { self.waiting = waiting }
    func finish(_ value: T?) { lock.withLock { defer { waiting = nil }; return waiting }?.resume(returning: value) }
}
