import Testing
import Foundation
import CoreGraphics
@testable import ComicCore
import ComicFixtures

struct CinemaTests {
    let view = CGSize(width: 1200, height: 800)

    @Test func wordsTakeTimeAndPaceShortensIt() {
        func t(_ w: Int?, page: Bool = false, pace: Double = 1) -> Double { Cinema.dwell(words: w, wholePage: page, pace: pace) }
        #expect(t(0) == 2.5 && abs(t(28) - 12.5) < 0.001 && t(0, page: true) == 3.5)
        #expect(t(0) < t(nil) && t(nil) < t(30))
        #expect(abs(t(28, pace: 2) - 6.25) < 0.001 && abs(t(28, pace: 0.5) - 25) < 0.001)
        #expect(t(5000) == 60, "never stuck")
        #expect(t(5000, page: true) == 20)
    }

    @Test func paceMovesOneStepAndStopsAtTheEnds() {
        #expect(Cinema.pace(1, faster: true) == 1.25 && Cinema.pace(1, faster: false) == 0.75)
        #expect(Cinema.pace(2, faster: true) == 2 && Cinema.pace(0.5, faster: false) == 0.5)
        #expect(Cinema.pace(1.1, faster: true) == 1.25 && Cinema.pace(1.1, faster: false) == 1)
    }

