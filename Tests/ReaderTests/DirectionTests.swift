import Testing
import AppKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Reading right to left, and PDFs, driven by real events.
extension PanelModeTests {
    @Test func arrowsAndSwipesFollowTheDirection() async throws {
        try await open()
        key("m"); #expect(model.rightToLeft && model.page == 0)
        key(left); #expect(model.page == 1)
        swipe(300); #expect(model.page == 2)       // fingers to the right, as when turning a page of manga
        key(right); #expect(model.page == 1)
        swipe(-300); #expect(model.page == 0)
        key(" "); #expect(model.page == 1)         // space always reads on
        key(pageDown); #expect(model.page == 2)
        key(end); key(left); #expect(model.offer?.step == 1)
        key(right); #expect(model.offer == nil)
        key("m"); key(left); #expect(!model.rightToLeft && model.page == model.pageCount - 2)
    }

    @Test func panelsRunFromTheRight() async throws {
        try await start()
        key(right); #expect(at == "0.1" && lit(Self.three[1]))
        key("m"); #expect(at == "0.2" && lit(Self.three[1]))          // still on the same panel, which is now the last
        key(right); #expect(at == "0.1" && lit(Self.three[2]))
        key(right); #expect(at == "0.0" && lit(Self.three[0]))
        key(left); key(left); key(left); #expect(at == "1w")
        key("e"); key("m"); #expect(model.rightToLeft)                // not while panels are being edited
    }

    @Test func pairsRunFromTheRight() async throws {
        try await openPairs(panels: true)
        key("m"); model.go(to: 5); try await wait("both") { model.steps != nil && model.finder?.steps(6) != nil }
        #expect(showing == [6, 7] && model.sheet.part(5).minX > 0.4 && model.sheet.part(6).minX == 0)
        var seen: [CGRect] = []
        for _ in 0..<6 { seen.append(view.viewport.focus!); key(left) }
        let order = [Self.three[0], Self.three[2], Self.three[1]]
        #expect(seen == order.map { model.pairs!.sheet(with: 5).place($0, on: 5) } + order.map { model.pairs!.sheet(with: 5).place($0, on: 6) })
        #expect(showing == [8, 9])
        key(right); #expect(at == "6.2")
        try await sharp(); snapshot("rtl pair panel")
        key("p"); try await sharp(); snapshot("rtl pair")
    }

    @Test func directionIsRememberedAndGoesOnToTheNextComic() async throws {
        try await open(); key("m"); key(end); key(left)
        try await wait("offer") { if case .found = model.offer?.status { true } else { false } }
        key(left); try await wait("next") { model.comic?.title == "A 2" }
        #expect(model.rightToLeft)
        // Opened by itself, a new comic is read left to right unless the settings say otherwise.
        try Fixtures.zip([.init("1.jpg", Fixtures.page(1, width: 800, height: 1200))]).write(to: folder.appendingPathComponent("C 1.cbz"))
        try await open("C 1.cbz"); #expect(!model.rightToLeft)
        try await open("A 1.cbz"); #expect(model.rightToLeft)
        #expect(ProgressStore(folder: folder.appendingPathComponent("data")).load(model.comic!.key)?.rightToLeft == true)
    }

    @Test func aPDFIsReadLikeAnyComic() async throws {
        let points = Array(repeating: CGSize(width: 480, height: 720), count: 5)
        try Fixtures.pdf((1...5).map { Fixtures.page($0, width: 2400, height: 3600) }, points: points).write(to: folder.appendingPathComponent("P 1.pdf"))
        try await open("P 1.pdf"); try await sharp()
        snapshot("pdf page")
        key("d"); try await wait("pairs") { model.pairs != nil }
        key(right); #expect(showing == [2, 3]); try await sharp(); snapshot("pdf pair")
        key("d"); key("r"); #expect(model.rotation == .right); try await sharp(); snapshot("pdf turned")
        key("r", .shift); key("4"); #expect(view.viewport.size.height == 3600 / view.viewport.backing)
        try await sharp(); #expect(model.loader?.page(model.page)?.image.height == 3600)
        key("1"); key("p"); try await wait("looked at") { model.steps != nil }
        model.saveNow()
        try await open("A 1.cbz"); try await open("P 1.pdf"); #expect(model.page == 1 && model.panelMode)
    }
}
