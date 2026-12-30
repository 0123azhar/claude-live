import Foundation
import LiveCore

/// Where the signed-in Claude Code command is, and what it runs with.
enum ClaudeCommand {
    static var path: String? {
        ["\(NSHomeDirectory())/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"].first(where: FileManager.default.isExecutableFile)
    }
    static var environment: [String: String] {
        let home = NSHomeDirectory()
        return ["HOME": home, "USER": NSUserName(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:\(home)/.local/bin",
                "TMPDIR": NSTemporaryDirectory(), "LANG": "en_US.UTF-8"]
    }
}

/// Reads the plan's limits every minute during a call. `/usage` is answered by Claude Code itself, so it uses no tokens.
final class LimitsPoller {
    /// Called on the main queue. Nil means the limits couldn't be read.
    var onLimits: ((PlanLimits?) -> Void)?
    private var timer: Timer?
    private var process: Process?

    func start() {
        stop()
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.check() }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
    }

    private func check() {
        if let process, process.isRunning { process.terminate() } // stuck since the last check
        guard let path = ClaudeCommand.path else { onLimits?(nil); return }
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["-p", "/usage", "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence"]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.environment = ClaudeCommand.environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        self.process = process
        do { try process.run() } catch { onLimits?(nil); return }
        DispatchQueue.global(qos: .utility).async {
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.process === process else { return } // the call ended, or a newer check began
                self.onLimits?(PlanLimits(usage: text))
            }
        }
    }
}
