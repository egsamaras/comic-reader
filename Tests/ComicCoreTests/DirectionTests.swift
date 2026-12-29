import Testing
import Foundation
import CoreGraphics
@testable import ComicCore
import ComicFixtures

private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }

/// Reading right to left.
@Suite struct DirectionTests {
    let topLeft = box(0.05, 0.04, 0.4, 0.4), topRight = box(0.5, 0.04, 0.45, 0.4), wide = box(0.05, 0.5, 0.9, 0.2), lowLeft = box(0.05, 0.75, 0.6, 0.2), lowRight = box(0.7, 0.75, 0.25, 0.2)

    @Test func rowsRunFromTheRight() {
        let page = [wide, lowLeft, topRight, lowRight, topLeft]
        #expect(PanelOrder.sort(page, rightToLeft: false) == [topLeft, topRight, wide, lowLeft, lowRight])
        #expect(PanelOrder.sort(page, rightToLeft: true) == [topRight, topLeft, wide, lowRight, lowLeft])
    }
    @Test func aTallPanelOnTheRightIsReadBeforeTheStackBesideIt() {
        let tall = box(0.55, 0.05, 0.4, 0.9), a = box(0.05, 0.05, 0.45, 0.4), b = box(0.05, 0.5, 0.45, 0.45)
        #expect(PanelOrder.sort([a, b, tall], rightToLeft: true) == [tall, a, b])
        #expect(PanelOrder.sort([a, b, tall], rightToLeft: false) == [a, b, tall])
    }
    @Test func sortingAgainOrWithTwinsChangesNothing() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let page = (0..<Int.random(in: 0...9, using: &g)).map { _ in box(.random(in: 0...0.7, using: &g), .random(in: 0...0.7, using: &g), .random(in: 0.05...0.3, using: &g), .random(in: 0.05...0.3, using: &g)) }
            let once = PanelOrder.sort(page + page.prefix(1), rightToLeft: true)
            #expect(once.count == page.count + min(1, page.count) && page.allSatisfy(once.contains))   // the very same rectangles, none lost
            // The mirror image read the other way gives the same order.
            let mirrored = page.map { CGRect(x: 1 - $0.maxX, y: $0.minY, width: $0.width, height: $0.height) }
            #expect(PanelOrder.sort(mirrored).map { CGRect(x: 1 - $0.maxX, y: $0.minY, width: $0.width, height: $0.height) }.elementsEqual(PanelOrder.sort(page, rightToLeft: true)) { abs($0.minX - $1.minX) < 1e-9 && $0.minY == $1.minY })
        }
    }

    @Test func theFirstPageOfAPairIsOnTheRight() {
        let sizes: [CGSize?] = [.init(width: 1000, height: 1500), .init(width: 1000, height: 1500), .init(width: 500, height: 1500), .init(width: 2000, height: 1500)]
        let p = PagePairs(sizes: sizes, rightToLeft: true), s = p.sheet(with: 1)
        #expect(p.sheets.map(\.pages) == [[0], [1, 2], [3]])   // the same pairs as the other way
        #expect(abs(s.part(1).minX - 1 / 3.0) < 1e-9 && abs(s.part(1).maxX - 1) < 1e-9 && s.part(2).minX == 0 && abs(s.part(2).maxX - 1 / 3.0) < 1e-9)
        #expect(abs(s.place(box(0.5, 0, 0.5, 1), on: 2).maxX - 1 / 3.0) < 1e-9)
        // Turned upside down the first page is on the left; turned right, at the bottom.
        #expect(PagePairs(sizes: sizes, rotation: .over, rightToLeft: true).sheet(with: 1).part(1).minX == 0)
        #expect(abs(PagePairs(sizes: sizes, rotation: .right, rightToLeft: true).sheet(with: 1).part(1).maxY - 1) < 1e-9)
    }

    @Test func aPageWiderThanTheWindowStartsAtItsRight() {
        var v = Viewport(viewSize: CGSize(width: 500, height: 500), pageSize: CGSize(width: 1000, height: 1000), mode: .actual)
        v.backing = 1; v.rightToLeft = true
        v.show(pageSize: CGSize(width: 1000, height: 1000), at: .top)
        #expect(v.frame.maxX == 500 && v.frame.minY == 0)
        v.show(pageSize: CGSize(width: 1000, height: 1000), at: .bottom)
        #expect(v.frame.minX == 0 && v.frame.maxY == 500)
    }

    @Test func aDrawnPanelTakesItsPlaceFromTheRight() {
        for (rtl, want) in [(false, [topLeft, topRight]), (true, [topRight, topLeft])] {
            var e = PanelEdit([topRight], rightToLeft: rtl)
            e.press(CGPoint(x: topLeft.minX, y: topLeft.minY), reach: .zero)
            e.drag(to: CGPoint(x: topLeft.maxX, y: topLeft.maxY)); e.release()
            #expect(e.panels.map { ($0.minX * 100).rounded() } == want.map { ($0.minX * 100).rounded() })
        }
    }

    @Test func foundAndCorrectedPanelsFollowTheDirection() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("direction-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.cbz")
        try Fixtures.zip((1...4).map { .init("p\($0).jpg", Fixtures.page($0, width: 60, height: 90)) }).write(to: file)
        let comic = try Comic(url: file), stores = PanelStores(folder: dir), ltr = [topLeft, topRight, wide], rtl = [topRight, topLeft, wide]
        let f = PanelFinder(comic: comic, loader: nil, stores: stores, detect: { _ in PanelResult(panels: ltr, confident: true) }) { _ in }
        f.focus(on: 0, forward: true)
        for _ in 0..<1000 where f.steps(3) == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(f.steps(0) == ltr)
        f.rightToLeft = true
        #expect(f.steps(0) == rtl && f.detected(0)?.panels == rtl)
        f.correct(1, [topRight, topLeft])           // the natural order, so it follows
        f.correct(2, [wide, topLeft, topRight])     // chosen by hand, so it stays
        f.correct(3, [topLeft, topRight])           // left to right on purpose, on one page
        #expect(f.steps(3) == [topLeft, topRight])
        f.rightToLeft = false
        #expect(f.steps(0) == ltr && f.steps(1) == [topLeft, topRight] && f.steps(2) == [wide, topLeft, topRight] && f.steps(3) == [topLeft, topRight])
        f.correct(0, [topRight, topLeft])           // the other way round on purpose
        #expect(f.steps(0) == [topRight, topLeft])
        stores.flush()
        let again = PanelFinder(comic: comic, loader: nil, stores: stores, detect: { _ in throw ComicError.noPages }) { _ in }
        #expect(again.steps(0) == [topRight, topLeft] && again.steps(1) == [topLeft, topRight])
        again.rightToLeft = true
        #expect(again.steps(0) == [topRight, topLeft] && again.steps(1) == [topRight, topLeft] && again.steps(3) == [topLeft, topRight])
        // Corrections saved by older versions have no direction, which means left to right.
        let old = try JSONDecoder().decode(PanelCorrections.self, from: Data(#"{"lastKnownName":"a","pages":{}}"#.utf8))
        #expect(old.rightToLeft == nil)
    }
}
