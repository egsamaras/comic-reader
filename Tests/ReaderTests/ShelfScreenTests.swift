import Testing
import AppKit
import SwiftUI
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// The bookshelf, driven with real keys. Its folder is the one the other reader tests use: "A 2" with 6 pages, "A 10" with 3, and a PDF.
extension ReaderTests {
    private func shelve(_ more: [(String, Int)] = []) async throws {
        for (name, pages) in more {
            let u = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Fixtures.zip((1...pages).map { .init("p\($0).jpg", Fixtures.page($0 + name.count, width: 700 + 10 * name.count, height: 1100)) }).write(to: u)
        }
        for f in model.shelf.folders.items { model.shelf.remove(f) }
        model.addToShelf([folder])
        try await ready()
    }
    private func ready() async throws { try await wait("the shelf") { !model.shelf.isLooking && model.shelf.toDo == 0 && !model.shelf.titles.isEmpty && comics.allSatisfy { model.shelf.entries[$0.id] != nil } } }
    private func clear() { for f in model.shelf.folders.items { model.shelf.remove(f) } }
    private var comics: [ShelfComic] { model.shelf.titles.flatMap(\.comics) }
    private var chosen: String? { model.shelf.selected.flatMap(model.shelf.item).map { switch $0 { case .comic(let c): c.title; case .title(let t): t.title + " (\(t.comics.count))" } } }

    @Test func shelfShowsComicsAndHowFarTheyAreRead() async throws {
        defer { clear() }
        try await open(); key(right); key(right); #expect(model.page == 2)
        try await shelve()
        #expect(model.shelf.titles.map { $0.comics.map(\.title) } == [["A 2", "A 10"]], "never the PDF")
        key("b"); #expect(model.shelf.isVisible)
        try await wait("the row") { model.shelf.lastRead.map(\.title) == ["A 2"] }
        let c = comics
        #expect(model.shelf.record(c[0])?.page == 2 && model.shelf.record(c[1]) == nil && model.shelf.entries[c[1].id]?.pages == 3)
        let key10 = try #require(model.shelf.entries[c[1].id]?.key)
        #expect(await model.shelf.cover(key10) != nil)
    }

    @Test func keysWorkTheShelfAndNotThePageBehindIt() async throws {
        defer { clear() }
        try await open(); key(right)
        try await shelve(); key("b"); model.shelf.columns = 2
        try await wait("the row") { !model.shelf.lastRead.isEmpty }
        for k in ["d", "r", "p", "c", "2", "e", "t"] { key(k) }
        #expect(model.page == 1 && !model.double && !model.panelMode && model.rotation == .none && !model.isPlaying && model.edit == nil)
        #expect(view.hitTest(CGPoint(x: 400, y: 300)) == nil)
        key(right); #expect(chosen == "A 2" && model.shelf.selected == .init(0, 0))
        key(right); #expect(chosen == "A (2)" && model.shelf.selected == .init(1, 0))
        key(right); #expect(chosen == "A (2)", "the end of the shelf")
        key("\r"); #expect(model.shelf.inside?.title == "A" && chosen == "A 2" && model.shelf.isVisible, "the comics of this title, at the one to go on with")
        key("\u{1b}"); #expect(model.shelf.inside == nil && chosen == "A (2)" && model.shelf.isVisible, "one step back")
        key("\r"); key(right); #expect(chosen == "A 10")
        key("b"); #expect(!model.shelf.isVisible && model.page == 1 && model.comic?.title == "A 2")
        key("b"); key("\r")
        try await wait("the other comic") { model.comic?.title == "A 10" }
        #expect(!model.shelf.isVisible && model.page == 0)
        key("b"); #expect(model.shelf.inside != nil, "it is where it was left")
        key("\u{1b}"); #expect(model.shelf.isVisible); key("\u{1b}"); #expect(!model.shelf.isVisible)
    }

