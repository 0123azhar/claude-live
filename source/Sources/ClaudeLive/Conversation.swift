import AVFoundation
import LiveCore
import SwiftUI

/// Runs the call: listen, notice the end of a turn, ask Claude, speak the reply, listen again.
final class Conversation: ObservableObject {
    enum Phase { case off, starting, listening, thinking, speaking }

    /// Who does the talking, and which Claude Code session the call belongs to.
    enum Kind {
        /// The app's own Claude, on its own.
        case separate
        /// An open session, which hears everything and answers it itself. Each turn re-reads that whole session.
        case session(URL)
        /// The app's own Claude, which hands work to an open session. A turn costs only what this call has added up to.
        case light(URL)

        var folder: URL? {
            switch self { case .separate: nil; case .session(let folder), .light(let folder): folder }
        }
    }

    struct CallTimer: Identifiable {
        let id = UUID()
        let name: String
        let ends: Date
    }

    /// A picture as Claude got it, for the small view in the call's window.
    struct Seen {
        let image: NSImage
        let at: Date
        /// The words that Claude got with the picture, or in place of it.
        let caption: String?

        init?(_ shot: Frames.Shot?, at: Date = Date(), caption: String? = nil) {
            guard let image = shot.flatMap({ NSImage(data: $0.jpeg) }) else { return nil }
            self.image = image; self.at = at; self.caption = caption
        }
    }

    /// What goes with a message so that Claude can see.
    private struct Sight {
        var jpegs: [Data] = []
        var note: String?
        /// Nil if Claude isn't shown anything new.
        var seen: Seen?
    }

    /// Something to say without having been asked, as soon as nobody is talking.
    private struct News {
        let text: String
        /// Claude must be told that it was said.
        var tellClaude = false
        var endsCall = false
    }

    @Published private(set) var phase = Phase.off
    @Published private(set) var kind = Kind.separate
    @Published private(set) var you = ""
    @Published private(set) var claude = ""
    @Published private(set) var problem: String?
    @Published private(set) var level: Float = 0
    @Published private(set) var context: ContextUse?
    /// Nil until the first check is back.
    @Published private(set) var limits: PlanLimits??
    /// Text that Claude put on the screen.
    @Published var card: String?
    @Published private(set) var timers: [CallTimer] = []
    /// The last thing Claude got to see, which can be older than the live view.
    @Published private(set) var seen: Seen?
    /// The session is on something that it will report back about.
    @Published private(set) var isWorking = false
    @Published private(set) var log = CallLog()
    @Published var micOn = true { didSet { if !micOn { dropSpeech() } } }
    /// Off: Claude's replies are shown as text only.
    @Published var voiceOn = true { didSet { if !voiceOn { silence() } } }
    @Published var cameraOn = true { didSet { cameraChanged() } }
    /// Lets Claude speak up when the picture changes, without being asked.
    @AppStorage("comments") var comments = false
    /// Claude hears only what is said to it by name, for a room with other people or a TV.
    @AppStorage("byName") var byName = false
    @AppStorage("model") var model = "haiku" { didSet { if model != oldValue, phase != .off { stop(); start() } } }
    @AppStorage("voice") var voice = "" { didSet { speaker.voiceIdentifier = voice.isEmpty ? nil : voice } }
    @AppStorage("pace") private var pace = 0 { didSet { speaker.pace = pace } }

    /// For the self-test: this picture takes the place of the camera, sound comes in through `hear`, and nothing is played.
    var rehearsal: CIImage? { didSet { speaker.isMuted = rehearsal != nil } }
    /// For the self-test: every message as it goes to Claude.
    var onSend: ((_ text: String, _ jpegs: [Data]) -> Void)?
    /// For the self-test: what was heard each time they finished speaking.
    var onTurn: ((String) -> Void)?

    let camera = Camera()
    private let speaker = Speaker()
    private let limitsPoller = LimitsPoller()
    private var listener: Listener?
    /// What answers the person.
    private var brain: Brain?
    /// The link to the open session. It is also the brain unless the call is a light one.
    private var link: BridgeSession?
    private var chunker = SentenceChunker()
    private var turn = TurnDetector()
    private var timer: Timer?

