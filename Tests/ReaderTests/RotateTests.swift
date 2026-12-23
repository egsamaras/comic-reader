import Testing
import AppKit
import SwiftUI
import VisionKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Turning pages on their side, driven by real key events.
extension PanelModeTests {
    private var ratio: CGFloat { view.viewport.size.width / view.viewport.size.height }

    private func reopened(_ name: String) async throws -> ReaderModel {
        model.saveNow()
        let data = folder.appendingPathComponent("data")
        let again = ReaderModel(store: ProgressStore(folder: data), panelStores: PanelStores(folder: data)) { _ in throw ComicError.noPages }
        again.open(folder.appendingPathComponent(name)); try await wait("reopen") { again.comic != nil }
        return again
    }

    @Test func rotationStaysOnEveryPageUntilChanged() async throws {
        try await open(); try await sharp()
        key("r"); #expect(abs(ratio - 1.5) < 0.01); try await sharp(); snapshot("turned right")
        for n in 1...5 {
            if n % 2 == 0 { swipe(-300) } else { key(right) }
            try await wait("page \(n)") { model.loader?.page(n) != nil }
            #expect(model.page == n && model.sheet.rotation == .right && ratio > 1, "page \(n + 1) is turned too")
        }
        try await sharp(); snapshot("turned page 6")
        key(home); #expect(ratio > 1); model.go(to: 3); #expect(ratio > 1)
        key("3"); #expect(abs(view.viewport.size.width - 900) < 1 && model.sheet.rotation == .right, "changing the fit keeps the turn"); key("1")
        key("r"); #expect(model.rotation == .over); try await sharp(); snapshot("turned over")
        key("r"); #expect(model.rotation == .left); try await sharp(); snapshot("turned left")

        #expect(try await reopened("A 1.cbz").sheet.rotation == .left, "remembered")
        try await open("A 2.cbz"); #expect(model.sheet.rotation == .left && ratio > 1, "stays on in the next comic")
        key("r"); #expect(model.rotation == .none && ratio < 1); key(right); #expect(ratio < 1)
        #expect(try await reopened("A 2.cbz").rotation == .none)
        try await open("A 1.cbz"); #expect(model.rotation == .left, "a comic already read opens the way it was left")
    }

    @Test func pairsTurnLikeABookAndStayTurned() async throws {
        try await openPairs(); key("r")
        var seen = [showing]
        for _ in 0..<5 { key(right); seen.append(showing); #expect(model.sheet.rotation == .right) }
        #expect(seen == [[1], [2], [3, 4], [5], [6, 7], [8, 9]])
        key(left); try await sharp(); snapshot("turned pair")
        let p = view.text.overlays.map(\.frame)
        #expect(p[0].maxY == p[1].minY && (p[0].maxY * 2).rounded() == p[0].maxY * 2, "they meet on a whole pixel, left page on top")
        key("d"); #expect(showing == [6] && model.sheet.rotation == .right); key("d"); #expect(showing == [6, 7] && model.sheet.rotation == .right)
        key("r"); try await sharp(); snapshot("turned pair over"); key("r"); key("r"); #expect(model.sheet.rotation == .none)
    }

    /// The same panels in the same order as upright, on every page, whichever way the comic is turned.
    @Test func panelsKeepTheirOrderWhenTurned() async throws {
        try await start()
        for turns in 1...4 {
            key(home); key("r"); let r = model.rotation; #expect(r.rawValue == turns % 4)
            var seen = [at]
            for _ in 0..<11 {
                if let i = model.step.index { #expect(lit(r.apply(Self.three[i])), "\(at) turned \(r)") }
                key(right); try await wait("panels of page \(model.page)") { model.steps != nil }; seen.append(at)
            }
            #expect(seen == ["0.0", "0.1", "0.2", "1w", "2.0", "2.1", "2.2", "3w", "4w", "5.0", "5.1", "5.2"])
            var back = [at]; for _ in 0..<11 { key(left); back.append(at) }; #expect(back == seen.reversed())
        }
    }

    @Test func turningKeepsThePanelAndEditingWorksTurned() async throws {
        try await start(); key(right); #expect(at == "0.1")
        key("r"); #expect(at == "0.1" && lit(Rotation.right.apply(Self.three[1])), "still on the same panel"); try await sharp(); snapshot("turned panel")
        // Drawing a panel on the turned page: it lands where it was drawn, and stays on the same art when the page is turned back.
        key("e"); #expect(model.edit?.panels.count == 3)
        key("r"); #expect(model.rotation == .right, "no turning while editing")
        mouse([CGPoint(x: 0.995, y: 0.985), CGPoint(x: 0.6, y: 0.7), CGPoint(x: 0.3, y: 0.5)])   // from an empty corner
        let drawn = try #require(model.edit?.panels.last)
        #expect(model.edit?.panels.count == 4 && abs(drawn.minX - 0.3) < 0.01 && abs(drawn.maxX - 0.995) < 0.01 && abs(drawn.minY - 0.5) < 0.01 && abs(drawn.maxY - 0.985) < 0.01)
        try await sharp(); snapshot("turned editing")
        key("e"); #expect(model.steps?.count == 4)
        key("R", .shift); #expect(model.rotation == .none && model.steps?.count == 4)
        let back = Rotation.left.apply(drawn), kept = try #require(model.steps?.last)
        #expect(abs(back.midX - kept.midX) < 1e-6 && abs(back.midY - kept.midY) < 1e-6)
    }

    @Test func turnedPairsReadLeftPageFirst() async throws {
        try await openPairs(panels: true); model.go(to: 5); try await wait("panels") { model.steps != nil && model.finder?.steps(6) != nil }
        key("r"); #expect(showing == [6, 7] && at == "5.0")
        var seen = [at]; for _ in 0..<5 { key(right); seen.append(at) }
        #expect(seen == ["5.0", "5.1", "5.2", "6.0", "6.1", "6.2"] && model.sheet.rotation == .right)
    }

    @Test(.enabled(if: ImageAnalyzer.isSupported)) func letteringOnATurnedPageCanBeSelected() async throws {
        try await open(); key("r")
        let o = view.text.overlays[0]
        try await wait("text") { !o.isHidden && o.analysis != nil }
        #expect(o.text.lowercased().contains("bottom right"), "found \(o.text.debugDescription)")
        // "bottom right" is now at the bottom left, reading downwards.
        let p = view.viewport.onScreen(model.sheet.place(CGRect(x: 0.86, y: 0.952, width: 0, height: 0), on: 0)).origin
        #expect(view.hitTest(view.convert(p, to: view.superview))?.isDescendant(of: o) == true)
        o.selectedRanges = [o.text.startIndex..<o.text.endIndex]; #expect(view.text.hasSelection); snapshot("turned text")
        key("r"); #expect(!view.text.hasSelection && o.isHidden)
    }

    @Test func rotateButtonsAndStrip() async throws {
        try await open(); key("r"); model.stripVisible = true
        let host = NSHostingView(rootView: ReaderView(model: model)); host.frame = CGRect(x: 0, y: 0, width: 1000, height: 860)
        let win = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; win.contentView = host; model.wakeControls()
        try await Task.sleep(for: .milliseconds(700)); host.layoutSubtreeIfNeeded()
        if let out = ProcessInfo.processInfo.environment["SNAPSHOTS"], let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("turned window.png"))
        }
        model.pageView = view
    }
}
