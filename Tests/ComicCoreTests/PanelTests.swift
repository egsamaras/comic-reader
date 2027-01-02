import Testing
import Foundation
import CoreGraphics
@testable import ComicCore
import ComicFixtures

private func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

@Suite struct PanelOrderTests {
    @Test func rowsThenColumns() {
        let want = [r(0, 0, 0.48, 0.48), r(0.52, 0, 0.48, 0.48), r(0, 0.52, 0.48, 0.48), r(0.52, 0.52, 0.48, 0.48)]
        #expect(PanelOrder.sort([want[3], want[1], want[2], want[0]]) == want)
    }
    @Test func tallPanelBesideAStack() {
        let left = [r(0, 0, 0.4, 1), r(0.42, 0, 0.58, 0.3), r(0.42, 0.33, 0.58, 0.3), r(0.42, 0.66, 0.58, 0.34)]
        #expect(PanelOrder.sort(left.reversed()) == left)
        let right = [r(0, 0, 0.5, 0.48), r(0, 0.5, 0.5, 0.5), r(0.52, 0, 0.48, 1)]
        #expect(PanelOrder.sort(right.reversed()) == right)
    }
    @Test func slightlyOverlappingRowsStaySeparate() {
        let want = [r(0, 0, 0.5, 0.35), r(0.5, 0.02, 0.5, 0.35), r(0, 0.34, 1, 0.3)]
        #expect(PanelOrder.sort(want.reversed()) == want)
    }
    @Test func insets() {
        let page = r(0, 0, 1, 1), late = r(0.6, 0.7, 0.3, 0.2), opening = r(0.02, 0.02, 0.3, 0.2)
        #expect(PanelOrder.sort([late, page]) == [page, late])
        #expect(PanelOrder.sort([page, late, opening]) == [opening, page, late])
    }
    /// The big picture used to come up between the small ones lying on it.
    @Test func insetsInARowOrStackAreReadTogether() {
        let big = r(0, 0, 1, 1), row = [r(0.04, 0.03, 0.25, 0.3), r(0.32, 0.03, 0.25, 0.3), r(0.6, 0.04, 0.25, 0.3)]
        #expect(PanelOrder.sort([big] + row.reversed()) == row + [big])
        let stack = [r(0.02, 0.02, 0.3, 0.28), r(0.02, 0.32, 0.3, 0.28), r(0.02, 0.62, 0.3, 0.28)]
        #expect(PanelOrder.sort([big] + stack.reversed()) == stack + [big])
        // One further off still comes after the big picture, and so does a row that does not open it.
        let far = r(0.6, 0.7, 0.3, 0.25)
        #expect(PanelOrder.sort([far, big] + row) == row + [big, far])
        let low = [r(0.05, 0.7, 0.25, 0.25), r(0.35, 0.7, 0.25, 0.25)]
        #expect(PanelOrder.sort(low + [big]) == [big] + low)
    }
    @Test func anInsetWithinAnInset() {
        let page = r(0, 0, 1, 1), big = r(0.4, 0.4, 0.5, 0.5), small = r(0.6, 0.6, 0.2, 0.2)
        #expect(PanelOrder.sort([small, big, page]) == [page, big, small])
    }
    @Test func nothingIsLostOrRepeated() {
        for seed in 0..<2000 {
            var s = UInt64(seed) &* 0x9E3779B97F4A7C15 | 1
            func next(_ a: Double, _ b: Double) -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return a + (b - a) * Double(s % 10_000) / 10_000 }
            let set = (0..<(seed % 9)).map { _ in r(next(0, 0.6), next(0, 0.6), next(0.05, 0.6), next(0.05, 0.6)) }
            let out = PanelOrder.sort(set)
            let key = { (q: CGRect) in "\(q)" }
            #expect(out.map(key).sorted() == set.map(key).sorted())
        }
    }
}

