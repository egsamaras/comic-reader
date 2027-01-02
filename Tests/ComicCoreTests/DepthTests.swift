import Testing
import Foundation
import CoreGraphics
@testable import ComicCore
import ComicFixtures

@Suite struct DepthTests {
    /// 1000 x 1000, y down. One framed panel: a sky that changes slowly, a red figure, and a balloon that overlaps it.
    static let panel = CGRect(x: 100, y: 100, width: 600, height: 400), figure = CGRect(x: 350, y: 200, width: 150, height: 290), balloon = CGRect(x: 180, y: 150, width: 220, height: 110)
    static let line = CGRect(x: 230, y: 195, width: 120, height: 20)
    static func draw(balloon hasBalloon: Bool = true) -> CGImage {
        let c = canvas(1000, 1000)
        c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: 1000, height: 1000))
        for x in 0..<600 { c.setFillColor(CGColor(srgbRed: 0.3, green: 0.5 + Double(x) / 2000, blue: 0.9, alpha: 1)); c.fill(CGRect(x: 100 + x, y: 100, width: 1, height: 400)) }
        c.setFillColor(CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)); c.fill(figure)
        c.setStrokeColor(.black)
        if hasBalloon {
            c.setFillColor(.white); c.setLineWidth(4); c.fillEllipse(in: balloon); c.strokeEllipse(in: balloon)
            c.setFillColor(.black); for i in 0..<8 { c.fill(CGRect(x: line.minX + CGFloat(i) * 15.5, y: line.minY, width: 9, height: 20)) }
        }
        c.setLineWidth(10); c.stroke(panel.insetBy(dx: 5, dy: 5))
        return c.makeImage()!
    }
    static func canvas(_ w: Int, _ h: Int) -> CGContext {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1); return c
    }
    static func unit(_ r: CGRect) -> CGRect { CGRect(x: r.minX / 1000, y: r.minY / 1000, width: r.width / 1000, height: r.height / 1000) }
    /// A mask with `r` (on the page) in front.
    static func mask(_ r: CGRect, grey: CGFloat = 1) -> (CGImage) -> CGImage? {
        { p in
            let c = CGContext(data: nil, width: p.width, height: p.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            c.setFillColor(gray: grey, alpha: 1); c.fill(CGRect(x: r.minX - panel.minX, y: CGFloat(p.height) - (r.maxY - panel.minY), width: r.width, height: r.height))
            return c.makeImage()
        }
    }
    /// Colours of an image at places given on the page.
    struct Look {
        let p: [UInt8], w: Int
        init(_ i: CGImage) {
            let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 4 * i.width, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
            p = [UInt8](UnsafeRawBufferPointer(start: c.data!, count: 4 * i.width * i.height)); w = i.width
        }
        func callAsFunction(_ x: Int, _ y: Int) -> [Int] { let i = 4 * ((y - 100) * w + x - 100); return (0..<4).map { Int(p[i + $0]) } }
    }
    static func near(_ a: [Int], _ b: [Int], _ by: Int) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= by } }

    @Test func atRestItLooksLikeThePanel() throws {
        let page = Self.draw(), d = try #require(Depth.split(page, part: Self.unit(Self.panel), lines: [Self.unit(Self.line)], subject: Self.mask(Self.figure)))
        #expect(d.part == Self.unit(Self.panel) && d.back.width == 600 && d.front.height == 400)
        let c = Self.canvas(600, 400); c.translateBy(x: 0, y: 400); c.scaleBy(x: 1, y: -1)
        let all = CGRect(x: 0, y: 0, width: 600, height: 400)
        for i in [d.back, d.front, try #require(d.top)] { c.draw(i, in: all) }
        let was = Look(page.cropping(to: Self.panel)!), now = Look(c.makeImage()!)
        var off = 0
        for y in 100..<500 { for x in 100..<700 where !Self.near(was(x, y), now(x, y), 24) { off += 1 } }
        if let out = ProcessInfo.processInfo.environment["SNAPSHOTS"] { for (n, i) in [("whole", c.makeImage()!), ("back", d.back), ("front", d.front), ("top", d.top!)] { try Fixtures.encode(i, as: .png).write(to: URL(fileURLWithPath: out).appendingPathComponent("depth \(n).png")) } }
        #expect(off < 600, "\(off) of 240000 pixels differ, all along edges")
    }

    @Test func whatIsBehindIsPaintedInAndBalloonsStay() throws {
        let d = try #require(Depth.split(Self.draw(), part: Self.unit(Self.panel), lines: [Self.unit(Self.line)], subject: Self.mask(Self.figure)))
        let back = Look(d.back), front = Look(d.front), top = Look(try #require(d.top))
        #expect(back(425, 350)[0] < 110 && back(425, 350)[2] > 200, "sky where the figure stood, not red: \(back(425, 350))")
        #expect(front(425, 350)[0] > 200 && front(425, 350)[3] == 255 && front(600, 350)[3] == 0)
        #expect(top(290, 180) == [255, 255, 255, 255] && top(425, 350)[3] == 0 && front(290, 180)[3] < 30)
        #expect(front(390, 225)[3] > 200 && front(390, 225)[1] < 80, "the figure goes on under the balloon, without the balloon's white: \(front(390, 225))")
    }

    @Test func itIsLiftedAsFarAsLooksGood() throws {
        func split(_ mask: CGRect, lines: [CGRect] = []) throws -> Depth { try #require(Depth.split(Self.draw(balloon: false), part: Self.unit(Self.panel), lines: lines.map(Self.unit), subject: Self.mask(mask))) }
        let d = try split(Self.figure), p = Self.panel
        #expect(d.lift == Cinema.lift, "one figure covers its own place as it grows")
        #expect(abs(p.minX + d.middle.x * p.width - Self.figure.midX) < 3 && abs(p.minY + d.middle.y * p.height - Self.figure.midY) < 8, "\(d.middle)")
        #expect(try split(Self.figure, lines: [CGRect(x: 300, y: 184, width: 250, height: 12)]).lift < Cinema.lift, "lettering just over its head, in no balloon, is not hidden")
        #expect(try split(Self.figure, lines: [CGRect(x: 120, y: 130, width: 100, height: 12)]).lift == Cinema.lift, "far enough away")
        let shade = Look(try #require(d.shadow)), k = 600 / d.shadow!.width
        #expect(shade(100 + 325 / k, 100 + 250 / k)[3] > 240 && shade(100 + 60 / k, 100 + 100 / k)[3] == 0, "dark behind the figure, clear elsewhere")
        let rim = shade(100 + 250 / k, 100 + 250 / k)[3]; #expect(rim > 80 && rim < 175, "soft at its edge: \(rim)")
    }

    @Test func theFrameStays() throws {
        // The figure reaches over the bottom of the frame.
        let d = try #require(Depth.split(Self.draw(balloon: false), part: Self.unit(Self.panel), subject: Self.mask(CGRect(x: 350, y: 200, width: 150, height: 300))))
        #expect(d.top == nil)
        #expect(Self.near(Look(d.back)(425, 495), [0, 0, 0, 255], 8) && Self.near(Look(d.back)(103, 300), [0, 0, 0, 255], 8))
        #expect(d.inside.minX > 0.014 && d.inside.minX < 0.03 && d.inside.maxY < 0.98 && d.inside.maxY > 0.955, "\(d.inside)")
    }

    @Test func doubtfulOnesAreLeftAlone() {
        let page = Self.draw(), p = Self.unit(Self.panel)
        #expect(Depth.split(page, part: p, subject: { _ in nil }) == nil)
        #expect(Depth.split(page, part: p, subject: Self.mask(CGRect(x: 300, y: 300, width: 60, height: 60))) == nil, "too small to matter")
        #expect(Depth.split(page, part: p, subject: Self.mask(CGRect(x: 110, y: 110, width: 580, height: 380))) == nil, "nearly everything")
        #expect(Depth.split(page, part: p, subject: Self.mask(Self.figure, grey: 0.5)) == nil, "macOS was not sure")
        #expect(Depth.split(page, part: p, lines: [Self.unit(Self.line)], subject: Self.mask(Self.balloon.insetBy(dx: -20, dy: -20))) == nil, "mostly lettering")
        #expect(Depth.split(page, part: CGRect(x: 0, y: 0, width: 1, height: 0.9), subject: Self.mask(Self.figure)) == nil, "a whole page")
        #expect(Depth.split(page, part: CGRect(x: 0.1, y: 0.1, width: 0.05, height: 0.3), subject: Self.mask(Self.figure)) == nil, "a sliver")
        #expect(Depth.split(page, part: CGRect(x: 0.9, y: 0.9, width: 0.4, height: 0.4), subject: { _ in nil }) == nil, "partly off the page")
    }

    @Test func theFrontMovesALittleMoreThanThePage() {
        let near = Cinema.take(panel: CGSize(width: 900, height: 600), view: CGSize(width: 950, height: 640), wholePage: false, rightToLeft: false, pace: 1, speech: [])
        #expect(Cinema.nearer(0, of: near, panel: CGSize(width: 900, height: 600)) == .still, "starts as it was drawn")
        #expect(Cinema.nearer(1, of: near, panel: CGSize(width: 900, height: 600)) == .init(zoom: Cinema.lift))
        let size = CGSize(width: 1400, height: 400), long = Cinema.take(panel: size, view: CGSize(width: 1440, height: 900), wholePage: false, rightToLeft: false, pace: 1, speech: []), n = Cinema.nearer(1, of: long, panel: size)
        #expect(long.views[1].shot.x < long.views[0].shot.x && n.x < 0 && n.x >= -42 && n.y == 0, "what is nearer passes faster: \(n)")
        let talk = Cinema.take(panel: size, view: CGSize(width: 1440, height: 900), wholePage: false, rightToLeft: false, pace: 1, speech: [.init(place: CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.2), words: 5, line: 0.3)])
        #expect(talk.views.indices.map { Cinema.nearer($0, of: talk, panel: size).zoom } == [1, Cinema.lift, 1], "back in its place at the balloon")
        #expect(Cinema.nearer(1, of: long, panel: size, lift: 1.05).zoom == 1.05 && abs(Cinema.nearer(1, of: long, panel: size, lift: 1.05).x) < abs(n.x), "less where less is good")
    }
}
