import Testing
import AppKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Drives the real page view with real AppKit events, in a window that is never shown.
@MainActor @Suite(.serialized) struct ReaderTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reader-tests-\(UUID().uuidString)")
    let model: ReaderModel, view: PageView, window: NSWindow

    init() throws {
        Prefs.register()
        UserDefaults.standard.set(false, forKey: Prefs.swipeAnimation)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, count) in [("A 2.cbz", 6), ("A 10.cbz", 3)] {
            try Fixtures.zip((1...count).map { .init("p\($0).jpg", Fixtures.page($0, width: 800, height: 1200)) }).write(to: folder.appendingPathComponent(name))
        }
        try Data("x".utf8).write(to: folder.appendingPathComponent("A 3.pdf"))
        model = ReaderModel(store: ProgressStore(folder: folder.appendingPathComponent("data")))
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view = PageView(model: model)
        model.pageView = view
        window.contentView = view
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
    }

    func wait(_ what: String, _ ok: () -> Bool) async throws {
        for _ in 0..<1000 { if ok() { return }; try await Task.sleep(for: .milliseconds(5)) }
        Issue.record("timed out waiting for \(what)")
    }
    func open(_ name: String = "A 2.cbz") async throws {
        model.open(folder.appendingPathComponent(name))
        try await wait("open") { model.comic?.title == String(name.dropLast(4)) && !model.isOpening && model.loader?.page(model.page) != nil }
        await Task.yield()
        try await Task.sleep(for: .milliseconds(30))
    }
    func key(_ c: String, _ flags: NSEvent.ModifierFlags = [], up: Bool = false, repeating: Bool = false) {
        let e = NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                 characters: c, charactersIgnoringModifiers: c, isARepeat: repeating, keyCode: 0)!
        up ? view.keyUp(with: e) : view.keyDown(with: e)
    }
    let right = String(UnicodeScalar(NSRightArrowFunctionKey)!), left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
    let home = String(UnicodeScalar(NSHomeFunctionKey)!), end = String(UnicodeScalar(NSEndFunctionKey)!)

    /// A trackpad gesture as macOS delivers it: began, several changes, ended, then momentum.
    func swipe(dx: Int32, dy: Int32 = 0) {
        func send(_ dx: Int32, _ dy: Int32, phase: Int64, momentum: Int64 = 0) {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)!
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            view.scrollWheel(with: NSEvent(cgEvent: e)!)
        }
        send(0, 0, phase: 1)
        for _ in 0..<10 { send(dx / 10, dy / 10, phase: 2) }
        send(0, 0, phase: 4)
        for _ in 0..<10 { send(dx / 10, dy / 10, phase: 0, momentum: 2) }
    }

    @Test func keysTurnPages() async throws {
        try await open()
        key(right); key(right); #expect(model.page == 2)
        key(left); #expect(model.page == 1)
        key(" "); #expect(model.page == 2)
        key(" ", .shift); #expect(model.page == 1)
        key(end); #expect(model.page == 5)
        key(home); #expect(model.page == 0)
    }

    @Test func eachSwipeTurnsExactlyOnePage() async throws {
        try await open()
        swipe(dx: -300); #expect(model.page == 1)
        swipe(dx: -300); #expect(model.page == 2)
        swipe(dx: 300); #expect(model.page == 1)
        swipe(dx: 0, dy: -300); #expect(model.page == 1)
        swipe(dx: -20); #expect(model.page == 1)
    }

    @Test func fitWidthScrollsVerticallyAndStillSwipes() async throws {
        try await open()
        key("3")
        #expect(view.viewport.overflowsY)
        let top = view.viewport.frame.minY
        swipe(dx: 0, dy: -200)
        #expect(view.viewport.frame.minY < top - 100 && model.page == 0)
        swipe(dx: -300); #expect(model.page == 1)
    }

    @Test func zoomedSwipesPanInsteadOfTurning() async throws {
        try await open()
        for _ in 0..<6 { key("+") }
        #expect(view.viewport.overflowsX)
        let x = view.viewport.frame.minX
        swipe(dx: -100)
        #expect(model.page == 0 && view.viewport.frame.minX < x)
        key("0"); #expect(model.zoom == 1 && !view.viewport.overflowsX)
    }

    @Test func goToPageTakesTheNumberKeys() async throws {
        try await open()
        key("g"); key("9"); key("\u{7f}"); key("4")
        #expect(model.goToText == "4" && model.fitMode == .page)
        key("\r")
        #expect(model.page == 3 && model.goToText == nil)
        key("g"); key("\u{1b}")
        #expect(model.goToText == nil && model.page == 3)
    }

    @Test func lastPageOffersNextComicAndSkipsPDF() async throws {
        try await open()
        key(end); key(right)
        try await wait("offer") { model.offer?.status == .found(folder.appendingPathComponent("A 10.cbz")) }
        key(right, repeating: true)
        #expect(model.comic?.title == "A 2")          // a held key must not run on
        key(left); #expect(model.offer == nil && model.page == 5)
        key(right)
        try await wait("offer again") { model.offer?.status == .found(folder.appendingPathComponent("A 10.cbz")) }
        swipe(dx: -300)
        try await wait("next comic") { model.comic?.title == "A 10" }
        #expect(model.page == 0)
        key(left)
        try await wait("offer back") { model.offer?.status == .found(folder.appendingPathComponent("A 2.cbz")) }
        key(left)
        try await wait("previous comic") { model.comic?.title == "A 2" }
        #expect(model.page == 5)
        model.go(to: 5); model.offer = nil
    }

    @Test func remembersPageFitAndZoomAfterRestart() async throws {
        try await open()
        key("3"); key(right); key(right); key("+")
        let zoom = model.zoom
        model.saveNow()
        let moved = folder.appendingPathComponent("Renamed.cbz")
        try FileManager.default.moveItem(at: folder.appendingPathComponent("A 2.cbz"), to: moved)
        let again = ReaderModel(store: ProgressStore(folder: folder.appendingPathComponent("data")))
        again.open(moved)
        try await wait("reopen") { again.comic != nil }
        #expect(again.page == 2 && again.fitMode == .width && abs(again.zoom - zoom) < 0.0001)
    }

    @Test func resizingAndFitNeverChangeThePage() async throws {
        try await open()
        key(right); key(right)
        for m in ["1", "2", "3", "4", "1"] { key(m); #expect(model.page == 2) }
        for s in [CGSize(width: 300, height: 900), CGSize(width: 1600, height: 400), CGSize(width: 900, height: 700)] { view.setFrameSize(s); #expect(model.page == 2) }
    }

    /// Saves pictures of the view for a person (or Claude) to look at.
    @Test func loupeFollowsThePointer() async throws {
        try await open()
        view.pointerForTesting = CGPoint(x: 440, y: 330)
        key("l")
        try await wait("sharper page") { model.loader?.page(0)?.image.height == 1200 }
        try await Task.sleep(for: .milliseconds(50))
        snapshot("loupe on")
        key("l", up: true)
        snapshot("loupe off")
    }

    func snapshot(_ name: String) {
        guard let out = ProcessInfo.processInfo.environment["SNAPSHOTS"] else { return }
        CATransaction.flush()
        let c = CGContext(data: nil, width: 900, height: 700, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: 700); c.scaleBy(x: 1, y: -1)
        view.layer!.render(in: c)
        try? Fixtures.encode(c.makeImage()!, as: .png).write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name).png"))
    }
}
