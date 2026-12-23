import Testing
import Foundation
import CoreGraphics
@testable import ComicCore

@Suite struct CloseUpTests {
    private func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
    private func box(_ rect: CGRect, _ score: Double = 0.9) -> PanelCleanup.Box { .init(rect: rect, score: score) }
    /// A white page with grey pictures on it.
    private func page(_ pictures: [CGRect]) -> CGImage {
        let c = CGContext(data: nil, width: 800, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 800, height: 1200))
        c.setFillColor(CGColor(gray: 0.4, alpha: 1))
        for p in pictures { c.fill(CGRect(x: p.minX * 800, y: (1 - p.maxY) * 1200, width: p.width * 800, height: p.height * 1200)) }
        return c.makeImage()!
    }
    private var rows: [CGRect] { [r(0.05, 0.05, 0.9, 0.4), r(0.05, 0.47, 0.9, 0.48)] }

    @Test func aStoryPageIsCutInTheGutter() {
        let parts = CloseUp.parts(panels: rows.map { box($0) }, text: [box(r(0.1, 0.1, 0.2, 0.05))], image: page(rows))
        #expect(parts.count == 2)
        #expect(rows[0].fraction(inside: parts[0]) > 0.99 && rows[1].fraction(inside: parts[1]) > 0.99)
        #expect(parts[0].maxY < 0.475 && parts[1].minY > 0.445)   // hardly anything shown twice
    }

    @Test func coversAndSplashPagesStayWhole() {
        let whole = r(0, 0, 1, 1), image = page([whole])
        #expect(CloseUp.parts(panels: [box(whole)], text: [], image: image).isEmpty)
        #expect(CloseUp.parts(panels: [box(whole)], text: [box(r(0.1, 0.1, 0.5, 0.1)), box(r(0.1, 0.3, 0.1, 0.05))], image: image).isEmpty)
        // Pictures without a word: nothing to read closely.
        #expect(CloseUp.parts(panels: rows.map { box($0) }, text: [], image: page(rows)).isEmpty)
        // Many pictures count even when no lettering was noticed.
        let grid = [r(0.05, 0.05, 0.42, 0.42), r(0.53, 0.05, 0.42, 0.42), r(0.05, 0.53, 0.42, 0.42), r(0.53, 0.53, 0.42, 0.42)]
        #expect(CloseUp.parts(panels: grid.map { box($0) }, text: [], image: page(grid)).count == 2)
        // The same splash full of balloons is worth it.
        #expect(CloseUp.parts(panels: [box(whole)], text: (0..<5).map { box(r(0.1, 0.05 + 0.18 * Double($0), 0.2, 0.06)) }, image: image).count == 2)
    }

    @Test func letteringOnTheCutIsWholeInBothHalves() {
        let art = r(0.05, 0.05, 0.9, 0.9), balloon = r(0.3, 0.3, 0.3, 0.4), others = [r(0.1, 0.08, 0.2, 0.05), r(0.6, 0.08, 0.2, 0.05), r(0.1, 0.85, 0.2, 0.05)]
        let parts = CloseUp.parts(panels: [], text: ([balloon] + others).map { box($0) }, image: page([art]))
        #expect(parts.count == 2)
        #expect(parts.contains { $0.contains(balloon) } || balloon.height > 0.35)
        #expect(others.allSatisfy { t in parts.contains { $0.contains(t) } })
        // A balloon of ordinary size anywhere on the page is whole in at least one half.
        for y in stride(from: 0.1, to: 0.85, by: 0.05) {
            let b = r(0.3, y, 0.3, 0.1), p = CloseUp.parts(panels: [], text: ([b] + others).map { box($0) }, image: page([art]))
            #expect(p.contains { $0.contains(b) }, "balloon at \(y)")
        }
    }

    @Test func theHalvesCoverThePrintedPageAndDropBlankMargins() {
        let art = r(0.08, 0.1, 0.84, 0.7), lettering = (0..<4).map { box(r(0.1, 0.12 + 0.17 * Double($0), 0.2, 0.05)) }
        let parts = CloseUp.parts(panels: [], text: lettering, image: page([art]))
        #expect(parts.count == 2 && art.fraction(inside: parts[0].union(parts[1])) > 0.995)
        #expect(parts[0].minY > 0.08 && parts[1].maxY < 0.82 && parts[1].minY < parts[0].maxY)
        #expect(parts.allSatisfy { $0.height < 0.7 * 0.7 })
        // A footnote in the margin is not cut off.
        let note = r(0.1, 0.9, 0.5, 0.02)
        #expect(CloseUp.parts(panels: [], text: lettering + [box(note)], image: page([art, note])).last?.contains(note) == true)
    }

    @Test func onlyWorthItWhereThePartsComeOutBigger() {
        let whole = r(0, 0, 1, 1), halves = [r(0, 0, 1, 0.52), r(0, 0.48, 1, 0.52)], tall = CGSize(width: 800, height: 1200), wide = CGSize(width: 1600, height: 1200)
        #expect(CloseUp.gain(halves, over: whole, canvas: tall, in: CGSize(width: 1440, height: 900)) > 1.9)
        #expect(CloseUp.gain(halves, over: whole, canvas: tall, in: CGSize(width: 600, height: 900)) < CloseUp.worthwhile)    // a narrow window
        #expect(CloseUp.gain(halves, over: whole, canvas: wide, in: CGSize(width: 1440, height: 900)) < CloseUp.worthwhile)   // a double-page spread
        let turned = halves.map(Rotation.right.apply)   // the page lying on its side
        #expect(CloseUp.gain(turned, over: whole, canvas: Rotation.right.apply(tall), in: CGSize(width: 1440, height: 900)) < CloseUp.worthwhile)
        #expect(CloseUp.gain(halves, over: whole, canvas: tall, in: .zero) == 1)
    }
}
