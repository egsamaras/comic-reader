import SwiftUI
import ComicCore

/// What stands on the bookshelf. Folders are read again each time it is shown; nothing in them is ever changed.
@MainActor @Observable
final class Shelf {
    var isVisible = false
    private(set) var folders: AllowedFolders
    /// Folders that could not be read last time.
    private(set) var missing: [AllowedFolders.Item] = []
    private(set) var titles: [ShelfTitle] = []
    /// The title whose comics are shown instead of the whole shelf.
    private var openTitle: ShelfTitle.ID?
    /// What has been typed to find a comic. Nothing else is shown while it is not empty.
    private(set) var search = ""
    private(set) var results: (titles: [ShelfTitle], comics: [ShelfComic]) = ([], [])
    /// The comics that follow on those finished last.
    private(set) var upNext: [ShelfComic] = []
    /// The comics started last, the latest first, wherever they are.
    private(set) var lastRead: [ShelfComic] = []
    /// True until the folders have been read for the first time.
    private(set) var isLooking = false
    /// Comics whose cover is still to be made.
    private(set) var toDo = 0
    private(set) var entries: [String: ShelfEntry] = [:]
    private(set) var records: [String: ComicRecord] = [:]

    private(set) var selected: ShelfGrid.Place?
    /// How many comics stand side by side, as the window is now.
    var columns = 1

