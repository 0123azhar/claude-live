import SwiftUI

signal(SIGPIPE, SIG_IGN) // a closed connection is reported as an error, not a crash

struct ClaudeLiveApp: App {
    @StateObject private var call = Conversation()
    var body: some Scene {
        Window("ClaudeLive", id: "call") {
            CallView(call: call)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in call.stop() }
                // `open -a ClaudeLive --args --start` goes straight into a call.
                // `--bridge <folder>` and `--light <folder>` do the same for an open Claude Code session (see talk.sh).
                .onAppear { if let kind = Conversation.Kind(arguments: CommandLine.arguments) { call.start(kind) } }
                .onDisappear { call.stop() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 640)
    }
}

extension Conversation.Kind {
    init?(arguments: [String]) {
        func folder(_ flag: String) -> URL? {
            arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? URL(fileURLWithPath: arguments[$0 + 1]) : nil }
        }
        if let folder = folder("--bridge") { self = .session(folder) }
        else if let folder = folder("--light") { self = .light(folder) }
        else if arguments.contains("--start") { self = .separate }
        else { return nil }
    }
}

if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--selftest" {
    setbuf(stdout, nil)
    Task { @MainActor in
        do { try await SelfTest.run(Array(CommandLine.arguments.dropFirst(2))) } catch { print("SELFTEST ERROR", error); exit(1) }
    }
    RunLoop.main.run()
} else if CommandLine.arguments.dropFirst() == ["--prepare"] {
    // Run by build.sh, so that the first call doesn't have to wait for macOS to set up its models.
    Task { await Eyes.warmUp(describing: true); exit(0) }
    RunLoop.main.run()
} else {
    ClaudeLiveApp.main()
}