    private var speechStart: (at: Date, shot: Frames.Shot?)?
    private var asked = ""               // what the current reply answers
    private var question = ""            // the last thing they said, as shown on screen
    private var askID = 0
    private var replyComplete = true
    private var interrupting = false
    private var wantsLook = false
    private var confirmation: String?    // what to say if the reply turns out to be only tags
    private var gaveSharpPicture = false
    private var lastReply = ""
    private var news: [News] = []
    private var endsAfterNews = false
    /// After Claude has spoken, they can answer for a while without saying its name.
    private var openUntil = Date.distantPast
    // What goes to Claude with the next message:
    private var cutOff: String?
    private var saidMeanwhile: [String] = []
    private var toldStats: StatsNote?
    private var toldCameraOn = true
    private var lastActivity = Date()
    private var startID = 0

    /// The buttons in this app's window and where they are, from its top left.
    var buttons: [String: CGRect] = [:]
    private var hovered: String? {
        guard let window = NSApp?.windows.first(where: { $0.isVisible && $0.canBecomeMain }), let view = window.contentView else { return nil }
        let mouse = window.mouseLocationOutsideOfEventStream
        return buttons.first { $0.value.contains(CGPoint(x: mouse.x, y: view.frame.height - mouse.y)) }?.key
    }

    /// Words for where the mouse is, if it is on this app.
    private var pointerNote: String? {
        let under = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        guard NSApp?.windows.contains(where: { $0.windowNumber == under }) == true else { return nil }
        return "[Their mouse pointer is on this call's own window\(hovered.map { ", on the button “\($0)”" } ?? "").]"
    }

    private var frames: Frames? { cameraOn ? camera.frames : nil }
    private var isLight: Bool { if case .light = kind { true } else { false } }

    init() {
        speaker.voiceIdentifier = voice.isEmpty ? nil : voice
        speaker.pace = pace
        limitsPoller.onLimits = { [weak self] in self?.limits = .some($0) }
        speaker.onFinished = { [weak self] in self?.spokeEverything() }
    }

    // MARK: Start and stop

    func start(_ kind: Kind = .separate) {
        guard phase == .off else { return }
        phase = .starting
        self.kind = kind
        problem = nil; you = ""; claude = ""; context = nil; limits = nil; card = nil; log = CallLog()
        toldStats = nil; toldCameraOn = true; lastReply = ""; openUntil = .distantPast
        limitsPoller.start()
        startID += 1
        let id = startID
        Task { @MainActor in
            do {
                let cameraAllowed = try await askPermission()
                let describes = kind.folder != nil && !isLight
                Task.detached(priority: .utility) { await Eyes.warmUp(describing: describes) }
                let listener = Listener()
                try await listener.prepare()
                guard id == startID, phase == .starting else { listener.stop(); return }
                self.listener = listener
                listener.onWords = { [weak self] in self?.heard($0, isSettled: $1) }
                listener.onLevel = { [weak self] in self?.levelChanged($0) }
                listener.onFailure = { [weak self] in self?.fail($0) }
                try connect()
                // Half a question costs an open session another read of its whole conversation, so it waits a little longer.
                turn = TurnDetector(patience: isLight || link == nil ? 0 : 0.6)
                if !cameraAllowed {
                    cameraOn = false
                    problem = "Voice only: allow the camera in System Settings → Privacy & Security → Camera."
                } else if cameraOn {
                    do { try startCamera() } catch { cameraOn = false; problem = error.localizedDescription }
                }
                if rehearsal == nil { try listener.startMicrophone() }
                timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
                if let hello = link?.takeHello() {
                    phase = .listening
                    tell(News(text: hello, tellClaude: isLight))
                } else {
                    if cameraOn { try await Task.sleep(for: .seconds(1.2)) } // lets the camera adjust to the light
                    guard id == startID, phase == .starting else { return }
                    // An open session can greet them without waiting for the Mac to describe the picture.
                    ask("[The call just started. Greet them in one short sentence.]", look: isLight || link == nil ? nil : Look.none)
                }
                link?.markReady()
            } catch {
                guard id == startID else { return }
                fail(error.localizedDescription)
            }
        }
    }

