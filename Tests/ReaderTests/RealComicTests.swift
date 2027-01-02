import Testing
import AppKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Reads whole real comics in panel mode with the detector from the built app. Off unless REAL_COMICS lists files, one per line.
/// Use an optimised build (swift test -c release -Xswiftc -enable-testing) or detection looks far slower than it is.
/// ROTATE=1, 2 or 3 reads it turned that many times to the right. Comics are only read; progress and corrections go to a temporary folder. SNAPSHOTS=<folder> saves pictures along the way.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["REAL_COMICS"] != nil)) struct RealComicTests {
    nonisolated static let comics = (ProcessInfo.processInfo.environment["REAL_COMICS"] ?? "").split(separator: "\n").map(String.init)

    @Test(arguments: comics) func readsAWholeComic(_ path: String) async throws {
        Prefs.register()
        for k in [Prefs.swipeAnimation, Prefs.panelAnimation, Prefs.panelWholeFirst] { UserDefaults.standard.set(false, forKey: k) }
        UserDefaults.standard.set(true, forKey: Prefs.closeUp)
        UserDefaults.standard.set(0.6, forKey: Prefs.panelDim)
        let file = URL(fileURLWithPath: path), before = try FileManager.default.attributesOfItem(atPath: path)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let package = root.appendingPathComponent("build/Comic Reader.app/Contents/Resources/manga-panel-rfdetr-med-576-fp16.mlmodelc")
        let clock = ContinuousClock(), t0 = clock.now
        let detector = try ModelDetector(package: package)
        print("model loaded in", clock.now - t0)

        let data = FileManager.default.temporaryDirectory.appendingPathComponent("real-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: data) }
        func reader() -> ReaderModel { ReaderModel(store: ProgressStore(folder: data), panelStores: PanelStores(folder: data)) { try detector.detect($0) } }
        let model = reader()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = PageView(model: model)
        model.pageView = view; window.contentView = view; view.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        func key(_ c: String) {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!)
        }
        func wait(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<4000 { if ok() { return }; try await Task.sleep(for: .milliseconds(5)) }
            Issue.record("timed out waiting for \(what)")
        }
        func snapshot(_ name: String) {
            guard let out = ProcessInfo.processInfo.environment["SNAPSHOTS"] else { return }
            CATransaction.flush()
            let c = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: 800); c.scaleBy(x: 1, y: -1); view.layer!.render(in: c)
            try? Fixtures.encode(c.makeImage()!, as: .jpeg).write(to: URL(fileURLWithPath: out).appendingPathComponent("\(file.deletingPathExtension().lastPathComponent.prefix(24)) \(name).jpg"))
        }

        model.open(file)
        try await wait("open") { model.comic != nil && !model.isOpening && model.loader?.page(model.page) != nil }
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!), left = String(UnicodeScalar(NSLeftArrowFunctionKey)!), count = model.comic!.pages.count
        let t1 = clock.now
        for _ in 0..<(Int(ProcessInfo.processInfo.environment["ROTATE"] ?? "") ?? 0) { key("r") }
        key("p"); try await wait("first page") { model.steps != nil }
        print("first page ready", clock.now - t1, "after turning panel mode on")

        // Forward through every step. A page's panels must all come up, in order, before the next page.
        var steps = 0, whole = 0, late = 0, shown = 0, halved = 0
        for page in 0..<count {
            try #require(model.page == page)
            if model.steps == nil { late += 1 }
            try await wait("page \(page + 1)") { model.steps != nil && model.loader?.page(page) != nil }
            let panels = model.steps!
            if panels.isEmpty { whole += 1; #expect(model.step == .whole) }
            if model.closeUp { halved += 1 }
            for i in panels.indices {
                #expect(model.step == .panel(i) && view.viewport.focus == model.rotation.apply(panels[i]))
                if i == 1, shown < 4, page > 3 { shown += 1; try await wait("sharp") { (model.loader?.page(page)?.image.width ?? 0) > 900 }; snapshot("page \(page + 1) panel 2") }
                if model.closeUp, ProcessInfo.processInfo.environment["SNAPSHOTS"] != nil {
                    try await wait("sharp") { (model.loader?.page(page)?.image.width ?? 0) > 900 }; try await Task.sleep(for: .milliseconds(60)); snapshot("page \(page + 1) part \(i + 1)")
                }
                if i < panels.count - 1 { key(right); steps += 1 }
            }
            try await Task.sleep(for: .milliseconds(150))   // an impatient reader
            if page < count - 1 { key(right); steps += 1 }
        }
        print("\(file.lastPathComponent): \(count) pages, \(steps + 1) steps, \(whole) shown whole, \(halved) in two halves, \(late) not ready when reached")

        // And back a little, then zoom out and in, correct a page, and find it all again after reopening.
        for _ in 0..<5 { key(left) }
        while model.steps?.count ?? 0 < 3, model.page > 0 { key(left); try await wait("panels") { model.steps != nil } }
        try await wait("the page after stepping back") { (model.loader?.page(model.page)?.image.width ?? 0) > 600 }
        key("z"); #expect(model.peeking && view.viewport.focus == ReaderModel.wholePage); snapshot("zoomed out")
        key("z"); #expect(!model.peeking)
        let found = model.steps!.map(model.rotation.apply), page = model.page
        key("e"); snapshot("editing"); key("1"); key("\u{7f}")
        // Nothing was selected yet, so neither key may have changed anything.
        #expect(model.finder?.correction(page) == nil)
        model.editing { $0.press(CGPoint(x: found[0].midX, y: found[0].midY), reach: CGSize(width: 0.01, height: 0.01)); $0.release() }
        if model.edit?.selected == nil { model.editing { $0.press(CGPoint(x: found[0].minX + 0.02, y: found[0].minY + 0.02), reach: CGSize(width: 0.01, height: 0.01)); $0.release() } }
        key("\u{7f}"); snapshot("one deleted"); key("e")
        #expect(model.steps?.count == found.count - 1)
        model.saveNow()
        let again = reader(); again.open(file)
        try await wait("reopen") { again.comic != nil && !again.isOpening && again.steps != nil }
        #expect(again.panelMode && again.page == page && again.steps == model.steps)

        let after = try FileManager.default.attributesOfItem(atPath: path)
        #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date && after[.size] as? Int == before[.size] as? Int)
    }

    /// Reads a whole comic in pairs with panel mode on, and checks that it takes the same steps as reading page by page.
    /// PAIRS="4,90" saves pictures of the pairs holding those pages instead of reading on.
    @Test(arguments: comics) func readsAWholeComicInPairs(_ path: String) async throws {
        Prefs.register()
        for k in [Prefs.swipeAnimation, Prefs.panelAnimation, Prefs.panelWholeFirst] { UserDefaults.standard.set(false, forKey: k) }
        UserDefaults.standard.set(true, forKey: Prefs.closeUp)
        UserDefaults.standard.set(0.6, forKey: Prefs.panelDim)
        let env = ProcessInfo.processInfo.environment, file = URL(fileURLWithPath: path)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let detector = try ModelDetector(package: root.appendingPathComponent("build/Comic Reader.app/Contents/Resources/manga-panel-rfdetr-med-576-fp16.mlmodelc"))
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("real-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: data) }
        let model = ReaderModel(store: ProgressStore(folder: data), panelStores: PanelStores(folder: data)) { try detector.detect($0) }
        let size = CGSize(width: 1500, height: 940)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = PageView(model: model)
        model.pageView = view; window.contentView = view; view.frame = CGRect(origin: .zero, size: size)
        func key(_ c: String) {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!)
        }
        func wait(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<4000 { if ok() { return }; try await Task.sleep(for: .milliseconds(5)) }
            Issue.record("timed out waiting for \(what)")
        }
        func snapshot(_ name: String) async throws {
            guard let out = env["SNAPSHOTS"] else { return }
            try await wait("sharp pages") { model.sheet.pages.allSatisfy { model.loader?.page($0) != nil } && !model.loader!.usage.busy }
            try await Task.sleep(for: .milliseconds(40)); CATransaction.flush()
            let c = CGContext(data: nil, width: 3000, height: 1880, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: 1880); c.scaleBy(x: 2, y: -2)   // as on a Retina screen; view.layer!.render(in: c)
            try? Fixtures.encode(c.makeImage()!, as: .jpeg).write(to: URL(fileURLWithPath: out).appendingPathComponent("\(file.lastPathComponent.prefix(22)) \(name).jpg"))
        }

        model.open(file)
        try await wait("open") { model.comic != nil && !model.isOpening && model.loader?.page(model.page) != nil }
        let clock = ContinuousClock(), t = clock.now
        key("d"); try await wait("pairs") { model.pairs != nil }
        print("pairs ready in", clock.now - t)
        let count = model.pageCount, sheets = model.pairs!.sheets.map(\.pages)
        if let pages = env["PAIRS"] {
            for n in pages.split(separator: ",").compactMap({ Int($0) }) where n <= count { model.go(to: n - 1); try await snapshot("pair \(String(format: "%03d", n))") }
            return
        }
        // Whole pairs first, then panel by panel.
        for s in sheets { #expect(model.sheet.pages == s); if s != sheets.last { key(String(UnicodeScalar(NSRightArrowFunctionKey)!)) } }
        model.go(to: 0); key("p")
        var steps = 0, peak = 0
        for page in 0..<count {
            try #require(model.page == page && model.sheet.pages.contains(page))
            try await wait("page \(page + 1)") { model.steps != nil && model.loader?.page(page) != nil }
            let panels = model.steps!, sheet = model.sheet
            #expect(model.step == (panels.isEmpty ? .whole : .panel(0)))
            for i in panels.indices {
                #expect(model.step == .panel(i) && view.viewport.focus == sheet.place(panels[i], on: page))
                if i == 1, sheet.isPair, page > 3, page < 8 { try await snapshot("panel page \(page + 1)") }
                if i < panels.count - 1 { key(String(UnicodeScalar(NSRightArrowFunctionKey)!)); steps += 1 }
            }
            peak = max(peak, model.loader!.usage.peakDecodedBytes)
            if page < count - 1 { key(String(UnicodeScalar(NSRightArrowFunctionKey)!)); steps += 1 }
        }
        print("\(file.lastPathComponent): \(count) pages in \(sheets.count) sheets, \(steps + 1) steps, decoded pages peak \(peak >> 20) MB")
    }

    /// Plays the first pages with the clock turned fast, and says how long each step would have stayed.
    /// PAGES=<n> stops before that page; START=<n> begins there and lists the lettering too.
    @Test(arguments: comics) func playsARealComic(_ path: String) async throws {
        Prefs.register()
        let file = URL(fileURLWithPath: path), before = try FileManager.default.attributesOfItem(atPath: path)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let detector = try ModelDetector(package: root.appendingPathComponent("build/Comic Reader.app/Contents/Resources/manga-panel-rfdetr-med-576-fp16.mlmodelc"))
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("real-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: data) }
        let model = ReaderModel(store: ProgressStore(folder: data), panelStores: PanelStores(folder: data)) { try detector.detect($0) }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1920, height: 1176), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = PageView(model: model)
        model.pageView = view; window.contentView = view; view.frame = CGRect(x: 0, y: 0, width: 1920, height: 1176)
        func wait(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<9000 { if ok() { return }; model.tick(0); try await Task.sleep(for: .milliseconds(10)) }
            Issue.record("timed out waiting for \(what)")
        }
        model.open(file)
        try await wait("open") { model.comic != nil && !model.isOpening && model.loader?.page(0) != nil }
        if let start = Int(ProcessInfo.processInfo.environment["START"] ?? "") { model.go(to: start) }
        model.play(); model.playback.ticker?.cancel()
        var all: [Double] = [], words = 0, tours = 0, drawing: (page: Int, context: CGContext)?
        /// Every stop on its page: the balloon, numbered, and what the window shows then. Lettering that is passed over is red.
        func sketch(_ image: CGImage, _ n: Int, _ out: String) throws {
            let k = 1100 / CGFloat(image.height), size = CGSize(width: CGFloat(image.width) * k, height: 1100)
            if drawing?.page != n {
                let c = CGContext(data: nil, width: Int(size.width), height: 1100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                c.draw(image, in: CGRect(origin: .zero, size: size)); c.translateBy(x: 0, y: 1100); c.scaleBy(x: 1, y: -1); drawing = (n, c)
            }
            guard let c = drawing?.context, let part = model.focus?.part else { return }
            func box(_ r: CGRect, _ colour: CGColor, _ width: CGFloat) { c.setStrokeColor(colour); c.setLineWidth(width); c.stroke(CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height)) }
            box(part, CGColor(red: 0, green: 0.4, blue: 1, alpha: 1), 3)
            let speech = model.speechInStep ?? [], ordered = Cinema.inOrder(speech.filter(\.isRead), rightToLeft: model.rightToLeft), f = view.viewport.onScreen(part)
            func onPage(_ r: CGRect) -> CGRect { CGRect(x: part.minX + r.minX * part.width, y: part.minY + r.minY * part.height, width: r.width * part.width, height: r.height * part.height) }
            for s in speech where !s.isRead { box(onPage(s.place), CGColor(red: 1, green: 0, blue: 0, alpha: 1), 2) }
            for (i, s) in ordered.enumerated() {
                let r = onPage(s.place), shot = model.playback.take.views[i + 2].shot
                box(r, CGColor(red: 0, green: 0.7, blue: 0, alpha: 1), 2)
                // The window, taken back through the view onto the panel.
                let w = view.bounds.size, seen = CGRect(x: (-w.width / 2 - shot.x) / shot.zoom + w.width / 2, y: (-w.height / 2 - shot.y) / shot.zoom + w.height / 2, width: w.width / shot.zoom, height: w.height / shot.zoom)
                box(onPage(CGRect(x: (seen.minX - f.minX) / f.width, y: (seen.minY - f.minY) / f.height, width: seen.width / f.width, height: seen.height / f.height)), CGColor(red: 1, green: 0.6, blue: 0, alpha: 0.6), 1)
                let p = CGPoint(x: r.minX * size.width, y: r.minY * size.height)
                c.setFillColor(CGColor(red: 0, green: 0.5, blue: 0, alpha: 1)); c.fill(CGRect(x: p.x - 2, y: p.y - 2, width: 24, height: 24))
                c.saveGState(); c.translateBy(x: p.x + 3, y: p.y + 17); c.scaleBy(x: 1, y: -1); c.textPosition = .zero
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "\(i + 1)", attributes: [.font: NSFont.boldSystemFont(ofSize: 18), .foregroundColor: NSColor.white])), c); c.restoreGState()
            }
            try Fixtures.encode(c.makeImage()!, as: .jpeg).write(to: URL(fileURLWithPath: out).appendingPathComponent("\(file.deletingPathExtension().lastPathComponent.prefix(12)) \(String(format: "%03d", n + 1)).jpg"))
        }
        while model.isPlaying, model.page < min(Int(ProcessInfo.processInfo.environment["PAGES"] ?? "") ?? 12, model.pageCount - 1) {
            let page = model.page
            try await wait("page \(page)") { model.steps != nil && model.playback.speech[page] != nil && (model.loader!.page(page) != nil || model.loader!.hasFailed(page)) }
            model.tick(0)
            let speech = model.speechInStep ?? [], stays = model.playback.planned, take = model.playback.take, stops = take.views.dropFirst(2)
            let count = speech.map(\.words).reduce(0, +), passed = speech.filter { !$0.isRead }
            all.append(stays); words += count; tours += stops.count
            print("page \(page + 1) step \(model.step.index.map { "\($0 + 1)" } ?? "whole"): \(count) words, \(String(format: "%.1f s", stays)), \(stops.count) stops\(stops.map { String(format: " %.1f s x%.2f", $0.end - $0.start, $0.shot.zoom) }.joined())\(passed.isEmpty ? "" : ", \(passed.count) passed over")")
            if let out = ProcessInfo.processInfo.environment["SNAPSHOTS"], let image = model.loader?.page(page)?.image, model.rotation == .none { try sketch(image, page, out) }
            model.tick(200)
        }
        let sorted = all.sorted(), total = all.reduce(0, +)
        print("steps \(all.count), \(words) words, \(Int(total)) s in all, middle \(String(format: "%.1f", sorted[sorted.count / 2])), longest \(String(format: "%.1f", sorted.last!)), \(tours) stops")
        let after = try FileManager.default.attributesOfItem(atPath: path)
        #expect(before[.modificationDate] as? Date == after[.modificationDate] as? Date && before[.size] as? Int == after[.size] as? Int, "the comic itself is never touched")
    }
}

