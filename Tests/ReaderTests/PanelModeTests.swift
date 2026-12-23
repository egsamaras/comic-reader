import Testing
import AppKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Drives panel mode and the editor with real key, trackpad and mouse events. A stand-in detector answers by the page's width.
@MainActor @Suite(.serialized) struct PanelModeTests {
    nonisolated static let three = [CGRect(x: 0.05, y: 0.03, width: 0.9, height: 0.3), CGRect(x: 0.05, y: 0.36, width: 0.4, height: 0.6), CGRect(x: 0.5, y: 0.36, width: 0.45, height: 0.6)]
    final class Gate: @unchecked Sendable { let lock = NSLock(); var open = true; var isOpen: Bool { get { lock.withLock { open } } set { lock.withLock { open = newValue } } } }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("panel-tests-\(UUID().uuidString)")
    let model: ReaderModel, view: PageView, window: NSWindow, gate = Gate()

    init() throws {
        Prefs.register()
        for (k, v) in [(Prefs.swipeAnimation, false), (Prefs.panelAnimation, false), (Prefs.panelWholeFirst, false)] { UserDefaults.standard.set(v, forKey: k) }
        UserDefaults.standard.set(0.6, forKey: Prefs.panelDim)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // 800 wide: three panels. 790: unsure about them. 780: detection fails. 770: one panel only.
        try Fixtures.zip([800, 790, 800, 780, 770, 800].enumerated().map { .init("p\($0.offset + 1).jpg", Fixtures.page($0.offset + 1, width: $0.element, height: 1200)) })
            .write(to: folder.appendingPathComponent("A 1.cbz"))
        try Fixtures.zip((1...2).map { .init("p\($0).jpg", Fixtures.page($0, width: 800, height: 1200)) }).write(to: folder.appendingPathComponent("A 2.cbz"))
        let data = folder.appendingPathComponent("data"), gate = gate
        model = ReaderModel(store: ProgressStore(folder: data), panelStores: PanelStores(folder: data)) { image in
            while !gate.isOpen { Thread.sleep(forTimeInterval: 0.005) }
            switch image.width {
            case 800: return PanelResult(panels: Self.three, confident: true)
            case 790: return PanelResult(panels: Self.three, confident: false)
            case 770: return PanelResult(panels: [Self.three[0]], confident: true)
            default: throw ComicError.damaged("test")
            }
        }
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
    func open(_ name: String = "A 1.cbz") async throws {
        model.open(folder.appendingPathComponent(name))
        try await wait("open") { model.comic?.title == String(name.dropLast(4)) && !model.isOpening && model.loader?.page(model.page) != nil && view.viewport.pageSize != .zero }   // and on screen
    }
    func start() async throws {
        try await open(); key("p")
        try await wait("panels") { (0...3).allSatisfy { model.finder?.steps($0) != nil } && model.steps != nil }
    }
    func key(_ c: String, _ flags: NSEvent.ModifierFlags = []) {
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                            characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!)
    }
    let right = String(UnicodeScalar(NSRightArrowFunctionKey)!), left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
    let pageDown = String(UnicodeScalar(NSPageDownFunctionKey)!), home = String(UnicodeScalar(NSHomeFunctionKey)!), end = String(UnicodeScalar(NSEndFunctionKey)!)

