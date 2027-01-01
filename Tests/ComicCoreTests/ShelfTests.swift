import Testing
import Foundation
@testable import ComicCore
import ComicFixtures

@Suite struct ShelfTests {
    private func comic(_ n: Int, width: Int = 400) -> Data { Fixtures.zip((1...n).map { .init("p\($0).jpg", Fixtures.page($0, width: width, height: 600)) }) }
    private func put(_ t: Temp, _ path: String, _ data: Data) -> URL {
        let u = t.url.appendingPathComponent(path)
        try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! data.write(to: u); return u
    }

    @Test func titlesLoseWhatScannersAdd() {
        for (name, title) in [
            ("Sea Dogs (2014) (Digital) (Some-Scanner)", "Sea Dogs (2014)"), ("Night Ferry - 1946 02 (of 5) [A Publisher] (2008) (Digital) (X-Y)", "Night Ferry - 1946 02 (of 5) (2008)"),
            ("Lamps_v01_(2011-2012)_(digital)", "Lamps v01 (2011-2012)"), ("Plain 12", "Plain 12"), ("(Digital)", "(Digital)"), ("Odd (never closed", "Odd (never closed"), ("The End -  [c2c]", "The End"),
        ] { #expect(ShelfComic.shortTitle(name) == title) }
    }

    @Test func findsOnlyComicsFolderByFolder() throws {
        let t = Temp(), x = Data("x".utf8)
        for f in ["Comics/B 10.cbz", "Comics/B 2.CBR", "Comics/Series 2/a.cb7", "Comics/Series 10/a.cbz", "Comics/Series 2/Deep/z.cbz",
                  "Comics/private.pdf", "Comics/work.zip", "Comics/book.epub", "Comics/.hidden/h.cbz", "Comics/.h.cbz", "Comics/Empty/readme.txt", "Comics/App.app/in.cbz"] { _ = put(t, f, x) }
        try FileManager.default.createDirectory(at: t.url.appendingPathComponent("Comics/folder.cbz"), withIntermediateDirectories: true)
        let s = try ShelfScan.sections(in: t.url.appendingPathComponent("Comics"))
        #expect(s.map(\.title) == ["Comics", "Comics › Series 2", "Comics › Series 2 › Deep", "Comics › Series 10"])
        #expect(s.map { $0.comics.map(\.url.lastPathComponent) } == [["B 2.CBR", "B 10.cbz"], ["a.cb7"], ["z.cbz"], ["a.cbz"]])
        #expect(throws: (any Error).self) { try ShelfScan.sections(in: t.url.appendingPathComponent("gone")) }
    }

    @Test func aComicIsLookedAtOnceAndKnownAgain() throws {
        let t = Temp(), file = put(t, "C/one.cbz", comic(3)), covers = t.url.appendingPathComponent("covers"), before = try Data(contentsOf: file)
        func only() throws -> ShelfComic { try #require(try ShelfScan.sections(in: t.url.appendingPathComponent("C")).first?.comics.first) }
        let store = ShelfStore(folder: covers), c = try only()
        #expect(store.entry(c) == nil)
        let e = store.look(at: c); store.save()
        let key = try Comic(url: file).key
        #expect(e.pages == 3 && e.hasCover && e.key == key)
        let size = try #require(ImageDecoder.size(of: Data(contentsOf: store.cover(e.key!))))
        #expect(size.width <= 360 && size.height <= 520 && size.height > 500)
        #expect(ShelfStore(folder: covers).entry(c) == e, "remembered after a restart")
        #expect(try Data(contentsOf: file) == before, "the comic itself is never touched")
        _ = put(t, "C/one.cbz", comic(4))
        #expect(store.entry(try only()) == nil, "a changed file is looked at again")
        try Data("not json".utf8).write(to: covers.appendingPathComponent("index.json"))
        #expect(ShelfStore(folder: covers).entry(c) == nil)
    }

    @Test func aBadFileIsNotTriedAgainAndAgain() throws {
        let t = Temp(); _ = put(t, "C/bad.cbr", Data("nothing like a comic".utf8))
        let c = try ShelfScan.sections(in: t.url.appendingPathComponent("C"))[0].comics[0], store = ShelfStore(folder: t.url.appendingPathComponent("covers"))
        let e = store.look(at: c)
        #expect(e.key == nil && !e.hasCover && store.entry(c) == e)
    }

    @Test func forgettingRemovesOnlyUnusedCovers() throws {
        let t = Temp(); _ = put(t, "C/a.cbz", comic(2)); _ = put(t, "C/a copy.cbz", comic(2)); _ = put(t, "C/b.cbz", comic(3, width: 380))
        let all = try ShelfScan.sections(in: t.url.appendingPathComponent("C"))[0].comics, store = ShelfStore(folder: t.url.appendingPathComponent("covers"))
        let keys = all.map { store.look(at: $0).key! }, files = all.map(\.url.lastPathComponent)
        let a = files.firstIndex(of: "a.cbz")!, copy = files.firstIndex(of: "a copy.cbz")!, b = files.firstIndex(of: "b.cbz")!
        func has(_ i: Int) -> Bool { FileManager.default.fileExists(atPath: store.cover(keys[i]).path) }
        #expect(keys[a] == keys[copy] && has(a) && has(b))
        store.forget(allBut: [all[a], all[b]]); #expect(has(a) && has(b), "the other copy still needs it")
        store.forget(allBut: [all[a]]); #expect(has(a) && !has(b) && store.entry(all[b]) == nil)
        #expect(all.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) })
    }

    @Test func arrowsMoveThroughRowsAndSections() {
        // A row of 3, nothing, then 8 in rows of 5.
        let g = ShelfGrid([(3, 3), (0, 5), (8, 5)])
        func go(_ s: Int, _ i: Int, _ m: ShelfGrid.Move) -> [Int] { let p = g.move(.init(s, i), m); return [p.section, p.item] }
        #expect(go(0, 0, .right) == [0, 1] && go(0, 2, .right) == [2, 0] && go(2, 0, .left) == [0, 2])
        #expect(go(0, 1, .down) == [2, 1] && go(2, 1, .down) == [2, 6] && go(2, 4, .down) == [2, 7] && go(2, 6, .down) == [2, 6])
        #expect(go(2, 7, .up) == [2, 2] && go(2, 4, .up) == [0, 2] && go(0, 1, .up) == [0, 1])
        #expect(go(0, 0, .left) == [0, 0] && go(2, 7, .right) == [2, 7])
        #expect(go(9, 9, .down) == [0, 0], "a comic that has gone")
        #expect(ShelfGrid([(0, 3)]).first == nil)
    }

    @Test func underWayMeansStartedAndNotFinished() {
        func r(_ page: Int, finished: Bool? = nil) -> ComicRecord { ComicRecord(lastKnownName: "a", page: page, pageName: "p", pageCount: 10, fitMode: .page, zoom: 1, finished: finished) }
        #expect(!r(0).isUnderWay && r(4).isUnderWay && !r(9).isUnderWay && !r(8, finished: true).isUnderWay)
        #expect(r(4).progress == 0.5 && r(9).progress == 1)
    }
}

/// On demand: REAL_SHELF=<folder> times the bookshelf on real comics. They are only read, and the covers go to a temporary folder.
@Suite struct RealShelfTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["REAL_SHELF"] != nil)) func shelvesARealFolder() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["REAL_SHELF"]!), t = Temp(), store = ShelfStore(folder: t.url.appendingPathComponent("covers"))
        func timed<T>(_ what: String, _ work: () throws -> T) rethrows -> T { let s = Date(), r = try work(); print("SHELF \(what): \(String(format: "%.3f", -s.timeIntervalSinceNow)) s"); return r }
        let sections = try timed("finding the files") { try ShelfScan.sections(in: root) }, comics = sections.flatMap(\.comics)
        var slowest = 0.0
        let entries = timed("covers, one after another") { comics.map { c in let s = Date(), e = store.look(at: c); slowest = max(slowest, -s.timeIntervalSinceNow); return e } }
        store.save()
        let again = timed("showing it again") { let s = ShelfStore(folder: store.folder); return comics.compactMap { s.entry($0) } }
        print("SHELF \(sections.count) folders, \(comics.count) comics, \(entries.filter { $0.key == nil }.count) unreadable, \(entries.filter { $0.key != nil && !$0.hasCover }.count) without a cover, slowest \(String(format: "%.2f", slowest)) s, titles shortened: \(comics.filter { $0.title != $0.fullName }.count)")
        #expect(again == entries)
    }
}