    @ObservationIgnored private let progress: ProgressStore
    @ObservationIgnored private let coverFolder: URL
    @ObservationIgnored private var store: ShelfStore?
    @ObservationIgnored private var scopes: [FileScope] = []
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private let covers = NSCache<NSString, CGImage>()
    /// Comics read before that are not in any of the folders, and permission for them.
    @ObservationIgnored private var others: [(comic: ShelfComic, scope: FileScope)] = []
    /// Where to look for those.
    @ObservationIgnored var recents: () -> [RecentList.Item] = { [] }
    /// At the start the first comic is chosen, so that Return goes on reading.
    @ObservationIgnored private var choosesFirst = false
    @ObservationIgnored private var finder = ShelfSearch()
    /// What was chosen before the search.
    @ObservationIgnored private var chosenBefore: (item: Item, section: Int)?
    static let mostLastRead = 10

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
        var scopes: [FileScope] = [], missing: [AllowedFolders.Item] = [], titles: [ShelfTitle] = [], others: [(comic: ShelfComic, scope: FileScope)] = []
        var entries: [String: ShelfEntry] = [:], records: [String: ComicRecord] = [:], unknown: [ShelfComic] = [], finder = ShelfSearch()
    }

    func refresh() {
        let before = refreshing
        before?.cancel()
        let items = folders.items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, recents = recents(), progress = progress, coverFolder = coverFolder, known = store
        isLooking = titles.isEmpty && !items.isEmpty
        refreshing = Task { [weak self] in
            await before?.value   // one at a time, as both would write the same covers
            if Task.isCancelled { return }
            let store = await Task.detached(priority: .userInitiated) { known ?? ShelfStore(folder: coverFolder) }.value
            let found = await Task.detached(priority: .userInitiated) { Self.find(items, recents, store, progress) }.value
            guard let self, !Task.isCancelled else { return }
            self.store = store
            let was = chosen   // before anything moves
            scopes = found.scopes; others = found.others; missing = found.missing; entries = found.entries; records = found.records
            if titles != found.titles { titles = found.titles; finder = found.finder; results = finder.find(search) }
            isLooking = false; toDo = found.unknown.count
            arrange(keeping: was)
            await makeCovers(found.unknown, store)
            if Task.isCancelled { return }
            toDo = 0
            let all = found.titles.flatMap(\.comics) + found.others.map(\.comic), forget = found.missing.isEmpty   // a disk that is not connected is not a reason to forget its comics
            await Task.detached(priority: .utility) { if forget { store.forget(allBut: all) }; store.save() }.value
        }
    }

    nonisolated private static func find(_ items: [AllowedFolders.Item], _ recents: [RecentList.Item], _ store: ShelfStore, _ progress: ProgressStore) -> Found {
        var f = Found(), seen: Set<String> = [], folders: [ShelfSection] = []
        for item in items {
            guard let scope = AllowedFolders.locate(item), !scope.url.pathComponents.contains(".Trash"), let sections = try? ShelfScan.sections(in: scope.url) else { f.missing.append(item); continue }
            f.scopes.append(scope)
            folders += sections.filter { seen.insert($0.id).inserted }   // one chosen folder can be inside another
        }
        f.titles = ShelfTitle.sort(folders); f.finder = ShelfSearch(f.titles)
        let shelved = folders.flatMap(\.comics), known = Set(shelved.map(\.id))
        f.others = recents.compactMap { r in
            guard !known.contains(r.path), let scope = RecentList.locate(r), !known.contains(scope.url.path) else { return nil }
            return ShelfScan.comic(at: scope.url).map { ($0, scope) }
        }
        for c in shelved + f.others.map(\.comic) {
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
                if let key = entry.key, let record { records[key] = record; arrange(keeping: chosen) }
                if done % 25 == 0 { Task.detached(priority: .utility) { store.save() } }
            }
        }
    }

    /// Works out the "Up Next" and "Last Read" rows, keeping whatever is selected.
    private func arrange(keeping was: (item: Item, section: Int)?) {
        if inside == nil { openTitle = nil }
        var seen: Set<String> = []
        lastRead = Array((titles.flatMap(\.comics) + others.map(\.comic)).compactMap { c in record(c).flatMap { $0.isStarted ? (c, $0.lastRead) : nil } }
            .sorted { $0.1 > $1.1 }.filter { seen.insert(entries[$0.0.id]?.key ?? $0.0.id).inserted }.map(\.0).prefix(Self.mostLastRead))
        let next = UpNext.find(in: titles, record: record).filter { n in !lastRead.contains { $0.id == n.comic.id } }
        upNext = next.prefix(Self.mostLastRead).map(\.comic)
        if let was { selected = place(of: was.item.id, near: was.section) }
        else if !search.isEmpty { selected = ShelfGrid(rows.map { ($0.count, columns) }).first }   // typed before the folders had been read
        else if choosesFirst, selected == nil, let last = lastRead.first.flatMap(record) {
            // The comic that was open last, or the one after it if that is finished.
            selected = .init(next.first.map { $0.since >= last.lastRead } == true ? 0 : 1, 0); choosesFirst = false
        }
    }

    // MARK: What the screen shows

    /// What stands in one place: a comic, or all those of one title.
    enum Item: Identifiable {
        case comic(ShelfComic), title(ShelfTitle)
        var id: String { switch self { case .comic(let c): c.id; case .title(let t): "title " + t.id } }
        init(_ t: ShelfTitle) { let all = t.comics; self = all.count == 1 ? .comic(all[0]) : .title(t) }
    }

    func record(_ c: ShelfComic) -> ComicRecord? { entries[c.id]?.key.flatMap { records[$0] } }
    /// The title that is open, if one is.
    var inside: ShelfTitle? { openTitle.flatMap { id in titles.first { $0.id == id && $0.comics.count > 1 } } }
    /// On the whole shelf the first rows are always "Up Next" and "Last Read", even when empty.
    private var rows: [[Item]] {
        if !search.isEmpty { return [results.titles.map(Item.init), results.comics.map(Item.comic)] }
        return inside.map { $0.sections.map { $0.comics.map(Item.comic) } } ?? [upNext.map(Item.comic), lastRead.map(Item.comic), titles.map(Item.init)]
    }
    func item(_ p: ShelfGrid.Place) -> Item? { let r = rows; return r.indices.contains(p.section) && r[p.section].indices.contains(p.item) ? r[p.section][p.item] : nil }
    private var chosen: (item: Item, section: Int)? { selected.flatMap { p in item(p).map { ($0, p.section) } } }
    /// A comic can be in two rows. The one nearest to where it was counts.
    private func place(of id: String, near section: Int) -> ShelfGrid.Place? {
        rows.enumerated().compactMap { s, r in r.firstIndex { $0.id == id }.map { ShelfGrid.Place(s, $0) } }.min { abs($0.section - section) < abs($1.section - section) }
    }
    func select(_ move: ShelfGrid.Move) {
        choosesFirst = false
        let grid = ShelfGrid(rows.map { ($0.count, columns) })
        selected = selected.map { grid.move($0, move) } ?? grid.first
    }
    func selectFirst() { selected = nil; choosesFirst = true }

    /// Shows the comics of one title, and chooses the one to read next.
    func open(_ t: ShelfTitle) {
        endSearch()
        openTitle = t.id
        let all = t.comics, next = all.first { record($0)?.isUnderWay == true } ?? all.first { record($0)?.isFinished != true } ?? all.first
        selected = next.flatMap { place(of: $0.id, near: 0) }
    }
    /// Back to the whole shelf. False when it is already shown.
    @discardableResult func closeTitle() -> Bool {
        guard let t = inside else { return false }
        openTitle = nil
        selected = place(of: Item(t).id, near: 2)
        return true
    }

    // MARK: Searching

    /// Looks for what is typed in the names of all comics, and chooses the first that fits.
    func find(_ typed: String) {
        let typed = String(typed.drop { $0.isWhitespace }.prefix(60))
        guard typed != search else { return }
        if typed.isEmpty { endSearch(); return }
        if search.isEmpty { chosenBefore = chosen }
        choosesFirst = false
        search = typed
        results = finder.find(typed)
        selected = ShelfGrid(rows.map { ($0.count, columns) }).first
    }
    /// Back to what was shown before. False when nothing was typed.
    @discardableResult func endSearch() -> Bool {
        guard !search.isEmpty else { return false }
        search = ""; results = ([], [])
        selected = chosenBefore.flatMap { place(of: $0.item.id, near: $0.section) }
        chosenBefore = nil
        return true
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
    func scope(for c: ShelfComic) -> FileScope? { scopes.first { c.url.path.hasPrefix($0.url.path + "/") } ?? others.first { $0.comic.id == c.id }?.scope }
}

extension ReaderModel {
    func toggleShelf() { if shelf.isVisible { closeShelf() } else { showShelf() } }

    func showShelf() {
        pause()
        if edit != nil { toggleEdit() }
        offer = nil; goToText = nil; helpVisible = false
        shelf.endSearch()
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