@Suite struct PanelDetectionTests {
    @Test(arguments: [SyntheticPages.Layout.grid, .unevenRows, .colouredGutters, .slanted])
    func gutterMethodFindsPlainLayouts(_ layout: SyntheticPages.Layout) {
        for seed in 1...3 {
            let page = SyntheticPages.make(layout, seed: seed), found = GutterDetector.detect(page.image).steps
            #expect(found.count == page.panels.count && zip(found, page.panels).allSatisfy { $0.iou($1) > 0.75 }, "\(layout) \(seed)")
        }
    }
    @Test func splashIsOneStep() { #expect(GutterDetector.detect(SyntheticPages.make(.splash, seed: 1).image).steps.isEmpty) }

    private func boxes(_ p: [CGRect], _ score: Double = 0.9) -> [PanelCleanup.Box] { p.map { .init(rect: $0, score: score) } }

    @Test func goodBoxesAreKeptInOrder() {
        let page = SyntheticPages.make(.unevenRows, seed: 2)
        let out = PanelCleanup.clean(boxes(page.panels.reversed()), threshold: 0.5, image: page.image)
        #expect(out.steps.count == page.panels.count && zip(out.steps, page.panels).allSatisfy { $0.iou($1) > 0.9 })
    }
    @Test func aMissingPanelMeansTheWholePage() {
        let page = SyntheticPages.make(.grid, seed: 2)
        #expect(page.panels.count > 2)
        for i in page.panels.indices {
            var some = page.panels; some.remove(at: i)
            let out = PanelCleanup.clean(boxes(some), threshold: 0.5, image: page.image)
            // Either the gap is noticed, or a neighbour grew to include it. Never a silent skip.
            let covered = out.steps.isEmpty || out.steps.contains { page.panels[i].fraction(inside: $0) > 0.9 }
            #expect(covered, "panel \(i)")
        }
    }
    @Test func weakAndRepeatedBoxesAreDropped() {
        let page = SyntheticPages.make(.grid, seed: 2)
        let out = PanelCleanup.clean(boxes(page.panels) + boxes(page.panels, 0.6) + boxes([r(0.3, 0.3, 0.3, 0.3)], 0.3), threshold: 0.5, image: page.image)
        #expect(out.panels.count == page.panels.count)
    }
    @Test func joinedPanelsAreSplitAtTheGutter() {
        let page = SyntheticPages.make(.grid, seed: 2), all = page.panels.reduce(CGRect.null) { $0.union($1) }
        #expect(GutterDetector.split([all], image: page.image).count == page.panels.count)
    }
    @Test func emptyInputIsTheWholePage() {
        #expect(PanelCleanup.clean([], threshold: 0.5, image: SyntheticPages.make(.grid, seed: 1).image).steps.isEmpty)
    }
    @Test func aFootnoteBelowTheLastPanelIsShownWithIt() {
        let page = SyntheticPages.make(.grid, seed: 2), w = page.image.width, h = page.image.height
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(page.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Six short "words" and, further along, a page number, both under the panels.
        let bottom = (1 - page.panels.map(\.maxY).max()!) * Double(h), left = page.panels[0].minX * Double(w)
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        for k in 0..<6 { c.fill(CGRect(x: left + Double(k) * 45, y: bottom - 22, width: 36, height: 12)) }
        c.fill(CGRect(x: Double(w) * 0.6, y: bottom - 22, width: 22, height: 12))
        let out = PanelCleanup.clean(boxes(page.panels), threshold: 0.5, image: c.makeImage()!)
        let note = r(left / Double(w), 1 - (bottom - 10) / Double(h), 261 / Double(w), 12 / Double(h))
        #expect(out.steps.count == page.panels.count)
        #expect(out.steps.contains { $0.insetBy(dx: -0.002, dy: -0.002).contains(note) })
    }
    /// This page once crashed the search for stray lettering, on a speck at the page's edge.
    @Test func specksAtThePageEdgeAreHarmless() {
        let page = SyntheticPages.make(.breakout, seed: 11)
        #expect(GutterDetector.strays(outside: page.panels, image: page.image).count < 3)
    }
}

@Suite struct PanelCleanupRules {
    private func box(_ rect: CGRect, _ score: Double = 0.9) -> PanelCleanup.Box { .init(rect: rect, score: score) }
    private func close(_ a: CGRect, _ b: CGRect) -> Bool { a.iou(b) > 0.97 }

    /// A white page with grey pictures on it.
    private func page(_ pictures: [CGRect], ground: CGFloat = 1) -> CGImage {
        let w = 800, h = 1200
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(gray: ground, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(CGColor(gray: 0.4, alpha: 1))
        for p in pictures { c.fill(CGRect(x: p.minX * 800, y: (1 - p.maxY) * 1200, width: p.width * 800, height: p.height * 1200)) }
        return c.makeImage()!
    }

    @Test func aBlockOfFourBesideATallPanelIsReadAcross() {
        let four = [r(0.05, 0.05, 0.25, 0.4), r(0.32, 0.05, 0.3, 0.4), r(0.05, 0.5, 0.28, 0.4), r(0.35, 0.5, 0.27, 0.4)], tall = r(0.65, 0.05, 0.3, 0.85)
        #expect(PanelOrder.sort(([tall] + four).reversed()) == four + [tall])
        // A stack between two tall panels is still read down.
        let mixed = [r(0.05, 0.05, 0.25, 0.85), r(0.32, 0.05, 0.3, 0.4), r(0.32, 0.5, 0.3, 0.4), r(0.65, 0.05, 0.3, 0.85)]
        #expect(PanelOrder.sort(mixed.reversed()) == mixed)
    }

    @Test func aPictureAcrossTwoPanelsIsReadAfterThem() {
        let page = [r(0.05, 0.05, 0.6, 0.3), r(0.67, 0.05, 0.28, 0.15), r(0.67, 0.22, 0.28, 0.13), r(0.05, 0.36, 0.9, 0.16), r(0.57, 0.29, 0.18, 0.12), r(0.05, 0.55, 0.9, 0.4)]
        #expect(PanelOrder.sort(page.reversed()) == page)
    }

    @Test func aBoxCoveringItsNeighbourIsTrimmedBack() {
        let top = r(0.05, 0.05, 0.9, 0.3), both = r(0.05, 0.04, 0.9, 0.9)
        #expect(close(PanelCleanup.trimCovered([top, both])[1], r(0.05, 0.35, 0.9, 0.59)))
        // Two panels that together cover the side count as well.
        let pair = [r(0.05, 0.6, 0.44, 0.35), r(0.51, 0.6, 0.44, 0.35)]
        #expect(close(PanelCleanup.trimCovered(pair + [r(0.05, 0.05, 0.9, 0.7)])[2], r(0.05, 0.05, 0.9, 0.55)))
        // A small picture lying across two panels keeps its full height.
        let across = [r(0.05, 0.05, 0.9, 0.4), r(0.05, 0.46, 0.9, 0.4), r(0.4, 0.35, 0.2, 0.2)]
        #expect(PanelCleanup.trimCovered(across)[2] == across[2])
        // A real inset covers only part of the side, so nothing changes.
        let inset = [r(0.05, 0.05, 0.4, 0.3), r(0.05, 0.05, 0.9, 0.9)]
        #expect(PanelCleanup.trimCovered(inset) == inset)
    }

    /// A page drawn from back to front, each picture in its own grey and with a dark frame if it has one.
    private func layered(_ pictures: [(rect: CGRect, grey: CGFloat, framed: Bool)], ground: CGFloat = 1) -> CGImage {
        let c = CGContext(data: nil, width: 800, height: 1200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(gray: ground, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 800, height: 1200))
        for p in pictures {
            let q = CGRect(x: p.rect.minX * 800, y: (1 - p.rect.maxY) * 1200, width: p.rect.width * 800, height: p.rect.height * 1200)
            c.setFillColor(CGColor(gray: p.grey, alpha: 1)); c.fill(q)
            if p.framed { c.setStrokeColor(CGColor(gray: 0, alpha: 1)); c.setLineWidth(5); c.stroke(q) }
        }
        return c.makeImage()!
    }

    @Test func aFramedPictureLyingOnABiggerOneKeepsItsTop() {
        let big = r(0.02, 0.02, 0.96, 0.55), low = r(0.1, 0.47, 0.35, 0.48), other = r(0.55, 0.6, 0.4, 0.35)
        let image = layered([(big, 0.6, false), (low, 0.8, true), (other, 0.8, true)])
        let out = PanelCleanup.clean([box(big), box(low), box(other)], threshold: 0.5, image: image)
        #expect(out.steps.count == 3 && low.fraction(inside: out.steps[1]) > 0.97, "\(out)")
        // The same boxes on a page where the picture really starts below the big one: the overlap is the detector's mistake.
        let below = layered([(low, 0.8, false), (other, 0.8, true), (big, 0.6, true)])
        let cut = PanelCleanup.clean([box(big), box(low), box(other)], threshold: 0.5, image: below)
        #expect(cut.steps.count == 3 && cut.steps[1].minY > 0.55, "\(cut)")
    }

    @Test func overlappingPanelsAreTidyOnlyWhenTheUpperOneIsFramed() throws {
        let big = r(0.05, 0.05, 0.9, 0.5), low = r(0.3, 0.45, 0.3, 0.3), bottom = r(0.05, 0.57, 0.9, 0.38)
        let framed = try #require(PageRaster(layered([(big, 0.6, false), (low, 0.9, true)]), longest: 900)), plain = try #require(PageRaster(page([big]), longest: 900))
        #expect(PanelCleanup.isTidy([big, low], on: framed))
        #expect(!PanelCleanup.isTidy([big, low], on: plain) && !PanelCleanup.isTidy([big, low]))
        // Wholly across two others, so its place in the order is a guess.
        #expect(!PanelCleanup.isTidy([big, r(0.3, 0.42, 0.3, 0.3), bottom], on: framed))
    }

    @Test func emptyBackgroundIsNotAStep() {
        // Beside the first picture there is only plain colour, unlike the rest of the page.
        let first = r(0.03, 0.03, 0.62, 0.25), big = r(0, 0.3, 1, 0.7), inset = r(0.3, 0.35, 0.5, 0.2)
        let image = layered([(big, 0.3, false), (r(0, 0, 1, 0.3), 0.6, false), (first, 0.85, true), (inset, 0.85, true)])
        let out = PanelCleanup.clean([box(first), box(big, 0.8), box(inset)], threshold: 0.5, image: image)
        #expect(out.steps.count == 3 && !out.panels.contains { $0.minX > 0.6 && $0.maxY < 0.32 }, "\(out)")
    }

    @Test func theRestOfAPictureIsJoinedToIt() throws {
        let picture = r(0.05, 0.3, 0.4, 0.65), found = r(0.05, 0.45, 0.4, 0.5), rest = r(0.05, 0.3, 0.4, 0.15)
        let one = try #require(PageRaster(page([picture]), longest: 900))
        #expect(PanelCleanup.continues(found, into: rest, raw: [], seen: false, raster: one))
        // A gutter between them, or a space that does not line up, makes it a panel of its own.
        let two = try #require(PageRaster(page([r(0.05, 0.3, 0.4, 0.14), r(0.05, 0.46, 0.4, 0.49)]), longest: 900))
        #expect(!PanelCleanup.continues(r(0.05, 0.46, 0.4, 0.49), into: r(0.05, 0.3, 0.4, 0.14), raw: [], seen: false, raster: two))
        #expect(!PanelCleanup.continues(found, into: r(0.05, 0.3, 0.9, 0.15), raw: [], seen: false, raster: one))
    }

    @Test func aThinLineDoesNotCutAPanelTheDetectorIsSureOf() {
        let all = r(0.05, 0.05, 0.9, 0.9)
        func split(_ gap: CGFloat, _ sure: Bool) -> Int {
            GutterDetector.split([all], certain: [sure], image: page([r(0.05, 0.05, 0.9, 0.45 - gap / 2), r(0.05, 0.5 + gap / 2, 0.9, 0.45 - gap / 2)])).count
        }
        #expect(split(0.004, false) == 2 && split(0.004, true) == 1)
        #expect(split(0.015, true) == 2)
    }

    @Test func letteringOfAHalfSeenPanelDoesNotStretchItsNeighbour() {
        // Pictures run off the page, so there is no plain border to tell what was left out.
        let bled: [(rect: CGRect, grey: CGFloat, framed: Bool)] = [(r(0, 0, 0.49, 0.35), 0.3, false), (r(0.51, 0, 0.49, 0.35), 0.4, false), (r(0, 0.79, 0.49, 0.21), 0.5, false), (r(0.51, 0.79, 0.49, 0.21), 0.6, false)]
        let left = r(0.05, 0.38, 0.43, 0.25), right = r(0.52, 0.38, 0.43, 0.25), missed = r(0.05, 0.66, 0.6, 0.1), balloon = r(0.1, 0.665, 0.2, 0.08)
        let image = layered(bled + [left, right, missed].map { ($0, 0.4, false) })
        let out = PanelCleanup.clean(bled.map { box($0.rect) } + [box(left), box(right), box(missed, 0.4)], text: [balloon], threshold: 0.5, image: image)
        #expect(out.steps.count == 7 && out.steps.contains { $0.iou(left) > 0.9 } && out.steps.contains { $0.iou(missed) > 0.8 }, "\(out)")
    }

    @Test func oneInsetIsNotFoundTwice() {
        let big = r(0.05, 0.05, 0.9, 0.42), low = r(0.05, 0.53, 0.9, 0.42), inset = r(0.6, 0.1, 0.25, 0.25)
        let image = layered([(big, 0.6, false), (low, 0.6, false), (inset, 0.9, true)])
        let out = PanelCleanup.clean([box(big), box(low), box(inset, 0.75), box(r(0.6, 0.1, 0.25, 0.2), 0.35)], threshold: 0.5, image: image)
        #expect(out.panels.count == 3, "\(out)")
    }

    @Test func aStripAcrossTheTopOfOnePictureIsReadBeforeIt() {
        // Four fifths of the strip lies on the picture below it, and only on that one.
        let strip = r(0.05, 0.27, 0.9, 0.1), big = r(0.02, 0.293, 0.96, 0.68), insets = [r(0.7, 0.4, 0.22, 0.15), r(0.7, 0.6, 0.22, 0.15)]
        #expect(PanelOrder.sort(([big, strip] + insets).reversed()) == [strip, big] + insets)
    }

    @Test func twoOverlappingPartsOfOnePanelAreJoined() {
        let parts = [box(r(0.05, 0.05, 0.9, 0.5)), box(r(0.05, 0.4, 0.9, 0.5), 0.6)]
        #expect(PanelCleanup.joinHalves(parts).map(\.rect) == [r(0.05, 0.05, 0.9, 0.85)])
        let certain = [box(r(0.05, 0.05, 0.9, 0.5)), box(r(0.05, 0.4, 0.9, 0.5))]
        #expect(PanelCleanup.joinHalves(certain).count == 2)
    }

    @Test func aPieceOfAPictureIsNotReadAgain() {
        // The picture at the bottom right has a straight line partly down it, which the detector half takes for the edge of a panel.
        let art = [r(0.05, 0.05, 0.9, 0.27), r(0.05, 0.35, 0.43, 0.27), r(0.52, 0.35, 0.43, 0.27), r(0.05, 0.65, 0.25, 0.3), r(0.34, 0.65, 0.61, 0.3)], piece = r(0.7, 0.65, 0.25, 0.3)
        let image = layered(art.map { ($0, 0.6, true) } + [(r(0.7, 0.77, 0.25, 0.18), 0.3, false)])
        func steps(_ score: Double) -> [CGRect] { PanelCleanup.clean(art.dropLast().map { box($0) } + [box(art[4], 0.65), box(piece, score)], threshold: 0.5, image: image).steps }
        let out = steps(0.66)
        #expect(out.count == 5 && zip(out, art).allSatisfy { $0.iou($1) > 0.9 }, "\(out)")
        #expect(steps(0.95).count == 6)
        // Clear of the picture's sides it is an inset, and beside it a panel.
        for other in [r(0.7, 0.7, 0.2, 0.15), r(0.05, 0.65, 0.25, 0.3)] { #expect(PanelCleanup.dropPieces([art[4], other], raw: [box(art[4]), box(other, 0.6)]).count == 2) }
    }

    @Test func oneDoubtfulPanelMeansTheWholePage() {
        let two = [r(0.05, 0.05, 0.9, 0.42), r(0.05, 0.53, 0.9, 0.42)], image = page(two)
        #expect(PanelCleanup.clean(two.map { box($0) }, threshold: 0.5, image: image).steps.count == 2)
        let doubtful = PanelCleanup.clean([box(two[0]), box(two[1], 0.6)], threshold: 0.5, image: image)
        #expect(doubtful.steps.isEmpty && doubtful.panels.count == 2)   // still offered in edit mode
    }

    /// Four panels that fit together and cover the page are believed even when one is only half sure.
    @Test func aDoubtfulPanelIsBelievedWhenItCompletesThePage() {
        let art = [r(0.05, 0.05, 0.43, 0.42), r(0.52, 0.05, 0.43, 0.42), r(0.05, 0.53, 0.43, 0.42), r(0.52, 0.53, 0.43, 0.42)], image = page(art)
        func steps(_ boxes: [PanelCleanup.Box], _ image: CGImage) -> Int { PanelCleanup.clean(boxes, threshold: 0.5, image: image).steps.count }
        #expect(steps(art.dropLast().map { box($0) } + [box(art[3], 0.52)], image) == 4)
        // Something of the page left over: a strip of art no panel has.
        let extra = r(0.05, 0.965, 0.9, 0.03)
        #expect(steps(art.dropLast().map { box($0) } + [box(art[3], 0.52)], page(art + [extra])) == 0 || PanelCleanup.clean(art.map { box($0) }, threshold: 0.5, image: page(art + [extra])).panels.contains { $0.contains(CGPoint(x: 0.5, y: 0.98)) })
        // The doubtful one cuts across its neighbours.
        #expect(steps(art.map { box($0) } + [box(r(0.3, 0.3, 0.4, 0.4), 0.52)], image) == 0)
        // Only three panels.
        let three = [r(0.05, 0.05, 0.9, 0.42), art[2], art[3]]
        #expect(steps([box(three[0]), box(three[1]), box(three[2], 0.52)], page(three)) == 0)
    }

    @Test func picturesLyingOnThePageItselfMeanTheWholePage() {
        let ground = r(0.02, 0.02, 0.96, 0.96), image = page([], ground: 0.5)
        #expect(PanelCleanup.clean([box(ground), box(r(0.1, 0.1, 0.3, 0.2)), box(r(0.6, 0.3, 0.3, 0.2))], threshold: 0.5, image: image).steps.isEmpty)
        // A splash with an inset low on the page is read splash first.
        #expect(PanelCleanup.clean([box(ground), box(r(0.3, 0.75, 0.5, 0.15))], threshold: 0.5, image: image).steps.count == 2)
    }

    @Test func aColumnOfTextIsNotSwallowedByAPicture() {
        let pictures = [r(0.55, 0.05, 0.4, 0.42), r(0.55, 0.53, 0.4, 0.42)], column = r(0.05, 0.05, 0.45, 0.42)
        let out = PanelCleanup.clean(pictures.map { box($0) }, text: [column], threshold: 0.5, image: page(pictures + [column]))
        #expect(out.steps.isEmpty)
        #expect(out.panels.allSatisfy { $0.minX > 0.5 })
    }

    @Test func aCaptionAboveAPanelIsShownWithIt() {
        let two = [r(0.05, 0.08, 0.9, 0.4), r(0.05, 0.53, 0.9, 0.42)], caption = r(0.05, 0.05, 0.4, 0.05)
        let out = PanelCleanup.clean(two.map { box($0) }, text: [caption], threshold: 0.5, image: page(two + [caption]))
        #expect(out.steps.count == 2 && caption.fraction(inside: out.panels[0]) > 0.98)
    }

    @Test func aBalloonAcrossTwoPanelsIsWholeInOneOfThem() {
        let two = [r(0.05, 0.05, 0.43, 0.9), r(0.52, 0.05, 0.43, 0.9)], balloon = r(0.40, 0.1, 0.16, 0.1)
        let out = PanelCleanup.fitLettering(two, text: [balloon])
        #expect(out[0].contains(balloon) && out[1] == two[1])
        // Lettering already whole somewhere, or nowhere near a panel, changes nothing.
        #expect(PanelCleanup.fitLettering(two, text: [r(0.1, 0.1, 0.2, 0.1)]) == two)
        #expect(PanelCleanup.fitLettering([two[0]], text: [r(0.7, 0.1, 0.2, 0.1)]) == [two[0]])
        #expect(PanelCleanup.fitLettering([], text: [balloon]).isEmpty)
    }

    @Test func aBalloonCutByAnInsetIsShownWithTheInset() {
        let big = r(0.05, 0.05, 0.9, 0.9), inset = r(0.6, 0.6, 0.3, 0.25), own = r(0.62, 0.55, 0.15, 0.1)
        #expect(PanelCleanup.fitLettering([big, inset], text: [own])[1].contains(own))
        // A balloon mostly outside the inset belongs to the big picture.
        #expect(PanelCleanup.fitLettering([big, inset], text: [r(0.62, 0.48, 0.15, 0.14)]) == [big, inset])
    }

    @Test func aBalloonJustOutsideAPanelIsShownWithIt() {
        let panel = r(0.05, 0.2, 0.9, 0.5), above = r(0.1, 0.17, 0.2, 0.029)
        #expect(PanelCleanup.fitLettering([panel], text: [above])[0].contains(above))
    }

    @Test func aPanelNeverSwellsOverItsNeighbourForLettering() {
        let rows = [r(0.05, 0.05, 0.9, 0.2), r(0.05, 0.27, 0.9, 0.2)], banner = r(0.1, 0.1, 0.8, 0.35)
        #expect(PanelCleanup.fitLettering(rows, text: [banner]) == rows)
    }

    @Test func wideningChangesNeitherOrderNorTrust() {
        let two = [r(0.05, 0.05, 0.43, 0.9), r(0.52, 0.05, 0.43, 0.9)], image = page(two)
        let plain = PanelCleanup.clean(two.map { box($0) }, threshold: 0.5, image: image)
        let faint = PanelCleanup.clean(two.map { box($0) }, faintText: [r(0.40, 0.1, 0.16, 0.1)], threshold: 0.5, image: image)
        #expect(plain.confident && faint.confident && faint.steps.count == 2)
        #expect(faint.panels[0].width > plain.panels[0].width + 0.05 && faint.panels[1] == plain.panels[1])
    }

    @Test func aBoxDrawnTooSmallGrowsToTheGutter() {
        let two = [r(0.05, 0.05, 0.9, 0.42), r(0.05, 0.53, 0.9, 0.42)]
        let out = PanelCleanup.clean([box(r(0.05, 0.065, 0.9, 0.4)), box(two[1])], threshold: 0.5, image: page(two))
        #expect(out.steps.count == 2 && two[0].fraction(inside: out.panels[0]) > 0.985)
    }

    @Test func faintInsetsCountOnlyWhenThePageHasAFrameThere() {
        let big = r(0.05, 0.05, 0.9, 0.42), low = r(0.05, 0.53, 0.9, 0.42), inset = r(0.6, 0.1, 0.25, 0.2), image = page([big, low])
        let raw = [box(big), box(low), box(inset, 0.35)]
        #expect(PanelCleanup.clean(raw, threshold: 0.5, image: framed(image, [inset], gutter: 12)).panels.count == 3)
        #expect(PanelCleanup.clean(raw, threshold: 0.5, image: image).panels.count == 2)
        // A table or a poster in the picture has an outline, but no gutter.
        #expect(PanelCleanup.clean(raw, threshold: 0.5, image: framed(image, [inset], gutter: 0)).panels.count == 2)
    }

    /// Pictures with a thick outline lying on a page, each with a white strip round it or none.
    private func framed(_ image: CGImage, _ frames: [CGRect], gutter: CGFloat) -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for f in frames {
            let q = CGRect(x: f.minX * w, y: (1 - f.maxY) * h, width: f.width * w, height: f.height * h)
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(q.insetBy(dx: -gutter, dy: -gutter))
            c.setFillColor(CGColor(gray: 0.8, alpha: 1)); c.fill(q)
            c.setStrokeColor(CGColor(gray: 0, alpha: 1)); c.setLineWidth(5); c.stroke(q)
        }
        return c.makeImage()!
    }

    @Test func aFaintInsetInLineWithOneThatWasFoundNeedsNoGutter() {
        let big = r(0.05, 0.05, 0.9, 0.42), low = r(0.05, 0.53, 0.9, 0.42), first = r(0.2, 0.15, 0.25, 0.2), second = r(0.47, 0.15, 0.25, 0.2), image = framed(page([big, low]), [first, second], gutter: 0)
        #expect(PanelCleanup.clean([box(big), box(low), box(first), box(second, 0.35)], threshold: 0.5, image: image).panels.count == 4)
        #expect(PanelCleanup.clean([box(big), box(low), box(first, 0.35), box(second, 0.35)], threshold: 0.5, image: image).panels.count == 2)
    }

    /// Boxes from a real page: only black lay between two panels on the right, and the model took them for one that covered part of its neighbour.
    @Test func twoPanelsTakenForOneComeApart() {
        let upper = r(0.645, 0.389, 0.333, 0.16), lower = r(0.466, 0.558, 0.512, 0.168), both = r(0.466, 0.388, 0.512, 0.338), beside = r(0.027, 0.388, 0.603, 0.161)
        let top = r(0.03, 0.03, 0.945, 0.345), left = r(0.027, 0.563, 0.43, 0.163), end = r(0.027, 0.735, 0.945, 0.24), image = page([top, beside, upper, left, lower, end])
        let found = [box(both, 0.97), box(end, 0.97), box(top, 0.96), box(left, 0.95), box(beside, 0.94)]
        let out = PanelCleanup.clean(found + [box(upper, 0.12)], threshold: 0.5, image: image).steps
        #expect(out.count == 6 && zip(out, [top, beside, upper, left, lower, end]).allSatisfy { $0.iou($1) > 0.85 }, "\(out)")
        // The same with the page on its side, and upside down.
        func apart(_ turn: (CGRect) -> CGRect) -> [CGRect] { PanelCleanup.takeApart(found.map { box(turn($0.rect), $0.score) }, hints: [box(turn(upper), 0.21)], image: page([top, beside, upper, left, lower, end].map(turn))).map(\.rect) }
        for turn: (CGRect) -> CGRect in [{ $0 }, { CGRect(x: $0.minY, y: $0.minX, width: $0.height, height: $0.width) }, { CGRect(x: 1 - $0.maxX, y: 1 - $0.maxY, width: $0.width, height: $0.height) }] {
            let parts = apart(turn)
            #expect(parts.count == 6 && [upper, lower].allSatisfy { p in parts.contains { $0.iou(turn(p)) > 0.9 } })
        }
        #expect(PanelCleanup.takeApart(found, hints: [], image: image).count == 5, "not without a sign of the upper one")
        #expect(PanelCleanup.takeApart([box(upper), box(lower), box(beside)], hints: [box(r(0.7, 0.4, 0.2, 0.1), 0.3)], image: image).count == 3)
        // One tall picture with another lying on its side: nothing divides it, whatever the model thinks it sees.
        #expect(PanelCleanup.takeApart(found, hints: [box(upper, 0.21)], image: page([top, both, left, end])).count == 5)
    }

    /// Also from a real page: a face filled the bottom of it, with the last panel lying on top.
    @Test func aBigPictureBehindASmallPanelIsFound() {
        let top = r(0.04, 0.03, 0.94, 0.37), middle = r(0.04, 0.42, 0.94, 0.2), face = r(0.0, 0.64, 1, 0.36), last = r(0.54, 0.8, 0.43, 0.16), image = framed(page([top, middle, face]), [last], gutter: 0)
        let found = [box(top), box(middle), box(last)]
        let out = PanelCleanup.clean(found + [box(r(0.018, 0.645, 0.964, 0.335), 0.41)], threshold: 0.5, image: image)
        #expect(out.steps.count == 4 && out.steps.last.map { $0.iou(last) > 0.9 } == true && out.steps.contains { $0.iou(face) > 0.85 }, "\(out)")
        #expect(PanelCleanup.clean(found, threshold: 0.5, image: image, fillGaps: false).steps.isEmpty)
        // Seen better, but still doubtful and too small: the page reads the same.
        let better = PanelCleanup.clean(found + [box(r(0.02, 0.645, 0.96, 0.335), 0.56)], threshold: 0.5, image: image)
        #expect(better.steps.count == 4 && better.steps.contains { $0.iou(face) > 0.85 }, "\(better)")
        // Without a frame of its own the small one may be a part of the big picture.
        #expect(PanelCleanup.clean(found, threshold: 0.5, image: page([top, middle, face])).steps.isEmpty)
    }

    // Filling a gap. Three panels of four are found; the fourth is bottom left.
    private var four: [CGRect] { [r(0.05, 0.05, 0.9, 0.27), r(0.05, 0.35, 0.9, 0.27), r(0.05, 0.65, 0.5, 0.3), r(0.58, 0.65, 0.37, 0.3)] }

    @Test func oneClearGapBecomesTheMissingPanel() {
        let found = [four[0], four[1], four[3]].map { box($0) }
        let out = PanelCleanup.clean(found, threshold: 0.5, image: page(four))
        #expect(out.steps.count == 4 && zip(out.steps, four).allSatisfy { $0.iou($1) > 0.9 })
        #expect(PanelCleanup.clean(found, threshold: 0.5, image: page(four), fillGaps: false).steps.isEmpty)
    }

    /// Page 15 of the comic this was written for: the first two panels share a sliver, and one score is low.
    @Test func panelsSharingASliverMayStillHaveAGapFilled() {
        let art = [r(0.02, 0.02, 0.96, 0.27), r(0.05, 0.3, 0.9, 0.24), r(0.02, 0.55, 0.64, 0.42), r(0.69, 0.55, 0.27, 0.42)], image = page(art)
        let found = [box(r(0.02, 0.02, 0.96, 0.297), 0.74), box(art[1], 0.96), box(art[3], 0.63), box(r(0.016, 0.545, 0.66, 0.43), 0.29)]
        let out = PanelCleanup.clean(found, threshold: 0.5, image: image)
        #expect(out.steps.count == 4 && zip(out.steps, art).allSatisfy { $0.iou($1) > 0.85 })
    }

    /// Boxes from a real page the model misread: its second panel reached far into the picture below.
    @Test func panelsCuttingAcrossEachOtherAreNotCompletedByAGap() {
        let art = [r(0.0, 0.02, 0.51, 0.24), r(0.522, 0.02, 0.468, 0.23), r(0.032, 0.274, 0.42, 0.236), r(0.466, 0.258, 0.475, 0.237), r(0.058, 0.51, 0.341, 0.441), r(0.415, 0.516, 0.154, 0.434), r(0.59, 0.516, 0.39, 0.468)]
        let misread = [box(art[4], 0.98), box(art[3], 0.97), box(art[5], 0.95), box(r(0.522, 0.018, 0.468, 0.37), 0.88), box(r(0.009, 0.02, 0.502, 0.283), 0.81), box(art[2], 0.8)]
        let cut = PanelCleanup.clean(misread, threshold: 0.5, image: page(art)), good = PanelCleanup.clean(art.dropLast().map { box($0) }, threshold: 0.5, image: page(art))
        #expect(cut.steps.isEmpty, "\(cut)")
        #expect(good.steps.count == 7, "\(good)")   // the same page read properly does get its gap filled
    }

    @Test func twoGapsMeanTheWholePage() {
        #expect(PanelCleanup.clean([box(four[1]), box(four[3])], threshold: 0.5, image: page(four)).steps.isEmpty)
    }

    @Test func anEmptySpaceIsNotAPanel() {
        #expect(PanelCleanup.gap(in: [four[0], four[1], four[3]], image: page([four[0], four[1], four[3]])) == nil)
        // The same page with nothing missing reads as three panels.
        #expect(PanelCleanup.clean([four[0], four[1], four[3]].map { box($0) }, threshold: 0.5, image: page([four[0], four[1], four[3]])).steps.count == 3)
    }

    @Test func aGapThatIsNotABoxMeansTheWholePage() {
        // Art fills an L round one found panel, so no single box can hold it.
        let top = r(0.05, 0.05, 0.9, 0.2), corner = r(0.55, 0.28, 0.4, 0.3)
        let art = [top, corner, r(0.05, 0.28, 0.47, 0.67), r(0.05, 0.61, 0.9, 0.34)]
        #expect(PanelCleanup.clean([box(top), box(corner)], threshold: 0.5, image: page(art)).steps.isEmpty)
    }

    @Test func aGapFullOfLetteringMeansTheWholePage() {
        #expect(PanelCleanup.clean([four[0], four[1], four[3]].map { box($0) }, text: [four[2]], threshold: 0.5, image: page(four)).steps.isEmpty)
    }

    @Test func aDoubtfulPanelIsForgivenOnlyWhereTheGapWasFaintlySeen() {
        let found = [box(four[0]), box(four[1]), box(four[3], 0.6)], image = page(four)
        #expect(PanelCleanup.clean(found, threshold: 0.5, image: image).steps.isEmpty)
        #expect(PanelCleanup.clean(found + [box(four[2], 0.3)], threshold: 0.5, image: image).steps.count == 4)
    }
}
