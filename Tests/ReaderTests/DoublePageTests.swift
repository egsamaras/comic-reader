import Testing
import AppKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Double-page mode, alone and together with panel mode, driven by real events.
extension PanelModeTests {
    /// Pages 1–9 as pairs: 1 | 2 | 3 4 | 5 (wide) | 6 7 | 8 9. Page 3 has panels it is unsure about, page 9 cannot be read.
    func openPairs(panels: Bool = false) async throws {
        let sizes = [(800, 1200), (800, 1200), (790, 1200), (800, 1200), (1600, 1200), (800, 1200), (800, 1000), (800, 1200)]
        try Fixtures.zip(sizes.enumerated().map { .init("p\($0.offset + 1).jpg", Fixtures.page($0.offset + 1, width: $0.element.0, height: $0.element.1)) } + [.init("p9.jpg", Data("broken".utf8))])
            .write(to: folder.appendingPathComponent("B 1.cbz"))
        try await open("B 1.cbz")
        key("d"); try await wait("pairs") { model.pairs != nil }
        if panels { key("p"); try await wait("panels") { model.steps != nil } }
    }
    var showing: [Int] { model.sheet.pages.map { $0 + 1 } }
    func sharp() async throws { try await wait("pages") { model.sheet.pages.allSatisfy { model.loader!.page($0) != nil || model.loader!.hasFailed($0) } && !model.loader!.usage.busy }; try await Task.sleep(for: .milliseconds(30)) }