/// On demand: BALLOONS="<comic>:<page>,<page> ..." (one a line) finds the balloon behind every line of lettering and, with SNAPSHOTS, draws them. Comics are only read.
@Suite struct RealBalloonTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BALLOONS"] != nil)) func findsRealBalloons() async throws {
        let env = ProcessInfo.processInfo.environment
        var all = 0, outlined = 0, boxed = 0, extra = 0, slow = 0.0, times: [Double] = []
        for (k, job) in env["BALLOONS"]!.split(separator: "\n").enumerated() {
            let cut = job.lastIndex(of: ":")!, comic = try Comic(url: URL(fileURLWithPath: String(job[..<cut])))
            for n in job[job.index(after: cut)...].split(separator: ",").compactMap({ Int($0) }) where comic.pages.indices.contains(n) {
                guard let page = try comic.source(ofPage: n).decode(scale: { 2200 / $0.height }), let words = await Lettering.read(page.image, .none) else { continue }
                let lines = words.lines.map(\.place)
                var found: [Balloon] = [], missed: [CGRect] = []
                for l in lines {
                    let s = Date(), b = Balloon.find(in: page.image, at: CGPoint(x: l.midX, y: l.midY), lines: lines)
                    times.append(-s.timeIntervalSinceNow); all += 1
                    if let b { if b.hasOutline { outlined += 1 } else { boxed += 1 }; if !found.contains(where: { $0.place == b.place }) { found.append(b) } } else { missed.append(l) }
                }
                // Lettering only found by reading the page piece by piece: clicked on, as a reader would, through all the app does.
                var unread: [Balloon] = []
                for y in stride(from: 0.0, to: 1, by: 0.2) { for x in stride(from: 0.0, to: 1, by: 0.34) {
                    let w = Double(page.image.width), h = Double(page.image.height), part = CGRect(x: x * w, y: y * h, width: 0.4 * w, height: 0.26 * h).intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
                    for l in await Lettering.read(page.image.cropping(to: part)!, .none)?.lines ?? [] {
                        let p = CGPoint(x: (part.minX + l.place.midX * part.width) / w, y: (part.minY + l.place.midY * part.height) / h)
                        if (found + unread).contains(where: { $0.place.contains(p) }) { continue }
                        let s = Date(), b = await Lettering.balloon(at: p, in: page.image, lines: lines, .none)
                        slow = max(slow, -s.timeIntervalSinceNow)
                        if let b { unread.append(b) }
                    }
                } }
                extra += unread.count
                guard let out = env["SNAPSHOTS"] else { continue }
                let w = 800, h = page.image.height * w / page.image.width, W = CGFloat(w), H = CGFloat(h)
                let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.interpolationQuality = .high
                let whole = CGRect(x: 0, y: 0, width: W, height: H)
                c.draw(page.image, in: whole); c.setFillColor(CGColor(gray: 0, alpha: 0.72)); c.fill(whole)
                for (i, b) in (found + unread).enumerated() {
                    let r = CGRect(x: b.place.minX * W, y: H - b.place.maxY * H, width: b.place.width * W, height: b.place.height * H)
                    c.saveGState(); c.clip(to: r, mask: Self.grey(b.mask)); c.draw(page.image, in: whole); c.restoreGState()
                    if !b.hasOutline || i >= found.count { c.setStrokeColor(!b.hasOutline ? CGColor(srgbRed: 1, green: 0.6, blue: 0, alpha: 1) : CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)); c.setLineWidth(2); c.stroke(r) }
                }
                c.setStrokeColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.setLineWidth(2)
                for m in missed { c.stroke(CGRect(x: m.minX * W, y: H - m.maxY * H, width: m.width * W, height: m.height * H)) }
                try Fixtures.encode(c.makeImage()!, as: .png).write(to: URL(fileURLWithPath: out).appendingPathComponent(String(format: "b%02d-%03d.png", k, n)))
            }
        }
        times.sort()
        print("BALLOONS \(all) lines: \(outlined) outlined, \(boxed) boxed, \(all - outlined - boxed) nothing; \(extra) more by reading closer (slowest \(Int(slow * 1000)) ms); typical \(Int((times.isEmpty ? 0 : times[times.count / 2]) * 1000)) ms, slowest \(Int((times.last ?? 0) * 1000)) ms")
    }
    /// Clipping wants a grey picture, where white shows.
    private static func grey(_ m: CGImage) -> CGImage {
        let c = CGContext(data: nil, width: m.width, height: m.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        c.draw(m, in: CGRect(x: 0, y: 0, width: m.width, height: m.height)); return c.makeImage()!
    }
}