    private func shots(_ w: CGFloat, _ h: CGFloat, page: Bool = false, rtl: Bool = false, pace: Double = 1) -> (CGRect, CGRect) {
        let d = Cinema.take(panel: CGSize(width: w, height: h), view: view, wholePage: page, rightToLeft: rtl, pace: pace, speech: [.init(place: .zero, words: 20, line: 1, isRead: false)])
        let r = CGRect(x: (1200 - w) / 2, y: (800 - h) / 2, width: w, height: h)
        return (d.views[0].shot.apply(r, in: view), d.views.last!.shot.apply(r, in: view))
    }
    private func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.01 }

    @Test func aWidePanelIsFollowedFromEndToEnd() {
        let (a, b) = shots(1140, 300)
        #expect(near(a.minX, 30) && near(b.maxX, 1170), "starts at its left edge, ends at its right edge")
        #expect(a.width > 1140 * 1.49 && a.height <= 800 && near(a.midY, 400) && near(b.midY, 400))
        let (c, d) = shots(1140, 300, rtl: true)
        #expect(c == b && d == a, "manga runs the other way")
    }

    @Test func aTallPanelIsFollowedDownwards() {
        for rtl in [false, true] {
            let (a, b) = shots(300, 760, rtl: rtl)
            #expect(near(a.minY, 20) && near(b.maxY, 780) && near(a.midX, 600) && a.width <= 1200)
        }
    }

    @Test func followingIsNeverFast() {
        for pace in [0.5, 1, 2, 8, 30] {
            let (a, b) = shots(1140, 300, pace: pace)
            #expect((a.minX - b.minX) / Cinema.dwell(words: 20, wholePage: false, followed: true, pace: pace) <= 1140 / 12 + 0.01)
        }
    }

    // MARK: Balloons

    private func speech(_ x: CGFloat, _ y: CGFloat, _ words: Int = 7, w: CGFloat = 0.2, h: CGFloat = 0.1, line: CGFloat = 0.25, isRead: Bool = true) -> Speech { .init(place: CGRect(x: x, y: y, width: w, height: h), words: words, line: line, isRead: isRead) }
    private func tour(_ s: [Speech], _ panel: CGSize = CGSize(width: 1000, height: 760), page: Bool = false, rtl: Bool = false, pace: Double = 1) -> Cinema.Take {
        Cinema.take(panel: panel, view: view, wholePage: page, rightToLeft: rtl, pace: pace, speech: s)
    }
    /// A balloon as it is on screen in one of the views.
    private func seen(_ s: Speech, _ shot: Cinema.Shot, _ panel: CGSize = CGSize(width: 1000, height: 760)) -> CGRect {
        shot.apply(CGRect(x: (1200 - panel.width) / 2 + s.place.minX * panel.width, y: (800 - panel.height) / 2 + s.place.minY * panel.height, width: s.place.width * panel.width, height: s.place.height * panel.height), in: view)
    }

    @Test func startsWithTheSceneAndThenGoesToEachBalloon() {
        let a = speech(0.1, 0.05), b = speech(0.6, 0.1, 14), c = speech(0.4, 0.8, 1), t = tour([c, b, a])
        #expect(t.views.count == 5 && t.views[0].shot == .still && t.views[1].shot.zoom <= 1.05 && near(t.views[1].end, 2), "all of the panel for two seconds")
        for (v, s) in zip(t.views.dropFirst(2), [a, b, c]) {
            let r = seen(s, v.shot)
            #expect(v.shot.zoom >= 1.7 && v.shot.zoom <= Cinema.closest && r.minX >= 0 && r.minY >= 0 && r.maxX <= 1200 && r.maxY <= 800, "\(r)")
            #expect(near(v.end - v.start, Cinema.settle + max(Double(s.words) * Cinema.perWord, 0.7)), "held still for as long as it takes to read")
        }
        for (v, next) in zip(t.views.dropFirst(), t.views.dropFirst(2)) { #expect(near(next.start - v.end, Cinema.travel)) }
        #expect(near(t.seconds, t.views.last!.end) && Set(t.views.dropFirst(2).map(\.shot.zoom)).count == 1, "all from equally near")
        let fast = tour([c, b, a], pace: 2)
        #expect(near(fast.seconds, t.seconds / 2) && fast.views.map(\.shot) == t.views.map(\.shot))
    }

    @Test func aBalloonInTheMiddleOfThePanelEndsUpInTheMiddleOfTheWindow() {
        let r = seen(speech(0.4, 0.45), tour([speech(0.4, 0.45)]).views[2].shot)
        #expect(near(r.midX, 600) && near(r.midY, 400))
    }

    /// Whatever the shape of the panel and wherever the balloon is, even where it sticks out, all of it is seen.
    @Test func allOfABalloonIsAlwaysSeen() {
        for panel in [CGSize(width: 1000, height: 760), CGSize(width: 300, height: 760), CGSize(width: 1140, height: 250), CGSize(width: 533, height: 800)] {
            for s in [speech(0, 0), speech(0.8, 0.9), speech(-0.1, -0.05), speech(0.9, 0.95), speech(0.02, 0.02, w: 0.96, h: 0.3), speech(0.1, 0.02, w: 0.3, h: 0.96), speech(0, 0, w: 1, h: 1)] {
                let v = tour([s], panel).views[2], r = seen(s, v.shot, panel), whole = seen(speech(0, 0, w: 1, h: 1), v.shot, panel)
                #expect(r.minX > -0.5 && r.minY > -0.5 && r.maxX < 1200.5 && r.maxY < 800.5 && v.shot.zoom >= 1, "\(panel) \(s.place): \(r)")
                // No more empty space beside the panel than there has to be.
                if s.place.minX >= 0, s.place.maxX <= 1, whole.width > 1200 { #expect(whole.minX < 31 && whole.maxX > 1169) }
            }
        }
    }

    @Test func balloonsAreReadInOrder() {
        func order(_ s: [Speech], rtl: Bool = false) -> [Int] { Cinema.inOrder(s, rightToLeft: rtl).map { s.firstIndex(of: $0)! } }
        #expect(order([speech(0.7, 0.05), speech(0.1, 0.08)]) == [1, 0], "side by side: from the left, even if that one hangs a little lower")
        #expect(order([speech(0.7, 0.05), speech(0.1, 0.08)], rtl: true) == [0, 1])
        #expect(order([speech(0.1, 0.05), speech(0.7, 0.08)], rtl: true) == [1, 0])
        #expect(order([speech(0.1, 0.3), speech(0.7, 0.05)]) == [1, 0], "clearly higher comes first")
        #expect(order([speech(0.15, 0.14), speech(0.2, 0.05)]) == [1, 0], "one below the other")
        #expect(order([speech(0.1, 0.5), speech(0.6, 0.52), speech(0.1, 0.02), speech(0.6, 0)]) == [2, 3, 0, 1], "row by row")
        #expect(order([speech(0.5, 0.02, h: 0.3), speech(0.12, 0.08, h: 0.15), speech(0.1, 0.12)]) == [1, 2, 0], "of two to the left, the upper one")
        #expect(order([speech(0.6, 0.02), speech(0.35, 0.08), speech(0.1, 0.14)]) == [1, 0, 2], "down a staircase")
        #expect(order([]) == [])
    }

    @Test func soundsAreNotGoneTo() {
        let boom = speech(0.3, 0.3, 1, isRead: false), t = tour([boom])
        #expect(t.views.count == 2 && near(t.seconds, 2.5 + Cinema.perWord), "only looked at")
        #expect(tour([boom, speech(0.1, 0.1)]).views.count == 3 && near(tour([boom, speech(0.1, 0.1)]).views[2].start, 2 + Cinema.perWord + Cinema.travel))
    }

    @Test func aPageWithoutPanelsIsGoneThroughToo() {
        let t = tour([speech(0.1, 0.1)], CGSize(width: 533, height: 800), page: true)
        #expect(t.views.count == 3 && t.views[0].shot.zoom == 1.06 && t.views[1].shot == .still && near(t.views[1].start, 3))
        #expect(tour((0..<90).map { speech(0.1, CGFloat($0) / 100, 30) }).seconds < 121, "never stuck")
    }

    @Test func goesOnFromTheSamePlace() {
        let unknown = Cinema.take(panel: CGSize(width: 1000, height: 760), view: view, wholePage: false, rightToLeft: false, pace: 1, speech: nil), found = tour([speech(0.1, 0.1), speech(0.6, 0.6)])
        #expect(near(unknown.seconds, 2.5 + 12 * Cinema.perWord))
        #expect(near(found.resume(unknown, at: 1), 1) && near(found.resume(unknown, at: 6), 2), "balloons found late are not passed over")
        let fast = tour([speech(0.1, 0.1), speech(0.6, 0.6)], pace: 2)
        #expect(near(fast.resume(found, at: 6), 3) && near(Cinema.Take(still: 4).resume(found, at: 3), 3))
    }

    @Test func aBalloonBelongsToOnePanel() {
        let big = CGRect(x: 0, y: 0, width: 1, height: 0.5), inset = CGRect(x: 0.6, y: 0.1, width: 0.3, height: 0.3), low = CGRect(x: 0, y: 0.48, width: 1, height: 0.5), all = [big, inset, low]
        func owner(_ s: Speech) -> [Int] { all.indices.filter { !Speech.of([s], in: all, $0).isEmpty } }
        #expect(owner(speech(0.1, 0.1)) == [0] && owner(speech(0.65, 0.2)) == [1] && owner(speech(0.1, 0.42)) == [0] && owner(speech(0.1, 0.46)) == [2])
        #expect(owner(speech(0.1, 0.99)) == [] && Speech.of([speech(0.1, 0.1)], in: [], 0).isEmpty)
        let p = Speech.of([speech(0.65, 0.2)], in: all, 1)[0].place
        #expect(near(p.minX, 0.05 / 0.3) && near(p.minY, 1.0 / 3) && near(p.width, 2.0 / 3))
    }

    @Test func aLongPanelStaysLonger() {
        #expect(Cinema.dwell(words: 0, wholePage: false, followed: true, pace: 1) == 4)
        #expect(Cinema.isFollowed(panel: CGSize(width: 300, height: 760), view: view) && !Cinema.isFollowed(panel: CGSize(width: 1140, height: 700), view: view) && !Cinema.isFollowed(panel: .zero, view: view))
    }

    @Test func aPanelTheShapeOfTheWindowStaysWholeThroughout() {
        for (w, h) in [(1140.0, 760.0), (1140, 650), (1000, 760)] {
            let (a, b) = shots(w, h), window = CGRect(origin: .zero, size: view).insetBy(dx: -0.01, dy: -0.01)
            #expect(window.contains(a) && window.contains(b) && b.width > a.width)
        }
    }

    @Test func aWholePageEndsShowingAllOfIt() {
        let (a, b) = shots(533, 800, page: true)
        #expect(b == CGRect(x: 333.5, y: 0, width: 533, height: 800) && a.height > b.height)
        #expect(Cinema.take(panel: .zero, view: view, wholePage: false, rightToLeft: false, pace: 1, speech: []) == .init(still: 2.5))
    }

    // MARK: Glow

    private func picture(_ left: (CGFloat, CGFloat, CGFloat), _ right: (CGFloat, CGFloat, CGFloat)) -> CGImage {
        let c = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for (i, k) in [left, right].enumerated() { c.setFillColor(red: k.0, green: k.1, blue: k.2, alpha: 1); c.fill(CGRect(x: 200 * i, y: 0, width: 200, height: 300)) }
        return c.makeImage()!
    }
    private func colour(_ i: CGImage, _ x: Int, _ y: Int) -> [Int] {
        let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 4 * i.width, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        let p = c.data!.bindMemory(to: UInt8.self, capacity: 4 * i.width * i.height)
        return (0..<3).map { Int(p[4 * (y * i.width + x) + $0]) }
    }

    @Test func glowTakesTheColoursOfThePanelAndStaysDark() throws {
        let g = try #require(Cinema.glow(of: picture((0.9, 0.1, 0.1), (0.1, 0.2, 0.9)), part: CGRect(x: 0, y: 0, width: 1, height: 1)))
        let l = colour(g, 40, 128), r = colour(g, 216, 128)
        #expect(l[0] > 2 * l[2] && r[2] > 2 * r[0], "red on the left, blue on the right")
        #expect((l + r).max()! < 150)
        let left = try #require(Cinema.glow(of: picture((0.9, 0.1, 0.1), (0.1, 0.2, 0.9)), part: CGRect(x: 0, y: 0, width: 0.45, height: 1)))
        #expect(colour(left, 216, 128)[0] > 2 * colour(left, 216, 128)[2], "only the panel's own colours")
        let white = try #require(Cinema.glow(of: picture((1, 1, 1), (1, 1, 1)), part: CGRect(x: 0, y: 0, width: 1, height: 1)))
        #expect(colour(white, 128, 128).max()! < 70, "paper does not light up the room")
        if let out = ProcessInfo.processInfo.environment["SNAPSHOTS"], let data = try? Data(contentsOf: URL(fileURLWithPath: out).appendingPathComponent("glow in.jpg")), let p = ImageDecoder.decode(data, scale: { _ in 1 }), let g = Cinema.glow(of: p.image, part: CGRect(x: 0, y: 0, width: 1, height: 1)) {
            try Fixtures.encode(g, as: .png).write(to: URL(fileURLWithPath: out).appendingPathComponent("glow out.png"))
        }
        #expect(Cinema.glow(of: picture((1, 1, 1), (1, 1, 1)), part: CGRect(x: 2, y: 2, width: 1, height: 1)) == nil)
    }

    // MARK: Words

    @Test func twoReadingsOfAPageGoTogether() {
        func l(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ words: Int) -> PageWords.Line { .init(place: CGRect(x: x, y: y, width: w, height: 0.02), words: words) }
        var p = PageWords([l(0.1, 0.1, 0.2, 4), l(0.5, 0.1, 0.1, 1)])
        p.add([l(0.101, 0.101, 0.1, 2), l(0.5, 0.1, 0.3, 5), l(0.1, 0.5, 0.2, 3)])
        #expect(p.lines == [l(0.1, 0.1, 0.2, 4), l(0.5, 0.1, 0.3, 5), l(0.1, 0.5, 0.2, 3)], "each line once, as much of it as was read")
    }

    @Test func wordsAreCountedInThePanelTheyAreIn() {
        let w = PageWords([.init(place: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.02), words: 4), .init(place: CGRect(x: 0.4, y: 0.1, width: 0.2, height: 0.02), words: 3), .init(place: CGRect(x: 0.1, y: 0.8, width: 0.2, height: 0.02), words: 9)])
        #expect(w.count(in: CGRect(x: 0, y: 0, width: 0.45, height: 0.5)) == 4)
        #expect(w.count(in: CGRect(x: 0, y: 0, width: 1, height: 1)) == 16)
        let l = w.lines(in: CGRect(x: 0.1, y: 0, width: 0.4, height: 0.5))
        #expect(l.count == 1 && near(l[0].place.minX, 0) && near(l[0].place.minY, 0.2) && near(l[0].place.width, 0.5))
        #expect(PageWords.words(in: "WAIT -- IT'S 3 O'CLOCK!") == 4)
        #expect(PageWords.words(in: "") == 0 && PageWords.words(in: "... !?") == 0)
        #expect(PageWords.words(in: "ちょっと待って") == 4)
    }
}
