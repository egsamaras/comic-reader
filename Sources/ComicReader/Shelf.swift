import SwiftUI
import ComicCore

/// What stands on the bookshelf. Folders are read again each time it is shown; nothing in them is ever changed.
@MainActor @Observable
final class Shelf {
    var isVisible = false
    private(set) var folders: AllowedFolders
    /// Folders that could not be read last time.
    private(set) var missing: [AllowedFolders.Item] = []
    private(set) var sections: [ShelfSection] = []
    /// Comics started and not finished, the one read last first.
    private(set) var underWay: [ShelfComic] = []
    /// True until the folders have been read for the first time.
    private(set) var isLooking = false
    /// Comics whose cover is still to be made.
    private(set) var toDo = 0
    private(set) var entries: [String: ShelfEntry] = [:]
    private(set) var records: [String: ComicRecord] = [:]

    var selected: ShelfGrid.Place?
    /// How many comics stand side by side, as the window is now.
    var columns = 1

    @ObservationIgnored private let progress: ProgressStore
    @ObservationIgnored private let coverFolder: URL
    @ObservationIgnored private var store: ShelfStore?
    @ObservationIgnored private var scopes: [FileScope] = []
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private let covers = NSCache<NSString, CGImage>()
    static let mostUnderWay = 12

    init(progress: ProgressStore) {
        self.progress = progress
        coverFolder = progress.folder.deletingLastPathComponent().appendingPathComponent("covers", isDirectory: true)
        folders = AllowedFolders.load(.standard, Prefs.shelfFolders)
        covers.totalCostLimit = 96 << 20
    }

    // MARK: Folders

    func add(_ urls: [URL]) {
        for u in urls { folders.add(u) }
        foldersChanged()
    }
    func remove(_ folder: AllowedFolders.Item) { folders.remove(folder); foldersChanged() }
    private func foldersChanged() {
        folders.save(.standard, Prefs.shelfFolders)
        selected = nil
        refresh()
    }

    // MARK: Reading the folders

    private struct Found: Sendable {
        var scopes: [FileScope] = [], missing: [AllowedFolders.Item] = [], sections: [ShelfSection] = []
        var entries: [String: ShelfEntry] = [:], records: [String: ComicRecord] = [:], unknown: [ShelfComic] = []
    }

    func refresh() {
        let before = refreshing
        before?.cancel()
        let items = folders.items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, progress = progress, coverFolder = coverFolder, known = store
        isLooking = sections.isEmpty && !items.isEmpty
        refreshing = Task { [weak self] in
            await before?.value   // one at a time, as both would write the same covers
            if Task.isCancelled { return }
            let store = await Task.detached(priority: .userInitiated) { known ?? ShelfStore(folder: coverFolder) }.value
            let found = await Task.detached(priority: .userInitiated) { Self.find(items, store, progress) }.value
            guard let self, !Task.isCancelled else { return }
            self.store = store
            let was = selected.flatMap(comic)   // before anything moves
            scopes = found.scopes; missing = found.missing; entries = found.entries; records = found.records
            if sections != found.sections { sections = found.sections }
            isLooking = false; toDo = found.unknown.count
            arrange(keeping: was)
            await makeCovers(found.unknown, store)
            if Task.isCancelled { return }
            toDo = 0
            let all = found.sections.flatMap(\.comics), forget = found.missing.isEmpty   // a disk that is not connected is not a reason to forget its comics
            await Task.detached(priority: .utility) { if forget { store.forget(allBut: all) }; store.save() }.value
        }
    }

    nonisolated private static func find(_ items: [AllowedFolders.Item], _ store: ShelfStore, _ progress: ProgressStore) -> Found {
        var f = Found(), seen: Set<String> = []
        for item in items {
            guard let scope = AllowedFolders.locate(item), !scope.url.pathComponents.contains(".Trash"), let sections = try? ShelfScan.sections(in: scope.url) else { f.missing.append(item); continue }
            f.scopes.append(scope)
            f.sections += sections.filter { seen.insert($0.id).inserted }   // one chosen folder can be inside another
        }
        for c in f.sections.flatMap(\.comics) {
            guard let e = store.entry(c) else { if !c.isInCloud { f.unknown.append(c) }; continue }
            f.entries[c.id] = e
            if let key = e.key { f.records[key] = progress.load(key) }
        }
        return f
    }

    /// Looks at comics not seen before, a few at a time, and shows each as soon as it is known.
    private func makeCovers(_ comics: [ShelfComic], _ store: ShelfStore) async {
        let progress = progress
        await withTaskGroup(of: (String, ShelfEntry, ComicRecord?).self) { group in
            var waiting = comics.makeIterator(), done = 0
            func next() {
                guard !Task.isCancelled, let c = waiting.next() else { return }
                group.addTask(priority: .utility) { let e = store.look(at: c); return (c.id, e, e.key.flatMap(progress.load)) }
            }
            for _ in 0..<3 { next() }
            for await (id, entry, record) in group {
                next()
                done += 1
                if Task.isCancelled { continue }
                entries[id] = entry; toDo = max(0, toDo - 1)
                if let key = entry.key, let record { records[key] = record; arrange(keeping: selected.flatMap(comic)) }
                if done % 25 == 0 { Task.detached(priority: .utility) { store.save() } }
            }
        }
    }

