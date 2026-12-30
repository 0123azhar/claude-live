import Foundation

public enum ClaudeEvent: Equatable {
    case text(String)
    case done
    case failed(String)
}

/// The line-delimited JSON that the `claude` command reads and writes.
public enum ClaudeProtocol {
    public static func arguments(model: String, systemPrompt: String) -> [String] {
        ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
         "--model", model, "--effort", "low", "--system-prompt", systemPrompt,
         // A plain conversation: no tools, plugins, project settings or saved history. This also keeps token use low.
         "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence"]
    }

    public static func userMessage(text: String, jpegs: [Data]) throws -> Data {
        let images: [[String: Any]] = jpegs.map {
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0.base64EncodedString()]]
        }
        let content = images + [["type": "text", "text": text]]
        var line = try JSONSerialization.data(withJSONObject: ["type": "user", "message": ["role": "user", "content": content] as [String: Any]])
        line.append(0x0A)
        return line
    }

    public static func parse(_ line: Data) -> ClaudeEvent? {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        switch json["type"] as? String {
        case "stream_event":
            guard let event = json["event"] as? [String: Any], let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta", let text = delta["text"] as? String else { return nil }
            return .text(text)
        case "result":
            guard json["is_error"] as? Bool == true else { return .done }
            let message = json["result"] as? String ?? "Claude could not answer."
            if message.range(of: "not logged in|/login", options: [.regularExpression, .caseInsensitive]) != nil {
                return .failed("Sign in with your own Claude account first: open Terminal, run “claude” and sign in. Then press Start.")
            }
            return .failed(message)
        default: return nil
        }
    }
}

/// Collects bytes from a pipe into complete lines.
public struct LineBuffer {
    private var data = Data()
    public init() {}
    public mutating func add(_ chunk: Data) -> [Data] {
        data.append(chunk)
        var lines: [Data] = []
        while let i = data.firstIndex(of: 0x0A) {
            lines.append(Data(data[data.startIndex..<i]))
            data = Data(data[data.index(after: i)...])
        }
        return lines
    }
}
