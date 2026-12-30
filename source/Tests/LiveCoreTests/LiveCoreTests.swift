import CoreGraphics
import Foundation
import Testing
@testable import LiveCore

private func words(_ s: String, from start: Double = 0) -> [Word] {
    s.split(separator: " ").enumerated().map { Word(String($1), start: start + Double($0)) }
}

@Suite struct SentenceTests {
    @Test func splitsAcrossDeltas() {
        var c = SentenceChunker()
        #expect(c.add("I can see you wav") == [])
        #expect(c.add("ing. That looks fun") == ["I can see you waving."])
        #expect(c.flush() == "That looks fun")
        #expect(c.flush() == nil)
    }
    @Test func keepsNumbersAndShortPiecesTogether() {
        var c = SentenceChunker()
        #expect(c.add("Hi! It is 3.5 metres long. Dr. Rao agrees with that. ") == ["Hi! It is 3.5 metres long.", "Dr. Rao agrees with that."])
    }
}

@Suite struct EchoTests {
    let reply = "You're lying back with your hands above your head, looking pretty relaxed."
    @Test func ignoresClaudesOwnVoice() {
        #expect(EchoFilter.interruption(in: words("you're lying back with your hands above"), speaking: reply) == nil)
    }
    @Test func ignoresMisheardEcho() {
        #expect(EchoFilter.interruption(in: words("you're lying back with you hand above your head looking pretty relax"), speaking: reply) == nil)
    }
    @Test func stopInterruptsAtOnce() {
        #expect(EchoFilter.interruption(in: words("you're lying back stop"), speaking: reply) == 3)
    }
    @Test func aNewQuestionInterrupts() {
        #expect(EchoFilter.interruption(in: words("you're lying back what time does it open"), speaking: reply) == 3)
    }
    @Test func tellsTheEndOfItsOwnVoiceFromNewWords() {
        #expect(!EchoFilter.hasOtherWords(words("looking pretty relaxed"), than: reply))
        #expect(EchoFilter.hasOtherWords(words("pretty relaxed yes"), than: reply))
    }
    @Test func claudeSayingStopIsNotAnInterruption() {
        #expect(EchoFilter.interruption(in: words("say stop to"), speaking: "Just say stop to end the call.") == nil)
    }
}

@Suite struct CommandTests {
    @Test func stopDependsOnWhoIsTalking() {
        #expect(VoiceCommand.parse("Stop.", interrupting: true) == .hush)
        #expect(VoiceCommand.parse("Stop now", interrupting: false) == .endCall)
    }
    @Test func hangUpEndsTheCall() {
        for text in ["Hang up.", "Uh, hang up, you hang up.", "Can you hang up now, please?"] {
            #expect(VoiceCommand.parse(text, interrupting: false) == .endCall)
        }
        for text in ["Will you be able to hang up when I say hang up?", "Help me hang up a picture", "Can you?"] {
            #expect(VoiceCommand.parse(text, interrupting: false) == nil)
        }
    }
    @Test func paceAndRepeatsNeedNoClaude() {
        let p = { VoiceCommand.parse($0, interrupting: false) }
        #expect(["Can you repeat that?", "Say that again, please.", "What did you say?"].map(p) == [.again, .again, .again])
        #expect(["Slow down, Claude.", "Speak slower please", "Can you speed up?"].map(p) == [.slower, .slower, .faster])
        #expect(p("Say that again in French") == nil && p("Which one is faster?") == nil)
        #expect(["Thanks, Claude. Goodbye.", "Okay, thank you, bye.", "Goodbye, cloud.", "Thanks, Claude. Goodbye. Goodbye."].map(p) == [.endCall, .endCall, .endCall, .endCall])
        #expect(p("Thanks, Claude.") == nil && p("Say goodbye to Sam") == nil)
    }
    @Test func ordinarySpeechIsNotACommand() {
        #expect(VoiceCommand.parse("How do I stop my tap dripping?", interrupting: false) == nil)
        #expect(VoiceCommand.parse("Okay", interrupting: false) == nil)
    }
}