    @Test func finishedComicsStartAgainFromTheShelfOnly() async throws {
        defer { clear() }
        try await open("A 10.cbz"); key(end); #expect(model.page == 2)
        try await shelve(); key("b")
        try await wait("finished") { model.shelf.record(comics[1])?.isFinished == true }
        #expect(model.shelf.lastRead.map(\.title) == ["A 10"], "it was started, and stays among the last read")
        model.openFromShelf(comics[1])
        try await wait("the start") { !model.shelf.isVisible && model.page == 0 }
        try await open("A 2.cbz"); key(right); key("b")
        try await wait("the latest first") { model.shelf.lastRead.first?.title == "A 2" }
        model.openFromShelf(model.shelf.lastRead[0], fromStart: true)
        try await wait("the beginning") { !model.shelf.isVisible && model.page == 0 }
    }

    @Test func shelfStaysWhenNothingIsOpenOrAComicIsBad() async throws {
        defer { clear() }
        try Data("not a comic".utf8).write(to: folder.appendingPathComponent("Bad.cbr"))
        try await shelve(); model.showShelf()
        key("b"); #expect(model.shelf.isVisible, "no comic to go back to")
        let bad = try #require(comics.first { $0.title == "Bad" })
        #expect(model.shelf.entries[bad.id]?.key == nil)
        model.openFromShelf(bad)
        try await wait("the message") { model.message != nil }
        #expect(model.shelf.isVisible)
        key("\r"); #expect(model.message == nil && model.shelf.isVisible)
    }

    @Test func aNewFileAppearsAndTheChoiceStays() async throws {
        defer { clear() }
        try await shelve(); model.showShelf(); key(right); key("\r"); key(right); #expect(chosen == "A 10")
        try await shelve2("A 5.cbz"); model.shelf.refresh()
        try await wait("the new comic") { comics.count == 3 }
        try await ready()
        #expect(comics.map(\.title) == ["A 2", "A 5", "A 10"] && model.shelf.inside != nil && chosen == "A 10")
        #expect(Set(comics.compactMap { model.shelf.entries[$0.id]?.key }).count == 3)
    }
    private func shelve2(_ name: String) async throws { try Fixtures.zip((1...4).map { .init("p\($0).jpg", Fixtures.page($0, width: 640, height: 1000)) }).write(to: folder.appendingPathComponent(name)) }

    @Test func startsWithTheComicsReadLast() async throws {
        defer { clear(); model.clearRecents() }
        clear(); model.clearRecents()
        model.start(); #expect(!model.shelf.isVisible, "nothing was ever read, and there is no bookshelf")
        // Twelve started, one only looked at, one gone since. None is in a folder on the shelf.
        let gone = folder.appendingPathComponent("Gone 1.cbz")
        try Fixtures.zip((1...3).map { .init("p\($0).jpg", Fixtures.page($0, width: 500, height: 900)) }).write(to: gone)
        for n in 1...13 {
            let u = folder.appendingPathComponent("Lamp \(n).cbz")
            try Fixtures.zip((1...4).map { .init("p\($0).jpg", Fixtures.page($0, width: 600 + 10 * n, height: 900)) }).write(to: u)
            model.open(u); try await wait("Lamp \(n)") { model.comic?.title == "Lamp \(n)" }
            if n != 12 { key(right) }
            if n == 5 { model.open(gone); try await wait("the other") { model.comic?.title == "Gone 1" }; key(right) }
            try await Task.sleep(for: .milliseconds(20))
        }
        model.saveNow(); try FileManager.default.removeItem(at: gone)
        let next = ReaderModel(store: model.store, panelStores: model.panelStores)
        next.start()
        #expect(next.shelf.isVisible && next.comic == nil)
        try await wait("the last read") { next.shelf.lastRead.count == 10 && next.shelf.toDo == 0 }
        #expect(next.shelf.lastRead.map(\.title) == ["Lamp 13"] + (2...11).reversed().map { "Lamp \($0)" }.prefix(9))
        #expect(next.shelf.selected == .init(0, 0) && next.shelf.titles.isEmpty, "Return goes on with the latest")
        guard case .comic(let c)? = next.shelf.selected.flatMap(next.shelf.item) else { Issue.record("no comic chosen"); return }
        next.openFromShelf(c)
        try await wait("the page it was on") { next.comic?.title == "Lamp 13" && next.page == 1 }
        #expect(!next.shelf.isVisible)
        next.shelf.add([folder])
        try await wait("the shelf") { !next.shelf.titles.isEmpty }
        #expect(next.shelf.lastRead.count == 10 && Set(next.shelf.lastRead.map(\.id)).count == 10, "no comic twice, now that they are on the shelf too")
        for f in next.shelf.folders.items { next.shelf.remove(f) }
    }

