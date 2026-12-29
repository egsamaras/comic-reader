import Testing
import Foundation
@testable import ComicCore
import ComicFixtures

/// A folder that is removed when the test ends.
final class Temp {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("comic-tests-\(UUID().uuidString)")
    init() { try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func write(_ name: String, _ data: Data) -> URL { let u = url.appendingPathComponent(name); try! data.write(to: u); return u }
}

@Suite struct ArchiveTests {
    static let files = Fixtures.awkward()

    enum Kind: String, CaseIterable { case zip, zipStored, rar4, rar5, rar4Solid, rar5Solid, sevenZip, folder }
    func make(_ k: Kind, in t: Temp) throws -> URL {
        let f = Self.files
        switch k {
        case .zip: return t.write("a.cbz", Fixtures.zip(f))
        case .zipStored: return t.write("a.cbz", Fixtures.zip(f, deflate: false))
        case .rar4: return t.write("a.cbr", Fixtures.rar4(f))
        case .rar5: return t.write("a.cbr", Fixtures.rar5(f))
        case .rar4Solid: return t.write("a.cbr", Fixtures.rar4(f, solid: true))
        case .rar5Solid: return t.write("a.cbr", Fixtures.rar5(f, solid: true))
        case .sevenZip: let u = t.url.appendingPathComponent("a.cb7"); try Fixtures.sevenZip(f, to: u); return u
        case .folder: let u = t.url.appendingPathComponent("a"); try Fixtures.folder(f, at: u); return u
        }
    }

    @Test(arguments: Kind.allCases) func everyFormatGivesTheSamePagesInOrder(_ kind: Kind) throws {
        let t = Temp(), comic = try Comic(url: make(kind, in: t))
        #expect(comic.pages.map(\.name) == Fixtures.awkwardOrder)
        // Out of order on purpose: front-to-back formats must cope with jumping about.
        for n in [8, 0, 5, 4, 1, 7, 2, 3, 6] {
            let original = Self.files.first { $0.name == comic.pages[n].name }!.data
            #expect(try comic.data(forPage: n) == original, "page \(n)")
            try comic.verify(page: n)
        }
    }

    @Test func solidArchivesUseTheSequentialReader() throws {
        let t = Temp()
        #expect(try Comic(url: make(.rar5, in: t)).access.contains("direct"))
        #expect(try Comic(url: make(.rar5Solid, in: t)).access.contains("solid"))
        #expect(try Comic(url: make(.rar4Solid, in: t)).access.contains("solid"))
    }

    @Test func contentsMatterMoreThanTheExtension() throws {
        let t = Temp()
        #expect(try Comic(url: t.write("really a zip.cbr", Fixtures.zip(Self.files))).pages.count == 9)
        #expect(try Comic(url: t.write("really a rar.cbz", Fixtures.rar4(Self.files))).pages.count == 9)
    }

    @Test func badFilesGiveErrorsNotCrashes() throws {
        let t = Temp()
        #expect(throws: ComicError.self) { try Comic(url: t.write("empty.cbz", Data())) }
        #expect(throws: ComicError.self) { try Comic(url: t.write("text.cbz", Data("hello there, not an archive".utf8))) }
        #expect(throws: ComicError.noPages) { try Comic(url: t.write("none.cbz", Fixtures.zip([.init("a.txt", Data("x".utf8))]))) }
        #expect(throws: ComicError.self) { try Comic(url: t.url.appendingPathComponent("missing.cbz")) }
    }

    /// Cuts and corrupts archives in many places. Anything may be refused; nothing may crash or hang.
    @Test func damagedArchivesNeverCrash() throws {
        let t = Temp(), small = (1...4).map { Fixtures.File("p\($0).jpg", Fixtures.page($0, width: 60, height: 90)) }
        for (name, whole) in [("z", Fixtures.zip(small)), ("4", Fixtures.rar4(small)), ("5", Fixtures.rar5(small)), ("5s", Fixtures.rar5(small, solid: true))] {
            var seed: UInt64 = 42
            for round in 0..<150 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                var d = whole
                if round % 3 == 0 { d = d.prefix(Int(seed >> 33) % d.count) } else {
                    for k in 0..<6 { d[(Int(seed >> 20) &* (k + 1) & 0xffffff) % (round % 3 == 1 ? min(200, d.count) : d.count)] = UInt8(truncatingIfNeeded: seed >> (8 * UInt64(k))) }
                }
                let u = t.write("\(name)-\(round)", d)
                guard let c = try? Comic(url: u) else { continue }
                for n in c.pages.indices { if let data = try? c.data(forPage: n) { _ = ImageDecoder.decode(data) { _ in 1 } } }
            }
        }
    }

