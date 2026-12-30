import Foundation

/// How full Claude's working memory is. Accuracy and recall tend to drop as it fills.
/// The fill is measured; the wording is a rule of thumb from it, not a test of Claude's answers.
public struct ContextUse: Equatable {
    public let tokens: Int, window: Int

    public init?(tokens: Int, window: Int) {
        guard tokens > 0, window > 0 else { return nil }
        self.tokens = tokens; self.window = window
    }

    /// From the "tokens window" line that `talk.sh` writes.
    public init?(line: String) {
        let numbers = line.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard numbers.count == 2 else { return nil }
        self.init(tokens: numbers[0], window: numbers[1])
    }

    /// From the `result` line that the `claude` command prints after each reply.
    public init?(result line: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any], json["type"] as? String == "result",
              let usage = json["usage"] as? [String: Any], let models = json["modelUsage"] as? [String: [String: Any]] else { return nil }
        let tokens = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"]
            .reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
        self.init(tokens: tokens, window: models.values.compactMap { $0["contextWindow"] as? Int }.max() ?? 0)
    }

    public var fraction: Double { min(Double(tokens) / Double(window), 1) }
    public var percent: Int { Int((fraction * 100).rounded()) }

    public var outlook: String {
        switch fraction {
        case ..<0.25: "Sharp"
        case ..<0.5: "Steady"
        case ..<0.75: "May miss details"
        default: "May lose track"
        }
    }
}
