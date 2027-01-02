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

    private func shots(_ w: CGFloat, _ h: CGFloat, page: Bool = false, rtl: Bool = false, seconds: Double = 10) -> (CGRect, CGRect) {
        let d = Cinema.take(panel: CGSize(width: w, height: h), view: view, wholePage: page, rightToLeft: rtl, seconds: seconds)
        let r = CGRect(x: (1200 - w) / 2, y: (800 - h) / 2, width: w, height: h)
        return (d.from.apply(r, in: view), d.to.apply(r, in: view))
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
        for s in [1.0, 2, 4, 8, 30] {
            let (a, b) = shots(1140, 300, seconds: s)
            #expect((a.minX - b.minX) / s <= 1140 / 12 + 0.01)
        }
    }

    private func line(_ y: CGFloat, _ words: Int, height: CGFloat = 0.03) -> PageWords.Line { .init(place: CGRect(x: 0.2, y: y, width: 0.6, height: height), words: words) }
    /// A tall panel, or a wide one with the same lettering along it, for as long as it would stay.
    private func long(_ lines: [PageWords.Line], sideways: Bool = false, rtl: Bool = false) -> (take: Cinema.Take, seconds: Double) {
        let lines = sideways ? lines.map { .init(place: CGRect(x: $0.place.minY, y: 0.3, width: $0.place.height, height: 0.3), words: $0.words) } : lines
        let panel = sideways ? CGSize(width: 1140, height: 300) : CGSize(width: 300, height: 760)
        let seconds = Cinema.dwell(words: lines.map(\.words).reduce(0, +), wholePage: false, followed: Cinema.isFollowed(panel: panel, view: view), pace: 1)
        return (Cinema.take(panel: panel, view: view, wholePage: false, rightToLeft: rtl, seconds: seconds, lines: lines), seconds)
    }

    /// Nobody can read while the view moves, so all lettering gets its time before it sets off or after it has come to rest.
    @Test func theViewOnlyMovesWhenNobodyIsReading() {
        let top = long([line(0.05, 14)]).take, bottom = long([line(0.9, 14)]).take, middle = long([line(0.5, 14)]).take, both = long([line(0.05, 14), line(0.9, 28)]).take
        #expect(near(top.holdFirst, 5.4) && top.holdLast == 0 && top.to.y < top.from.y, "then it does move on")
        #expect(bottom.holdFirst == 0 && near(bottom.holdLast, 5.4))
        #expect(near(middle.holdFirst, 5.4) && middle.holdLast == 0, "already in the window, so read first")
        #expect(near(both.holdFirst, 5.4) && near(both.holdLast, 10.4))
        #expect(near(long([line(0.05, 14)], sideways: true).take.holdFirst, 5.4))
        #expect(near(long([line(0.05, 14)], sideways: true, rtl: true).take.holdLast, 5.4), "in manga the left end comes last")
        #expect(near(long([line(0.9, 14)], sideways: true, rtl: true).take.holdFirst, 5.4))
    }

    /// The sign on a tall panel that showed the trouble: three of its four lines fitted in the window at first.
    @Test func aBalloonIsNotSplitBetweenTheTwo() {
        let sign = [line(0.588, 1, height: 0.049), line(0.638, 3, height: 0.033), line(0.661, 1, height: 0.043), line(0.681, 2, height: 0.062)], t = long(sign).take
        #expect(t.holdFirst == 0 && near(t.holdLast, 7 * Cinema.perWord + Cinema.settle), "\(t)")
        #expect(near(long(sign, sideways: true).take.holdLast, 7 * Cinema.perWord + Cinema.settle))
    }

    /// Wherever the lettering is, every line of it is in the window while the view is still.
    @Test func noLineIsCutWhereItIsRead() {
        let window = CGRect(origin: .zero, size: view).insetBy(dx: -0.5, dy: -0.5)
        for rtl in [false, true] { for (from, to) in [(0.05, 0.3), (0.2, 0.75), (0.3, 0.9), (0.02, 0.97), (0.4, 0.5), (0.7, 0.99)] as [(CGFloat, CGFloat)] {
            let caption = PageWords.Line(place: CGRect(x: from, y: 0.1, width: to - from, height: 0.08), words: 12), panel = CGSize(width: 1140, height: 300)
            let t = Cinema.take(panel: panel, view: view, wholePage: false, rightToLeft: rtl, seconds: 8.3, lines: [caption])
            let on = CGRect(x: 30 + caption.place.minX * 1140, y: 250 + 0.1 * 300, width: caption.place.width * 1140, height: 24)
            let first = t.from.apply(on, in: view), last = t.to.apply(on, in: view)
            if t.from.zoom == 1 { #expect(window.contains(first) && window.contains(last) && t.to.zoom <= 1.05, "too wide to follow: all of it stays in view") }
            else { #expect(t.holdFirst > 4 && window.contains(first) || t.holdLast > 4 && window.contains(last), "\(from) to \(to): \(t)") }
        } }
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
        #expect(Cinema.take(panel: .zero, view: view, wholePage: false, rightToLeft: false, seconds: 5) == .init())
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
