import Testing
import AppKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// The depth effect of cinema mode, on a drawn page, with real lettering and with macOS really finding the figure.
extension PanelModeTests {
    /// Three panels with a robot in each, one of them under a balloon.
    private static func robots() -> Data {
        let c = CGContext(data: nil, width: 800, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.translateBy(x: 0, y: 1200); c.scaleBy(x: 0.5, y: -0.5)   // the stand-in detector knows pages by this width
        c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: 1600, height: 2400))
        for (i, p) in three.enumerated() {
            let r = CGRect(x: p.minX * 1600, y: p.minY * 2400, width: p.width * 1600, height: p.height * 2400), s = min(r.width, r.height) / 720, x = r.midX, y = r.midY
            c.saveGState(); c.clip(to: r)
            let g = CGGradient(colorsSpace: nil, colors: [CGColor(srgbRed: 0.36, green: 0.24, blue: 0.33, alpha: 1), CGColor(srgbRed: 0.55, green: 0.36, blue: 0.32, alpha: 1)] as CFArray, locations: nil)!
            c.drawLinearGradient(g, start: r.origin, end: CGPoint(x: r.minX, y: r.maxY), options: [])
            c.setStrokeColor(CGColor(srgbRed: 0.08, green: 0.09, blue: 0.16, alpha: 1)); c.setLineWidth(12 * s)
            func box(_ b: CGRect, _ round: CGFloat, _ colour: CGColor) { let q = CGPath(roundedRect: CGRect(x: x + b.minX * s, y: y + b.minY * s, width: b.width * s, height: b.height * s), cornerWidth: round * s, cornerHeight: round * s, transform: nil); c.setFillColor(colour); c.addPath(q); c.drawPath(using: .fillStroke) }
            let teal = CGColor(srgbRed: 0.5, green: 0.71, blue: 0.69, alpha: 1), cream = CGColor(srgbRed: 1, green: 0.96, blue: 0.87, alpha: 1)
            box(CGRect(x: -110, y: 60, width: 220, height: 200), 25, CGColor(srgbRed: 0.3, green: 0.52, blue: 0.5, alpha: 1))
            box(CGRect(x: -150, y: -190, width: 300, height: 240), 50, teal)
            for e in [-70.0, 70] { box(CGRect(x: e - 38, y: -130, width: 76, height: 76), 38, cream); box(CGRect(x: e, y: -105, width: 26, height: 26), 13, .black) }
            if i == 0 {
                let b = CGRect(x: x - 420 * s, y: y - 300 * s, width: 400 * s, height: 190 * s)
                c.setFillColor(.white); c.setLineWidth(6 * s); c.fillEllipse(in: b); c.strokeEllipse(in: b)
                for (k, t) in ["MUCH TOO DARK", "IN HERE"].enumerated() {
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [.font: NSFont.boldSystemFont(ofSize: 36 * s)])), w = CTLineGetTypographicBounds(line, nil, nil, nil)
                    c.saveGState(); c.translateBy(x: b.midX - w / 2, y: b.midY + CGFloat(k * 46 - 10) * s); c.scaleBy(x: 1, y: -1); c.textPosition = .zero; c.setFillColor(.black); CTLineDraw(line, c); c.restoreGState()
                }
            }
            c.setLineWidth(16 * s); c.stroke(r); c.restoreGState()
        }
        return Fixtures.encode(c.makeImage()!, as: .png)
    }
    /// Plays the robots with the clock in the test's hands, up to where the first panel has been taken apart.
    private func playRobots(rotation: Int = 0) async throws {
        let page = Self.robots()
        try Fixtures.zip([.init("p1.png", page), .init("p2.png", page)]).write(to: folder.appendingPathComponent("R 1.cbz"))
        try await open("R 1.cbz")
        if rotation != 0 { model.rotate(rotation) }
        model.play(); model.playback.ticker?.cancel()
        try await wait("panels") { model.steps?.count == 3 }
        for _ in 0..<9000 where model.playback.speech[0] == nil || model.playback.depths.isEmpty || model.playback.isSplitting { model.tick(0); try await Task.sleep(for: .milliseconds(10)) }   // the first time, macOS takes up to a minute to get ready
        model.tick(0)
    }
    /// The layers lie exactly over their panel.
    private func lies(_ r: Relief, onPanel i: Int) -> Bool {
        let f = r.layer.frame, p = view.viewport.onScreen(model.sheet.place(model.steps![i], on: r.page))
        return abs(f.minX - p.minX) < 1.5 && abs(f.minY - p.minY) < 1.5 && abs(f.maxX - p.maxX) < 1.5 && abs(f.maxY - p.maxY) < 1.5
    }

    @Test(arguments: [0, 1]) func charactersComeForwardWhilePlaying(_ turn: Int) async throws {
        try await playRobots(rotation: turn)
        #expect(model.playback.depths.map(\.page) == [0, 0] || model.playback.depths.count == 1)
        let r = try #require(view.relief, "the first panel in layers")
        #expect(lies(r, onPanel: 0) && model.playback.take.views.count == 3 && r.front.transform.m11 == 1 && r.shadow.opacity == 0, "ends in its place, at the balloon: \(r.layer.frame)")
        #expect(r.front.contents != nil && r.layer.sublayers!.last!.contents != nil, "the balloon is kept apart")
        snapshot("depth \(turn == 0 ? "upright" : "turned")")

        for _ in 0..<1000 where model.playback.depths.count < 2 || model.playback.isSplitting { model.tick(0); try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.playback.depths.count == 2, "the next panel is ready before its turn")
        model.tick(200)
        let next = try #require(view.relief)
        #expect(at == "0.1" && next !== r && lies(next, onPanel: 1) && next.front.transform.m11 == next.lift && next.lift >= 1.05 && next.shadow.opacity > 0.5)
        try await wait("the first to go") { r.layer.superlayer == nil }
        model.pause()
        #expect(view.relief == nil && model.playback.depths.isEmpty)
        try await wait("the page alone") { next.layer.superlayer == nil }
    }

    /// In real time: nothing jumps, neither when the layers come nor when they go.
    @Test func comesForwardSmoothly() async throws {
        UserDefaults.standard.set(true, forKey: Prefs.panelAnimation); defer { UserDefaults.standard.set(false, forKey: Prefs.panelAnimation) }
        try await playRobots()
        for _ in 0..<1000 where model.playback.depths.count < 2 || model.playback.isSplitting { model.tick(0); try await Task.sleep(for: .milliseconds(10)) }
        model.tick(200)   // on to the second panel, which has no lettering
        let stays = model.playback.planned
        let r = try #require(view.relief), start = Date()
        var last = start, seen: [(at: TimeInterval, zoom: CGFloat, shows: Float)] = [], left: TimeInterval?, frames = 0
        while Date().timeIntervalSince(start) < stays + 1.2 {
            try await Task.sleep(for: .milliseconds(50))
            let t = Date().timeIntervalSince(start)
            model.tick(Date().timeIntervalSince(last))
            if at == "0.2", left == nil { left = t }
            last = Date()
            CATransaction.flush()
            if r.layer.superlayer != nil { seen.append((t, r.front.presentation()?.transform.m11 ?? 1, r.layer.presentation()?.opacity ?? 1)) }
            if let out = ProcessInfo.processInfo.environment["SNAPSHOTS"], Int(t / 0.3) > frames - 1, let now = view.layer?.presentation() {
                let c = CGContext(data: nil, width: 450, height: 350, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.translateBy(x: 0, y: 350); c.scaleBy(x: 0.5, y: -0.5); now.render(in: c)
                try Fixtures.encode(c.makeImage()!, as: .png).write(to: URL(fileURLWithPath: out).appendingPathComponent(String(format: "move %02d.png", frames))); frames += 1
            }
        }
        model.pause()
        let lift = r.lift
        print(seen.map { String(format: "%.2f:%.4f/%.2f", $0.at, $0.zoom, $0.shows) }.joined(separator: " "))
        #expect(seen.filter { $0.at < 0.6 }.allSatisfy { $0.zoom == 1 && $0.shows < 0.01 }, "the view comes to rest on the panel first")
        #expect((seen.map(\.zoom).max() ?? 0) > lift - 0.001 && seen.count > 40)
        for (a, b) in zip(seen, seen.dropFirst()) where b.at - a.at < 0.08 { #expect(abs(b.zoom - a.zoom) < 0.025, "no jump at \(b.at)") }
        let leaving = try #require(left), gone = seen.filter { $0.at > leaving && $0.shows < 0.95 }
        #expect(seen.contains { $0.at > leaving && $0.zoom > 1.005 && $0.zoom < lift - 0.005 }, "on its way back")
        #expect(!gone.isEmpty && gone.allSatisfy { $0.zoom < 1.001 }, "back in its place before it fades")
        #expect(r.layer.superlayer == nil)
    }

    @Test func depthCanBeSwitchedOffAndComesInTimeOrNotAtAll() async throws {
        UserDefaults.standard.set(false, forKey: Prefs.cinemaDepth); defer { UserDefaults.standard.removeObject(forKey: Prefs.cinemaDepth) }
        let page = Self.robots()
        try Fixtures.zip([.init("p1.png", page)]).write(to: folder.appendingPathComponent("R 1.cbz"))
        try await open("R 1.cbz"); model.play(); model.playback.ticker?.cancel()
        try await wait("panels") { model.steps?.count == 3 }
        for _ in 0..<9000 where model.playback.speech[0] == nil { model.tick(0); try await Task.sleep(for: .milliseconds(10)) }
        for _ in 0..<5 { model.tick(0); try await Task.sleep(for: .milliseconds(10)) }
        #expect(view.relief == nil && model.playback.depths.isEmpty && !model.playback.isSplitting)

        UserDefaults.standard.set(true, forKey: Prefs.cinemaDepth)
        model.tick(0); model.tick(model.playback.planned * 0.8)   // the view is on its way by now
        for _ in 0..<1000 where model.playback.depths.isEmpty || model.playback.isSplitting { model.tick(0); try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.depthOfStep != nil && view.relief == nil, "too late for this panel")
        UserDefaults.standard.set(false, forKey: Prefs.cinemaDrift); defer { UserDefaults.standard.removeObject(forKey: Prefs.cinemaDrift) }
        #expect(model.depthOfStep == nil, "nothing moves, so nothing moves more")
    }

    @Test func layersLeaveWithTheirPage() async throws {
        try await playRobots()
        let r = try #require(view.relief)
        model.go(to: 1)
        #expect(r.layer.superlayer == nil && view.relief !== r)
        model.pause()
    }

    @Test func movesTheSameWayHoweverThePageIsTurned() {
        let c = DepthScreenHelp.picture, d = Depth(part: CGRect(x: 0, y: 0, width: 0.5, height: 0.25), inside: CGRect(x: 0, y: 0, width: 1, height: 1), back: c, front: c, top: nil)
        for r in [Rotation.none, .right, .over, .left] {
            let l = Relief(d, page: 0, rotation: r), f = CGRect(x: 30, y: 40, width: r.isSideways ? 300 : 600, height: r.isSideways ? 600 : 300)
            l.put(over: f)
            #expect(abs(l.layer.frame.minX - f.minX) < 0.01 && abs(l.layer.frame.width - f.width) < 0.01 && abs(l.layer.frame.height - f.height) < 0.01, "\(r)")
            let t = l.transform(.init(zoom: 1.04, x: 9, y: -4), on: f), moved = CGPoint(x: t.m41, y: t.m42).applying(l.layer.affineTransform())
            #expect(abs(moved.x - 9) < 0.01 && abs(moved.y + 4) < 0.01 && abs(t.m11 - 1.04) < 1e-6, "\(r): \(moved)")
        }
    }
}
private enum DepthScreenHelp {
    static let picture = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
}