    @Test func pairsTurnTogether() async throws {
        try await openPairs()
        var seen = [showing]
        for _ in 0..<5 { key(right); seen.append(showing) }
        #expect(seen == [[1], [2], [3, 4], [5], [6, 7], [8, 9]])
        try await sharp(); snapshot("pair damaged")
        for want in seen.dropLast().reversed() { swipe(300); #expect(showing == want) }
        key(right); key(right); try await sharp(); snapshot("pair")
        key(right); try await sharp(); snapshot("pair wide"); key(right); try await sharp(); snapshot("pair uneven")
        key(end); #expect(showing == [8, 9])
        key(right); #expect(model.offer?.step == 1)
    }

    @Test func switchingKeepsThePlace() async throws {
        try await openPairs()
        model.go(to: 3); #expect(showing == [3, 4])
        key("d"); #expect(showing == [4])
        key("d"); #expect(showing == [3, 4])
        key("s"); #expect(showing == [4] && model.page == 3)      // now 2 3 | 4 | 5
        key(left); #expect(showing == [2, 3])
        key("s"); #expect(showing == [2] && model.page == 1)
        for m in ["1", "2", "3", "4", "1"] { key(m); #expect(showing == [2]) }
        key(right); key("3"); #expect(showing == [3, 4] && abs(view.viewport.size.width - 900) < 1)
    }

    @Test func pairsAreRemembered() async throws {
        try await openPairs()
        model.go(to: 5); key("s"); #expect(showing == [6])
        key(right); #expect(showing == [7, 8])
        model.saveNow()
        let data = folder.appendingPathComponent("data")
        let again = ReaderModel(store: ProgressStore(folder: data), panelStores: PanelStores(folder: data)) { _ in throw ComicError.noPages }
        again.open(folder.appendingPathComponent("B 1.cbz"))
        try await wait("reopen") { again.comic != nil }
        #expect(again.double && again.sheet.pages == [6, 7])      // known at once, without measuring again
        key("s"); key(end); model.saveNow()
        #expect(ProgressStore(folder: data).load(model.comic!.key)?.isFinished == true)
        model.previous(); model.saveNow()
        #expect(ProgressStore(folder: data).load(model.comic!.key)?.isFinished == false)
    }

    @Test func panelsRunAcrossThePair() async throws {
        try await openPairs(panels: true)
        var seen = [at], sheets = [showing]
        while seen.count < 40, model.offer == nil {
            key(right); if model.offer != nil { break }
            try await wait("panels of \(model.page)") { model.steps != nil }
            seen.append(at); sheets.append(showing)
            if at == "3.1" { try await sharp(); snapshot("pair panel") }
            if at == "2w" { #expect(lit(model.sheet.parts[0], fill: 1)); try await sharp(); snapshot("pair one page") }
        }
        // The same steps as one page at a time, so nothing is skipped; only what surrounds them differs.
        #expect(seen == ["0.0", "0.1", "0.2", "1.0", "1.1", "1.2", "2w", "3.0", "3.1", "3.2", "4w", "5.0", "5.1", "5.2", "6.0", "6.1", "6.2", "7.0", "7.1", "7.2", "8w"])
        #expect(sheets[6] == [3, 4] && sheets[9] == [3, 4] && sheets[14] == [6, 7])
        model.offer = nil
        var back = [at]
        while back.count < seen.count { key(left); back.append(at) }
        #expect(back == seen.reversed())
    }

    @Test func zoomingOutShowsBothPages() async throws {
        try await openPairs(panels: true)
        model.go(to: 3); try await wait("both") { model.steps != nil && model.finder?.steps(2) != nil }
        #expect(at == "3.0" && lit(model.sheet.place(Self.three[0], on: 3)))
        key("z"); #expect(model.peeking && view.viewport.focus == ReaderModel.wholePage); snapshot("pair zoomed out")
        key("z"); #expect(!model.peeking && at == "3.0")
        key(left); #expect(at == "2w")
        key("z"); #expect(model.peeking && view.viewport.focus == ReaderModel.wholePage)
        key(right); #expect(at == "3.0" && !model.peeking)
        key(pageDown); #expect(showing == [5])
        key("z"); #expect(!model.peeking)      // the whole page is showing already
    }

    @Test func wholePageFirstShowsThePairOnce() async throws {
        UserDefaults.standard.set(true, forKey: Prefs.panelWholeFirst)
        defer { UserDefaults.standard.set(false, forKey: Prefs.panelWholeFirst) }
        try await openPairs(panels: true)
        model.go(to: 5); try await wait("both") { model.steps != nil && model.finder?.steps(6) != nil }
        #expect(at == "5w" && view.viewport.focus == ReaderModel.wholePage)
        var seen: [String] = []
        for _ in 0..<6 { key(right); seen.append(at) }
        #expect(seen == ["5.0", "5.1", "5.2", "6.0", "6.1", "6.2"])
        for _ in 0..<6 { key(left) }
        #expect(at == "5w" && view.viewport.focus == ReaderModel.wholePage)
    }

    @Test func editingShowsOnePageOfThePair() async throws {
        try await openPairs(panels: true)
        model.go(to: 3); try await wait("both") { model.steps != nil && model.finder?.steps(2) != nil }
        key("e")
        #expect(showing == [4] && model.edit?.panels == Self.three)
        try await sharp(); snapshot("pair editing")
        key("d"); key("s"); #expect(model.double && showing == [4])
        mouse([CGPoint(x: 0.7, y: 0.6)]); key("\u{7f}")
        key(left); #expect(showing == [3] && model.editSource == .unsure)
        key("\r"); key("\r")
        #expect(model.edit == nil && showing == [3, 4] && at == "2.0")
        key(right); key(right); key(right); #expect(at == "3.0")
        key(right); key(right); #expect(at == "4w")      // the deleted panel is gone
    }

    @Test func pagesStayReadableWhileMeasuring() async throws {
        try await open("A 1.cbz")
        key("d")
        #expect(model.double && model.pairs == nil && showing == [1])
        key("s"); key(right); key(right); #expect(model.page == 2)
        try await wait("pairs") { model.pairs != nil }
        #expect(showing == [2, 3] && model.page == 2)
    }

    @Test func theNextComicCarriesOnInPairs() async throws {
        try await open("A 1.cbz"); key("d"); try await wait("pairs") { model.pairs != nil }
        try await open("A 2.cbz")
        #expect(model.double); try await wait("pairs") { model.pairs != nil }
        #expect(showing == [1]); key(right); #expect(showing == [2])
    }

    @Test func loupeCrossesTheSeam() async throws {
        try await openPairs(); model.go(to: 5); try await sharp()
        view.pointerForTesting = CGPoint(x: view.viewport.onScreen(model.sheet.parts[1]).minX, y: 330)
        key("l"); try await sharp(); snapshot("pair loupe")
    }
}

import SwiftUI
extension PanelModeTests {
    @Test func titlesStayWithinTheBar() {
        #expect(AboveBar.left(200, width: 100, within: 400) == 150)
        #expect(AboveBar.left(20, width: 100, within: 400) == 0 && AboveBar.left(390, width: 100, within: 400) == 300)
    }

    /// Titles leave the bar's size alone, whichever button they are for.
    @Test func titlesDoNotMoveTheBar() async throws {
        try await openPairs(panels: true); model.go(to: 3); try await wait("panels") { model.steps != nil }
        for (name, compact, hovered) in [("full", false, ["chevron.left", "page", "arrow.up.and.down", "rotate.left", "book", "arrow.left.arrow.right", "arrow.up.left.and.arrow.down.right"]), ("compact", true, ["chevron.left", "viewfinder", "arrow.up.left.and.arrow.down.right"])] {
            let bare = NSHostingView(rootView: ControlBar(model: model, compact: compact)).fittingSize
            for id in hovered {
                let host = NSHostingView(rootView: ControlBar(model: model, compact: compact, hovered: id).padding(.top, 50).padding(10).background(Color.gray).environment(\.colorScheme, .dark))
                #expect(host.fittingSize == CGSize(width: bare.width + 20, height: bare.height + 70), "a title must not move or widen the bar")
                let win = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                win.isReleasedWhenClosed = false; win.contentView = host; host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(150))
                if let out = ProcessInfo.processInfo.environment["SNAPSHOTS"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("title \(name) \(id).png"))
                }
            }
        }
    }

    /// Pointer events sent to the bar's own window, so the real pointer is left alone.
    @Test func titlesFollowThePointer() async throws {
        try await openPairs(panels: true); model.go(to: 3); try await wait("panels") { model.steps != nil }
        let host = NSHostingView(rootView: ControlBar(model: model).padding(.top, 50).environment(\.colorScheme, .dark)), size = host.fittingSize
        let win = NSWindow(contentRect: CGRect(origin: CGPoint(x: -3000, y: -3000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; win.contentView = host; win.acceptsMouseMovedEvents = true; win.orderFrontRegardless(); defer { win.close() }
        // macOS does not pass made-up events on to tracking areas, so hand them over directly.
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        func send(_ kind: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) {
            let at = CGPoint(x: x, y: y), now = ProcessInfo.processInfo.systemUptime, n = win.windowNumber
            for area in all(host).flatMap(\.trackingAreas) {
                guard let owner = area.owner as? NSResponder else { continue }
                if kind == .mouseMoved { owner.mouseMoved(with: NSEvent.mouseEvent(with: kind, location: at, modifierFlags: [], timestamp: now, windowNumber: n, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!); continue }
                let e = NSEvent.enterExitEvent(with: kind, location: at, modifierFlags: [], timestamp: now, windowNumber: n, context: nil, eventNumber: 0, trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil)!
                if kind == .mouseEntered { owner.mouseEntered(with: e) } else { owner.mouseExited(with: e) }
            }
        }
        func picture() async throws -> Data {
            try await Task.sleep(for: .milliseconds(300))
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            return rep.representation(using: .png, properties: [:])!
        }
        let mid = (size.height - 50) / 2, away = try await picture()
        send(.mouseEntered, size.width - 29, mid); let last = try await picture()
        send(.mouseMoved, size.width * 0.431, mid); let dimmed = try await picture()
        send(.mouseMoved, size.width / 2, size.height - 2); let above = try await picture()
        send(.mouseMoved, size.width - 29, mid); let again = try await picture()
        send(.mouseExited, size.width / 2, size.height + 40); let after = try await picture()
        if let out = ProcessInfo.processInfo.environment["SNAPSHOTS"] { for (n, d) in [("away", away), ("last", last), ("dimmed", dimmed), ("above", above), ("after", after)] { try d.write(to: URL(fileURLWithPath: out).appendingPathComponent("hover \(n).png")) } }
        #expect(last != away && dimmed != away && dimmed != last)
        #expect(above == away, "over the page, just above the bar")
        #expect(again == last && after == away, "out of the window")
    }

    /// The controls must fit the smallest window with every button showing.
    @Test func controlsFitTheSmallestWindow() async throws {
        try await openPairs(panels: true); model.go(to: 3); try await wait("panels") { model.steps != nil }
        #expect(NSHostingView(rootView: ControlBar(model: model, compact: true)).fittingSize.width <= 500)
        UserDefaults.standard.set(1.25, forKey: Prefs.cinemaPace); model.isPlaying = true   // the longest pace shows beside the button
        #expect(NSHostingView(rootView: ControlBar(model: model, compact: true)).fittingSize.width <= 510)
        UserDefaults.standard.removeObject(forKey: Prefs.cinemaPace); model.isPlaying = false
        for (w, help) in [(520, false), (900, false), (900, true)] {
            model.helpVisible = help; model.stripVisible = w == 900 && !help; model.wakeControls()
            let host = NSHostingView(rootView: ReaderView(model: model)), size = CGSize(width: w, height: 700)
            let win = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false; win.contentView = host
            host.frame = CGRect(origin: .zero, size: size); host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(500))
            if let out = ProcessInfo.processInfo.environment["SNAPSHOTS"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("ui \(w)\(help ? " help" : "").png"))
            }
        }
        model.pageView = view
    }
}
