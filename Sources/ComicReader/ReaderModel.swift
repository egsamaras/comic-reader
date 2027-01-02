import SwiftUI
import ComicCore
import UniformTypeIdentifiers

/// State of the one reader window. The page view draws it; menus, keys and buttons change it.
@MainActor @Observable
final class ReaderModel {
    static let shared = ReaderModel()

    struct Offer: Equatable {
        enum Status: Equatable { case searching, found(URL), none, blocked(String) }
        var step: Int
        var status: Status
    }

    private(set) var comic: Comic?
    private(set) var page = 0
    private(set) var fitMode = FitMode.page
    private(set) var isOpening = false
    private(set) var recents: RecentList
    /// The screen of covers; the logic is in Shelf.swift.
    let shelf: Shelf
    var message: String?
    var stripVisible = false
    var helpVisible = false
    /// Digits typed so far in "Go to page", or nil when it is closed.
    var goToText: String?
    var offer: Offer?
    var controlsVisible = true
    /// True while the pointer rests on the controls, so they do not fade from under it.
    var pointerOnControls = false

    /// Two pages side by side. The pairs are nil until the pages have been measured; single pages show meanwhile.
    private(set) var double = false
    private(set) var pairs: PagePairs?
    private var shifted: Set<String> = []
    @ObservationIgnored private var measuring = false
    /// How every page is turned on screen. Stays until it is changed.
    private(set) var rotation = Rotation.none
    /// Read from right to left, like manga: panels, pairs, arrow keys and swipes all follow.
    private(set) var rightToLeft = false

    // Panel mode and editing; the logic is in ReaderModel+Panels.swift.
    var panelMode = false
    var step = PanelStep.whole
    /// The current page's panels, or the halves of one without any; empty for a whole-page step, nil while detection is still working.
    var steps: [CGRect]?
    /// The steps are halves of the page, not panels.
    var closeUp = false
    /// Zoomed out to the whole page without losing the current panel.
    var peeking = false
    /// Set while panels are being edited.
    var edit: PanelEdit?
    var editSource = EditSource.looking

    // Cinema mode; the logic is in ReaderModel+Play.swift.
    var isPlaying = false
    @ObservationIgnored var playback = Playback()

    var pageCount: Int { comic?.pages.count ?? 0 }
    /// What is on screen: the current page, and in double-page mode the one beside it. Panels are always edited one page at a time.
    var sheet: Sheet { double && edit == nil ? pairs?.sheet(with: page) ?? Sheet(page) : single(page) }
    private func single(_ n: Int) -> Sheet { Sheet(n, size: pairs?.sizes[n], rotation: rotation) }
    /// "Page 4", or "Pages 4–5" for a pair. In panel mode it is the page being read.
    var pageText: String {
        let p = panelMode ? [page] : sheet.pages
        return p.count == 2 ? "Pages \(p[0] + 1)–\(p[1] + 1)" : "Page \(page + 1)"
    }
    /// The sheets to get ready next: about two pages each way, the way being read first.
    func nearby(forward: Bool) -> [Sheet] {
        guard double, edit == nil, let pairs else { return (forward ? [1, 2, -1, -2] : [-1, -2, 1, 2]).map { page + $0 }.filter((0..<pageCount).contains).map(single) }
        let k = pairs.index(of: page)
        return (forward ? [1, 2, -1] : [-1, -2, 1]).map { k + $0 }.filter(pairs.sheets.indices.contains).map { pairs.sheets[$0] }
    }

    @ObservationIgnored weak var pageView: PageView?
    @ObservationIgnored private(set) var loader: PageLoader?
    @ObservationIgnored private(set) var thumbnails: ThumbnailLoader?
    @ObservationIgnored let store: ProgressStore
    @ObservationIgnored private(set) var finder: PanelFinder?
    @ObservationIgnored let panelStores: PanelStores
    @ObservationIgnored private let detect: PanelFinder.Detect
    @ObservationIgnored var arrival = Arrival.first
    @ObservationIgnored private(set) var goingForward = true
    /// The saved correction when editing of this page began, and the panels last saved.
    @ObservationIgnored var editStart: [CGRect]?
    @ObservationIgnored var savedPanels: [CGRect] = []
    @ObservationIgnored var toldAboutDetector = false
    @ObservationIgnored var zoom: CGFloat = 1
    @ObservationIgnored private var opening = 0
    /// Permission to read the open comic, and to look in folders (App Store version only).
    @ObservationIgnored private var scope: FileScope?
    @ObservationIgnored private var folderScopes: [FileScope] = []
    @ObservationIgnored private var fade: Task<Void, Never>?

