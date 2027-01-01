import Testing
import AppKit
import SwiftUI
import VisionKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Selectable text, settings and defaults.
extension PanelModeTests {
    private func textFound(_ i: Int = 0) async throws { try await wait("text") { !view.text.overlays[i].isHidden && view.text.overlays[i].analysis != nil } }
    /// "bottom right" is written at the foot of every test page; this is a point on it, in the view.
    private func onLettering(_ page: Int = 0) -> CGPoint {
        let r = view.viewport.onScreen(model.sheet.place(CGRect(x: 0.86, y: 0.952, width: 0, height: 0), on: model.sheet.pages[page]))
        return r.origin
    }
    private func hit(_ p: CGPoint) -> NSView? { view.hitTest(view.convert(p, to: view.superview)) }

    @Test(.enabled(if: ImageAnalyzer.isSupported)) func letteringCanBeSelectedAndNothingElseChanges() async throws {
        try await open(); try await textFound()
        let o = view.text.overlays[0]
        #expect(o.text.lowercased().contains("top left") && o.text.lowercased().contains("bottom right"))
        #expect(abs(o.frame.width - view.viewport.frame.width) < 1 && abs(o.frame.minX - view.viewport.frame.minX) < 1)
        #expect(hit(onLettering())?.isDescendant(of: o) == true, "on the lettering the text gets the mouse")
        #expect(hit(CGPoint(x: 450, y: 250)) === view && hit(CGPoint(x: 5, y: 5)) === view, "elsewhere the page does")
        // (Dragging itself only works in a window on screen, so that was checked by hand in the app.)
        o.selectedRanges = [o.text.startIndex..<o.text.endIndex]
        #expect(view.text.hasSelection && o.selectedText.lowercased().contains("bottom right"))
        snapshot("text selected")
        view.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        #expect(!view.text.hasSelection, "a click elsewhere lets go of the selection")

        // With the text holding the keyboard, arrows still turn pages, and the old page's text goes at once.
        o.selectedRanges = [o.text.startIndex..<o.text.endIndex]
        window.makeFirstResponder(o)
        o.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: right, charactersIgnoringModifiers: right, isARepeat: false, keyCode: 124)!)
        #expect(model.page == 1 && o.isHidden && !view.text.hasSelection)
        try await wait("page") { model.loader?.page(1) != nil }
        #expect(window.firstResponder === view)
        try await textFound()
        key(left); #expect(!o.isHidden, "text already found is there straight away")
    }

    @Test(.enabled(if: ImageAnalyzer.isSupported)) func textFollowsPairsZoomPanelsAndTheSetting() async throws {
        try await openPairs(); model.go(to: 5); try await sharp()
        try await textFound(0); try await textFound(1)
        for i in 0...1 { #expect(hit(onLettering(i))?.isDescendant(of: view.text.overlays[i]) == true) }
        for _ in 0..<3 { key("+") }
        #expect(abs(view.text.overlays[0].frame.height - view.viewport.frame.height) < 1)
        key("0"); key("e"); #expect(hit(onLettering()) === view, "the mouse draws panels while editing"); key("e")
        try await textFound(0)
        UserDefaults.standard.set(false, forKey: Prefs.selectText)
        defer { UserDefaults.standard.set(true, forKey: Prefs.selectText) }
        try await wait("text off") { view.text.overlays.allSatisfy(\.isHidden) }
        #expect(hit(onLettering()) === view)
    }

    @Test func newComicsOpenAsChosenAndOthersAsTheyWere() async throws {
        let d = UserDefaults.standard
        defer { [Prefs.fit, Prefs.pages, Prefs.panels].forEach(d.removeObject) }
        try await open("A 1.cbz"); #expect(model.fitMode == .page && !model.double && !model.panelMode)
        d.set("width", forKey: Prefs.fit); d.set("on", forKey: Prefs.pages); d.set("on", forKey: Prefs.panels)
        try await open("A 2.cbz"); #expect(model.fitMode == .width && model.double && model.panelMode)
        try await open("A 1.cbz"); #expect(model.fitMode == .page && !model.double && !model.panelMode)
        #expect(NewComic.asLast.choose(true) && !NewComic.asLast.choose(false) && !NewComic.off.choose(true))
    }

    @Test func backgroundColour() async throws {
        for h in ["000000", "FFFFFF", "12AB9F"] { #expect(Prefs.hex(Prefs.colour(h)) == h) }
        #expect(Prefs.hex(Prefs.colour("nonsense")) == "141414")
        try await open()
        UserDefaults.standard.set("F4ECD8", forKey: Prefs.background)
        defer { UserDefaults.standard.removeObject(forKey: Prefs.background) }
        try await wait("repaint") { view.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)).map(Prefs.hex) == "F4ECD8" }
        snapshot("paper background")
    }

    @Test func settingsWindowFits() async throws {
        for tab in [0, 1] {
            let host = NSHostingView(rootView: SettingsView(tab: tab))
            let win = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false; win.contentView = host; win.appearance = NSAppearance(named: .aqua); host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            #expect(host.fittingSize.height < 850, "fits a MacBook screen")
            if let out = ProcessInfo.processInfo.environment["SNAPSHOTS"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("settings \(tab).png"))
            }
        }
    }
}
