/// What the meters on screen say, in words for Claude, so both sides of the call know the same thing.
public struct StatsNote: Equatable {
    public let text: String
    private let numbers: [String: Int], outlook: String?, warning: String?

    /// `limits` is nil before the first check, and `.some(nil)` when the limits couldn't be read. Nil if no meter has anything yet.
    public init?(context: ContextUse?, limits: PlanLimits??) {
        var parts: [String] = [], numbers: [String: Int] = [:], warning: String?
        if let context {
            parts.append("your memory is \(context.percent)% full (\(context.outlook))")
            numbers["memory"] = context.percent
        }
        switch limits {
        case .none: break
        case .some(.none): parts.append("plan limits unavailable")
        case .some(.some(let plan)):
            parts.append("plan limits used: " + plan.limits.map { "\($0.name) \($0.percent)%" }.joined(separator: ", "))
            for limit in plan.limits { numbers[limit.name] = limit.percent }
            warning = plan.warning
            if let warning { parts.append("warning: \(warning)" + (plan.tightest.resets.isEmpty ? "" : ", resets \(plan.tightest.resets)")) }
        }
        if parts.isEmpty { return nil }
        text = "[On screen now: " + parts.joined(separator: "; ") + "]"
        self.numbers = numbers; self.warning = warning; outlook = context?.outlook
    }

    /// Whether to tell Claude again. Small steps aren't worth their tokens: only a move of 10 points, a new warning, or a question about them.
    public func isNews(since told: StatsNote?, question: String = "") -> Bool {
        guard let told else { return true }
        if warning != told.warning || told.outlook != nil && outlook != told.outlook { return true }
        if numbers.contains(where: { name, value in told.numbers[name].map { abs($0 - value) >= 10 } ?? false }) { return true }
        let asks: Set<String> = ["limit", "limits", "usage", "meter", "meters", "memory", "percent", "percentage", "token", "tokens", "plan", "context", "quota"]
        return self != told && !asks.isDisjoint(with: normalizedWords(question))
    }
}
