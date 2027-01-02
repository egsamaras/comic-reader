import Testing
import CoreGraphics
import Foundation
@testable import ComicCore

@Suite struct BalloonTests {
    /// 1000 x 1500, y down. Art everywhere, with balloons drawn on it; bars stand in for lines of lettering.
    private func page(_ draw: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: 1000, height: 1500, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.translateBy(x: 0, y: 1500); c.scaleBy(x: 1, y: -1)
        c.setFillColor(CGColor(srgbRed: 0.3, green: 0.5, blue: 0.7, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1000, height: 1500))
        draw(c)
        return c.makeImage()!
    }
    private let white = CGColor(gray: 1, alpha: 1), black = CGColor(gray: 0, alpha: 1)
    private func letters(_ c: CGContext, _ l: CGRect, _ ink: CGColor) {
        c.setFillColor(ink)
        for x in stride(from: l.minX, to: l.maxX - 8, by: 14) { c.fill(CGRect(x: x, y: l.minY + 3, width: 8, height: l.height - 6)) }
    }
    private func oval(_ c: CGContext, _ r: CGRect, _ lines: [CGRect], paper: CGColor, ink: CGColor, outline: Bool = true) {
        c.setFillColor(paper); c.fillEllipse(in: r)
        if outline { c.setStrokeColor(ink); c.setLineWidth(4); c.strokeEllipse(in: r) }
        lines.forEach { letters(c, $0, ink) }
    }
    private func part(_ r: CGRect) -> CGRect { CGRect(x: r.minX / 1000, y: r.minY / 1500, width: r.width / 1000, height: r.height / 1500) }
    private func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 1000, y: y / 1500) }
    private func alpha(_ b: Balloon, _ x: CGFloat, _ y: CGFloat) -> Int {
        let p = CGPoint(x: (x / 1000 - b.place.minX) / b.place.width, y: (y / 1500 - b.place.minY) / b.place.height)
        guard p.x >= 0, p.y >= 0, p.x < 1, p.y < 1 else { return 0 }
        let d = b.mask.dataProvider!.data! as Data
        return Int(d[Int(p.y * CGFloat(b.mask.height)) * b.mask.bytesPerRow + Int(p.x * CGFloat(b.mask.width)) * 4 + 3])
    }
    private func close(_ a: CGRect, _ b: CGRect, _ by: CGFloat = 0.012) -> Bool { abs(a.minX - b.minX) < by && abs(a.minY - b.minY) < by && abs(a.maxX - b.maxX) < by && abs(a.maxY - b.maxY) < by }

    private let box = CGRect(x: 300, y: 400, width: 300, height: 180)
    private let words = [CGRect(x: 360, y: 440, width: 180, height: 26), CGRect(x: 350, y: 474, width: 200, height: 26), CGRect(x: 380, y: 508, width: 140, height: 26)]

    @Test func findsABalloonByItsOutline() throws {
        let image = page { oval($0, box, words, paper: white, ink: black) }
        for p in [at(450, 486), at(450, 470), at(320, 490), at(450, 408)] {   // on a letter, between lines, and in the empty space beside and above
            let b = try #require(Balloon.find(in: image, at: p, lines: words.map(part)))
            #expect(b.hasOutline && close(b.place, part(box)))
            #expect(abs(b.lineHeight * 1500 - 26) < 2)
            #expect(alpha(b, 450, 490) == 255 && alpha(b, 361, 444) == 255, "letters are part of it")
            #expect(alpha(b, 305, 405) == 0 && alpha(b, 595, 575) == 0, "the corners are not")
        }
    }

    @Test func nothingWithoutLettering() {
        let image = page { oval($0, box, [], paper: white, ink: black); oval($0, box.offsetBy(dx: 0, dy: 600), words.map { $0.offsetBy(dx: 0, dy: 600) }, paper: white, ink: black) }
        #expect(Balloon.find(in: image, at: at(450, 490), lines: []) == nil)
        #expect(Balloon.find(in: image, at: at(100, 100), lines: []) == nil)
        #expect(Balloon.find(in: image, at: at(450, 490), lines: words.map { part($0.offsetBy(dx: 0, dy: 600)) }) == nil, "an eye, not a balloon")
        #expect(Balloon.find(in: image, at: at(100, 1090), lines: words.map { part($0.offsetBy(dx: 0, dy: 600)) }) == nil, "beside the balloon")
    }

    @Test func aSkyIsNotABalloon() throws {
        // Lettering on one flat colour that goes on far beyond it.
        let image = page { c in c.setFillColor(white); c.fill(CGRect(x: 100, y: 200, width: 700, height: 500)); words.forEach { letters(c, $0, black) } }
        #expect(try #require(Balloon.find(in: image, at: at(450, 486), lines: words.map(part))).hasOutline == false)
    }

    @Test func artWithLetteringOnItIsNotABalloon() throws {
        // The same shape as a balloon, but with a drawing under the words.
        let image = page { c in
            oval(c, box.insetBy(dx: -20, dy: -30), words, paper: white, ink: black)
            c.setFillColor(black)
            for x in stride(from: 350.0, to: 540, by: 42) { c.fill(CGRect(x: x, y: 546, width: 31, height: 38)) }
            for x in stride(from: 380.0, to: 520, by: 42) { c.fill(CGRect(x: x, y: 392, width: 31, height: 36)) }
        }
        #expect(try #require(Balloon.find(in: image, at: at(450, 486), lines: words.map(part))).hasOutline == false)
    }

    @Test func darkColouredAndUnlinedBalloons() throws {
        for (paper, ink, lined) in [(black, white, false), (CGColor(srgbRed: 1, green: 0.9, blue: 0.5, alpha: 1), black, true), (white, black, false)] {
            let image = page { oval($0, box, words, paper: paper, ink: ink, outline: lined) }
            let b = try #require(Balloon.find(in: image, at: at(450, 486), lines: words.map(part)))
            #expect(b.hasOutline && close(b.place, part(box)))
        }
    }

    @Test func aGapInTheOutlineIsClosed() throws {
        // A white balloon on white, whose outline is broken for a few pixels.
        let image = page { c in
            c.setFillColor(white); c.fill(CGRect(x: 0, y: 0, width: 1000, height: 1500))
            oval(c, box, words, paper: white, ink: black)
            c.setFillColor(white); c.fill(CGRect(x: 448, y: 394, width: 3, height: 14))
        }
        let b = try #require(Balloon.find(in: image, at: at(450, 486), lines: words.map(part)))
        #expect(b.hasOutline && close(b.place, part(box)))
    }

    @Test func letteringOnOpenArtGetsAPlainBox() throws {
        let other = CGRect(x: 380, y: 900, width: 140, height: 26), image = page { c in (words + [other]).forEach { letters(c, $0, black) } }
        let b = try #require(Balloon.find(in: image, at: at(450, 486), lines: (words + [other]).map(part)))
        #expect(!b.hasOutline && b.place.contains(CGRect(x: 0.355, y: 440 / 1500, width: 0.19, height: 90 / 1500)) && b.place.maxY < 0.4, "all three lines and not the one far below")
        #expect(Balloon.find(in: image, at: at(450, 620), lines: words.map(part)) == nil, "not from a distance")
    }

    @Test func neighboursStayApart() throws {
        let second = box.offsetBy(dx: 290, dy: 20), more = words.map { $0.offsetBy(dx: 290, dy: 20) }
        let image = page { oval($0, box, words, paper: white, ink: black); oval($0, second, more, paper: white, ink: black) }
        let a = try #require(Balloon.find(in: image, at: at(450, 486), lines: (words + more).map(part))), b = try #require(Balloon.find(in: image, at: at(740, 506), lines: (words + more).map(part)))
        #expect(close(b.place, part(second)) && a.place.midX < 0.47 && b.place.midX > 0.7)
    }

    private func speech(_ image: CGImage, _ l: [CGRect]) -> [Speech] { Balloon.speech(in: image, lines: l.map { .init(place: part($0), words: 4, isSure: true) }) }
    /// Ovals drawn as one shape: first all outlines, then all paper.
    private func joined(_ c: CGContext, _ ovals: [CGRect], strip: CGRect? = nil, _ lines: [CGRect]) {
        c.setStrokeColor(black); c.setLineWidth(8); ovals.forEach { c.strokeEllipse(in: $0) }
        if let strip { c.stroke(strip) }
        c.setFillColor(white); ovals.forEach { c.fillEllipse(in: $0) }
        if let strip { c.fill(strip) }
        lines.forEach { letters(c, $0, black) }
    }

    @Test func balloonsThatTouchAreReadOneAfterAnother() throws {
        // Below and to the right, overlapping; then side by side, joined by a strip.
        let under = box.offsetBy(dx: 120, dy: 150), underWords = words.map { $0.offsetBy(dx: 120, dy: 150) }
        let beside = box.offsetBy(dx: 340, dy: 0), besideWords = words.map { $0.offsetBy(dx: 340, dy: 0) }
        for (second, more, strip) in [(under, underWords, nil), (beside, besideWords, CGRect(x: 590, y: 480, width: 60, height: 20))] {
            let found = Cinema.inOrder(speech(page { joined($0, [box, second], strip: strip, words + more) }, words + more), rightToLeft: false)
            try #require(found.count == 2)
            #expect(found.allSatisfy { $0.words == 12 && $0.hasOutline && $0.isRead })
            #expect(close(found[0].place, part(box), 0.05) && close(found[1].place, part(second), 0.05))
        }
    }

    @Test func aLineReadAcrossTwoBalloonsCountsInBoth() throws {
        // The lettering of two balloons side by side is often read as one long line.
        let second = box.offsetBy(dx: 290, dy: 0), long = words.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width + 290, height: $0.height) }
        let found = speech(page { c in joined(c, [box, second], []); (words + words.map { $0.offsetBy(dx: 290, dy: 0) }).forEach { letters(c, $0, black) } }, long)
        try #require(found.count == 2)
        #expect(found.allSatisfy { (5...7).contains($0.words) } && abs(found[0].place.midX - found[1].place.midX) > 0.2)
    }

    @Test func balloonsWellOverOneAnotherGoByTheirLettering() {
        // Hardly any waist: it takes a wider space between the lines to make it two.
        let top = CGRect(x: 300, y: 400, width: 300, height: 210), low = top.offsetBy(dx: 0, dy: 148)
        func rows(_ y: [CGFloat]) -> [CGRect] { y.map { CGRect(x: 360, y: $0, width: 180, height: 26) } }
        let apart = rows([440, 472, 504, 612, 644, 676]), even = rows([440, 472, 504, 536, 568, 600, 632, 664])
        #expect(speech(page { joined($0, [top, low], apart) }, apart).count == 2)
        #expect(speech(page { joined($0, [top, low], even) }, even).count == 1)
    }

    @Test func aThickTailDoesNotCutTheLettering() throws {
        // Two balloons side by side; the first has a thick tail at the top, and a wide space after its first line.
        let second = box.offsetBy(dx: 290, dy: 20), first = [CGRect(x: 410, y: 415, width: 80, height: 26)] + words.map { $0.offsetBy(dx: 0, dy: 15) }, more = words.map { $0.offsetBy(dx: 290, dy: 20) }
        let found = Cinema.inOrder(speech(page { joined($0, [box, second], strip: CGRect(x: 400, y: 280, width: 100, height: 140), first + more) }, first + more), rightToLeft: false)
        try #require(found.count == 2)
        #expect(found.map(\.words) == [16, 12] && abs(found[0].place.midX - 0.45) < 0.03 && abs(found[1].place.midX - 0.74) < 0.03)
    }

    @Test func oneBalloonStaysOne() {
        // Two paragraphs in an oval, a wide caption, and a balloon with a long thick tail.
        let two = [words[0].offsetBy(dx: 0, dy: -10), words[1].offsetBy(dx: 0, dy: -10), words[2].offsetBy(dx: 0, dy: 20)]
        #expect(speech(page { oval($0, box, two, paper: white, ink: black) }, two).count == 1)
        let caption = CGRect(x: 100, y: 300, width: 600, height: 100), line = [CGRect(x: 130, y: 320, width: 540, height: 26), CGRect(x: 130, y: 354, width: 500, height: 26)]
        #expect(speech(page { c in c.setFillColor(white); c.fill(caption); line.forEach { letters(c, $0, black) } }, line).count == 1)
        #expect(speech(page { joined($0, [box], strip: CGRect(x: 430, y: 560, width: 40, height: 160), words) }, words).count == 1)
    }

    @Test func aCaptionAtTheEdgeOfThePage() throws {
        let caption = CGRect(x: 0, y: 0, width: 400, height: 90), line = [CGRect(x: 30, y: 30, width: 300, height: 26)]
        let image = page { c in c.setFillColor(CGColor(srgbRed: 1, green: 0.95, blue: 0.7, alpha: 1)); c.fill(caption); letters(c, line[0], black) }
        let b = try #require(Balloon.find(in: image, at: at(200, 43), lines: line.map(part)))
        #expect(b.hasOutline && b.place.minX == 0 && b.place.minY == 0 && close(b.place, part(caption)))
    }

    @Test func lettersTouchingTheFrameAreNotLost() throws {
        // Heavy hand lettering whose top line runs into the frame of its caption.
        let caption = CGRect(x: 200, y: 300, width: 320, height: 130), lines = [CGRect(x: 212, y: 302, width: 290, height: 30), CGRect(x: 212, y: 340, width: 290, height: 30), CGRect(x: 212, y: 380, width: 200, height: 30)]
        let image = page { c in
            c.setFillColor(CGColor(srgbRed: 1, green: 0.95, blue: 0.3, alpha: 1)); c.fill(caption); c.setStrokeColor(black); c.setLineWidth(5); c.stroke(caption)
            c.setFillColor(black)
            for x in stride(from: 215.0, to: 490, by: 20) { c.fill(CGRect(x: x, y: 298, width: 13, height: 30)) }
            for l in lines.dropFirst() { letters(c, l, black) }
        }
        for l in lines {
            let b = try #require(Balloon.find(in: image, at: at(l.midX, l.midY), lines: lines.map(part)))
            let seen = stride(from: 216.0, to: 490, by: 20).filter { alpha(b, $0 + 5, 316) > 200 }.count
            #expect(seen == 14, "\(l) \(seen)")
        }
    }

    @Test func sizeAndPlaceOnScreen() throws {
        let view = CGSize(width: 1000, height: 800)
        #expect(Balloon.zoom(size: CGSize(width: 100, height: 60), line: 17, in: view) == 2)
        #expect(Balloon.zoom(size: CGSize(width: 100, height: 60), line: 4, in: view) == 4, "never more than four times")
        #expect(Balloon.zoom(size: CGSize(width: 100, height: 60), line: 40, in: view) == 1.6, "a click always does something, if there is room")
        #expect(Balloon.zoom(size: CGSize(width: 100, height: 60), line: 40, hasOutline: false, in: view) == nil && Balloon.zoom(size: CGSize(width: 100, height: 60), line: 17, hasOutline: false, in: view) == 2)
        #expect(Balloon.zoom(size: CGSize(width: 900, height: 60), line: 17, in: view) == nil && Balloon.zoom(size: .zero, line: 17, in: view) == nil)
        for home in [CGRect(x: 0, y: 0, width: 100, height: 60), CGRect(x: 950, y: 770, width: 100, height: 60), CGRect(x: 400, y: 300, width: 100, height: 60)] {
            let r = Balloon.enlarged(home, by: 2, in: view)
            #expect(r.size == CGSize(width: 200, height: 120) && CGRect(origin: .zero, size: view).insetBy(dx: 20, dy: 20).contains(r))
        }
        #expect(Balloon.enlarged(CGRect(x: 400, y: 300, width: 100, height: 60), by: 2, in: view).origin == CGPoint(x: 350, y: 270))
    }
}