    /// Works out the "Continue Reading" row, keeping whatever is selected.
    private func arrange(keeping was: ShelfComic?) {
        let wasUnderWay = selected?.section == 0
        var seen: Set<String> = []
        underWay = Array(sections.flatMap(\.comics).compactMap { c in record(c).flatMap { $0.isUnderWay ? (c, $0.lastRead) : nil } }
            .sorted { $0.1 > $1.1 }.filter { seen.insert(entries[$0.0.id]?.key ?? $0.0.id).inserted }.map(\.0).prefix(Self.mostUnderWay))
        if selected != nil { selected = was.flatMap { place(of: $0, underWay: wasUnderWay) } }
    }

    // MARK: What the screen shows

    func record(_ c: ShelfComic) -> ComicRecord? { entries[c.id]?.key.flatMap { records[$0] } }
    /// The first row is always "Continue Reading", even when empty.
    private var rows: [[ShelfComic]] { [underWay] + sections.map(\.comics) }
    func comic(_ p: ShelfGrid.Place) -> ShelfComic? { let r = rows; return r.indices.contains(p.section) && r[p.section].indices.contains(p.item) ? r[p.section][p.item] : nil }
    private func place(of c: ShelfComic, underWay first: Bool) -> ShelfGrid.Place? {
        let r = rows
        for s in r.indices where first || s > 0 { if let i = r[s].firstIndex(where: { $0.id == c.id }) { return .init(s, i) } }
        return first ? nil : place(of: c, underWay: true)
    }
    func select(_ move: ShelfGrid.Move) {
        let grid = ShelfGrid(rows.enumerated().map { ($1.count, $0 == 0 ? max(1, $1.count) : columns) })
        selected = selected.map { grid.move($0, move) } ?? grid.first
    }

    func cachedCover(_ key: String) -> CGImage? { covers.object(forKey: key as NSString) }
    func cover(_ key: String) async -> CGImage? {
        if let hit = cachedCover(key) { return hit }
        guard let file = store?.cover(key) else { return nil }
        let page = await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: file)).flatMap { ImageDecoder.decode($0, scale: { _ in 1 }) } }.value
        if let page { covers.setObject(page.image, forKey: key as NSString, cost: page.byteCount) }
        return page?.image
    }

    /// Permission for a comic on the shelf (App Store version only).
    func scope(for c: ShelfComic) -> FileScope? { scopes.first { c.url.path.hasPrefix($0.url.path + "/") } }
}

extension ReaderModel {
    func toggleShelf() { if shelf.isVisible { closeShelf() } else { showShelf() } }

    func showShelf() {
        pause()
        if edit != nil { toggleEdit() }
        offer = nil; goToText = nil; helpVisible = false
        shelf.isVisible = true
        shelf.refresh()
        pageView?.place(); pageView?.takeKeys()
    }

    /// Back to the comic that is open. Without one there is nothing to go back to.
    func closeShelf() {
        guard comic != nil else { return }
        shelf.isVisible = false
        pageView?.place(); pageView?.takeKeys()
        wakeControls()
    }

    func openFromShelf(_ c: ShelfComic, fromStart: Bool = false) {
        if c.url == comic?.url, !fromStart, shelf.record(c)?.isFinished != true { return closeShelf() }
        open(c.url, landing: fromStart ? .firstPage : .fromShelf, scope: shelf.scope(for: c))
    }

    func chooseShelfFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
        p.message = "Choose folders with comics. Only .cbz, .cbr and .cb7 files are shown, and nothing in them is changed."
        p.prompt = "Add to Bookshelf"
        if p.runModal() == .OK { addToShelf(p.urls) }
    }
    func addToShelf(_ urls: [URL]) {
        // The next comic in these folders can then be offered without asking again.
        var allowed = AllowedFolders.load(.standard, Prefs.folders)
        if FileScope.isSandboxed { for u in urls { allowed.add(u) }; allowed.save(.standard, Prefs.folders) }
        shelf.add(urls)
    }

    /// Files open; folders join the shelf.
    func droppedOnShelf(_ urls: [URL]) -> Bool {
        let folders = urls.filter(\.hasDirectoryPath)
        if !folders.isEmpty { addToShelf(folders); return true }
        guard let file = urls.first(where: { Neighbours.isComic($0) || ["zip", "pdf"].contains($0.pathExtension.lowercased()) }) else { return false }
        open(file)
        return true
    }
}
