import AVFoundation
import LiveCore
import SwiftUI

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        // Mirrored for the person only; Claude gets the true picture.
        layer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct CallView: View {
    @ObservedObject var call: Conversation
    @State private var size = CGSize.zero

    var body: some View {
        ZStack {
            Color(red: 0.09, green: 0.085, blue: 0.08)
            if call.phase != .off, call.cameraOn { CameraPreview(session: call.camera.session) }
            LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            if call.phase == .off { welcome } else { live }
        }
        .foregroundStyle(.white)
        .ignoresSafeArea()
        .frame(minWidth: 720, minHeight: 500)
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Text("Talk to Claude").font(.system(size: 34, weight: .semibold))
            Text("Speak normally and pause when you're done. To cut in while Claude is talking, say a few words or press Esc. Say “goodbye” to end.")
                .font(.title3).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button { call.start() } label: {
                Text("Start").font(.title3.weight(.semibold)).padding(.horizontal, 30).padding(.vertical, 11)
                    .background(accent, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain).keyboardShortcut(.defaultAction).padding(.top, 6)
            if let problem = call.problem {
                Text(problem).multilineTextAlignment(.center).foregroundStyle(Color(red: 1, green: 0.72, blue: 0.6)).frame(maxWidth: 460)
            }
            if !call.log.isEmpty { CopyButton(label: "Copy the last call", text: call.log.text()) }
            settings.padding(.top, 14)
        }
        .padding(40)
    }

    private var live: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    // The detail makes way in a narrow window.
                    ViewThatFits(in: .horizontal) {
                        statusPill(detail)
                        statusPill(nil)
                    }
                    ForEach(call.timers) { timer in
                        HStack(spacing: 9) {
                            Image(systemName: "timer")
                            if !timer.name.isEmpty { Text(timer.name).lineLimit(1) }
                            Text(timerInterval: min(Date(), timer.ends)...timer.ends).monospacedDigit()
                            Button { call.cancelTimer(timer.id) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).help("Cancel this timer").accessibilityLabel("Cancel this timer")
                        }
                        .font(.callout).pill()
                    }
                    SeenView(seen: call.seen).modifier(Movable(window: size))
                }
                .zIndex(1)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 8) {
                    if let use = call.context { ContextMeter(use: use).lineLimit(1).fixedSize() }
                    if let limits = call.limits { LimitsMeter(limits: limits) }
                    if let card = call.card { CardView(text: card) { call.card = nil } }
                }
            }
            .zIndex(1) // what is dragged from here goes over the rest
            if let problem = call.problem {
                Text(problem).padding(10).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8)).padding(.top, 8)
            }
            Spacer(minLength: 12)
            VStack(spacing: 10) {
                if !call.you.isEmpty { Text(call.you).font(.title3).foregroundStyle(.white.opacity(0.7)).lineLimit(3) }
                if !call.claude.isEmpty { Text(call.claude).font(.system(size: 24, weight: .medium)).lineLimit(6) }
            }
            .multilineTextAlignment(.center).textSelection(.enabled).shadow(color: .black.opacity(0.7), radius: 5)
            .frame(maxWidth: 720).padding(.bottom, 22)
            HStack(spacing: 12) {
                control(call.micOn ? "mic.fill" : "mic.slash.fill", call.micOn ? "Mute microphone" : "Unmute microphone", on: !call.micOn) { call.micOn.toggle() }
                control(call.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill", call.voiceOn ? "Mute Claude's voice" : "Unmute Claude's voice", on: !call.voiceOn) { call.voiceOn.toggle() }
                control(call.cameraOn ? "video.fill" : "video.slash.fill", call.cameraOn ? "Turn camera off" : "Turn camera on", on: !call.cameraOn) { call.cameraOn.toggle() }
                control("person.wave.2.fill", call.byName ? "Answer everything I say" : "Answer only when I say “Claude”", on: call.byName) { call.byName.toggle() }
                control("hand.raised.fill", "Stop Claude talking (Esc)", on: false) { call.hush() }
                    .keyboardShortcut(.cancelAction).disabled(call.phase == .listening).opacity(call.phase == .listening ? 0.45 : 1)
                Button(action: call.stop) {
                    Text("End").font(.body.weight(.semibold)).padding(.horizontal, 20).frame(height: 44)
                        .background(Color(red: 0.75, green: 0.2, blue: 0.17), in: Capsule()).contentShape(Capsule())
                }
                .buttonStyle(.plain).help("End the call").modifier(Findable(label: "End the call", call: call))
            }
        }
        .padding(EdgeInsets(top: 44, leading: 24, bottom: 24, trailing: 24))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .coordinateSpace(.named(Movable.space))
    }

    private func statusPill(_ detail: String?) -> some View {
        HStack(spacing: 9) {
            Circle().fill(call.phase == .listening && !call.micOn ? .gray : accent).frame(width: 10, height: 10)
                .scaleEffect(call.phase == .listening ? 1 + CGFloat(min(call.level * 12, 0.9)) : 1)
                .animation(.easeOut(duration: 0.1), value: call.level)
            Text(status).font(.callout.weight(.medium))
            if let detail { Text(detail).font(.callout).foregroundStyle(.white.opacity(0.7)) }
        }
        .lineLimit(1).pill().accessibilityElement(children: .combine)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Model", selection: $call.model) {
                Text("Haiku (fastest, lightest)").tag("haiku")
                Text("Sonnet").tag("sonnet")
                Text("Opus (smartest)").tag("opus")
            }
            Picker("Voice", selection: $call.voice) {
                Text("Automatic").tag("")
                ForEach(Speaker.voices, id: \.identifier) { Text("\($0.name) (\($0.language))").tag($0.identifier) }
            }
            Toggle("Answer only when I say “Claude”", isOn: $call.byName)
            Toggle("Comment when the picture changes (uses more)", isOn: $call.comments)
        }
        .frame(width: 320).environment(\.colorScheme, .dark)
    }

    private var status: String {
        switch call.phase {
        case .off: ""
        case .starting: "Connecting…"
        case .listening: !call.micOn ? "Microphone muted" : call.byName ? "Say “Claude”" : "Listening"
        case .thinking: "Thinking…"
        case .speaking: "Claude is speaking"
        }
    }

    private var detail: String? {
        if call.isWorking { return "Your session is working on it" }
        return switch call.kind {
        case .separate: nil
        case .session: "Your Claude Code session"
        case .light: "Linked to your Claude Code session"
        }
    }

    /// `on`: the button shows a state other than the usual one.
    private func control(_ symbol: String, _ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(on ? .black : .white)
                .frame(width: 44, height: 44).background(on ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.2)), in: Circle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label).modifier(Findable(label: label, call: call))
    }

    private var accent: Color { Color(red: 0.80, green: 0.42, blue: 0.29) }
}

