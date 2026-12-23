import Testing
import Foundation
import CoreGraphics
@testable import ComicCore
import ComicFixtures

private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
private let three = [box(0, 0, 1, 0.3), box(0, 0.35, 0.45, 0.6), box(0.5, 0.35, 0.5, 0.6)]

@Suite struct PanelWalkTests {
    @Test func everyPanelIsVisitedOnceBothWays() {
        for wholeFirst in [false, true] { for n in 0..<7 {
            let all = PanelWalk.sequence(panels: n, wholeFirst: wholeFirst)
            #expect(all.compactMap(\.index) == Array(0..<n) && !all.isEmpty)
            #expect(all.contains(.whole) == (n == 0 || wholeFirst))
            var s: PanelStep? = all.first, seen: [PanelStep] = []
            while let now = s { seen.append(now); s = PanelWalk.move(from: now, by: 1, panels: n, wholeFirst: wholeFirst) }
            #expect(seen == all)
            s = all.last; seen = []
            while let now = s { seen.append(now); s = PanelWalk.move(from: now, by: -1, panels: n, wholeFirst: wholeFirst) }
            #expect(seen == all.reversed())
        } }
    }
    @Test func panelsFoundLateStartAtTheFirst() {
        #expect(PanelWalk.move(from: .whole, by: 1, panels: 3, wholeFirst: false) == .panel(0))
        #expect(PanelWalk.move(from: .whole, by: -1, panels: 3, wholeFirst: false) == nil)
    }
}

@Suite struct FocusTests {
    let page = CGSize(width: 2000, height: 3000)

    @Test func panelIsCentredWithItsMargin() {
        for size in [CGSize(width: 1000, height: 800), CGSize(width: 500, height: 900)] { for p in three {
            var v = Viewport(viewSize: size, pageSize: page, mode: .width, zoom: 2)
            v.setFocus(p, margin: 0.03)
            let s = v.onScreen(p)
            #expect(abs(s.midX - size.width / 2) < 0.01 && abs(s.midY - size.height / 2) < 0.01)
            #expect(abs(max(s.width / size.width, s.height / size.height) - 0.94) < 0.001)
            #expect(!v.overflowsX && !v.overflowsY)   // so a swipe steps instead of panning
            #expect(abs(v.onPage(CGPoint(x: s.minX, y: s.minY)).x - p.minX) < 0.0001)
        } }
    }
    @Test func zoomingIntoAPanelStaysOnIt() {
        var v = Viewport(viewSize: CGSize(width: 1000, height: 800), pageSize: page)
        v.setFocus(three[1], margin: 0.03)
        v.zoom(by: 3, at: CGPoint(x: 500, y: 400))
        #expect(v.overflowsY)
        v.pan(dx: 9999, dy: 9999)
        #expect(abs(v.onScreen(three[1]).minY) < 0.01)
        v.zoom(by: 0.01, at: .zero)
        #expect(v.zoom == 1)
    }
    @Test func leavingRestoresTheFitMode() {
        let plain = Viewport(viewSize: CGSize(width: 1000, height: 800), pageSize: page, mode: .width, zoom: 1.5)
        var v = plain
        v.setFocus(three[2]); v.setFocus(nil, zoom: 1.5)
        #expect(v.scale == plain.scale && v.focus == nil && v.frame.minY == 0)
    }
}

@Suite struct PanelEditTests {
    let reach = CGSize(width: 0.01, height: 0.01)
    func drag(_ e: inout PanelEdit, _ a: (Double, Double), _ b: (Double, Double)) {
        e.press(CGPoint(x: a.0, y: a.1), reach: reach)
        e.drag(to: CGPoint(x: (a.0 + b.0) / 2, y: (a.1 + b.1) / 2)); e.drag(to: CGPoint(x: b.0, y: b.1)); e.release()
    }
    func click(_ e: inout PanelEdit, _ x: Double, _ y: Double) { e.press(CGPoint(x: x, y: y), reach: reach); e.release() }
    func same(_ a: CGRect, _ b: CGRect) -> Bool { a.iou(b) > 0.9999 }