    @Test func impossibleRarSizesAreRefused() throws {
        let t = Temp(), huge = Data(repeating: 0xff, count: 8) + Data([0x7f])
        let evil = Data([0x52, 0x61, 0x72, 0x21, 0x1a, 7, 1, 0, 1, 2, 3, 4]) + huge + Data(count: 40)
        #expect(throws: ComicError.self) { try Comic(url: t.write("evil.cbr", evil)) }
    }

    @Test func oneCorruptPageDoesNotAffectTheOthers() throws {
        let t = Temp(), comic = try Comic(url: make(.zip, in: t))
        let decoded = try comic.pages.indices.map { ImageDecoder.decode(try comic.data(forPage: $0)) { _ in 1 } != nil }
        #expect(decoded == [true, true, true, false, true, true, true, true, true])
    }

    @Test func keyFollowsContentsNotName() throws {
        let t = Temp(), a = try make(.zip, in: t), key = try Comic(url: a).key
        let moved = t.url.appendingPathComponent("renamed.cbz")
        try FileManager.default.moveItem(at: a, to: moved)
        #expect(try Comic(url: moved).key == key)
        #expect(try Comic(url: t.write("other.cbz", Fixtures.zip(Array(Self.files.dropLast(4))))).key != key)
        let f = try make(.folder, in: t), folderKey = try Comic(url: f).key, f2 = t.url.appendingPathComponent("b")
        try FileManager.default.moveItem(at: f, to: f2)
        #expect(try Comic(url: f2).key == folderKey)
    }

    @Test func openComicSurvivesBeingRenamed() throws {
        let t = Temp(), a = try make(.rar5, in: t), comic = try Comic(url: a)
        try FileManager.default.moveItem(at: a, to: t.url.appendingPathComponent("moved.cbr"))
        try comic.verify(page: 5)
    }
}