    var at: String { "\(model.page)" + (model.step.index.map { ".\($0)" } ?? "w") }
    func swipe(_ dx: Int32) {
        for phase in [Int64(1), 2, 2, 2, 4] {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: phase == 2 ? dx / 3 : 0, wheel3: 0)!
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1); e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            view.scrollWheel(with: NSEvent(cgEvent: e)!)
        }
    }
    /// Presses, drags and lets go at places on the page (0...1).
    func mouse(_ points: [CGPoint]) {
        for (i, type) in ([NSEvent.EventType.leftMouseDown] + points.dropFirst().map { _ in .leftMouseDragged } + [.leftMouseUp]).enumerated() {
            let s = view.viewport.onScreen(CGRect(origin: points[min(i, points.count - 1)], size: .zero)).origin
            let e = NSEvent.mouseEvent(with: type, location: view.convert(s, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type { case .leftMouseDown: view.mouseDown(with: e); case .leftMouseDragged: view.mouseDragged(with: e); default: view.mouseUp(with: e) }
        }
    }
    func lit(_ r: CGRect, fill: CGFloat = 0.95) -> Bool {
        let s = view.viewport.onScreen(r)
        return abs(s.midX - 450) < 0.5 && abs(s.midY - 350) < 0.5 && abs(max(s.width / 900, s.height / 700) - fill) < 0.001
    }

    @Test func stepsThroughEveryPanelAndEveryPage() async throws {
        try await start()
        var seen = [at]
        for _ in 0..<11 {
            #expect(model.step.index.map { lit(Self.three[$0]) } ?? (view.viewport.focus == ReaderModel.wholePage))
            key(right)
            try await wait("panels of page \(model.page)") { model.steps != nil }
            seen.append(at)
        }
        // Page 2 is unsure, page 4 fails and page 5 has one panel: each is one whole-page step.
        #expect(seen == ["0.0", "0.1", "0.2", "1w", "2.0", "2.1", "2.2", "3w", "4w", "5.0", "5.1", "5.2"])
        var back = [at]
        for _ in 0..<11 { key(left); back.append(at) }
        #expect(back == seen.reversed())
    }

    @Test func swipesSpaceAndWholePageFirst() async throws {
        UserDefaults.standard.set(true, forKey: Prefs.panelWholeFirst)
        defer { UserDefaults.standard.set(false, forKey: Prefs.panelWholeFirst) }
        try await start()
        #expect(at == "0w")
        swipe(-300); #expect(at == "0.0")
        key(" "); #expect(at == "0.1")
        swipe(-300); swipe(-300); #expect(at == "1w")
        key(" ", .shift); #expect(at == "0.2")
        swipe(300); swipe(300); swipe(300); #expect(at == "0w")
    }

    @Test func pageKeysAndJumpsStartAtTheFirstPanel() async throws {
        try await start()
        key(right); key(pageDown); #expect(at == "1w")
        key(pageDown); key(right); #expect(at == "2.1")
        key(home); #expect(at == "0.0")
        key(right); key(home); #expect(at == "0.0")
        key(end); try await wait("last page") { model.steps != nil }; #expect(at == "5.0")
    }

    @Test func zoomingOutKeepsTheCurrentPanel() async throws {
        try await start()
        key(right); key("z")
        #expect(model.peeking && view.viewport.focus == ReaderModel.wholePage && at == "0.1")
        key("z"); #expect(!model.peeking && lit(Self.three[1]))
        key("z"); key(right); #expect(!model.peeking && at == "0.2" && lit(Self.three[2]))
    }

    @Test func pageTurnsDoNotWaitForDetection() async throws {
        gate.isOpen = false
        defer { gate.isOpen = true }
        try await open(); key("p")
        #expect(at == "0w" && model.steps == nil)
        key(right); key(right); #expect(at == "2w")     // the page turned although nothing had been found yet
        gate.isOpen = true
        try await wait("panels") { model.steps != nil }
        #expect(at == "2.0" && lit(Self.three[0]))      // then it moves to the first panel by itself
        gate.isOpen = false
        key(pageDown); key(pageDown); key(pageDown); #expect(model.page == 5)
    }

    @Test func turningItOffRestoresFitAndZoom() async throws {
        try await open()
        key("3"); key("+")
        let before = view.viewport
        key("p"); try await wait("panels") { model.steps != nil }
        key("+"); key("1"); #expect(model.fitMode == .width && view.viewport.zoom == 1)
        key("p")
        #expect(view.viewport.scale == before.scale && model.zoom == 1.25 && view.viewport.focus == nil)
    }

    @Test func remembersPanelModeAndPlace() async throws {
        try await start()
        key(pageDown); key(pageDown); key(right); #expect(at == "2.1")
        model.saveNow()
        let data = folder.appendingPathComponent("data")
        let again = ReaderModel(store: ProgressStore(folder: data), panelStores: PanelStores(folder: data)) { _ in throw ComicError.noPages }
        again.open(folder.appendingPathComponent("A 1.cbz"))
        try await wait("reopen") { again.comic != nil }
        #expect(again.panelMode && again.page == 2 && again.step == .panel(1))
    }

    @Test func carriesOnIntoTheNextComicAndBack() async throws {
        try await start()
        key(end); try await wait("panels") { model.steps != nil }
        key(right); key(right); key(right)
        try await wait("offer") { if case .found = model.offer?.status { true } else { false } }
        #expect(at == "5.2")
        key(right)
        try await wait("next comic") { model.comic?.title == "A 2" && model.steps != nil }
        #expect(model.panelMode && at == "0.0")
        key(left); try await wait("offer back") { if case .found = model.offer?.status { true } else { false } }
        key(left)
        try await wait("previous comic") { model.comic?.title == "A 1" && model.steps != nil }
        #expect(at == "5.2")
    }

    @Test func editingDrawsMovesReordersAndSaves() async throws {
        try await start()
        key("e")
        #expect(model.editSource == .found && model.edit?.panels == Self.three)
        snapshot("edit start")
        mouse([CGPoint(x: 0.7, y: 0.6)]); #expect(model.edit?.selected == 2)
        key("1"); #expect(model.edit?.panels.first == Self.three[2] && model.editSource == .corrected)
        snapshot("edit reordered")
        key("\u{7f}"); #expect(model.edit?.panels == [Self.three[0], Self.three[1]])
        mouse([CGPoint(x: 0.52, y: 0.4), CGPoint(x: 0.7, y: 0.6), CGPoint(x: 0.9, y: 0.9)])
        #expect(model.edit?.panels.count == 3 && model.edit!.panels[2].iou(CGRect(x: 0.52, y: 0.4, width: 0.38, height: 0.5)) > 0.98)
        let mine = model.edit!.panels
        key("e")
        #expect(model.edit == nil && model.steps == mine)
        key(right); key(right); #expect(at == "0.2" && lit(mine[2]))
        model.saveNow()
        #expect(PanelStores(folder: folder.appendingPathComponent("data")).corrected.load(model.comic!.key)?.pages.values.first == mine)
        // Back to what was found, then undo that.
        key("e"); model.useDetected(); #expect(model.finder?.correction(0) == nil && model.edit?.panels == Self.three)
        model.editing { $0.undo() }; #expect(model.finder?.correction(0) == mine)
    }

    @Test func onlyLookingAtTheEditorChangesNothing() async throws {
        try await start()
        key("e"); mouse([CGPoint(x: 0.7, y: 0.6)])
        key(right); #expect(model.page == 1 && model.editSource == .unsure && model.edit?.selected == nil)
        key(left); key("e")
        #expect((0...1).allSatisfy { model.finder?.correction($0) == nil })
        key("e"); mouse([CGPoint(x: 0.7, y: 0.6)]); key("\u{7f}"); #expect(model.finder?.correction(0)?.count == 2)
        model.editing { $0.undo() }; #expect(model.finder?.correction(0) == nil && model.editSource == .found)
    }

    @Test func unsurePageCanBeAcceptedOrMarkedWhole() async throws {
        try await start()
        key(pageDown); #expect(at == "1w")
        key("e"); key("\r"); #expect(model.edit != nil && model.editSource == .corrected)
        key("\r"); #expect(model.edit == nil && model.steps == Self.three)
        key("e"); model.editWholePage(); key("e"); #expect(at == "1w" && model.steps == [])
    }

    @Test func panelsAreDecodedSharplyEnough() async throws {
        try await start()
        try await wait("sharp") { model.loader?.page(0)?.image.height == 1200 }
        view.setFrameSize(CGSize(width: 200, height: 150))
        #expect(view.viewport.focus == Self.three[0])
    }

    @Test func dimmingLooksRight() async throws {
        try await start()
        for (name, keys) in [("panel 1", []), ("panel 2", [right]), ("panel 3", [right]), ("zoomed out", ["z"])] { keys.forEach { key($0) }; snapshot(name) }
        UserDefaults.standard.set(0.0, forKey: Prefs.panelDim); key("z")
        snapshot("no dimming")
    }

    func snapshot(_ name: String) {
        guard let out = ProcessInfo.processInfo.environment["SNAPSHOTS"] else { return }
        CATransaction.flush()
        let c = CGContext(data: nil, width: 900, height: 700, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: 700); c.scaleBy(x: 1, y: -1)
        view.layer!.render(in: c)
        try? Fixtures.encode(c.makeImage()!, as: .png).write(to: URL(fileURLWithPath: out).appendingPathComponent("panel \(name).png"))
    }
}
