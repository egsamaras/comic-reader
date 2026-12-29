import Testing
import Foundation
import ImageIO
@testable import ComicCore
import ComicFixtures

@Suite struct ViewportTests {
    let page = CGSize(width: 2000, height: 3000)
    func port(_ m: FitMode, zoom: CGFloat = 1, view: CGSize = CGSize(width: 1400, height: 900)) -> Viewport {
        Viewport(viewSize: view, backing: 2, pageSize: page, mode: m, zoom: zoom)
    }
    func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.6 }

    @Test func fitModes() {
        #expect(port(.page).frame == CGRect(x: 400, y: 0, width: 600, height: 900))
        #expect(near(port(.height).size.height, 900))
        #expect(near(port(.width).size.width, 1400) && port(.width).overflowsY && !port(.width).overflowsX)
        #expect(port(.actual).size == CGSize(width: 1000, height: 1500))   // one image pixel per screen pixel
    }
    @Test func spreadFitsHeightOrWholePage() {
        var v = port(.height)
        v.show(pageSize: CGSize(width: 6000, height: 3000), at: .top)
        #expect(v.overflowsX && v.frame.minX == 0)
        v.setMode(.page)
        #expect(!v.overflowsX && !v.overflowsY)
    }
    @Test func neverPansPastTheEdge() {
        var v = port(.page, zoom: 3)
        v.pan(dx: 99999, dy: 99999)
        #expect(near(v.frame.minX, 0) && near(v.frame.minY, 0))
        v.pan(dx: -99999, dy: -99999)
        #expect(near(v.frame.maxX, 1400) && near(v.frame.maxY, 900))
    }
    @Test func zoomKeepsThePointUnderTheCursor() {
        var v = port(.page, zoom: 2)
        let p = CGPoint(x: 700, y: 400), before = (p.y - v.frame.minY) / v.frame.height
        v.zoom(by: 1.4, at: p)
        #expect(abs((p.y - v.frame.minY) / v.frame.height - before) < 0.001)
    }
    @Test func zoomLimits() {
        var v = port(.width)
        v.zoom(by: 0.0001, at: .zero)
        #expect(near(v.size.height, 900))          // smallest is the whole page
        v.zoom(by: 100000, at: .zero)
        #expect(v.zoom <= 6.01)
    }
    @Test func resizingKeepsTheSpot() {
        var v = port(.width)
        v.pan(dx: 0, dy: -500)
        let spot = v.anchor.y
        v.viewSize = CGSize(width: 1000, height: 700)
        #expect(abs(v.anchor.y - spot) < 0.001 && v.mode == .width)
    }
    @Test func spaceScrollsThenAsksForTheNextPage() {
        var v = port(.width)
        v.show(pageSize: page, at: .top)
        var steps = 0
        while v.scrollScreen(down: true) { steps += 1; #expect(steps < 10) }
        #expect(steps == 2 && near(v.frame.maxY, 900))
        v = port(.page)
        let moved = v.scrollScreen(down: true)
        #expect(!moved)
    }
    @Test func zoomSurvivesAPageThatLimitsIt() {
        var v = port(.width, zoom: 0.5)
        v.show(pageSize: CGSize(width: 4000, height: 1000), zoom: 0.5, at: .top)
        #expect(v.zoom == 1)                       // a wide page is already whole
        v.show(pageSize: page, zoom: 0.5, at: .top)
        #expect(v.zoom == 0.5)
    }
    @Test func degenerateSizesAreHarmless() {
        var v = Viewport(viewSize: .zero, pageSize: .zero)
        v.zoom(by: 2, at: .zero); v.pan(dx: 1, dy: 1)
        let moved = v.scrollScreen(down: true)
        #expect(!moved && v.zoom.isFinite && v.anchor.x.isFinite)
    }
}