/// On demand: DEPTHS="<comic>:<page>,<page> ..." (one a line) takes the panels apart for the depth effect, says how long that takes and, with SNAPSHOTS, draws how each ends. Comics are only read.
@Suite struct RealDepthTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DEPTHS"] != nil)) func takesRealPanelsApart() async throws {
        let env = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let detector = try ModelDetector(package: root.appendingPathComponent("build/Comic Reader.app/Contents/Resources/manga-panel-rfdetr-med-576-fp16.mlmodelc"))
        var all = 0, split = 0, times: [Double] = []
        for (k, job) in env["DEPTHS"]!.split(separator: "\n").enumerated() {
            let cut = job.lastIndex(of: ":")!, comic = try Comic(url: URL(fileURLWithPath: String(job[..<cut])))
            for n in job[job.index(after: cut)...].split(separator: ",").compactMap({ Int($0) }) where comic.pages.indices.contains(n) {
                guard let page = try comic.source(ofPage: n).decode(scale: { min(1, 2400 / $0.height) }), let words = await Lettering.read(page.image, .none) else { continue }
                for (i, part) in try detector.detect(page.image).steps.enumerated() {
                    let s = Date(), d = Depth.split(page.image, part: part, lines: words.lines.map(\.place), subject: Subject.find)
                    all += 1; times.append(Date().timeIntervalSince(s))
                    guard let d else { continue }
                    split += 1
                    print("page \(n) panel \(i): lifted to \(d.lift)")
                    guard let out = env["SNAPSHOTS"], let was = page.image.cropping(to: CGRect(x: d.part.minX * CGFloat(page.image.width), y: d.part.minY * CGFloat(page.image.height), width: CGFloat(d.back.width), height: CGFloat(d.back.height))) else { continue }
                    let w = d.back.width, h = d.back.height
                    let c = CGContext(data: nil, width: 2 * w + 10, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                    let r = CGRect(x: w + 10, y: 0, width: w, height: h)
                    c.draw(was, in: CGRect(x: 0, y: 0, width: w, height: h)); c.draw(d.back, in: r)
                    c.saveGState()
                    c.clip(to: CGRect(x: r.minX + d.inside.minX * r.width, y: (1 - d.inside.maxY) * r.height, width: d.inside.width * r.width, height: d.inside.height * r.height))
                    let z = d.lift, m = CGPoint(x: r.minX + d.middle.x * r.width, y: (1 - d.middle.y) * r.height), f = CGRect(x: m.x - z * (m.x - r.minX), y: m.y - z * m.y, width: z * r.width, height: z * r.height)
                    let falls = (z - 1) * 0.2 * min(r.width, r.height)
                    if let s = d.shadow { c.setAlpha(CGFloat(Relief.darkness(.init(zoom: z)))); c.draw(s, in: f.offsetBy(dx: falls * 0.5, dy: -falls)); c.setAlpha(1) }
                    c.draw(d.front, in: f); c.restoreGState()
                    if let t = d.top { c.draw(t, in: r) }
                    try Fixtures.encode(c.makeImage()!, as: .jpeg).write(to: URL(fileURLWithPath: out).appendingPathComponent("\(env["NAME"] ?? "")\(k)-\(n)-\(i).jpg"))
                }
            }
        }
        times.sort()
        print("\(all) panels, \(split) in layers, \(times.isEmpty ? "" : String(format: "middle %.2f s, slowest %.2f s", times[times.count / 2], times.last!))")
    }
}