    @Test func columnsFillTheWindow() {
        #expect(ShelfView.columns(in: 100) == 1 && ShelfView.columns(in: 520) == 3)
        for w in stride(from: CGFloat(520), through: 2600, by: 37) {
            let n = CGFloat(ShelfView.columns(in: w)), used = n * ShelfView.cover.width + (n - 1) * ShelfView.gap + 2 * ShelfView.edge
            #expect(used <= w && used + ShelfView.cover.width + ShelfView.gap > w)
        }
    }

    /// On demand: REAL_SHELF=<folder> and SHELF_DATA=<a copy of the app's own folder> start the app on real comics and draw what it shows, with SNAPSHOTS. INSIDE=<title> opens that one. Comics are only read.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SHELF_DATA"] != nil)) func startsOnARealShelf() async throws {
        let env = ProcessInfo.processInfo.environment, model = ReaderModel(store: ProgressStore(folder: URL(fileURLWithPath: env["SHELF_DATA"]!)))
        for f in model.shelf.folders.items { model.shelf.remove(f) }
        defer { for f in model.shelf.folders.items { model.shelf.remove(f) } }
        model.shelf.add([URL(fileURLWithPath: env["REAL_SHELF"]!)])
        let started = Date(); model.start()
        let host = NSHostingView(rootView: ReaderView(model: model)), win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1500, height: 940), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; win.contentView = host; win.appearance = NSAppearance(named: .darkAqua); host.layoutSubtreeIfNeeded()
        func draw(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(1500))
            guard let out = env["SNAPSHOTS"] else { return }
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("real \(name).png"))
        }
        while model.shelf.lastRead.isEmpty && Date().timeIntervalSince(started) < 20 { try await Task.sleep(for: .milliseconds(5)) }
        print("SHELF shown after \(String(format: "%.2f", Date().timeIntervalSince(started))) s: \(model.shelf.lastRead.count) last read, \(model.shelf.titles.count) titles, \(model.shelf.toDo) covers to make")
        try await draw("start")
        for _ in 0..<5 { model.shelf.select(.down) }
        try await draw("further down")
        if let t = model.shelf.titles.first(where: { $0.title == env["INSIDE"] }) {
            model.shelf.open(t); try await draw("inside")
            for _ in 0..<9 { model.shelf.select(.down) }
            try await draw("inside further down")
            model.shelf.closeTitle(); try await draw("back")
        }
    }

    @Test func shelfPicture() async throws {
        guard let out = ProcessInfo.processInfo.environment["SNAPSHOTS"] else { return }
        defer { clear() }
        func picture(_ name: String, _ width: CGFloat) async throws {
            let host = NSHostingView(rootView: ReaderView(model: model)), win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false; win.contentView = host; win.appearance = NSAppearance(named: .darkAqua); host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(900))
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".png"))
            model.pageView = view
        }
        clear(); model.showShelf(); try await picture("shelf empty", 900)
        try await open("A 10.cbz"); key(end); try await open(); key(right); key(right)
        try await shelve([("The Lamp Keeper and the Very Long Night of the Storm - Part 12 (2019) (Digital) (Scanner).cbz", 4), ("Series/Night Ferry 01 (of 5).cbz", 5), ("Series/Night Ferry 02 (of 5).cbz", 7)])
        key("b"); key(right); try await wait("row") { !model.shelf.lastRead.isEmpty }
        try await picture("shelf wide", 1100); try await picture("shelf narrow", 520)
        // The row changes while it is on screen: the comic that was first moves along, with its cover.
        let host = NSHostingView(rootView: ReaderView(model: model)), win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; win.contentView = host; win.appearance = NSAppearance(named: .darkAqua); host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        model.openFromShelf(try #require(comics.last)); try await wait("opened") { !model.shelf.isVisible }
        model.next(); model.showShelf(); try await wait("two") { model.shelf.lastRead.count == 2 }
        try await Task.sleep(for: .milliseconds(700))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("shelf moved.png"))
        model.pageView = view
    }
}