@Suite struct SwipeTests {
    @Test func oneTurnPerSwipe() {
        var s = SwipeTracker(threshold: 60), turns: [SwipeTracker.Turn] = []
        _ = s.feed(.began, dx: 0, dy: 0)
        for _ in 0..<50 { if let t = s.feed(.changed, dx: -20, dy: 1) { turns.append(t) } }
        _ = s.feed(.ended, dx: 0, dy: 0)
        #expect(turns == [.fromRight])
        _ = s.feed(.began, dx: 5, dy: 0)
        let back = s.feed(.changed, dx: 70, dy: 0)
        #expect(back == .fromLeft)
    }
    @Test func verticalAndTinyMovesDoNothing() {
        var s = SwipeTracker(threshold: 60)
        _ = s.feed(.began, dx: 0, dy: 0)
        for _ in 0..<50 { let t = s.feed(.changed, dx: -5, dy: 20); #expect(t == nil) }
        _ = s.feed(.began, dx: 0, dy: 0)
        let small = s.feed(.changed, dx: -40, dy: 0)
        #expect(small == nil)
    }
}

@Suite struct LoaderTests {
    func comic(_ t: Temp, pages: Int, width: Int = 1000, height: Int = 1500) throws -> Comic {
        try Comic(url: t.write("c.cbz", Fixtures.zip(Fixtures.parallelPages(pages) { .init("p\($0).jpg", Fixtures.page($0, width: width, height: height)) }, deflate: false)))
    }
    func display(_ mode: FitMode = .page, zoom: CGFloat = 1, boost: CGFloat = 1) -> PageLoader.Display {
        .init(viewSize: CGSize(width: 720, height: 450), backing: 2, mode: mode, zoom: zoom, boost: boost)
    }
    func settle(_ l: PageLoader, until ok: () -> Bool) async throws {
        for _ in 0..<2000 { if ok(), !l.usage.busy { return }; try await Task.sleep(for: .milliseconds(5)) }
        Issue.record("the loader never settled")
    }

    @Test func preloadsTwoEitherSideAtScreenSize() async throws {
        let t = Temp(), l = PageLoader(comic: try comic(t, pages: 20)) { _ in }
        l.focus(on: 10, forward: true, display: display())
        try await settle(l) { l.usage.pages.count == 5 }
        #expect(l.usage.pages == [8, 9, 10, 11, 12])
        #expect(l.page(10)!.image.height == 900)           // 450 points on Retina, not 1500
        #expect(l.page(10)!.pageSize == CGSize(width: 1000, height: 1500))
    }
    @Test func sharpensWhenZoomedAndForTheLoupe() async throws {
        let t = Temp(), l = PageLoader(comic: try comic(t, pages: 5)) { _ in }
        l.focus(on: 2, forward: true, display: display())
        try await settle(l) { l.page(2) != nil }
        l.focus(on: 2, forward: true, display: display(zoom: 3))
        try await settle(l) { l.page(2)?.image.height == 1500 }
        l.focus(on: 1, forward: false, display: display(boost: 4))
        try await settle(l) { l.page(1)?.image.height == 1500 }
    }
    @Test func corruptPageIsReportedAndSkippable() async throws {
        let t = Temp(), c = try Comic(url: t.write("c.cbz", Fixtures.zip(Fixtures.awkward())))
        let l = PageLoader(comic: c) { _ in }
        l.focus(on: 3, forward: true, display: display())
        try await settle(l) { l.hasFailed(3) && l.usage.pages.count == 4 }
        #expect(l.page(3) == nil && l.page(4) != nil)
    }
    @Test func memoryStaysBoundedAcross500Pages() async throws {
        let t = Temp(), c = try comic(t, pages: 500, width: 600, height: 900)
        var limits = PageLoader.Limits()
        limits.decodedBytes = 40 << 20; limits.packedBytes = 2 << 20
        let l = PageLoader(comic: c, limits: limits) { _ in }
        for n in stride(from: 0, to: 500, by: 1) {
            l.focus(on: n, forward: true, display: display(.width))
            if n % 5 == 0 { try await settle(l) { l.page(n) != nil } }
        }
        try await settle(l) { l.page(499) != nil }
        let u = l.usage, one = l.page(499)!.byteCount
        #expect(u.peakDecodedBytes <= limits.decodedBytes + 5 * one)
        #expect(u.packedBytes <= limits.packedBytes + 200_000)
    }
    @Test func rotatedPhotosReportTheirUprightSize() throws {
        let c = CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let out = NSMutableData(), d = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, c.makeImage()!, [kCGImagePropertyOrientation: 6] as CFDictionary)
        CGImageDestinationFinalize(d)
        let p = ImageDecoder.decode(out as Data) { _ in 1 }!
        #expect(p.pageSize == CGSize(width: 40, height: 80) && p.image.width == 40)
    }
    @Test func everyListedFormatIsRecognised() {
        for t in ["org.webmproject.webp", "public.avif", "public.heic", "public.jpeg-xl", "public.jpeg", "public.png"] { #expect(PageFilter.decodableTypes.contains(t), "\(t)") }
    }
    @Test func thumbnails() async throws {
        let t = Temp(), th = ThumbnailLoader(comic: try comic(t, pages: 6))
        #expect(await th.thumbnail(4)?.height == 220)
        #expect(th.cached(4) != nil && th.cached(3) == nil)
    }
}