@Suite struct ContextTests {
    @Test func readsBothSources() {
        #expect(ContextUse(line: "115692 1000000\n")?.percent == 12)
        #expect(ContextUse(line: "") == nil && ContextUse(line: "5 0") == nil)
        let result = #"{"type":"result","usage":{"input_tokens":2,"cache_creation_input_tokens":3730,"cache_read_input_tokens":649,"output_tokens":14},"modelUsage":{"m":{"contextWindow":1000000}}}"#
        #expect(ContextUse(result: Data(result.utf8)) == ContextUse(tokens: 4395, window: 1_000_000))
        #expect(ContextUse(result: Data(#"{"type":"assistant"}"#.utf8)) == nil)
    }
    @Test func outlookWorsensAsItFills() {
        #expect([10, 30, 60, 90, 120].map { ContextUse(tokens: $0, window: 100)!.outlook }
            == ["Sharp", "Steady", "May miss details", "May lose track", "May lose track"])
        #expect(ContextUse(tokens: 120, window: 100)!.percent == 100)
    }
}

@Suite struct LimitTests {
    let text = """
    You are currently using your subscription to power your Claude Code usage

    Current session: 10% used · 1h 8m of 5h · resets Dec 27 at 2pm (Asia/Kuala_Lumpur)
    Current week (all models): 99% used · day 7 of 7 · resets Dec 28 at 7pm (Asia/Kuala_Lumpur)
    Current week (Opus): 3% used
      48%  Start fresh when you switch tasks
    """
    @Test func readsUsage() {
        let today = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 27))!
        let limits = PlanLimits(usage: text, today: today)
        #expect(limits?.limits == [.init(name: "5-hour", percent: 10, resets: "2pm"), .init(name: "Weekly", percent: 99, resets: "Dec 28 at 7pm"),
                                   .init(name: "Opus weekly", percent: 3, resets: "")])
        #expect(limits?.tightest.name == "Weekly")
        #expect(PlanLimits(usage: "Not signed in") == nil)
    }
    @Test func warnsBeforeTheLimit() {
        let at = { (percent: Int) in PlanLimits(usage: "Current session: \(percent)% used")?.warning }
        #expect([89, 90, 99, 100].map(at) == [nil, "Call may drop soon", "Call may drop soon", "Limit reached"])
    }
}

@Suite struct StatsNoteTests {
    let context = ContextUse(tokens: 15, window: 100)
    private func plan(_ session: Int, _ week: Int) -> PlanLimits?? {
        .some(PlanLimits(usage: "Current session: \(session)% used\nCurrent week (all models): \(week)% used · resets 7pm"))
    }
    @Test func saysWhatTheScreenShows() {
        #expect(StatsNote(context: context, limits: plan(10, 99))?.text
            == "[On screen now: your memory is 15% full (Sharp); plan limits used: 5-hour 10%, Weekly 99%; warning: Call may drop soon, resets 7pm]")
        #expect(StatsNote(context: nil, limits: .some(nil))?.text == "[On screen now: plan limits unavailable]")
        #expect(StatsNote(context: context, limits: nil)?.text == "[On screen now: your memory is 15% full (Sharp)]")
        #expect(StatsNote(context: nil, limits: nil) == nil)
    }
    @Test func smallStepsAreNotNews() {
        let told = StatsNote(context: context, limits: plan(10, 60))!
        #expect(told.isNews(since: nil))
        #expect(!told.isNews(since: told, question: "how much of my plan is used?")) // nothing new to say
        let little = StatsNote(context: context, limits: plan(14, 61))!
        #expect(!little.isNews(since: told, question: "what's for dinner?"))
        #expect(little.isNews(since: told, question: "how much of my plan is used?"))
        #expect(StatsNote(context: context, limits: plan(20, 60))!.isNews(since: told))
        #expect(!told.isNews(since: StatsNote(context: nil, limits: plan(10, 60)))) // the memory meter came later
        #expect(StatsNote(context: context, limits: plan(10, 91))!.isNews(since: StatsNote(context: context, limits: plan(10, 89))!)) // a warning
    }
}

