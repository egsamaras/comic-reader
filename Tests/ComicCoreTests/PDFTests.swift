import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import ComicCore
import ComicFixtures

/// PDFs made here and checked against PDFKit, which draws them by its own route.
@Suite struct PDFTests {
    let dir: URL
    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    func save(_ d: Data, _ name: String = "a.pdf") throws -> URL { let u = dir.appendingPathComponent(name); try d.write(to: u); return u }
    let comicPage = CGSize(width: 480, height: 720)

    /// Average difference between two pictures, 0 to 255, compared small.
    func difference(_ a: CGImage, _ b: CGImage) -> Double {
        func small(_ i: CGImage) -> [UInt8] {
            var p = [UInt8](repeating: 0, count: 120 * 120 * 4)
            p.withUnsafeMutableBytes { let c = CGContext(data: $0.baseAddress, width: 120, height: 120, bitsPerComponent: 8, bytesPerRow: 480, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: 120, height: 120)) }
            return p
        }
        return Double(zip(small(a), small(b)).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(120 * 120 * 3)
    }
    func draw(_ c: Comic, _ n: Int, _ k: CGFloat = 0.25) throws -> DecodedPage { try #require(try c.source(ofPage: n).decode { _ in k }) }

    @Test func pagesAreReadInOrderAtTheirOwnSize() throws {
        let url = try save(Fixtures.pdf((1...3).map { Fixtures.page($0, width: 2400, height: 3600) } + [Fixtures.page(4, width: 1200, height: 800)], points: [comicPage, comicPage, comicPage, .init(width: 960, height: 640)]))
        let c = try Comic(url: url)
        #expect(c.pages.count == 4 && c.access == "PDF" && Set(c.pages.map(\.id)).count == 4 && c.title == "a")
        #expect(c.pageSizes() == [CGSize(width: 2400, height: 3600), CGSize(width: 2400, height: 3600), CGSize(width: 2400, height: 3600), CGSize(width: 4950, height: 3300)])
        for n in c.pages.indices { try c.verify(page: n); #expect(try c.source(ofPage: n).size == c.pageSizes()[n]) }
        let kit = try #require(PDFDocument(url: url))
        for n in 0..<4 {
            let d = try draw(c, n), theirs = try #require(kit.page(at: n)?.thumbnail(of: CGSize(width: 1000, height: 1000), for: .cropBox).cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(difference(d.image, theirs) < 3, "page \(n)")
            #expect(d.pageSize == c.pageSizes()[n] && abs(CGFloat(d.image.width) - d.pageSize.width / 4) <= 1)
        }
        #expect(difference(try draw(c, 0).image, try draw(c, 1).image) > 5)   // so the check above can tell pages apart
        let cover = try #require(c.cover(fitting: CGSize(width: 200, height: 200)))
        #expect(max(cover.image.width, cover.image.height) == 200)
    }

    @Test func turnedAndCroppedPagesLookAsTheyShould() throws {
        let base = Fixtures.pdf([Fixtures.page(7, width: 1200, height: 1800)], points: [comicPage], crop: CGRect(x: 60, y: 30, width: 360, height: 600))
        for turn in [0, 90, 180, 270] {
            let kit = try #require(PDFDocument(data: base)); kit.page(at: 0)!.rotation = turn
            let url = dir.appendingPathComponent("t\(turn).pdf"); #expect(kit.write(to: url))
            let c = try Comic(url: url), d = try draw(c, 0), size = try #require(c.pageSizes()[0])
            #expect((size.width > size.height) == (turn % 180 == 90))
            #expect(abs(size.width / size.height - (turn % 180 == 90 ? 600.0 / 360 : 360.0 / 600)) < 0.01)
            let theirs = try #require(PDFDocument(url: url)?.page(at: 0)?.thumbnail(of: CGSize(width: 900, height: 900), for: .cropBox).cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(difference(d.image, theirs) < 3, "turned \(turn)")
        }
    }

    @Test func veryTallStripsStayWideEnoughAndWithinMemory() throws {
        let c = try Comic(url: try save(Fixtures.pdf([Fixtures.page(1, width: 80, height: 2000), Fixtures.page(2)], points: [.init(width: 800, height: 20000), .init(width: 10, height: 15)])))
        let s = c.pageSizes().map { $0! }
        #expect(s[0].width > 1200 && s[0].width * s[0].height <= PDFPages.largest * 1.01)
        #expect(s[1] == CGSize(width: 2200, height: 3300))
    }

    @Test func passwordsDamageAndLookalikesAreExplained() throws {
        let good = Fixtures.pdf([Fixtures.page(1)], points: [comicPage])
        #expect(throws: ComicError.encrypted) { try Comic(url: try save(Fixtures.pdf([Fixtures.page(1)], points: [comicPage], password: "secret"))) }
        #expect(throws: ComicError.self) { try Comic(url: try save(Data("%PDF-1.7 and nothing else".utf8))) }
        #expect(throws: ComicError.unsupported("it is not a ZIP, RAR or 7-Zip archive, or a PDF")) { try Comic(url: try save(Data(repeating: 65, count: 4000))) }
        // Told by its contents, whatever it is called.
        #expect(try Comic(url: try save(good, "odd.cbz")).access == "PDF")
        // Cut short or scrambled files must never crash.
        var g = SystemRandomNumberGenerator()
        for i in 0..<60 {
            var d = good
            if i % 2 == 0 { d = d.prefix(Int.random(in: 1..<d.count, using: &g)) } else { for _ in 0..<20 { d[Int.random(in: 0..<d.count, using: &g)] = .random(in: 0...255, using: &g) } }
            if let c = try? Comic(url: try save(d, "bad.pdf")) { _ = c.pageSizes(); for n in c.pages.indices.prefix(3) { _ = try? c.source(ofPage: n).decode { _ in 0.05 } } }
        }
    }

    @Test func progressFollowsARenamedFileWhichIsStillReadable() throws {
        let url = try save(Fixtures.pdf([Fixtures.page(1), Fixtures.page(2)], points: [comicPage, comicPage])), before = try Data(contentsOf: url)
        let c = try Comic(url: url), moved = dir.appendingPathComponent("b.pdf")
        try FileManager.default.moveItem(at: url, to: moved)
        #expect(try Comic(url: moved).key == c.key)
        #expect(try draw(c, 1).image.width > 100)
        #expect(try Data(contentsOf: moved) == before)
    }

    @Test func neverOfferedAsTheNextComic() throws {
        for n in ["a.pdf", "c.pdf"] { _ = try save(Fixtures.pdf([Fixtures.page(1)], points: [comicPage]), n) }
        let zip = try save(Fixtures.zip([.init("1.jpg", Fixtures.page(1))]), "b.cbz")
        #expect(try Neighbours.find(1, from: zip) == nil)
        #expect(try Neighbours.find(1, from: dir.appendingPathComponent("a.pdf"))?.lastPathComponent == "b.cbz")
    }

    @Test func manyPagesDrawAtOnceThroughTheLoader() async throws {
        let c = try Comic(url: try save(Fixtures.pdf((1...6).map { Fixtures.page($0, width: 1200, height: 1800) }, points: Array(repeating: comicPage, count: 6))))
        let l = PageLoader(comic: c) { _ in }
        l.focus(on: 2, forward: true, display: .init(viewSize: CGSize(width: 800, height: 900), backing: 2, mode: .page, zoom: 1))
        for _ in 0..<1000 where l.usage.busy || l.usage.pages.count < 5 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(l.usage.pages == [0, 1, 2, 3, 4] && l.usage.packedBytes == 0)
        #expect(l.page(2)?.image.height == 1800)
        let small = await ThumbnailLoader(comic: c).thumbnail(5)
        #expect(small?.height == ThumbnailLoader.height)
    }
}
