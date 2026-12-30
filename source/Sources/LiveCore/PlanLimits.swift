import Foundation

/// How much of the Claude plan's limits is used, read from what `claude -p /usage` prints.
public struct PlanLimits: Equatable {
    public struct Limit: Equatable {
        public let name: String, percent: Int, resets: String
        public init(name: String, percent: Int, resets: String) { self.name = name; self.percent = percent; self.resets = resets }
    }
    public let limits: [Limit]

    /// Lines look like "Current week (all models): 99% used · day 7 of 7 · resets Dec 27 at 7pm (Asia/Kuala_Lumpur)".
    public init?(usage text: String, today: Date = Date()) {
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "MMM d"
        let prefix = day.string(from: today) + " at "
        limits = text.split(separator: "\n").compactMap { line in
            guard let m = line.firstMatch(of: #/^Current (.+?): (\d+)% used(?:.*?resets (.+?))?(?: \([^)]*\))?$/#), let percent = Int(m.2) else { return nil }
            var resets = m.3.map(String.init) ?? ""
            if resets.hasPrefix(prefix) { resets.removeFirst(prefix.count) }
            let name = switch String(m.1) {
            case "session": "5-hour"
            case "week (all models)": "Weekly"
            case let other: other.replacing(#/^week \((.+)\)$/#) { "\($0.output.1) weekly" }
            }
            return Limit(name: name, percent: percent, resets: resets)
        }
        if limits.isEmpty { return nil }
    }

    /// The limit closest to running out.
    public var tightest: Limit { limits.max { $0.percent < $1.percent }! }
    /// Set when the call could be cut off.
    public var warning: String? {
        switch tightest.percent {
        case ..<90: nil
        case ..<100: "Call may drop soon"
        default: "Limit reached"
        }
    }
}