@Suite struct TurnTests {
    @Test func endsAfterAPause() {
        var d = TurnDetector()
        d.update(text: "count one to five", at: 10)
        #expect(d.finishedText(at: 11) == nil)
        #expect(d.finishedText(at: 11.3) == "count one to five")
    }
    @Test func countsThePauseFromTheLastWord() {
        var d = TurnDetector(), patient = TurnDetector(patience: 0.6)
        d.update(text: "count one to five", isSettled: false, at: 10)
        #expect(d.finishedText(at: 12) == nil) // the words can still change
        d.update(text: "count one to five", spokenUntil: 11.1, isSettled: true, at: 12)
        #expect(d.finishedText(at: 12.2) == nil && d.finishedText(at: 12.35) == "count one to five")
        patient.update(text: "count one to five", spokenUntil: 11.1, isSettled: true, at: 12)
        #expect(patient.finishedText(at: 12.8) == nil && patient.finishedText(at: 12.95) != nil)
    }
    @Test func neverWaitsForeverForAFinalTranscript() {
        var d = TurnDetector()
        d.update(text: "hello there", isSettled: false, at: 10)
        #expect(d.finishedText(at: 13.4) == nil && d.finishedText(at: 13.6) == "hello there")
    }
    @Test func waitsWhenTheSentenceIsUnfinished() {
        var d = TurnDetector()
        d.update(text: "I went there and", at: 10)
        #expect(d.finishedText(at: 11.8) == nil)
        #expect(d.finishedText(at: 12.1) != nil)
    }
    @Test func waitsWhileSoundContinuesButNotForever() {
        var d = TurnDetector()
        for i in 0..<100 { d.update(level: 0.002, at: Double(i) / 10) }
        d.update(text: "hello there", at: 10)
        d.update(level: 0.1, at: 10.8)
        #expect(d.finishedText(at: 11.5) == nil)
        d.update(level: 0.1, at: 12.4)
        #expect(d.finishedText(at: 12.6) == "hello there")
    }
    @Test func silenceNeverFinishesATurn() {
        #expect(TurnDetector().finishedText(at: 100) == nil)
    }
}

