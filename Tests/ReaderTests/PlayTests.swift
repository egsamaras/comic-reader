import Testing
import AppKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Cinema mode. Time is handed to the reader by the test, so nothing waits for real seconds to pass.
extension PanelModeTests {
    /// Plays with the clock in the test's hands.
    private func playByHand() { model.play(); model.playback.ticker?.cancel() }
    /// Lets the current step's time run out.
    private func finishStep() async throws {
        try await wait("page \(model.page)") { model.steps != nil && (model.loader!.page(model.page) != nil || model.loader!.hasFailed(model.page)) }
        model.tick(200)
    }
    /// Takes up to a minute the first time the tests run on a Mac, while macOS gets its text recognition ready.
    private func wordsKnown() async throws {
        for _ in 0..<9000 { if model.playback.words[0] != nil { return }; try await Task.sleep(for: .milliseconds(10)) }
        Issue.record("no words")
    }
    private func scroll(_ phase: Int64, _ dx: Int32) {
        let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0)!
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1); e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        view.scrollWheel(with: NSEvent(cgEvent: e)!)
    }

    @Test func playsEveryStepAndStopsAtTheEndWithTheNextComic() async throws {
        try await start(); playByHand()
        var seen = [at]
        while model.isPlaying, seen.count < 20 { try await finishStep(); if model.isPlaying { try await wait("panels") { model.steps != nil }; seen.append(at) } }
        #expect(seen == ["0.0", "0.1", "0.2", "1w", "2.0", "2.1", "2.2", "3w", "4w", "5.0", "5.1", "5.2"])
        #expect(!model.isPlaying && at == "5.2" && model.offer != nil && model.playback.awake == nil)
    }

    @Test func playTurnsPanelModeOnAndPausingStaysThere() async throws {
        try await open()
        key("c"); model.playback.ticker?.cancel()
        #expect(model.isPlaying && model.panelMode && model.playback.awake != nil)
        try await wait("panels") { model.steps != nil }
        try await finishStep(); #expect(at == "0.1")
        key("c")
        #expect(!model.isPlaying && model.panelMode && at == "0.1" && model.playback.awake == nil)
        model.tick(200); #expect(at == "0.1", "a paused comic stays put")
    }

    @Test func anyKeyClickOrSwipeOnlyPauses() async throws {
        try await start(); key(right); #expect(at == "0.1")
        for (name, stop) in [("arrow", { key(right) }), ("space", { key(" ") }), ("escape", { key("\u{1b}") }), ("P", { key("p") }), ("edit", { key("e") }), ("click", { mouse([CGPoint(x: 0.5, y: 0.5)]) }), ("swipe", { swipe(-300) })] as [(String, () -> Void)] {
            playByHand(); #expect(model.isPlaying)
            stop()
            #expect(!model.isPlaying && at == "0.1" && model.panelMode && model.edit == nil, "\(name)")
        }
        swipe(-300); #expect(at == "0.2", "the next swipe works as usual")
        key(left); #expect(at == "0.1")
        // Fingers resting on the trackpad are not a swipe.
        playByHand(); scroll(1, 0); scroll(2, 1); #expect(model.isPlaying); model.pause()
    }

    @Test func aKeyHeldDownDoesNotRunOn() async throws {
        try await start(); playByHand()
        func held(_ c: String, again: Bool) { view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: again, keyCode: 0)!) }
        held(right, again: false); held(right, again: true); held(right, again: true)
        #expect(at == "0.0" && !model.isPlaying)
        held(right, again: false); held(right, again: true); #expect(at == "0.2", "afterwards holding works as before")
    }

    @Test func paceKeysKeepItPlaying() async throws {
        UserDefaults.standard.removeObject(forKey: Prefs.cinemaPace); defer { UserDefaults.standard.removeObject(forKey: Prefs.cinemaPace) }
        try await start(); playByHand()
        try await wordsKnown()
        model.tick(0); let normal = model.playback.planned
        key("."); #expect(Prefs.pace == 1.25 && model.isPlaying); model.tick(0); #expect(model.playback.planned < normal)
        key(","); key(","); #expect(Prefs.pace == 0.75 && model.isPlaying); model.tick(0); #expect(model.playback.planned > normal)
        #expect(Prefs.paceText(0.75) == "0.75×" && Prefs.paceText(1) == "1×")
    }

    @Test func waitsForPanelsAndForThePicture() async throws {
        gate.isOpen = false
        try await open(); playByHand()
        model.tick(200); model.tick(200)
        #expect(at == "0w" && model.isPlaying && model.playback.spent == 0, "no time passes while panels are being found")
        gate.isOpen = true
        try await wait("panels") { model.steps != nil }
        #expect(at == "0.0" && model.isPlaying)
        try await finishStep(); #expect(at == "0.1")
    }

    @Test func buttonsStepWithoutStopping() async throws {
        try await start(); playByHand()
        model.tick(1); model.next()
        #expect(at == "0.1" && model.isPlaying && model.playback.spent == 0, "the new panel gets its whole time")
        model.rotate(1); #expect(at == "0.1" && model.isPlaying)
        model.toggleDirection(); #expect(model.isPlaying)
        model.go(to: 2); #expect(model.page == 2 && model.isPlaying)
        model.toggleEdit(); #expect(!model.isPlaying && model.edit != nil); model.toggleEdit()
        playByHand(); model.togglePanelMode(); #expect(!model.isPlaying && !model.panelMode)
    }

    @Test func openingAnotherComicStopsIt() async throws {
        try await start(); playByHand()
        try await open("A 2.cbz")
        #expect(!model.isPlaying && model.playback.awake == nil)
    }

    @Test func playsAPairPageByPage() async throws {
        try await start(); model.toggleDouble(); try await wait("pairs") { model.pairs != nil }
        model.go(to: 1); playByHand()
        #expect(model.sheet.pages == [1, 2] && at == "1w")
        var seen: [String] = []
        for _ in 0..<4 { try await finishStep(); seen.append(at) }
        #expect(seen == ["2.0", "2.1", "2.2", "3w"] && model.isPlaying)
    }

    @Test func wordsDecideHowLongAPanelStays() async throws {
        // One wordy panel and one silent one, side by side.
        func page() -> CGImage {
            let c = CGContext(data: nil, width: 800, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 800, height: 1200))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false); defer { NSGraphicsContext.current = nil }
            let line = "THE LAMP HAS BURNED EVERY NIGHT SINCE THE SHIP WENT DOWN"
            for i in 0..<4 { (line as NSString).draw(at: CGPoint(x: 60, y: 900 + 50 * i), withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black]) }
            return c.makeImage()!
        }
        try Fixtures.zip([.init("p1.png", Fixtures.encode(page(), as: .png))]).write(to: folder.appendingPathComponent("Words.cbz"))
        try await open("Words.cbz"); model.togglePanelMode(); try await wait("panels") { model.steps != nil }
        for r in [Rotation.none, .right] {
            if r != .none { model.rotate(1); model.go(to: 0) }
            playByHand()
            try await wordsKnown()
            model.tick(0); let wordy = model.playback.planned
            try await finishStep(); model.tick(0); let silent = model.playback.planned
            #expect(at == "0.1" && wordy > 12 && abs(silent - 2.5 - ReaderModel.glide) < 0.01, "\(r): \(wordy) and \(silent) seconds")
            model.pause()
        }
    }
}
