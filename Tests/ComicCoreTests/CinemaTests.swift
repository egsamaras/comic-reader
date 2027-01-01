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
            #expect((a.minX - b.minX) / s <= 1140 / 10 + 0.01)
        }
    }

    /// Lettering that will leave the window is given its reading time first, and lettering not yet in it gets its time at the end.
    @Test func theViewWaitsForLetteringBeforeItMovesOn() {
        func line(_ y: CGFloat, _ words: Int) -> PageWords.Line { .init(place: CGRect(x: 0.2, y: y, width: 0.6, height: 0.05), words: words) }
        func take(_ lines: [PageWords.Line], sideways: Bool = false, rtl: Bool = false) -> Cinema.Take {
            let lines = sideways ? lines.map { .init(place: CGRect(x: $0.place.minY, y: 0.3, width: 0.05, height: 0.3), words: $0.words) } : lines
            let seconds = Cinema.dwell(words: lines.map(\.words).reduce(0, +), wholePage: false, pace: 1)
            return Cinema.take(panel: sideways ? CGSize(width: 1140, height: 300) : CGSize(width: 300, height: 760), view: view, wholePage: false, rightToLeft: rtl, seconds: seconds, lines: lines)
        }
        let top = take([line(0.05, 14)]), bottom = take([line(0.9, 14)]), middle = take([line(0.5, 14)]), both = take([line(0.05, 14), line(0.9, 28)])
        #expect(near(top.holdFirst, 5) && top.holdLast == 0)
        #expect(bottom.holdFirst == 0 && near(bottom.holdLast, 5))
        #expect(middle.holdFirst == 0 && middle.holdLast == 0, "always in view, so nothing to wait for")
        #expect(near(both.holdFirst, 5) && near(both.holdLast, 10))
        #expect(top.to.y < top.from.y, "then it does move on")
        #expect(near(take([line(0.05, 14)], sideways: true).holdFirst, 5))
        #expect(near(take([line(0.05, 14)], sideways: true, rtl: true).holdLast, 5), "in manga the left end comes last")
        #expect(near(take([line(0.9, 14)], sideways: true, rtl: true).holdFirst, 5))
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