    /// Whether the camera may be used. A call can do without it, but not without the microphone.
    @MainActor private func askPermission() async throws -> Bool {
        if rehearsal != nil { return true }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw AppError("ClaudeLive needs the microphone. Turn it on in System Settings → Privacy & Security → Microphone.")
        }
        return await AVCaptureDevice.requestAccess(for: .video)
    }

    private func connect() throws {
        let link = kind.folder.map { BridgeSession(folder: $0, takesJobs: isLight) }
        link?.onNews = { [weak self] text, ends in
            guard let self else { return }
            isWorking = link?.isWorking == true
            news.append(News(text: text, tellClaude: isLight, endsCall: ends))
        }
        let brain: Brain = if let link, !isLight { link } else { try ClaudeSession(model: model, brief: link?.brief) }
        brain.onEvent = { [weak self] in self?.received($0) }
        brain.onContext = { [weak self] in self?.context = $0 }
        self.link = link; self.brain = brain
    }

    private func startCamera() throws {
        if let rehearsal { camera.frames.queue.sync { camera.frames.add(rehearsal) } } else { try camera.start() }
    }

    func stop() { stop(reason: "The person ended the call.") }

    private func stop(reason: String) {
        startID += 1; askID += 1
        timer?.invalidate(); timer = nil
        limitsPoller.stop()
        speaker.stop()
        listener?.stop(); listener = nil
        brain?.close(); link?.close(); brain = nil; link = nil
        if let folder = kind.folder { BridgeSession.markEnded(folder, reason: reason, transcript: isLight ? log.text(limit: 8000) : nil) }
        kind = .separate
        camera.stop()
        chunker = SentenceChunker(); turn = TurnDetector()
        speechStart = nil; asked = ""; question = ""; replyComplete = true; interrupting = false; wantsLook = false; gaveSharpPicture = false
        news = []; endsAfterNews = false; cutOff = nil; saidMeanwhile = []; timers = []; isWorking = false; seen = nil
        level = 0
        phase = .off
    }

    /// Stops Claude talking and goes back to listening.
    func hush() {
        guard phase == .speaking || phase == .thinking else { return }
        cutShort()
        dropSpeech()
        phase = .listening
    }

    private func cutShort() {
        speaker.stop()
        brain?.cancelReply()
        askID += 1
        _ = chunker.flush()
        asked = "" // what they say next is new, not the rest of that question
        replyComplete = true
        wantsLook = false
        if !claude.isEmpty { lastReply = claude }
        openUntil = Date() + 8
    }

    /// Cuts the voice but keeps the reply, whose text stays on screen.
    private func silence() {
        guard speaker.isSpeaking else { return }
        speaker.stop()
        spokeEverything()
    }

    private func fail(_ message: String) {
        stop(reason: message)
        problem = message
    }

    private func cameraChanged() {
        guard phase != .off, phase != .starting else { return }
        if cameraOn {
            do { try startCamera() } catch { problem = error.localizedDescription; cameraOn = false }
        } else {
            camera.stop()
        }
    }

    func cancelTimer(_ id: UUID) { timers.removeAll { $0.id == id } }

    // MARK: Hearing

    /// For the self-test: sound that takes the place of the microphone's.
    func hear(_ buffer: AVAudioPCMBuffer) { listener?.feed(buffer) }

    private func levelChanged(_ value: Float) {
        level = micOn ? value : 0
        if micOn { turn.update(level: value, at: Date.timeIntervalSinceReferenceDate) }
    }

    /// `heardOnly`: after a finished turn, what they say next must not lose its first word.
    private func dropSpeech(heardOnly: Bool = false) {
        if heardOnly { listener?.forgetHeard() } else if let listener { listener.forget(before: listener.now) }
        turn.reset()
        speechStart = nil
        interrupting = false
    }

    private func heard(_ words: [Word], isSettled: Bool) {
        guard micOn, phase != .off, phase != .starting else { return }
        if phase == .speaking {
            guard let first = EchoFilter.interruption(in: words, speaking: claude, onlyStopWords: byName) else { return }
            cutOff = speaker.current.map { $0.count > 90 ? $0.prefix(90) + "…" : $0 }
            cutShort()
            listener?.forget(first: first)
            turn.reset()
            interrupting = true
            phase = .listening
            heard(Array(words.dropFirst(first)), isSettled: isSettled)
            return
        }
        let text = words.map(\.text).joined(separator: " ").replacingOccurrences(of: " ,", with: ",").replacingOccurrences(of: " .", with: ".")
        guard !normalizedWords(text).isEmpty else {
            // What was first taken for words was a noise, or the end of Claude's own voice.
            if phase == .listening, isSettled, !turn.isIdle { turn.reset(); speechStart = nil; you = question }
            return
        }
        if phase == .thinking {
            // They paused and then carried on, so the question isn't finished yet.
            guard normalizedWords(text).count >= 2, !asked.hasPrefix("["), !byName || NameGate.addressed(text) != nil else { return }
            brain?.cancelReply()
            askID += 1
            replyComplete = true
            phase = .listening
            if !asked.isEmpty { log.takeBackQuestion() }
        } else if asked.hasPrefix("[") {
            asked = ""
        }
        if speechStart == nil { speechStart = (Date(), frames?.shot(width: 512)) }
        let whole = asked.isEmpty ? text : asked + " " + text
        // Until the words are final, the end of Claude's own voice can still be among them.
        if isForClaude(whole) != nil, isSettled || EchoFilter.hasOtherWords(words, than: lastReply) { you = whole }
        lastActivity = Date()
        let now = Date.timeIntervalSinceReferenceDate
        let silence = isSettled ? words.last.flatMap { last in listener.map { max(0, $0.now - last.end) } } ?? 0 : 0
        turn.update(text: whole, spokenUntil: now - silence, isSettled: isSettled, at: now)
    }

    /// The part of what was said that Claude should get, or nil if it wasn't meant for Claude.
    private func isForClaude(_ text: String) -> String? {
        !byName || interrupting || (speechStart?.at ?? Date()) < openUntil ? text : NameGate.addressed(text)
    }

    private func tick() {
        guard phase != .off, phase != .starting else { return }
        for timer in timers where timer.ends <= Date() {
            cancelTimer(timer.id)
            if rehearsal == nil, voiceOn { NSSound(named: "Glass")?.play() }
            news.append(News(text: timer.name.isEmpty ? "Your timer is done." : "Your \(timer.name) timer is done.", tellClaude: true))
        }
        if link?.noticeStranded() == true {
            news.append(News(text: "Your Claude Code session isn't picking that up, so it hasn't started yet. It may be busy or closed.", tellClaude: true))
        }
        if phase == .listening, let text = turn.finishedText(at: Date.timeIntervalSinceReferenceDate) {
            finished(text)
        } else if let next = news.first, isQuiet {
            news.removeFirst()
            tell(next)
        } else if phase == .listening, comments, frames != nil, Date().timeIntervalSince(lastActivity) > 15, frames?.takeChange() == true {
            ask("[They haven't spoken, but the picture changed. If something is worth mentioning, say it in one short sentence. Otherwise reply only: SKIP]", look: .glance)
        }
    }

    /// Nobody is talking, so something new can be said.
    private var isQuiet: Bool {
        switch phase {
        case .listening: turn.isIdle || isForClaude(turn.text) == nil
        // An open session that is still working hasn't started to answer.
        case .thinking: !isLight && link?.isWaiting == true
        default: false
        }
    }

    private func finished(_ said: String) {
        onTurn?(said)
        guard let text = isForClaude(said) else { asked = ""; you = question; dropSpeech(heardOnly: true); return }
        let wasInterrupting = interrupting
        switch VoiceCommand.parse(text, interrupting: interrupting) {
        case .hush: asked = ""; dropSpeech(heardOnly: true)
        case .endCall: stop()
        case .again: tell(News(text: lastReply.isEmpty ? "I haven't said anything yet." : lastReply))
        case .slower: pace = max(pace - 1, -3); tell(News(text: wasInterrupting ? lastReply : "Okay, slower."))
        case .faster: pace = min(pace + 1, 4); tell(News(text: wasInterrupting ? lastReply : "Okay, faster."))
        case nil: ask(text)
        }
    }

    // MARK: Asking and answering

    /// `sharp`: Claude asked for a better picture. Without `look`, the words and the view decide whether it gets one.
    private func ask(_ text: String, look wanted: Look? = nil, sharp: Bool = false) {
        askID += 1
        let id = askID, start = speechStart?.shot
        let look = wanted ?? frames.map { Look(for: text, viewChanged: $0.isNew) } ?? .none
        asked = text
        dropSpeech(heardOnly: true)
        if !text.hasPrefix("[") { you = text; question = text; log.add(.you, text) }
        claude = ""
        confirmation = nil
        chunker = SentenceChunker()
        replyComplete = false
        gaveSharpPicture = sharp
        lastActivity = Date()
        phase = .thinking
        Task { @MainActor in
            let sight = await see(look, sharp: sharp, for: text, since: start)
            // They may have carried on talking or pressed stop meanwhile.
            guard id == askID, phase == .thinking, let brain else { return }
            let isPointing = !text.hasPrefix("[") && Look.isPointing(text)
            let notes = [sight.note, isPointing && rehearsal == nil ? pointerNote : nil].compactMap { $0 }
            let message = message(text, sight: notes.isEmpty ? nil : notes.joined(separator: "\n"))
            onSend?(message, sight.jpegs)
            do { try brain.send(text: message, jpegs: sight.jpegs) } catch { fail("The connection to Claude closed. Press Start to reconnect."); return }
            if let new = sight.seen { seen = new }
        }
    }

    /// What lets Claude see with a message: pictures, words for what is in them, or nothing if it can go without.
    @MainActor private func see(_ look: Look, sharp: Bool, for text: String, since start: Frames.Shot?) async -> Sight {
        guard let frames, let image = frames.image else { return Sight() }
        let small: CGFloat = 512, large: CGFloat = 1280
        if !isLight, link != nil {
            // An open session can't be handed a picture. Opening one costs it another read of its whole conversation, so words come first.
            let shot = frames.shot(width: large), taken = Date()
            let saved = [shot?.jpeg].compactMap { $0 }
            guard look != .none else { return Sight(jpegs: saved) }
            frames.markShown()
            // If only the view changed, it isn't worth much of a wait, nor opening the picture.
            let isAsked = Look(for: text, viewChanged: false) != .none
            async let seen = Eyes.canDescribe ? within(isAsked ? 3 : 1.5) { await Eyes.describe(image, for: text) } : nil
            async let writing = Eyes.canRead && look == .closely ? within(3) { await Eyes.read(image) } : nil
            let (scene, print) = (await seen, await writing)
            var parts = [scene, print.map { "Text in it, read by the Mac: “\($0)”" }].compactMap { $0 }
            guard isAsked || !parts.isEmpty else { return Sight(jpegs: saved) }
            let caption = parts.isEmpty ? "Claude was told it can open this picture." : "Claude was told: \(parts.joined(separator: " "))"
            if scene == nil || look == .closely && print == nil { parts.append("Open the picture if this needs a closer look.") }
            return Sight(jpegs: saved, note: "[Camera: \(parts.joined(separator: " "))]",
                         seen: Seen(shot, at: taken, caption: caption))
        }
        guard look != .none else { return Sight() }
        frames.markShown()
        // Text the Mac has read costs less than a picture sharp enough to read it in.
        let writing = look == .closely && Eyes.canRead ? await within(3) { await Eyes.read(image) } : nil
        let needsLarge = sharp || look == .closely && writing == nil
        guard let now = frames.shot(width: needsLarge ? large : small) else { return Sight() }
        // A second picture helps only when they spoke for a while and something happened meanwhile.
        let first = text.count > 60 ? start.flatMap { frames.differ($0, now) ? $0.jpeg : nil } : nil
        return Sight(jpegs: [first, now.jpeg].compactMap { $0 }, note: writing.map { "[Text in the picture, read by the Mac: “\($0)”]" },
                     seen: Seen(now, caption: writing.map { "The Mac read out: “\($0)”" }))
    }

    /// The words as Claude gets them, with whatever changed since the last message.
    private func message(_ text: String, sight: String?) -> String {
        var lines: [String] = []
        if let cutOff { lines.append("[They cut you off at: “\(cutOff)”]") }
        if !saidMeanwhile.isEmpty { lines.append("[Already said to them in your voice: “\(saidMeanwhile.joined(separator: " "))”]") }
        lines.append(text)
        if let sight { lines.append(sight) }
        if cameraOn != toldCameraOn { lines.append(cameraOn ? "[Their camera is on again.]" : "[Their camera is off.]"); toldCameraOn = cameraOn }
        if let stats = StatsNote(context: context, limits: limits), stats.isNews(since: toldStats, question: text) { lines.append(stats.text); toldStats = stats }
        cutOff = nil; saidMeanwhile = []
        return lines.joined(separator: "\n")
    }

    private func received(_ event: ClaudeEvent) {
        switch event {
        case .text(let text):
            chunker.add(text).forEach(say)
        case .done:
            if let rest = chunker.flush(), normalizedWords(rest) != ["skip"] { say(rest) }
            replyComplete = true
            isWorking = link?.isWorking == true
            if wantsLook {
                wantsLook = false
                if !gaveSharpPicture {
                    ask(frames == nil ? "[There is no picture: their camera is off.]" : "[The sharp picture you asked for.]", look: .closely, sharp: true)
                    return
                }
                if claude.isEmpty { say("I still can't make it out. Could you hold it closer, or in better light?") }
            }
            if claude.isEmpty, let confirmation { say(confirmation) }
            if !speaker.isSpeaking { spokeEverything() }
        case .failed(let message):
            fail(message)
        }
    }

    /// Says something that isn't an answer from Claude: finished work, a timer, or what the app has ready.
    private func tell(_ item: News) {
        dropSpeech()
        if item.tellClaude { saidMeanwhile.append(takeTags(item.text).text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        endsAfterNews = item.endsCall
        claude = ""
        replyComplete = true
        var sentences = SentenceChunker()
        (sentences.add(item.text) + [sentences.flush()].compactMap { $0 }).forEach(say)
        if !speaker.isSpeaking { phase = .speaking; spokeEverything() }
    }

    private func say(_ reply: String) {
        let (sentence, tags) = takeTags(reply)
        tags.forEach(act)
        guard !sentence.isEmpty else { return }
        claude += (claude.isEmpty ? "" : " ") + sentence
        log.add(.claude, sentence)
        if phase == .thinking { dropSpeech() }
        phase = .speaking
        if voiceOn { speaker.say(sentence) }
    }

    private func act(on tag: CallTag) {
        confirmation = tag.confirmation
        switch tag {
        case .cameraOff: if cameraOn { cameraOn = false }
        case .look: wantsLook = brain is ClaudeSession
        case .show(let text): card = text
        case .timer(let seconds, let name):
            timers = (timers + [CallTimer(name: name, ends: Date() + Double(seconds))]).sorted { $0.ends < $1.ends }
        case .timersOff: timers = []
        case .task(let job): if isLight { link?.handOver(job); isWorking = true }
        }
    }

    private func spokeEverything() {
        guard replyComplete, phase == .speaking || phase == .thinking else { return }
        if endsAfterNews || link?.endsAfterReply == true { stop(reason: "The call ended."); return }
        if !claude.isEmpty { lastReply = claude }
        // They may have said more while the session was working. It still owes them that answer.
        let isOwed = link?.isWaiting == true
        if !isOwed { asked = "" }
        // The last of Claude's voice is still in the room for a moment.
        if let listener { listener.forget(before: listener.now + 0.15) }
        turn.reset()
        lastActivity = Date()
        openUntil = Date() + 8
        phase = isOwed ? .thinking : .listening
    }
}