    init(store: ProgressStore = ProgressStore(), panelStores: PanelStores? = nil, detect: @escaping PanelFinder.Detect = { try PanelDetector.shared.detect($0) }) {
        self.store = store
        shelf = Shelf(progress: store)
        self.detect = detect
        self.panelStores = panelStores ?? PanelStores { e in
            Task { @MainActor in ReaderModel.shared.message = "Your panel corrections could not be saved.\n\(e.localizedDescription)" }
        }
        recents = RecentList.load(.standard, Prefs.recents)
        shelf.recents = { [weak self] in self?.recents.items ?? [] }
    }

    // MARK: Opening

    /// From the shelf a finished comic starts again.
    enum Landing { case resume, fromShelf, firstPage, continueForwards, lastPage }

    func open(_ scope: FileScope) { open(scope.url, scope: scope) }
    func open(_ url: URL, landing: Landing = .resume, scope: FileScope? = nil) {
        pause()
        saveNow()
        opening += 1
        let ticket = opening, store = store, panelStores = panelStores, detect = detect
        offer = nil; message = nil; goToText = nil
        isOpening = true
        Task.detached(priority: .userInitiated) {
            let result = Result { try Comic(url: url) }
            let record = (try? result.get()).flatMap { store.load($0.key) }
            let sizes = (try? result.get()).flatMap { c in record?.double == true ? panelStores.sizes.load(c.key)?.sizes(for: c) : nil }
            let tools = (try? result.get()).map { c in
                let loader = PageLoader(comic: c) { n in Task { @MainActor in self.pageReady(n, of: c) } }
                return (loader, PanelFinder(comic: c, loader: loader, stores: panelStores, detect: detect) { n in Task { @MainActor in self.panelsReady(n, of: c) } })
            }
            await MainActor.run {
                guard ticket == self.opening else { return }
                self.isOpening = false
                switch result {
                case .success(let c):
                    self.scope = scope
                    self.show(c, record, landing, sizes, tools!.0, tools!.1)
                case .failure(let e): self.message = "\(url.lastPathComponent)\n\(e.localizedDescription)"
                }
            }
        }
    }

    private func show(_ c: Comic, _ record: ComicRecord?, _ landing: Landing, _ sizes: [CGSize?]?, _ loader: PageLoader, _ finder: PanelFinder) {
        self.loader?.stop(); thumbnails?.stop(); self.finder?.stop()
        comic = c
        fitMode = record?.fitMode ?? Prefs.newFit
        double = record?.double ?? Prefs.newPages.choose(double)
        shifted = Set(record?.shifted ?? [])
        if let record { rotation = record.rotation ?? .none }   // a comic not read before stays turned the way the last one was
        // So does the reading direction for the next comic in a folder, which is most likely the next volume.
        rightToLeft = record.map { $0.rightToLeft ?? false } ?? ([.resume, .fromShelf, .firstPage].contains(landing) ? Prefs.newDirection.choose(rightToLeft) : rightToLeft)
        finder.rightToLeft = rightToLeft
        measuring = false
        pairs = sizes.map { pair($0, of: c) }
        zoom = record?.zoom ?? 1
        let saved = record?.resolvePage(in: c.pages.map(\.name)) ?? 0
        page = switch landing {
        case .resume: saved
        case .firstPage: 0
        case .continueForwards, .fromShelf: record?.isFinished == true ? 0 : saved   // a finished comic starts again
        case .lastPage: c.pages.count - 1
        }
        shelf.isVisible = false
        self.loader = loader; self.finder = finder
        thumbnails = ThumbnailLoader(comic: c)
        edit = nil; steps = nil; closeUp = false; step = .whole
        panelMode = record?.panelMode ?? Prefs.newPanels.choose(panelMode)
        goingForward = landing != .lastPage
        arrive(landing == .lastPage ? .last : page == saved ? record?.panel.map { .at($0) } ?? .first : .first)
        pageView?.comicChanged(at: landing == .lastPage ? .bottom : .top)
        lookForPanels()
        if !Prefs.isTestRun { NSDocumentController.shared.noteNewRecentDocumentURL(c.url) }   // the Dock icon's own menu
        recents.add(c.url)
        recents.save(.standard, Prefs.recents)
        remember()
        wakeControls()
        measureIfNeeded()
    }

    private func pageReady(_ n: Int, of c: Comic) {
        guard c === comic else { return }
        if sheet.pages.contains(n) { pageView?.pageReady() }
        finder?.pump()
    }