@Suite struct OrderingTests {
    @Test func numbersSortByValue() {
        let names = ["page 10.jpg", "page 2.jpg", "Page 1.jpg", "page 02a.jpg", "page 100.jpg"]
        #expect(names.sorted(by: NaturalOrder.precedes) == ["Page 1.jpg", "page 2.jpg", "page 02a.jpg", "page 10.jpg", "page 100.jpg"])
    }
    @Test func foldersStayTogether() {
        #expect(["b/1.jpg", "a10/1.jpg", "a2/9.jpg", "a2/10.jpg"].sorted(by: NaturalOrder.precedes) == ["a2/9.jpg", "a2/10.jpg", "a10/1.jpg", "b/1.jpg"])
    }
    @Test func hugeNumbersAndTies() {
        #expect(NaturalOrder.precedes("99999999999999999999998.jpg", "99999999999999999999999.jpg"))
        #expect(NaturalOrder.compare("001.jpg", "1.jpg") != .orderedSame)
        #expect(NaturalOrder.compare("a.jpg", "a.jpg") == .orderedSame)
    }
    @Test func pageFilter() {
        for good in ["a.jpg", "x/B.JPEG", "a.webp", "a.avif", "a.heic", "a.jxl", "a.png", "a.gif", "./a.jpg", "./x/./a.jpg"] { #expect(PageFilter.isPage(good), "\(good)") }
        for bad in ["a.txt", "ComicInfo.xml", "__MACOSX/a.jpg", "x/._a.jpg", ".x/a.jpg", "a.pdf", "a.svg", "jpg", "Thumbs.db", "./.a.jpg", "./__MACOSX/a.jpg", "../a.jpg"] { #expect(!PageFilter.isPage(bad), "\(bad)") }
    }
    @Test func nextComicIgnoresOtherFiles() throws {
        let t = Temp()
        for n in ["B 2.cbz", "B 10.CBR", "B 1.cb7", "B 3.pdf", "B 4.zip", "B 5.epub", ".B 6.cbz"] { _ = t.write(n, Data()) }
        try FileManager.default.createDirectory(at: t.url.appendingPathComponent("B 7"), withIntermediateDirectories: true)
        func step(_ n: Int, _ from: String) throws -> String? { try Neighbours.find(n, from: t.url.appendingPathComponent(from))?.lastPathComponent }
        #expect(try step(1, "B 1.cb7") == "B 2.cbz")
        #expect(try step(1, "B 2.cbz") == "B 10.CBR")
        #expect(try step(1, "B 10.CBR") == nil)
        #expect(try step(-1, "B 10.CBR") == "B 2.cbz")
        #expect(try step(-1, "B 1.cb7") == nil)
        #expect(try step(1, "B 7") == "B 10.CBR")   // from a folder of images, still only archives
    }
}

@Suite struct ProgressTests {
    func record(_ page: Int, name: String = "p", count: Int = 20) -> ComicRecord {
        ComicRecord(lastKnownName: "Test", page: page, pageName: name, pageCount: count, fitMode: .width, zoom: 1.5, lastRead: Date(timeIntervalSince1970: 1_000_000))
    }
    @Test func savesAndReloads() {
        let t = Temp(), a = ProgressStore(folder: t.url)
        #expect(a.load("k") == nil)
        for n in 0..<30 { a.save(record(n), for: "k") }
        #expect(a.load("k")?.page == 29)            // visible at once
        a.flush()
        #expect(ProgressStore(folder: t.url).load("k") == record(29))   // and after a restart
    }
    @Test func savesWithoutAFlush() async throws {
        let t = Temp(), a = ProgressStore(folder: t.url)
        a.save(record(3), for: "k")
        try await Task.sleep(for: .seconds(1))
        #expect(ProgressStore(folder: t.url).load("k")?.page == 3)
    }
    @Test func damagedRecordIsSetAside() throws {
        let t = Temp(), a = ProgressStore(folder: t.url)
        try FileManager.default.createDirectory(at: a.folder, withIntermediateDirectories: true)
        try Data("{oops".utf8).write(to: a.folder.appendingPathComponent("k.json"))
        #expect(a.load("k") == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: a.folder.path).contains { $0.contains("unreadable") })
    }
    @Test func pageIsFoundByNameThenNumber() {
        #expect(record(1, name: "c").resolvePage(in: ["a", "b", "c"]) == 2)
        #expect(record(1, name: "b").resolvePage(in: ["a", "b", "c"]) == 1)
        #expect(record(9, name: "gone").resolvePage(in: ["a", "b", "c"]) == 2)
    }
}

@Suite struct AllowedFolderTests {
    @Test func coversTheFolderAndWhatIsInItButNotItsNeighbours() {
        let t = Temp(), comics = t.url.appendingPathComponent("Comics"), beside = t.url.appendingPathComponent("Comics 2")
        for u in [comics.appendingPathComponent("Series"), beside] { try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        var f = AllowedFolders()
        #expect(f.scope(for: comics) == nil)
        f.add(comics); f.add(comics)
        #expect(f.items.count == 1)
        #expect(f.scope(for: comics)?.url.lastPathComponent == "Comics")
        #expect(f.scope(for: comics.appendingPathComponent("Series"))?.url.lastPathComponent == "Comics")
        #expect(f.scope(for: beside) == nil)
        #expect(f.scope(for: t.url) == nil)
        let d = UserDefaults(suiteName: "comicreader-tests-\(UUID().uuidString)")!
        f.save(d, "f")
        #expect(AllowedFolders.load(d, "f") == f)
        #expect(AllowedFolders.load(d, "nothing") == AllowedFolders())
    }
}

@Suite struct RecentTests {
    @Test func newestFirstWithoutRepeatsAndFollowsRenames() throws {
        let t = Temp(), a = t.write("a.cbz", Data("a".utf8)), b = t.write("b.cbz", Data("b".utf8))
        var r = RecentList()
        r.add(a); r.add(b); r.add(a)
        #expect(r.items.map(\.name) == ["a.cbz", "b.cbz"])
        let moved = t.url.appendingPathComponent("moved.cbz")
        try FileManager.default.moveItem(at: a, to: moved)
        #expect(RecentList.locate(r.items[0])?.url.lastPathComponent == "moved.cbz")
        try FileManager.default.removeItem(at: b)
        #expect(RecentList.locate(r.items[1])?.url == nil)
        let d = UserDefaults(suiteName: "comicreader-tests-\(UUID().uuidString)")!
        r.save(d, "r")
        #expect(RecentList.load(d, "r") == r)
        for i in 0..<30 { r.add(t.url.appendingPathComponent("\(i).cbz")) }
        #expect(r.items.count == RecentList.limit)
    }
}
