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

    @Test func namesGiveTheTitleAndTheSeries() {
        for (name, title, series) in [
            ("Night Ferry 001 (2012) (Digital) (X-Y)", "Night Ferry", "Night Ferry"), ("Night Ferry - Low Water 012 (2012)", "Night Ferry", "Night Ferry - Low Water"),
            ("Night Ferry +100 - Fog 004 (2018) (Digital)cbr", "Night Ferry +100", "Night Ferry +100 - Fog"), ("Night Ferry - The Long Way Home v4 c24 - THE END! (2014)", "Night Ferry", "Night Ferry - The Long Way Home"),
            ("Harbour 01 (of 7) [A Publisher]", "Harbour", "Harbour"), ("Harbour 013 - The Trial -- The Key (2014)", "Harbour", "Harbour"), ("Harbour v01 The First Night", "Harbour", "Harbour"),
            ("Lamps - Book 03 (2010)", "Lamps", "Lamps"), ("Lamps_Vol._2_(fan-made)", "Lamps", "Lamps"), ("Lamps Volume 4", "Lamps", "Lamps"), ("Lamps #7", "Lamps", "Lamps"), ("Lamps 12", "Lamps", "Lamps"), ("Lamps 1.5", "Lamps", "Lamps"),
            ("Big Collection - Red Door - Again (2025)", "Big Collection", "Big Collection"), ("100 Lanterns 005", "100 Lanterns", "100 Lanterns"), ("Station 2099 01", "Station 2099", "Station 2099"),
            ("Y - The Last Lamp Omnibus", "Y", "Y"), ("The 7 Lamps of Spring", "The 7 Lamps of Spring", "The 7 Lamps of Spring"), ("Self-Made 3", "Self-Made", "Self-Made"), ("52 001", "52", "52"),
        ] { let n = SeriesName(name); #expect(n?.title == title && n?.series == series, "\(name): \(n.map { "\($0)" } ?? "nil")") }
        for name in ["001", "12 - The Key", "Chapter 3", "v02", "#4", "(Digital)"] { #expect(SeriesName(name) == nil, "\(name)") }
        #expect(SeriesName.key("The Lamp-Keeper's Tale") == SeriesName.key("lamp-keepers TALE") && SeriesName.key("S.E.A.") == SeriesName.key("SEA"))
        #expect(SeriesName.key("Salt & Sand") == SeriesName.key("Salt and Sand") && SeriesName.key("Sea") != SeriesName.key("Sea +100") && SeriesName.key("The") == "the" && SeriesName.key("Été") == "ete")
    }

    @Test func comicsOfOneTitleStandTogether() {
        func section(_ id: String, _ folder: String?, _ names: [String]) -> ShelfSection { ShelfSection(id: id, title: id, folder: folder, comics: names.map { ShelfComic(url: URL(fileURLWithPath: "/\(id)/\($0).cbz"), size: 1, modified: 1) }) }
        let all = ShelfTitle.sort([
            section("a", nil, ["Night Ferry - Low Water 10", "Night Ferry - Low Water 9", "Night Ferry 002", "Night Ferry - Extra (1994)", "The Harbour 2 (2010)", "Lone Lamp v01 (2026) (Digital)", "7"]),
            section("b", "More", ["Harbour 1 (2009)", "Night Ferry 001", "The Harbour 10"]), section("c", "Salt (1991)", ["1", "2", "10"]),
        ])
        #expect(all.map(\.title) == ["7", "Lone Lamp v01 (2026)", "Night Ferry", "Salt", "The Harbour"])
        #expect(all.map { $0.sections.map { $0.comics.map(\.title) } } == [[["7"]], [["Lone Lamp v01 (2026)"]], [["Night Ferry - Extra (1994)", "Night Ferry 001", "Night Ferry 002"], ["Night Ferry - Low Water 9", "Night Ferry - Low Water 10"]], [["1", "2", "10"]], [["Harbour 1 (2009)", "The Harbour 2 (2010)", "The Harbour 10"]]])
        #expect(all[2].sections.map(\.title) == ["Night Ferry", "Night Ferry - Low Water"])
        #expect(Set(all.map(\.id)).count == all.count && ShelfTitle.sort([]).isEmpty)
        // The same file name in two folders: both are there, always in the same order.
        let twice = ShelfTitle.sort([section("x", nil, ["Sea 1"]), section("y", nil, ["Sea 1"])])
        #expect(twice.count == 1 && twice[0].comics.map(\.id) == ["/x/Sea 1.cbz", "/y/Sea 1.cbz"])
    }

    private func shelf(_ names: [String]) -> [ShelfTitle] { ShelfTitle.sort([ShelfSection(id: "s", title: "s", comics: names.map { ShelfComic(url: URL(fileURLWithPath: "/s/\($0).cbz"), size: 1, modified: 1) })]) }

    @Test func findsByWhatIsTyped() {
        let s = ShelfSearch(shelf(["Night Ferry 001 (2012)", "Night Ferry 012 (2012) (Digital) (Scanner)", "Night Ferry 120 (2014)", "Night Ferry - Low Water v02 c04", "The S.E.A. Omnibus (2014)", "Été & Sand 1", "Été & Sand 2", "Sea +100 001", "Sea +100 002"]))
        func found(_ q: String) -> [[String]] { let r = s.find(q); return [r.titles.map(\.title), r.comics.map(\.title)] }
        let none: [[String]] = [[], []]
        #expect(found("") == none && found("  ") == none && found("...") == none && found("scanner") == none)
        #expect(found("n") == [["Night Ferry"], []] && found("erry") == [["Night Ferry"], []] && found("rr") == none, "two letters begin a word")
        #expect(found("ferry night") == [["Night Ferry"], []], "in any order")
        #expect(found("ferry 12") == [[], ["Night Ferry 012 (2012)"]] && found("ferry 012") == found("ferry 12") && found("ferry 1") == [[], ["Night Ferry 001 (2012)"]])
        #expect(found("2014") == [["The S.E.A. Omnibus (2014)"], ["Night Ferry 120 (2014)"]] && found("201")[1].count == 3)
        #expect(found("low v2") == [[], ["Night Ferry - Low Water v02 c04"]] && found("water 4") == found("low v2") && found("water v4") == none)
        #expect(found("the sea") == [["The S.E.A. Omnibus (2014)"], []] && found("ete and") == [["Été & Sand"], []] && found("sea +100") == [["Sea +100"], []])
        #expect(ShelfSearch().find("x").titles.isEmpty)
    }

    @Test func nextIsTheOneAfterTheLastFinished() {
        func next(_ names: [String], _ read: [(String, page: Int, day: Double)]) -> [String] {
            UpNext.find(in: shelf(names)) { c in read.first { $0.0 == c.title }.map { ComicRecord(lastKnownName: "", page: $0.page, pageName: "", pageCount: 10, fitMode: .page, zoom: 1, lastRead: Date(timeIntervalSince1970: $0.day)) } }.map(\.comic.title)
        }
        let ferry = ["Ferry 1", "Ferry 2", "Ferry 10", "Ferry - Low Water 1", "Ferry - Low Water 2", "Ferry - Extra", "Ferry - More"]
        #expect(next(ferry, []).isEmpty && next(ferry, [("Ferry 1", 4, 1)]).isEmpty, "not while it is still being read")
        #expect(next(ferry, [("Ferry 1", 9, 1)]) == ["Ferry 2"] && next(ferry, [("Ferry 2", 9, 1)]) == ["Ferry 10"])
        #expect(next(ferry, [("Ferry 10", 9, 1)]).isEmpty, "the end of its series")
        #expect(next(ferry, [("Ferry - Extra", 9, 1)]).isEmpty, "nothing says what comes after it")
        #expect(next(ferry, [("Ferry 1", 9, 1), ("Ferry - Low Water 1", 9, 2)]) == ["Ferry - Low Water 2", "Ferry 2"], "one for each series, the latest first")
        #expect(next(ferry, [("Ferry 1", 9, 1), ("Ferry 2", 9, 2)]) == ["Ferry 10"] && next(ferry, [("Ferry 1", 9, 3), ("Ferry 2", 9, 2)]) == ["Ferry 10"], "read again, it goes on past what is finished")
        #expect(next(ferry, [("Ferry 1", 9, 1), ("Ferry 2", 3, 2)]).isEmpty)
        #expect(next(["Lamps - Book 01 (2009)", "Lamps - Book 02 (2010)"], [("Lamps - Book 01 (2009)", 9, 1)]) == ["Lamps - Book 02 (2010)"])
        #expect(next(["Sea 1 (A)", "Sea 1 (B)", "Sea 2"], [("Sea 1", 9, 1)]) == ["Sea 2"], "not the same one in another file")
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
        #expect(!r(0).isStarted && r(4).isStarted && r(0, finished: true).isStarted)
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