    @Test func drawnPanelTakesItsReadingPlace() {
        var e = PanelEdit([three[0], three[2]])
        drag(&e, (0.45, 0.95), (0, 0.35))   // drawn from the bottom right corner
        #expect(e.panels.count == 3 && same(e.panels[1], three[1]) && e.selected == 1)
    }
    @Test func drawingKeepsAnOrderChosenByHand() {
        var e = PanelEdit([three[2], three[1]])
        drag(&e, (0, 0), (1, 0.3))
        #expect(e.panels.map { p in three.firstIndex { $0.iou(p) > 0.99 }! } == [0, 2, 1])
    }
    @Test func drawingCanStartInsideAnUnselectedPanel() {
        var e = PanelEdit([box(0, 0, 1, 1)])
        drag(&e, (0.6, 0.6), (0.9, 0.9))
        #expect(e.panels.count == 2 && e.panels[0] == box(0, 0, 1, 1))
        click(&e, 0.7, 0.7); #expect(e.selected == 1)   // the inset, not the panel around it
        click(&e, 0.2, 0.2); #expect(e.selected == 0)
    }
    @Test func selectedPanelMovesAndResizesWithinThePage() {
        var e = PanelEdit(three)
        click(&e, 0.7, 0.6); #expect(e.selected == 2)
        drag(&e, (0.7, 0.6), (0.6, 0.55)); #expect(same(e.panels[2], box(0.4, 0.3, 0.5, 0.6)))
        drag(&e, (0.7, 0.6), (3, 3)); #expect(same(e.panels[2], box(0.5, 0.4, 0.5, 0.6)))
        drag(&e, (0.5, 0.7), (0.2, 0.9)); #expect(same(e.panels[2], box(0.2, 0.4, 0.8, 0.6)))        // left edge only
        drag(&e, (0.2, 0.4), (2, 2))
        #expect(abs(e.panels[2].width - PanelEdit.smallest) < 1e-9 && abs(e.panels[2].height - PanelEdit.smallest) < 1e-9)   // never inside out
        #expect(e.panels[0] == three[0] && e.panels[1] == three[1])
    }
    @Test func tinyDragsAndEmptyClicksChangeNothing() {
        var e = PanelEdit(three)
        drag(&e, (0.2, 0.32), (0.21, 0.33)); click(&e, 0.2, 0.32)
        #expect(e.panels == three && !e.canUndo && e.selected == nil)
    }
    @Test func reorderAndDelete() {
        var e = PanelEdit(three)
        click(&e, 0.7, 0.6)
        e.moveSelected(toPlace: 1); #expect(e.panels == [three[2], three[0], three[1]] && e.selected == 0)
        e.moveSelected(toPlace: 99); #expect(e.panels == three && e.selected == 2)
        e.moveSelected(toPlace: 0); #expect(e.selected == 0)
        e.deleteSelected(); #expect(e.panels == [three[0], three[1]] && e.selected == nil)
        e.deleteSelected(); #expect(e.panels.count == 2)
    }
    @Test func undoAndRedoWalkTheWholeHistory() {
        var e = PanelEdit(three), history = [three]
        click(&e, 0.7, 0.6); e.deleteSelected(); history.append(e.panels)
        drag(&e, (0.5, 0.35), (0.9, 0.8)); history.append(e.panels)
        e.moveSelected(toPlace: 1); history.append(e.panels)
        e.replaceAll([]); history.append([])
        for h in history.dropLast().reversed() { e.undo(); #expect(e.panels == h) }
        #expect(!e.canUndo)
        for h in history.dropFirst() { e.redo(); #expect(e.panels == h) }
        e.undo(); e.replaceAll([three[0]]); #expect(!e.canRedo)
    }
}

/// Counts what the background finder is asked to do.
final class PanelSpy: @unchecked Sendable {
    let lock = NSLock(); var seen = 0, atOnce = 0, most = 0, ready: [Int] = []
    func detect(_ r: PanelResult, delay: Double = 0) -> PanelFinder.Detect {
        { _ in
            self.lock.withLock { self.seen += 1; self.atOnce += 1; self.most = max(self.most, self.atOnce) }
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            self.lock.withLock { self.atOnce -= 1 }
            return r
        }
    }
    var count: Int { lock.withLock { seen } }
}

@Suite struct PanelFinderTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("finder-\(UUID().uuidString)")
    let comic: Comic
    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = folder.appendingPathComponent("a.cbz")
        try Fixtures.zip((1...9).map { .init("p\($0).jpg", Fixtures.page($0, width: 100, height: 150)) }).write(to: f)
        comic = try Comic(url: f)
    }
    func finder(_ s: PanelSpy, _ r: PanelResult = PanelResult(panels: three, confident: true), delay: Double = 0, comic c: Comic? = nil) -> PanelFinder {
        PanelFinder(comic: c ?? comic, loader: nil, stores: PanelStores(folder: folder.appendingPathComponent("data")), detect: s.detect(r, delay: delay)) { n in s.lock.withLock { s.ready.append(n) } }
    }
    func wait(_ ok: () -> Bool) async throws { for _ in 0..<1000 { if ok() { return }; try await Task.sleep(for: .milliseconds(5)) }; Issue.record("timed out") }