/// On demand: TOUCHING="<comic>" (one a line), EVERY and START draw, with SNAPSHOTS, each page on which balloons that touch are told apart: what was one is blue, all others are orange, the parts are green and numbered as they are read. Comics are only read.
@Suite struct TouchingBalloonTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TOUCHING"] != nil)) func tellsRealBalloonsApart() async throws {
        let env = ProcessInfo.processInfo.environment, every = Int(env["EVERY"] ?? "") ?? 10, start = Int(env["START"] ?? "") ?? 4
        var pages = 0, before = 0, after = 0, split = 0, slow = 0.0, time = (one: 0.0, two: 0.0)
        for path in env["TOUCHING"]!.split(separator: "\n") {
            let comic = try Comic(url: URL(fileURLWithPath: String(path)))
            for n in stride(from: start, to: comic.pages.count, by: every) {
                guard let page = try? comic.source(ofPage: n).decode(scale: { 2200 / $0.height }), let words = await Lettering.readPage(page.image, .none) else { continue }
                let s = Date(), one = Balloon.speech(in: page.image, lines: words.lines, apart: false), t = Date(), two = Cinema.inOrder(Balloon.speech(in: page.image, lines: words.lines), rightToLeft: false)
                time.one += t.timeIntervalSince(s); time.two += Date().timeIntervalSince(t); slow = max(slow, Date().timeIntervalSince(t) - t.timeIntervalSince(s)); pages += 1; before += one.count; after += two.count
                let whole = one.filter { !two.contains($0) }, parts = two.filter { !one.contains($0) }
                guard !parts.isEmpty || env["ALL"] != nil else { continue }
                split += whole.count
                let name = "\(comic.key.prefix(6)) \(String(format: "%04d", n + 1))"
                print("TOUCHING \(name): \(whole.count) -> \(parts.count), words \(whole.map(\.words)) -> \(parts.map(\.words))")
                guard let out = env["SNAPSHOTS"] else { continue }
                let k = 1100 / CGFloat(page.image.height), w = CGFloat(page.image.width) * k
                let c = CGContext(data: nil, width: Int(w), height: 1100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                c.draw(page.image, in: CGRect(x: 0, y: 0, width: w, height: 1100))
                func box(_ r: CGRect, _ colour: CGColor, _ line: CGFloat) -> CGRect { let q = CGRect(x: r.minX * w, y: (1 - r.maxY) * 1100, width: r.width * w, height: r.height * 1100); c.setStrokeColor(colour); c.setLineWidth(line); c.stroke(q); return q }
                for s in two where one.contains(s) { _ = box(s.place, CGColor(red: 1, green: 0.5, blue: 0, alpha: 1), 3) }
                for s in whole { _ = box(s.place, CGColor(red: 0, green: 0.4, blue: 1, alpha: 1), 5) }
                for (i, s) in parts.enumerated() {
                    let q = box(s.place, CGColor(red: 0, green: 0.7, blue: 0, alpha: 1), 2)
                    c.setFillColor(CGColor(red: 0, green: 0.5, blue: 0, alpha: 1)); c.fill(CGRect(x: q.minX, y: q.maxY - 20, width: 20, height: 20)); c.textPosition = CGPoint(x: q.minX + 4, y: q.maxY - 16)
                    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "\(i + 1)", attributes: [.font: NSFont.boldSystemFont(ofSize: 16), .foregroundColor: NSColor.white])), c)
                }
                try Fixtures.encode(c.makeImage()!, as: .jpeg).write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name).jpg"))
            }
        }
        print("TOUCHING \(pages) pages, \(before) balloons before, \(after) after; \(split) taken apart; seconds \(String(format: "%.1f, telling apart %.1f, at most %.2f more on one page", time.one, time.two, slow))")
    }
}
