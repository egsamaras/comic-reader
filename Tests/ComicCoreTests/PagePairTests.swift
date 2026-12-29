import Testing
import Foundation
@testable import ComicCore
import ComicFixtures

@Suite struct PagePairTests {
    /// "p" is an upright page, "W" a wide one, "?" one that cannot be read.
    func pairs(_ shape: String, shifted: Set<Int> = []) -> [[Int]] {
        PagePairs(sizes: sizes(shape), shifted: shifted).sheets.map(\.pages)
    }
    func sizes(_ shape: String) -> [CGSize?] { shape.map { $0 == "W" ? CGSize(width: 2000, height: 1500) : $0 == "?" ? nil : CGSize(width: 1000, height: 1500) } }

    @Test func coverAloneThenPairs() {
        #expect(pairs("ppppp") == [[0], [1, 2], [3, 4]])
        #expect(pairs("pppp") == [[0], [1, 2], [3]])
        #expect(pairs("p") == [[0]])
        #expect(pairs("pp") == [[0], [1]])
        #expect(pairs("p?pp") == [[0], [1, 2], [3]])
    }
    @Test func widePagesStandAloneAndAnchorThePagesBefore() {
        #expect(pairs("pppWppp") == [[0], [1, 2], [3], [4, 5], [6]])
        #expect(pairs("ppppWpp") == [[0], [1], [2, 3], [4], [5, 6]])      // page 3 must be a right-hand page
        #expect(pairs("pWpppW") == [[0], [1], [2], [3, 4], [5]])
        #expect(pairs("WppWWp") == [[0], [1, 2], [3], [4], [5]])
    }
    @Test func shiftingMovesOneRunByOnePageAndBack() {
        #expect(pairs("pppppp", shifted: [1]) == [[0], [1], [2, 3], [4, 5]])
        #expect(pairs("ppppp", shifted: [1]) == [[0], [1], [2, 3], [4]])
        #expect(pairs("ppppWppp", shifted: [1]) == [[0], [1, 2], [3], [4], [5, 6], [7]])
        #expect(pairs("ppppWppp", shifted: [5]) == [[0], [1], [2, 3], [4], [5], [6, 7]])
    }
    @Test func shiftKeyFindsItsRun() {
        let p = PagePairs(sizes: sizes("ppppWpppW"))
        #expect([0, 1, 3, 4, 5, 7, 8].map { p.run(at: $0) } == [1, 1, 1, 5, 5, 5, 5])
        #expect(PagePairs(sizes: sizes("p")).run(at: 0) == nil)
    }
    @Test func everyPageAppearsOnceInOrder() {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let shape = String((0..<Int.random(in: 1...40, using: &g)).map { _ in "ppppW?".randomElement(using: &g)! })
            let p = PagePairs(sizes: sizes(shape), shifted: Set((0..<40).filter { _ in Bool.random(using: &g) }))
            #expect(p.sheets.flatMap(\.pages) == Array(0..<shape.count), "\(shape)")
            #expect(shape.indices.enumerated().allSatisfy { n, i in p.sheet(with: n).pages.contains(n) && (shape[i] != "W" || !p.sheet(with: n).isPair) })
        }
    }
    @Test func unevenPagesShareOneHeight() {
        let s = Sheet(first: 4, CGSize(width: 1000, height: 1500), second: 5, CGSize(width: 1000, height: 1000))
        #expect(s.canvas == CGSize(width: 2500, height: 1500))
        #expect(abs(s.parts[0].width - 0.4) < 1e-9 && abs(s.parts[1].maxX - 1) < 1e-9)
        let r = s.place(CGRect(x: 0.5, y: 0.2, width: 0.5, height: 0.1), on: 5)
        #expect(abs(r.minX - 0.7) < 1e-9 && abs(r.maxX - 1) < 1e-9 && r.minY == 0.2)
    }

    @Test func measuresPagesInEveryKindOfArchive() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sizes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let shapes = [(400, 600), (900, 600), (380, 610), (400, 600)]
        var files = shapes.enumerated().map { Fixtures.File("p\($0.offset).jpg", Fixtures.page($0.offset, width: $0.element.0, height: $0.element.1, noisy: true)) }
        files.append(.init("p9.jpg", Data("broken".utf8)))
        let want: [CGSize?] = shapes.map { CGSize(width: $0.0, height: $0.1) } + [nil]
        try Fixtures.zip(files).write(to: dir.appendingPathComponent("a.cbz"))
        try Fixtures.zip(files, deflate: false).write(to: dir.appendingPathComponent("b.cbz"))
        try Fixtures.rar4(files).write(to: dir.appendingPathComponent("c.cbr"))
        try Fixtures.rar5(files).write(to: dir.appendingPathComponent("d.cbr"))
        try Fixtures.sevenZip(files, to: dir.appendingPathComponent("e.cb7"))
        try Fixtures.folder(files, at: dir.appendingPathComponent("f"))
        for name in ["a.cbz", "b.cbz", "c.cbr", "d.cbr", "e.cb7", "f"] {
            let c = try Comic(url: dir.appendingPathComponent(name))
            #expect(c.pageSizes() == want, "\(name)")
            #expect(PageSizes(c, want).sizes(for: c) == want)
        }
    }

    @Test func bothPagesOfAPairAreDecodedSharplyAndNeighboursAreReady() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pair-\(UUID().uuidString).cbz")
        try Fixtures.zip((0..<9).map { .init("p\($0).jpg", Fixtures.page($0, width: 800, height: $0 == 4 ? 1000 : 1200)) }).write(to: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = try Comic(url: dir), p = PagePairs(sizes: c.pageSizes()), l = PageLoader(comic: c) { _ in }
        l.focus(on: p.sheets[2], nearby: [p.sheets[3], p.sheets[1]], display: .init(viewSize: CGSize(width: 900, height: 300), backing: 2, mode: .page, zoom: 1))
        for _ in 0..<500 where l.usage.pages.count < 6 || l.usage.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(l.usage.pages == [1, 2, 3, 4, 5, 6])
        #expect((598...602).contains(l.page(3)!.image.height) && (598...602).contains(l.page(4)!.image.height))   // 300 points at 2x, whatever its own height
    }
}

@Suite struct CoverTests {
    @Test func coverIsTheFirstReadablePageFittedToItsBox() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("cover-\(UUID().uuidString).cbz")
        defer { try? FileManager.default.removeItem(at: f) }
        try Fixtures.zip([.init("p10.jpg", Fixtures.page(10)), .init("p1.jpg", Data("broken".utf8)), .init("p2.jpg", Fixtures.page(2, width: 800, height: 1200))]).write(to: f)
        let c = try #require(try Comic(url: f).cover(fitting: CGSize(width: 512, height: 300)))
        #expect(c.pageSize == CGSize(width: 800, height: 1200) && c.image.height == 300)
        #expect(ImageDecoder.size(of: try #require(c.jpeg())) == CGSize(width: 200, height: 300))
    }
}
