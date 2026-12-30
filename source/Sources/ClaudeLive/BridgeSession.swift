import Foundation
import LiveCore

/// What answers the person: the app's own Claude (`ClaudeSession`) or a Claude Code session that is already open (`BridgeSession`).
protocol Brain: AnyObject {
    var onEvent: ((ClaudeEvent) -> Void)? { get set }
    var onContext: ((ContextUse) -> Void)? { get set }
    func send(text: String, jpegs: [Data]) throws
    func cancelReply()
    func close()
}

extension ClaudeSession: Brain {}

/// The link to the Claude Code session that started the call, through small files in a private folder (see `talk.sh`).
/// `heard` and `reply` hold a turn number on the first line and the text after it.
/// In a light call the session gets only the jobs that the app's own Claude hands over, and its words are spoken as they are.
final class BridgeSession: Brain {
    var onEvent: ((ClaudeEvent) -> Void)?
    var onContext: ((ContextUse) -> Void)?
    /// Something to say when nobody is talking, and whether the call ends after it.
    var onNews: ((_ text: String, _ ends: Bool) -> Void)?
    /// The session asked to end the call once its last words are spoken.
    private(set) var endsAfterReply = false

    private let folder: URL
    private let takesJobs: Bool
    private var desk: ReplyDesk
    private var jobs: [(turn: Int, text: String)] = []
    private var lastHandOver = Date.distantFuture
    private let timer = DispatchSource.makeTimerSource(queue: .main)

    init(folder: URL, takesJobs: Bool) {
        self.folder = folder
        self.takesJobs = takesJobs
        desk = ReplyDesk(takesJobs: takesJobs)
        timer.schedule(deadline: .now(), repeating: 0.1)
        timer.setEventHandler { [weak self] in self?.checkReply() }
        timer.resume()
    }

    var isWaiting: Bool { desk.isWaiting }
    var isWorking: Bool { desk.isWorking }

    /// What the session wants said as the call opens, so that it needn't be asked for a greeting.
    func takeHello() -> String? { take("hello").flatMap { $0.contains(where: \.isLetter) ? $0 : nil } }
    /// What the app's own Claude should know in a light call.
    var brief: String { read("brief") ?? "" }

    func send(text: String, jpegs: [Data]) throws {
        let frame = folder.appendingPathComponent("frame.jpg")
        // Only the newest picture is kept, and only until the next turn or the end of the call.
        if let last = jpegs.last { try last.write(to: frame, options: .atomic) } else { try? FileManager.default.removeItem(at: frame) }
        try write("\(desk.send())\n\(text)\n", to: "heard")
    }

    /// Gives the session a job. Jobs it hasn't read yet stay in the list.
    func handOver(_ job: String) {
        let turn = desk.send(), read = lastRead
        jobs = jobs.filter { $0.turn > read } + [(turn, job)]
        lastHandOver = Date()
        try? write("\(turn)\n" + jobs.map { "TASK \($0.turn): \($0.text)\n" }.joined(), to: "heard")
    }

    /// True once if nobody has picked up a job for 30 seconds while the session had nothing else to do.
    func noticeStranded() -> Bool {
        guard takesJobs, Date().timeIntervalSince(lastHandOver) > 30 else { return false }
        lastHandOver = .distantFuture
        return !isPickedUp && !desk.isBusy(afterReading: lastRead)
    }

    func cancelReply() { desk.cancel() }

    func close() {
        timer.cancel()
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("frame.jpg"))
    }

    func markReady() { try? write("", to: "ready") }

    /// `transcript`: only for a light call, whose words the session hasn't heard.
    static func markEnded(_ folder: URL, reason: String, transcript: String?) {
        if let transcript { try? Data((transcript + "\n").utf8).write(to: folder.appendingPathComponent("transcript"), options: .atomic) }
        try? Data((reason + "\n").utf8).write(to: folder.appendingPathComponent("ended"), options: .atomic)
    }

    /// The newest turn that `talk.sh` has passed on.
    private var lastRead: Int { read("last").flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0 }
    private var isPickedUp: Bool { jobs.last.map { $0.turn <= lastRead } ?? true }

    private func read(_ name: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }
    private func write(_ text: String, to name: String) throws { try Data(text.utf8).write(to: folder.appendingPathComponent(name), options: .atomic) }
    private func take(_ name: String) -> String? {
        // Only a file that was read is removed: a new one could arrive in between.
        guard let text = read(name) else { return nil }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        return text
    }

    private func checkReply() {
        if let use = take("context").flatMap(ContextUse.init(line:)) { onContext?(use) }
        guard let text = take("reply") else { return }
        let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let header = parts[0].split(separator: " ")
        guard parts.count == 2, let number = header.first.flatMap({ Int($0) }) else { return }
        let ends = header.last == "end"
        switch desk.take(number, moreFollows: header.last == "tell") {
        case .answer:
            endsAfterReply = ends
            onEvent?(.text(parts[1]))
            onEvent?(.done)
        case .news: onNews?(parts[1], ends)
        case .outdated: break
        }
    }
}