    /// The app opens on the comics read last. Without any, and without a bookshelf, it asks for a comic.
    func start() {
        guard !recents.items.isEmpty || !shelf.folders.items.isEmpty else { return }
        shelf.selectFirst()
        showShelf()
    }

    func openRecent(_ item: RecentList.Item) {
        if let found = RecentList.locate(item) { return open(found) }
        recents.remove(item)
        recents.save(.standard, Prefs.recents)
        message = "\(item.name)\nThis comic is no longer there."
    }

    func showOpenPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.allowsMultipleSelection = false
        p.allowedContentTypes = Neighbours.comicExtensions.compactMap { UTType(filenameExtension: $0) } + [.zip, .pdf, .folder]
        p.message = "Choose a comic, a PDF, or a folder of images"
        if p.runModal() == .OK, let url = p.url { open(url) }
    }

    func clearRecents() {
        NSDocumentController.shared.clearRecentDocuments(nil)
        recents = RecentList()
        recents.save(.standard, Prefs.recents)
    }

    // MARK: Turning pages

    func next(animated: Bool = false) { if !stepPanel(1) { turn(1, animated: animated) } }
    func previous(animated: Bool = false, landAtBottom: Bool = false) { if !stepPanel(-1) { turn(-1, animated: animated, landAtBottom: landAtBottom) } }

    /// Turns the page, passing over any panels left on it.
    func turn(_ step: Int, animated: Bool = false, landAtBottom: Bool = false) {
        guard comic != nil else { return }
        if let offer {
            // Same direction again accepts the offered comic; the other way goes back to reading.
            if offer.step == step { acceptOffer() } else { self.offer = nil }
            return
        }
        let target = step > 0 ? sheet.pages.last! + 1 : sheet.pages.first! - 1
        guard (0..<pageCount).contains(target) else { offerNeighbour(step); return }
        // Going back in panel mode starts from the end of the pair; otherwise a pair is known by its first page.
        let first = double && edit == nil && !panelMode ? pairs?.sheet(with: target).pages.first : nil
        go(to: first ?? target, animated: animated, landAtBottom: landAtBottom, arriving: step < 0 ? .last : .first)
    }

    func go(to n: Int, animated: Bool = false, landAtBottom: Bool = false, arriving: Arrival = .first) {
        guard comic != nil else { return }
        let target = min(max(n, 0), pageCount - 1)
        offer = nil
        guard target != page else {
            if panelMode, edit == nil { arrive(arriving); pageView?.refocus(animated: true); remember() }
            return
        }
        let before = sheet
        goingForward = target > page
        page = target
        arrive(arriving)
        if sheet == before {   // the other page of the same pair
            pageView?.refocus(animated: true)
            lookForPanels()
            remember()
            return
        }
        pageView?.pageChanged(forward: goingForward, animated: animated, landAtBottom: landAtBottom)
        lookForPanels()
        remember()
    }

    // MARK: Double pages

    func toggleDouble() {
        guard comic != nil, edit == nil else { return }
        double.toggle()
        sheetsChanged()
        measureIfNeeded()
    }

    /// Moves the pairing by one page, from the cover or wide page before this one up to the next.
    func shiftPairs() {
        guard let comic, double, edit == nil, let pairs, let run = pairs.run(at: page) else { return }
        shifted.formSymmetricDifference([comic.pages[run].id])
        self.pairs = pair(pairs.sizes, of: comic)
        sheetsChanged()
    }

    /// Turns every page a quarter turn: 1 to the right, -1 to the left. Two facing pages turn together, like a book.
    func rotate(_ by: Int) {
        guard let comic, edit == nil else { return }
        rotation = rotation.turned(by)
        pairs = pairs.map { pair($0.sizes, of: comic) }
        sheetsChanged()
    }

    func toggleDirection() {
        guard let comic, edit == nil else { return }
        let reading = step.index.flatMap { steps?[$0] }
        rightToLeft.toggle()
        finder?.rightToLeft = rightToLeft
        pairs = pairs.map { pair($0.sizes, of: comic) }
        if let reading, let i = readingSteps(page).steps?.firstIndex(of: reading) { step = .panel(i) }   // the same panel, whatever its number is now
        sheetsChanged()
    }

    /// The page being read stays; only what is beside it changes.
    private func sheetsChanged() {
        if panelMode { arrive(steps == nil ? arrival : step.index.map { .at($0) } ?? .first) }
        pageView?.sheetsChanged()
        remember()
        wakeControls()
    }

    private func pair(_ sizes: [CGSize?], of c: Comic) -> PagePairs {
        PagePairs(sizes: sizes, shifted: Set(c.pages.indices.filter { shifted.contains(c.pages[$0].id) }), rotation: rotation, rightToLeft: rightToLeft)
    }

    /// Finds out which pages are wide, the first time a comic is read in pairs.
    private func measureIfNeeded() {
        guard let comic, double, pairs == nil, !measuring else { return }
        measuring = true
        let store = panelStores.sizes
        Task.detached(priority: .userInitiated) {
            let sizes = store.load(comic.key)?.sizes(for: comic) ?? {
                let new = comic.pageSizes()
                store.save(PageSizes(comic, new), for: comic.key)
                return new
            }()
            await MainActor.run {
                guard self.comic === comic else { return }
                self.measuring = false
                self.pairs = self.pair(sizes, of: comic)
                if self.double, self.edit == nil { self.sheetsChanged() }
            }
        }
    }

    // MARK: The comic before or after this one

    func offerNeighbour(_ step: Int) {
        guard let comic else { return }
        offer = Offer(step: step, status: .searching)
        let url = comic.url, folder = url.deletingLastPathComponent()
        if FileScope.isSandboxed, !folderScopes.contains(where: { $0.url.path == folder.path }), let s = AllowedFolders.load(.standard, Prefs.folders).scope(for: folder) { folderScopes.append(s) }
        // Off the main thread: the first look in Downloads waits for the macOS permission prompt.
        Task.detached {
            let status: Offer.Status
            do { status = try Neighbours.find(step, from: url).map { .found($0) } ?? .none }
            catch { status = .blocked(folder.lastPathComponent) }
            await MainActor.run {
                if self.offer?.step == step, self.comic === comic { self.offer?.status = status }
            }
        }
    }

    /// Asks for the folder the comic is in, which is the only way a sandboxed app can see what is beside it. Asked once for each folder.
    func allowFolder() {
        guard let offer, let comic else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.directoryURL = comic.url.deletingLastPathComponent()
        p.message = "Allow \(Prefs.appName) to look in this folder for the next comic. It only looks at .cbz, .cbr and .cb7 files."
        p.prompt = "Allow"
        guard p.runModal() == .OK, let folder = p.url else { return }
        var all = AllowedFolders.load(.standard, Prefs.folders)
        all.add(folder)
        all.save(.standard, Prefs.folders)
        offerNeighbour(offer.step)
    }

    func acceptOffer() {
        guard let offer else { return }
        if case .found(let url) = offer.status { open(url, landing: offer.step > 0 ? .continueForwards : .lastPage) }
    }

    // MARK: Fit and zoom

    func setFit(_ mode: FitMode) {
        // Panel mode always fits the panel, so there this only undoes any extra zoom.
        if focus != nil { pageView?.refocus(animated: true); return }
        fitMode = mode; zoom = 1
        pageView?.fitChanged()
        remember()
    }
    func zoomStep(in larger: Bool) { pageView?.zoomFromKeyboard(larger ? Viewport.zoomSteps : 1 / Viewport.zoomSteps) }
    func zoomChanged(to z: CGFloat) { zoom = z; remember() }

    // MARK: Remembering

    func remember() {
        guard let comic else { return }
        store.save(ComicRecord(lastKnownName: comic.url.lastPathComponent, page: page, pageName: comic.pages[page].name, pageCount: pageCount,
                               fitMode: fitMode, zoom: zoom,
                               panelMode: panelMode, panel: panelMode ? step.index : nil,
                               double: double, shifted: shifted.isEmpty ? nil : shifted.sorted(), rotation: rotation == .none ? nil : rotation, rightToLeft: rightToLeft ? true : nil,
                               finished: (panelMode ? page : sheet.pages.last!) == pageCount - 1), for: comic.key)
    }
    func saveNow() { store.flush(); panelStores.flush() }

    // MARK: Overlays

    func askForPage() { if comic != nil { goToText = ""; pageView?.takeKeys() } }
    func submitGoTo() {
        if let n = Int(goToText ?? "") { go(to: n - 1) }
        goToText = nil
    }

    /// Closes the topmost overlay. Returns false when there was nothing to close.
    func dismiss() -> Bool {
        if goToText != nil { goToText = nil } else if helpVisible { helpVisible = false } else if offer != nil { offer = nil }
        else if message != nil { message = nil } else if edit != nil { toggleEdit() } else if stripVisible { stripVisible = false } else { return false }
        return true
    }

    func wakeControls() {
        controlsVisible = true
        fade?.cancel()
        fade = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            if self.pointerOnControls { return }
            self.controlsVisible = false
            self.pageView?.hidePointerIfReading()
        }
    }
}