@Suite struct ProtocolTests {
    @Test func parsesTextResultAndError() {
        let p = { (s: String) in ClaudeProtocol.parse(Data(s.utf8)) }
        #expect(p(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}"#) == .text("Hi"))
        #expect(p(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"x"}}}"#) == nil)
        #expect(p(#"{"type":"result","is_error":false,"result":"Hi"}"#) == .done)
        #expect(p(#"{"type":"result","is_error":true,"result":"Limit reached"}"#) == .failed("Limit reached"))
        guard case .failed(let signIn)? = p(#"{"type":"result","is_error":true,"result":"Not logged in · Please run /login"}"#) else { Issue.record("no error"); return }
        #expect(signIn.hasPrefix("Sign in with your own Claude account"))
        #expect(p("not json") == nil)
    }
    @Test func messageIsOneLineWithPicturesFirst() throws {
        let d = try ClaudeProtocol.userMessage(text: "a\nb", jpegs: [Data([1, 2])])
        #expect(d.filter { $0 == 0x0A }.count == 1 && d.last == 0x0A)
        let o = try JSONSerialization.jsonObject(with: d) as! [String: Any]
        let c = (o["message"] as! [String: Any])["content"] as! [[String: Any]]
        #expect(c.map { $0["type"] as! String } == ["image", "text"])
    }
    @Test func buffersPartialLines() {
        var b = LineBuffer()
        #expect(b.add(Data("ab".utf8)).isEmpty)
        #expect(b.add(Data("c\nde\nf".utf8)) == [Data("abc".utf8), Data("de".utf8)])
        #expect(b.add(Data("\n".utf8)) == [Data("f".utf8)])
    }
}

@Suite struct TagTests {
    @Test func takesTheTagOut() {
        let r = takeTags("[Camera off] Sure, it's off now.")
        #expect(r.tags == [.cameraOff] && r.text == "Sure, it's off now.")
        #expect(takeTags("[camera off]").text.isEmpty)
    }
    @Test func otherBracketsStay() {
        for text in ["Shall I turn the camera off?", "[camera on] Hello.", "[share window]", "It's a list [1, 2] of numbers.", "[timer: soon]", "[show:]"] {
            #expect(takeTags(text).tags.isEmpty)
            #expect(takeTags(text).text == text)
        }
    }
    @Test func readsTimers() {
        let tag = { (s: String) in takeTags("[timer: \(s)] On it.").tags.first }
        #expect(tag("10m pasta") == .timer(seconds: 600, name: "pasta"))
        #expect(tag("1h 30m") == .timer(seconds: 5400, name: ""))
        #expect(tag("90 seconds, soft eggs") == .timer(seconds: 90, name: "soft eggs"))
        #expect(tag("2 minutes 5 sec tea") == .timer(seconds: 125, name: "tea"))
        #expect(tag("5 sausages") == nil && tag("0m tea") == nil && tag("90000h") == nil)
        #expect(tag("off") == .timersOff)
    }
    @Test func textForTheScreenKeepsItsLinesAndBrackets() {
        let r = takeTags("It's up. [show: 1. Eggs\n2. Milk [2 litres]\n3. Tea.] Anything else?")
        #expect(r.tags == [.show("1. Eggs\n2. Milk [2 litres]\n3. Tea.")] && r.text == "It's up. Anything else?")
        #expect(takeTags("Here. [show: cut sho").tags == [.show("cut sho")]) // the reply was cut short
    }
    @Test func survivesStreaming() {
        var c = SentenceChunker()
        let deltas = ["On it. [ta", "sk: Run the tests. Then say what", " failed.] I'll tell you wh", "en it's done. "]
        let pieces = deltas.flatMap { c.add($0) } + [c.flush()].compactMap { $0 }
        #expect(pieces.flatMap { takeTags($0).tags } == [.task("Run the tests. Then say what failed.")])
        #expect(pieces.map { takeTags($0).text }.joined(separator: " ") == "On it. I'll tell you when it's done.")
    }
}

@Suite struct LookTests {
    @Test func mostTalkNeedsNoPicture() {
        for text in ["What's the capital of France?", "Thanks, that's great.", "Set a timer for ten minutes", "How are you today?", "Say that in fewer words", "Put a shopping list on my screen"] {
            #expect(Look(for: text, viewChanged: false) == .none, "\(text)")
        }
    }
    @Test func looksWhenTheyMeanSomethingVisible() {
        for text in ["What do you see?", "What's this?", "What colour is my shirt?", "Can you see me?", "How do I look?"] {
            #expect(Look(for: text, viewChanged: false) == .glance, "\(text)")
        }
        #expect(Look(for: "What's the capital of France?", viewChanged: true) == .glance)
    }
    @Test func looksCloselyWhenThereIsSomethingToRead() {
        for text in ["Can you read this label?", "What does it say?", "When does this expire?", "Scan this code", "Look closer"] {
            #expect(Look(for: text, viewChanged: false) == .closely, "\(text)")
        }
    }
}

@Suite struct PointerTests {
    @Test func pointingWordsNeedNoPicture() {
        for text in ["Where's my cursor?", "What does the button here do?"] {
            #expect(Look.isPointing(text), "\(text)")
            #expect(Look(for: text, viewChanged: false) == .none, "\(text)")
        }
        #expect(Look.isPointing("What's this?"))
        #expect(!Look.isPointing("Set a timer for ten minutes"))
    }
}

@Suite struct PlacementTests {
    let room = CGRect(x: 10, y: 30, width: 700, height: 400), size = CGSize(width: 200, height: 100)
    @Test func staysWhereItIsPut() {
        let put = CGPoint(x: 260, y: 180), share = Placement.share(origin: put, size: size, room: room)
        #expect(share == CGPoint(x: 0.5, y: 0.5))
        #expect(Placement.origin(share: share, size: size, room: room) == put)
    }
    @Test func keepsItsCorner() {
        let share = Placement.share(origin: CGPoint(x: 510, y: 330), size: size, room: room)
        let bigger = CGRect(x: 10, y: 30, width: 1000, height: 600), small = CGSize(width: 120, height: 30)
        #expect(Placement.origin(share: share, size: size, room: bigger) == CGPoint(x: 810, y: 530))
        #expect(Placement.origin(share: share, size: small, room: room) == CGPoint(x: 590, y: 400))
    }
    @Test func neverLeavesTheWindow() {
        #expect(Placement.share(origin: CGPoint(x: -500, y: 9000), size: size, room: room) == CGPoint(x: 0, y: 1))
        // There is no room at all, as before the window has its size.
        #expect(Placement.origin(share: CGPoint(x: 1, y: 1), size: size, room: .zero) == .zero)
        #expect(Placement.share(origin: CGPoint(x: 5, y: 5), size: size, room: .zero) == .zero)
    }
}

@Suite struct NameTests {
    @Test func hearsItsName() {
        #expect(NameGate.addressed("Hey, Claude, what time is it?") == "Hey, Claude, what time is it?")
        #expect(NameGate.addressed("What do you think, Claude?") != nil)
        #expect(NameGate.addressed("Okay, cloud, what's next?") != nil)
        for text in ["It's all stored in the cloud.", "What time is it?", "", "Pass me the salt. Thanks."] { #expect(NameGate.addressed(text) == nil, "\(text)") }
    }
    @Test func leavesOutWhatWasSaidBefore() {
        #expect(NameGate.addressed("And now the news. It rose 3.5 percent. Claude, turn that into miles. Please.") == "Claude, turn that into miles. Please.")
        #expect(NameGate.addressed("It's 3.5 miles, Claude.") == "It's 3.5 miles, Claude.")
    }
    @Test func onlyItsNameOrStopInterruptsInAFullRoom() {
        let reply = "The recipe needs two eggs and some flour."
        #expect(EchoFilter.interruption(in: words("did anyone feed the dog"), speaking: reply, onlyStopWords: true) == nil)
        #expect(EchoFilter.interruption(in: words("the recipe claude how many"), speaking: reply, onlyStopWords: true) == 2)
    }
}

@Suite struct LogTests {
    @Test func joinsRepliesAndKeepsTheEnd() {
        var log = CallLog()
        log.add(.you, "What's the"); log.takeBackQuestion(); log.add(.you, "What's the time?")
        log.add(.claude, "It's two."); log.add(.claude, "Anything else?")
        #expect(log.text() == "You: What's the time?\nClaude: It's two. Anything else?")
        #expect(log.text(limit: 40) == "(The start is left out.)\nClaude: It's two. Anything else?")
        log.takeBackQuestion()
        #expect(log.text().hasPrefix("You: What's the time?")) // already answered
    }
}

@Suite struct DeskTests {
    @Test func answersOnlyTheNewestTurn() {
        var d = ReplyDesk(takesJobs: false)
        _ = d.send(); d.cancel(); let two = d.send()
        #expect(d.take(1, moreFollows: false) == .outdated)
        #expect(d.isWaiting && d.take(two, moreFollows: false) == .answer && !d.isWaiting)
    }
    @Test func aStoppedAnswerIsNotSpoken() {
        var d = ReplyDesk(takesJobs: false)
        let one = d.send(); d.cancel()
        #expect(d.take(one, moreFollows: false) == .outdated)
    }
    @Test func speaksAgainAfterWorkEvenIfTheyKeptTalking() {
        var d = ReplyDesk(takesJobs: false)
        let one = d.send()
        #expect(d.take(one, moreFollows: true) == .answer && d.isWorking)
        _ = d.send() // they said something else meanwhile
        #expect(d.take(one, moreFollows: false) == .news && !d.isWorking)
        #expect(d.isWaiting) // the second question still needs its answer
        #expect(d.take(2, moreFollows: false) == .answer)
    }
    @Test func canSpeakUpInASilence() {
        var d = ReplyDesk(takesJobs: false)
        #expect(d.take(0, moreFollows: false) == .news) // before they have said anything
        let one = d.send(); _ = d.take(one, moreFollows: false)
        #expect(d.take(one, moreFollows: false) == .news)
        #expect(d.take(9, moreFollows: false) == .outdated)
    }
    @Test func jobsAreAnsweredWithoutWaiting() {
        var d = ReplyDesk(takesJobs: true)
        let one = d.send(); let two = d.send()
        #expect(!d.isWaiting && d.isWorking)
        #expect(d.take(one, moreFollows: false) == .news && d.isWorking)
        #expect(d.take(two, moreFollows: true) == .news && d.isWorking)
        #expect(d.take(two, moreFollows: false) == .news && !d.isWorking)
    }
}
