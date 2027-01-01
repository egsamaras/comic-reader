import Testing
import AppKit
import VisionKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// A click on a balloon enlarges it. Drawn pages with real lettering, real text recognition and real mouse events.
extension PanelModeTests {
    /// 1600 x 2400: a balloon high up, a small one near the right edge, a caption, lettering on open art, and a plain white circle.
    private static let speech = CGRect(x: 500, y: 300, width: 520, height: 300), small = CGRect(x: 1370, y: 1150, width: 200, height: 110), caption = CGRect(x: 100, y: 1700, width: 620, height: 130), circle = CGRect(x: 300, y: 1100, width: 260, height: 260)
    private static func art(_ n: Int, turned: Bool = false) -> Data {
        let c = CGContext(data: nil, width: 1600, height: 2400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.translateBy(x: 0, y: 2400); c.scaleBy(x: 1, y: -1)
        let g = CGGradient(colorsSpace: nil, colors: [CGColor(srgbRed: 0.25, green: 0.45, blue: 0.65, alpha: 1), CGColor(srgbRed: 0.75, green: 0.5, blue: 0.3, alpha: 1)] as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 300, y: 2400), options: [])
        func write(_ s: String, _ size: CGFloat, _ mid: CGPoint) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.boldSystemFont(ofSize: size)])), w = CTLineGetTypographicBounds(line, nil, nil, nil)
            c.saveGState(); c.translateBy(x: mid.x - w / 2, y: mid.y + size * 0.35); c.scaleBy(x: 1, y: -1); c.textPosition = .zero; CTLineDraw(line, c); c.restoreGState()
        }
        c.setLineWidth(5); c.setStrokeColor(.black); c.setFillColor(.white)
        for r in [speech, small, circle] { c.fillEllipse(in: r); c.strokeEllipse(in: r) }
        write("PAGE \(n) IS WHERE", 38, CGPoint(x: speech.midX, y: speech.midY - 48)); write("THE STORY REALLY", 38, CGPoint(x: speech.midX, y: speech.midY)); write("BEGINS", 38, CGPoint(x: speech.midX, y: speech.midY + 48))
        write("OVER HERE!", 22, CGPoint(x: small.midX, y: small.midY))
        c.setFillColor(CGColor(srgbRed: 1, green: 0.93, blue: 0.6, alpha: 1)); c.fill(caption); c.stroke(caption)
        write("MEANWHILE, BY THE HARBOUR", 34, CGPoint(x: caption.midX, y: caption.midY))
        var image = c.makeImage()!
        if turned {   // lying on its side in the file
            let t = CGContext(data: nil, width: 2400, height: 1600, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            t.translateBy(x: 2400, y: 0); t.rotate(by: .pi / 2); t.draw(image, in: CGRect(x: 0, y: 0, width: 1600, height: 2400)); image = t.makeImage()!
        }
        return Fixtures.encode(image, as: .png)
    }
    private func openArt(turned: Bool = false) async throws {
        try Fixtures.zip((1...4).map { .init("p\($0).png", Self.art($0, turned: turned)) }).write(to: folder.appendingPathComponent("B 1.cbz"))
        try await open("B 1.cbz")
        #expect(await model.lettering(on: 0) != nil)
        for n in 1...2 { try await wait("page \(n)") { model.loader?.page(n) != nil }; _ = await model.lettering(on: n) }
    }
    private func part(_ r: CGRect) -> CGRect { CGRect(x: r.minX / 1600, y: r.minY / 2400, width: r.width / 1600, height: r.height / 2400) }
    private func middle(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX / 1600, y: r.midY / 2400) }
    private func settled() async throws { try await wait("the balloon") { !view.enlarger.isLooking } }
    /// Where part of the page is on screen, and what the enlarged balloon should have grown from.
    private func grownFrom(_ r: CGRect, page: Int = 0) -> Bool {
        guard let p = view.enlarger.place else { return false }
        let home = view.viewport.onScreen(model.sheet.place(part(r), on: page)), k = p.width / home.width
        return k > 1.24 && abs(p.width / p.height / (home.width / home.height) - 1) < 0.06 && CGRect(x: 0, y: 0, width: 900, height: 700).contains(p)
    }

    @Test func aClickEnlargesABalloonAndAnotherPutsItBack() async throws {
        try await openArt()
        mouse([middle(Self.speech)]); try await settled()
        #expect(grownFrom(Self.speech) && view.enlarger.isShown)
        #expect(view.enlarger.pictureWidth > 500, "sharper than on the page: \(view.enlarger.pictureWidth)")
        snapshot("balloon enlarged")
        #expect(view.hitTest(view.convert(CGPoint(x: 450, y: 350), to: view.superview)) === view, "the text behind it is out of reach")
        mouse([middle(Self.speech)]); try await settled()
        #expect(!view.enlarger.isShown)

        mouse([middle(Self.caption)]); try await settled(); #expect(grownFrom(Self.caption)); snapshot("caption enlarged")
        // Straight from one to the next, which is at the edge of the page.
        mouse([middle(Self.small)]); try await settled(); #expect(grownFrom(Self.small)); snapshot("small balloon enlarged")
        // The art has nothing to enlarge, and neither has a balloon without words.
        for p in [middle(Self.circle), CGPoint(x: 0.5, y: 0.95)] { mouse([p]); try await settled(); #expect(!view.enlarger.isShown) }
        // A drag is not a click.
        mouse([middle(Self.speech), CGPoint(x: 0.6, y: 0.4)]); try await settled(); #expect(!view.enlarger.isShown)
    }

    /// On the letters the mouse belongs to the selectable text, so these go the whole way round: into the event queue and out again.
    @Test(.enabled(if: ImageAnalyzer.isSupported)) func aClickOnTheLettersEnlargesAndADragSelects() async throws {
        try await openArt()
        try await wait("text") { !view.text.overlays[0].isHidden && view.text.overlays[0].analysis != nil }
        func isOnText(_ p: CGPoint) -> Bool { view.hitTest(view.convert(p, to: view.superview)).map { $0 !== view } ?? false }
        let line = view.viewport.onScreen(part(CGRect(x: Self.speech.midX - 180, y: Self.speech.midY - 20, width: 360, height: 40)))
        let spots = stride(from: line.minX, to: line.maxX, by: 2).flatMap { x in stride(from: line.minY, to: line.maxY, by: 2).map { CGPoint(x: x, y: $0) } }.filter(isOnText)
        let hasLetters = !spots.isEmpty
        try #require(hasLetters, "somewhere on the lettering")
        let letters = spots[0]
        /// True if the press was taken for a click on a balloon, and not left for the text.
        func press(_ rest: [(NSEvent.EventType, CGFloat)], clicks: Int = 1) -> Bool {
            func event(_ type: NSEvent.EventType, _ dx: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: letters.x + dx, y: letters.y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            }
            var queue = rest.map { event($0.0, $0.1) }
            return view.pressed(event(.leftMouseDown, 0), in: window) { _, take in take && !queue.isEmpty ? queue.removeFirst() : queue.first } == nil
        }
        let dragged = press([(.leftMouseDragged, 1), (.leftMouseDragged, 30), (.leftMouseUp, 60)]), held = press([]), twice = press([(.leftMouseUp, 0)], clicks: 2)
        #expect(!dragged && !held && !twice, "these are for the text")
        try await settled()
        #expect(!view.enlarger.isShown)
        let clicked = press([(.leftMouseDragged, 1), (.leftMouseUp, 1)])   // with the little shake a finger has
        #expect(clicked)
        try await settled()
        #expect(view.enlarger.isShown && grownFrom(Self.speech))
    }

    /// Just after the app is installed macOS needs up to a minute before it can read, and it can fail while the screen is locked.
    @Test func lateAndFailedReadingsAreNoDeadEnd() async throws {
        try await openArt()
        let p = view.viewport.onScreen(part(Self.speech)), known = try #require(model.playback.words[0] ?? nil)
        model.playback.words[0] = .some(nil)
        view.enlarge(at: CGPoint(x: p.midX, y: p.midY)); try await settled()
        #expect(view.enlarger.isShown, "a failed reading is done again")
        view.enlarger.close(animated: false)

        func slowly() { model.playback.words[0] = nil; model.playback.readings[0] = Task { try? await Task.sleep(for: .seconds(1.5)); return known } }
        slowly(); view.enlarge(at: CGPoint(x: p.midX, y: p.midY))
        #expect(view.enlarger.note.isHidden, "not for a moment's wait")
        try await wait("the note") { !view.enlarger.note.isHidden }
        #expect(view.bounds.contains(view.enlarger.note.frame))
        snapshot("enlarge-waiting")
        try await settled()
        #expect(view.enlarger.isShown && view.enlarger.note.isHidden)
        view.enlarger.close(animated: false)

        slowly(); view.enlarge(at: CGPoint(x: p.midX, y: p.midY))
        try await wait("the note") { !view.enlarger.note.isHidden }
        view.enlarger.cancel()
        #expect(view.enlarger.note.isHidden && !view.enlarger.isLooking)
        try await Task.sleep(for: .seconds(1.6))
        #expect(!view.enlarger.isShown, "given up")
    }

    @Test func everythingElsePutsItBackToo() async throws {
        try await openArt()
        func up() async throws { mouse([middle(Self.speech)]); try await settled(); #expect(view.enlarger.isShown) }
        try await up(); key("\u{1b}"); #expect(!view.enlarger.isShown && model.page == 0)
        try await up(); key(right); #expect(!view.enlarger.isShown && model.page == 1, "the key does its work as well")
        try await up(); swipe(-300); #expect(!view.enlarger.isShown && model.page == 2)
        key(home); try await wait("page") { model.loader?.page(0) != nil }
        try await up(); model.zoomStep(in: true); #expect(!view.enlarger.isShown); key("0")
        try await up(); window.setContentSize(CGSize(width: 1000, height: 640)); #expect(!view.enlarger.isShown); window.setContentSize(CGSize(width: 900, height: 700))
        for k in ["p", "e", "c", "l", "r", "d"] {
            try await wait("page") { model.loader?.page(model.page) != nil }
            try await up(); key(k); #expect(!view.enlarger.isShown, "\(k)")
            if k == "l" { view.keyUp(with: NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "l", charactersIgnoringModifiers: "l", isARepeat: false, keyCode: 0)!) }
            else if k == "c" { model.pause(); if model.panelMode { key("p") } } else if k == "r" { key("r", .shift); _ = await model.lettering(on: 0) } else { key(k) }
        }
        // Gone before it is even found.
        mouse([middle(Self.speech)]); key(right); try await settled(); #expect(!view.enlarger.isShown && model.page != 0)
        // Nothing while panels are edited, and nothing once it is switched off.
        key(home); key("e"); mouse([middle(Self.speech)]); try await settled(); #expect(!view.enlarger.isShown); key("e")
        UserDefaults.standard.set(false, forKey: Prefs.enlarge); defer { UserDefaults.standard.set(true, forKey: Prefs.enlarge) }
        mouse([middle(Self.speech)]); try await settled(); #expect(!view.enlarger.isShown)
    }

    @Test func enlargesInPairsPanelsAndTurnedPages() async throws {
        try await openArt()
        key("d"); try await wait("pairs") { model.pairs != nil }
        model.go(to: 1); try await wait("both") { model.sheet.isPair && model.sheet.pages.allSatisfy { model.loader?.page($0) != nil } }
        for n in model.sheet.pages {
            _ = await model.lettering(on: n)
            let p = model.sheet.place(part(Self.speech), on: n)
            mouse([CGPoint(x: p.midX, y: p.midY)]); try await settled()
            #expect(grownFrom(Self.speech, page: n) && view.enlarger.spot?.page == n)
        }
        snapshot("balloon enlarged in a pair")
        key("d")
        // A comic whose pages lie on their side, turned upright by the reader.
        try await openArt(turned: true)
        for _ in 0..<1 { key("r") }
        try await wait("turned") { model.loader?.page(0) != nil && view.viewport.pageSize.height > view.viewport.pageSize.width }
        _ = await model.lettering(on: 0)
        mouse([middle(Self.speech)]); try await settled()
        #expect(view.enlarger.isShown && view.enlarger.place.map { $0.width > $0.height * 1.4 } == true)
        snapshot("balloon enlarged on a turned page")
    }
}
