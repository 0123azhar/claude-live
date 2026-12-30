/// Which words from an open Claude Code session should still be spoken. The session can say something, go on working and
/// speak again later, while the person goes on talking.
public struct ReplyDesk {
    public enum Verdict: Equatable {
        /// The answer they are waiting for.
        case answer
        /// Worth saying as soon as nobody is talking.
        case news
        /// They have said more, or stopped it.
        case outdated
    }

    /// In a light call the session gets jobs and not every word, so nobody waits in silence for it.
    private let takesJobs: Bool
    private var cancelled = false
    /// The turn it was working on when it last said that more would follow.
    private var openWork: Int?
    private var answered = 0
    public private(set) var turn = 0
    public private(set) var isWaiting = false

    public init(takesJobs: Bool) { self.takesJobs = takesJobs }

    /// Whether the session still has something to report.
    public var isWorking: Bool { takesJobs ? turn > answered : openWork != nil }

    /// Whether the session is still on a job that it has read.
    public func isBusy(afterReading read: Int) -> Bool { read > answered }

    /// A new turn or job went to the session. Returns its number.
    public mutating func send() -> Int {
        turn += 1
        isWaiting = !takesJobs
        cancelled = false
        return turn
    }

    public mutating func cancel() {
        if isWaiting { isWaiting = false; cancelled = true }
    }

    /// `number` is the newest turn the session had read when it wrote this.
    public mutating func take(_ number: Int, moreFollows: Bool) -> Verdict {
        guard (0...turn).contains(number) else { return .outdated }
        if takesJobs {
            if !moreFollows { answered = max(answered, number) }
            return .news
        }
        let inTime = isWaiting && number == turn
        guard inTime || openWork.map({ number >= $0 }) == true || (number == turn && !cancelled) else { return .outdated }
        openWork = moreFollows ? number : nil
        if inTime { isWaiting = false }
        return inTime ? .answer : .news
    }
}