    @Test func looksAtThisPageFirstThenTheNextFewOneAtATime() async throws {
        let s = PanelSpy(), f = finder(s, delay: 0.01)
        f.focus(on: 4, forward: true)
        try await wait { s.lock.withLock { s.ready.count } == 5 }
        try await Task.sleep(for: .milliseconds(60))
        #expect(s.lock.withLock { s.ready } == [4, 5, 6, 7, 3] && s.most == 1)
        #expect(f.steps(4) == three && f.steps(8) == nil)
    }
    @Test func jumpingAwayDropsPagesNoLongerNeeded() async throws {
        let s = PanelSpy(), f = finder(s, delay: 0.05)
        f.focus(on: 0, forward: true); f.focus(on: 8, forward: true)
        try await wait { f.steps(8) != nil }
        #expect(s.count <= 3 && (1...6).allSatisfy { f.steps($0) == nil })   // 0 had begun; 8 and its neighbour 7 are wanted
    }
    @Test func askingNeverWaitsForDetection() {
        let s = PanelSpy(), f = finder(s, delay: 0.5)
        let t = Date()
        for n in 0..<9 { f.focus(on: n, forward: true); _ = f.steps(n) }
        #expect(-t.timeIntervalSinceNow < 0.1)
        f.stop()
    }
    @Test func resultsAreRememberedAfterRenamingTheFile() async throws {
        let s = PanelSpy(), f = finder(s)
        f.focus(on: 0, forward: true)
        try await wait { f.steps(3) != nil }
        f.correct(1, [three[0]])
        f.correct(2, [])
        PanelStores(folder: folder.appendingPathComponent("data")).flush(); try await Task.sleep(for: .milliseconds(700))
        let moved = folder.appendingPathComponent("renamed.cbz")
        try FileManager.default.moveItem(at: comic.url, to: moved)
        let s2 = PanelSpy(), again = finder(s2, comic: try Comic(url: moved))
        #expect(again.steps(0) == three && again.steps(1) == [three[0]] && again.steps(2) == [])
        again.focus(on: 0, forward: true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(s2.count == 0)
    }
    @Test func correctionsWinAndCanBeTakenBack() async throws {
        let s = PanelSpy(), f = finder(s)
        f.correct(0, [three[1]])
        f.focus(on: 0, forward: true)
        try await wait { f.detected(0) != nil }
        #expect(f.steps(0) == [three[1]] && f.detected(0)?.panels == three)
        f.correct(0, nil)
        #expect(f.steps(0) == three)
    }
    @Test func unsureSingleAndFailedPagesAreShownWhole() async throws {
        let unsure = finder(PanelSpy(), PanelResult(panels: three, confident: false))
        unsure.focus(on: 0, forward: true); try await wait { unsure.steps(0) != nil }
        #expect(unsure.steps(0) == [] && unsure.detected(0)?.panels == three)
        let broken = PanelFinder(comic: comic, loader: nil, stores: PanelStores(folder: folder.appendingPathComponent("other")), detect: { _ in throw ComicError.damaged("x") }) { _ in }
        broken.focus(on: 0, forward: true); try await wait { broken.steps(0) != nil }
        #expect(broken.steps(0) == [])
    }
    @Test func closeUpHalvesAreOnlyForPagesWithoutPanels() async throws {
        let halves = [CGRect(x: 0, y: 0, width: 1, height: 0.5), CGRect(x: 0, y: 0.5, width: 1, height: 0.5)]
        var r = PanelResult(panels: three, confident: false); r.closeUps = halves; r.shape = CGSize(width: 2, height: 3)
        let f = finder(PanelSpy(), r)
        f.focus(on: 1, forward: true); try await wait { f.steps(0) != nil && f.steps(1) != nil }
        #expect(f.closeUps(1)?.parts == halves && f.closeUps(0) == nil)   // never the cover
        f.correct(1, []); #expect(f.closeUps(1) == nil)                   // the reader asked for the whole page
        f.correct(1, nil); #expect(f.closeUps(1) != nil)
        r.confident = true
        let sure = PanelFinder(comic: comic, loader: nil, stores: PanelStores(folder: folder.appendingPathComponent("sure")), detect: { [r] _ in r }) { _ in }
        sure.focus(on: 1, forward: true); try await wait { sure.steps(1) != nil }
        #expect(sure.closeUps(1) == nil)
    }
    @Test func resultsFromAnotherDetectorAreIgnoredButCorrectionsStay() async throws {
        let stores = PanelStores(folder: folder.appendingPathComponent("data"))
        var old = PanelCache(detector: "older"); old.pages[comic.pages[0].id] = PanelResult(panels: three, confident: true)
        var mine = PanelCorrections(lastKnownName: "a"); mine.pages[comic.pages[1].id] = [three[2]]
        stores.found.save(old, for: comic.key); stores.corrected.save(mine, for: comic.key); stores.flush()
        let f = finder(PanelSpy())
        #expect(f.steps(0) == nil && f.steps(1) == [three[2]])
    }
    @Test func progressSavedBeforePanelModeStillLoads() throws {
        let json = #"{"version":1,"lastKnownName":"a","page":3,"pageName":"p","pageCount":9,"fitMode":"width","zoom":1.5,"lastRead":"2026-12-22T10:00:00Z"}"#
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let r = try d.decode(ComicRecord.self, from: Data(json.utf8))
        #expect(r.page == 3 && r.panelMode == nil && r.panel == nil)
    }
}