/// Lets Claude be told which button the pointer is on.
private struct Findable: ViewModifier {
    let label: String
    let call: Conversation
    @State private var frame = CGRect.zero

    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0; call.buttons[label] = $0 }
            .onChange(of: label) { old, new in call.buttons[old] = nil; call.buttons[new] = frame }
            .onDisappear { call.buttons[label] = nil }
    }
}

/// Lets the person drag something anywhere in the call's window. It starts where the layout puts it, and stays where they leave it, in later calls too.
private struct Movable: ViewModifier {
    static let space = "call"
    let window: CGSize
    /// Below 0 until it has been moved. See `Placement`.
    @AppStorage("seenX") private var x = -1.0
    @AppStorage("seenY") private var y = -1.0
    @State private var home = CGPoint.zero
    @State private var size = CGSize.zero
    @State private var drag: (from: CGPoint, to: CGPoint)?

    /// The top strip moves the window itself, and the buttons at the bottom, End above all, are never covered.
    private var room: CGRect { CGRect(x: 12, y: 32, width: max(0, window.width - 24), height: max(0, window.height - 32 - 80)) }
    private var isMoved: Bool { x >= 0 && y >= 0 }
    private var origin: CGPoint {
        if let drag { return Placement.origin(share: Placement.share(origin: drag.to, size: size, room: room), size: size, room: room) }
        return isMoved ? Placement.origin(share: CGPoint(x: x, y: y), size: size, room: room) : home
    }

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .pointerStyle(drag == nil ? .grabIdle : .grabActive)
            // Before the button's own click, so that the small button can be dragged as well.
            .highPriorityGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.space))
                .onChanged { move in
                    let from = drag?.from ?? origin
                    drag = (from, CGPoint(x: from.x + move.translation.width, y: from.y + move.translation.height))
                }
                .onEnded { _ in
                    if let drag { let share = Placement.share(origin: drag.to, size: size, room: room); x = share.x; y = share.y }
                    drag = nil
                })
            .offset(x: origin.x - home.x, y: origin.y - home.y)
            // Once it has moved, its old place is free for the rest of the window.
            .frame(height: isMoved ? 0 : nil, alignment: .top)
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(Self.space)).origin } action: { home = $0 }
    }
}

/// The last picture Claude got, as Claude got it: a still, and unlike the live view neither mirrored nor cropped.
struct SeenView: View {
    let seen: Conversation.Seen?
    @AppStorage("showsSeen") private var isOpen = true

    var body: some View {
        if isOpen {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Claude's view", systemImage: "eye").fontWeight(.semibold)
                    Spacer()
                    Button { isOpen = false } label: { Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle()) }
                        .padding(-6)
                        .buttonStyle(.plain).help("Hide Claude's view").accessibilityLabel("Hide Claude's view")
                }
                if let seen {
                    Image(nsImage: seen.image).resizable().scaledToFit().frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityLabel("The last picture Claude got")
                    Text("\(Text(seen.at, style: .relative)) ago").monospacedDigit().foregroundStyle(.white.opacity(0.75))
                    if let caption = seen.caption { Text(caption).lineLimit(3).help(caption) }
                } else {
                    Text("No picture yet. Claude gets one when the view changes or you ask about something it can see.")
                        .foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.caption).padding(10).frame(width: 220).background(.black.opacity(0.92), in: RoundedRectangle(cornerRadius: 14))
        } else {
            Button { isOpen = true } label: { Label("Claude's view", systemImage: "eye").font(.callout).pill() }
                .buttonStyle(.plain).help("Show the last picture Claude got")
        }
    }
}

/// Text that Claude put on the screen, for what is easier to read than to hear.
struct CardView: View {
    let text: String
    let close: () -> Void
    @State private var height: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                Text(text).font(.title3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(height, 340))
            HStack(spacing: 14) {
                CopyButton(label: "Copy", text: text)
                Button("Close", action: close).buttonStyle(.plain)
            }
            .font(.callout.weight(.semibold))
        }
        .padding(16).frame(width: 320, alignment: .leading)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct CopyButton: View {
    let label: String, text: String
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : label) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
        }
        .buttonStyle(.plain).fontWeight(.semibold).onChange(of: text) { copied = false }
    }
}

extension View {
    func pill() -> some View {
        padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.5), in: Capsule())
    }
}
