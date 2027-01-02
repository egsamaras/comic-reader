import SwiftUI
import ComicCore

/// The bookshelf: one screen of covers over the page. Keys are handled by `PageView`, which keeps them while this is shown.
struct ShelfView: View {
    let model: ReaderModel
    private var shelf: Shelf { model.shelf }
    static let cover = CGSize(width: 132, height: 196), gap: CGFloat = 24, edge: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if shelf.folders.items.isEmpty, shelf.lastRead.isEmpty { empty }
            else {
                // The whole shelf stays underneath, so that it is where it was on the way back.
                let inside = shelf.inside, isWhole = inside == nil && !isSearching
                ZStack {
                    wholeShelf(isInFront: isWhole).opacity(isWhole ? 1 : 0).allowsHitTesting(isWhole).accessibilityHidden(!isWhole)
                    if let inside { comics(of: inside).id(inside.id).opacity(isSearching ? 0 : 1).allowsHitTesting(!isSearching).accessibilityHidden(isSearching) }
                    if isSearching { found }
                }
            }
        }
        .background(Color(white: 0.09))
        .dropDestination(for: URL.self) { urls, _ in _ = model.droppedOnShelf(urls) }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { shelf.columns = Self.columns(in: $0) }
    }

    private var isSearching: Bool { !shelf.search.isEmpty }

    static func columns(in width: CGFloat) -> Int { max(1, Int((width - 2 * edge + gap) / (cover.width + gap))) }

    private var header: some View {
        HStack(spacing: 14) {
            if let t = shelf.inside, !isSearching {
                Button { shelf.closeTitle() } label: { Label("Bookshelf", systemImage: "chevron.left") }.help("All comics (Esc)")
                Text(t.title).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
                Text("\(t.comics.count) comics").foregroundStyle(.secondary).monospacedDigit().fixedSize()
            } else { Text("Bookshelf").font(.title2.bold()) }
            if shelf.toDo > 0 {
                ProgressView().controlSize(.small)
                Text("Making covers, \(shelf.toDo) to go").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 0)
            if !shelf.folders.items.isEmpty {
                searchField
                Menu("Folders") {
                    Button("Add Folder…") { model.chooseShelfFolder() }
                    Divider()
                    ForEach(shelf.folders.items, id: \.path) { f in Button("Take “\(f.name)” Off the Shelf") { shelf.remove(f) }.help(f.path) }
                }.fixedSize()
            }
            if let c = model.comic {
                ViewThatFits(in: .horizontal) {
                    Button("Back to “\(Self.brief(ShelfComic.shortTitle(c.title)))”") { model.closeShelf() }.fixedSize()
                    Button("Back") { model.closeShelf() }.fixedSize()
                }.help("Back to the comic (⌘B)")
            }
        }
        .focusable(false)
        .padding(.horizontal, Self.edge).padding(.vertical, 12)
    }

    /// Shows what is typed. There is nothing to click first: whatever is typed on the shelf goes here.
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            if isSearching {
                HStack(spacing: 1) { Text(shelf.search).lineLimit(1).truncationMode(.head); Rectangle().fill(Color.accentColor).frame(width: 2, height: 15) }
                Spacer(minLength: 0)
                Button { shelf.endSearch() } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Clear (Esc)").accessibilityLabel("Clear the search")
            } else { Text("Type to find a comic").foregroundStyle(.secondary).lineLimit(1); Spacer(minLength: 0) }
        }
        .padding(.horizontal, 9).frame(minWidth: 90, idealWidth: 210, maxWidth: 210, minHeight: 26)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).stroke(isSearching ? Color.accentColor : .white.opacity(0.12)) }
        .accessibilityElement(children: .contain).accessibilityLabel("Find a comic").accessibilityValue(shelf.search)
    }

    /// A long title without its middle, as the end often has the issue number.
    static func brief(_ t: String) -> String { t.count > 36 ? t.prefix(20).trimmingCharacters(in: .whitespaces) + "…" + t.suffix(14).trimmingCharacters(in: .whitespaces) : t }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical").font(.system(size: 46)).foregroundStyle(.secondary)
            Text("Which folders are your comics in?").font(.title3)
            Text("Folders inside them are included. Only .cbz, .cbr and .cb7 files are shown, and nothing is moved or changed.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 400)
            HStack {
                // The sandbox lets the App Store version have only a folder that is chosen in the panel.
                if !FileScope.isSandboxed, let folder = model.recents.items.first.map({ URL(fileURLWithPath: $0.path).deletingLastPathComponent() }) { Button("Use “\(folder.lastPathComponent)”") { model.addToShelf([folder]) } }
                Button("Choose Folder…") { model.chooseShelfFolder() }.buttonStyle(.borderedProminent)
            }.focusable(false)
        }
        .padding(30).frame(maxWidth: .infinity, maxHeight: shelf.lastRead.isEmpty ? .infinity : nil)
    }

    private var found: some View {
        scrolling(isInFront: true) {
            let r = shelf.results
            if !r.titles.isEmpty { section(0, "Titles", r.titles.count, r.titles.map(Shelf.Item.init), isInFront: true) }
            if !r.comics.isEmpty { section(1, "Comics", r.comics.count, r.comics.map(Shelf.Item.comic), isInFront: true) }
            if r.titles.isEmpty, r.comics.isEmpty { Text("No comic is called “\(shelf.search)”.").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(40) }
        }
    }

    private func wholeShelf(isInFront: Bool) -> some View {
        scrolling(isInFront: isInFront) {
            ForEach(shelf.missing, id: \.path) { f in
                Label("“\(f.name)” cannot be read. It may be on a disk that is not connected, or macOS may not be letting \(Prefs.appName) look in it.", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).padding(.horizontal, Self.edge)
            }
            if !shelf.upNext.isEmpty { section(0, "Up Next", nil, shelf.upNext.map(Shelf.Item.comic), isInFront: isInFront) }
            if !shelf.lastRead.isEmpty { section(1, "Last Read", nil, shelf.lastRead.map(Shelf.Item.comic), isInFront: isInFront) }
            if !shelf.titles.isEmpty { section(2, "All Comics", shelf.titles.reduce(0) { $0 + $1.comics.count }, shelf.titles.map(Shelf.Item.init), isInFront: isInFront) }
            if shelf.folders.items.isEmpty { empty }
            else if shelf.isLooking { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(40) }
            else if shelf.titles.isEmpty, shelf.missing.isEmpty { Text("There are no .cbz, .cbr or .cb7 files in \(shelf.folders.items.count == 1 ? "this folder" : "these folders").").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(40) }
        }
    }

    private func comics(of t: ShelfTitle) -> some View {
        scrolling(isInFront: !isSearching) {
            ForEach(Array(t.sections.enumerated()), id: \.element.id) { n, s in section(n, t.sections.count > 1 ? s.title : nil, s.comics.count, s.comics.map(Shelf.Item.comic), isInFront: !isSearching) }
        }
    }

    private func scrolling(isInFront: Bool, @ViewBuilder _ content: () -> some View) -> some View {
        let content = content()
        return ScrollViewReader { scroll in
            ScrollView { LazyVStack(alignment: .leading, spacing: 30) { content }.padding(.vertical, 22) }
                .onChange(of: shelf.selected) { _, p in if isInFront, let p, let i = shelf.item(p) { withAnimation(.easeOut(duration: 0.15)) { scroll.scrollTo(Self.id(p.section, i), anchor: nil) } } }
                .onAppear { if isInFront, let p = shelf.selected, let i = shelf.item(p) { scroll.scrollTo(Self.id(p.section, i), anchor: .center) } }
        }
    }

    private func section(_ n: Int, _ name: String?, _ count: Int?, _ items: [Shelf.Item], isInFront: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let name { title(name, count).padding(.bottom, 4) }   // a pile looks out a little above its place
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cover.width), spacing: Self.gap, alignment: .top), count: shelf.columns), alignment: .leading, spacing: 22) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in ShelfCell(model: model, item: item, isSelected: isInFront && shelf.selected == .init(n, i)).id(Self.id(n, item)) }
            }.padding(.horizontal, Self.edge)
        }
    }

    private func title(_ t: String, _ count: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(t).font(.headline).lineLimit(1).truncationMode(.middle)
            if let count { Text("\(count)").font(.callout).foregroundStyle(.secondary).monospacedDigit() }
        }.padding(.horizontal, Self.edge).accessibilityAddTraits(.isHeader)
    }

    /// By comic, not by place: a comic that moves along must not leave its cover behind. One can be on the shelf twice, so the section counts too.
    private static func id(_ section: Int, _ i: Shelf.Item) -> String { "\(section) \(i.id)" }
}

private struct ShelfCell: View {
    let model: ReaderModel, item: Shelf.Item, isSelected: Bool
    @State private var image: CGImage?
    @State private var hovered = false

    /// The comic whose cover is shown: of several, the first that has one.
    private var comic: ShelfComic {
        switch item { case .comic(let c): c; case .title(let t): t.comics.first { model.shelf.entries[$0.id]?.hasCover == true } ?? t.comics[0] }
    }
    private var several: ShelfTitle? { if case .title(let t) = item { t } else { nil } }
    private var entry: ShelfEntry? { model.shelf.entries[comic.id] }
    /// How far it is read; of several, nobody can say.
    private var record: ComicRecord? { several == nil ? model.shelf.record(comic) : nil }
    private var isRead: Bool { several.map { $0.comics.allSatisfy { model.shelf.record($0)?.isFinished == true } } ?? (record?.isFinished == true) }
    private var name: String { several?.title ?? comic.title }
    private var state: String {
        if let all = several?.comics {
            let read = all.count { model.shelf.record($0)?.isFinished == true }
            return "\(all.count) comics" + (read == 0 ? "" : read == all.count ? ", all read" : ", \(read) read")
        }
        guard let r = record else { return comic.isInCloud ? "In iCloud" : entry.map { $0.key == nil ? "Cannot be read" : $0.pages == 1 ? "1 page" : "\($0.pages) pages" } ?? " " }
        return r.isFinished ? "Finished" : r.isUnderWay ? "Page \(r.page + 1) of \(r.pageCount)" : "\(r.pageCount) pages"
    }
    private func open() { if let several { model.shelf.open(several) } else { model.openFromShelf(comic) } }

    var body: some View {
        Button(action: open) {
            VStack(spacing: 7) {
                cover.frame(width: ShelfView.cover.width, height: ShelfView.cover.height, alignment: .bottom)
                VStack(spacing: 2) {
                    Text(name).font(.callout).lineLimit(2).truncationMode(.middle).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                    Text(state).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }.frame(height: 52, alignment: .top)
            }
            .frame(width: ShelfView.cover.width)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .onHover { hovered = $0 }
        .help(several?.title ?? comic.fullName)
        .contextMenu {
            Button("Open", action: open)
            if several == nil {
                Button("Open from the Beginning") { model.openFromShelf(comic, fromStart: true) }
                Divider()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([comic.url]) }
            }
        }
        .accessibilityLabel("\(name), \(state)")
        .task(id: entry?.hasCover == true ? entry?.key : nil) { if let e = entry, e.hasCover, let key = e.key { image = await model.shelf.cover(key) } }
    }

    private var cover: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        return Group {
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
            else {
                shape.fill(Color(white: 0.17)).overlay {
                    Image(systemName: comic.isInCloud ? "icloud.and.arrow.down" : entry != nil && entry?.key == nil ? "questionmark.folder" : "book.closed").font(.largeTitle).foregroundStyle(.tertiary)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let r = record, r.isUnderWay {
                GeometryReader { g in
                    ZStack(alignment: r.rightToLeft == true ? .trailing : .leading) { Color.black.opacity(0.65); Color.accentColor.frame(width: g.size.width * r.progress) }
                }.frame(height: 5)
            }
        }
        .clipShape(shape)
        .overlay(alignment: .bottomTrailing) { if isRead { Image(systemName: "checkmark.circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor).shadow(radius: 3).padding(6) } }
        .overlay { shape.inset(by: -3).stroke(isSelected ? Color.accentColor : .white.opacity(hovered ? 0.5 : 0), lineWidth: isSelected ? 3 : 1.5) }
        .background {
            // Two more behind it, looking out at the top right.
            if several != nil {
                ForEach([2, 1], id: \.self) { n in
                    shape.fill(Color(white: n == 2 ? 0.3 : 0.45)).overlay { shape.stroke(.black.opacity(0.6), lineWidth: 1) }.offset(x: CGFloat(n) * 5, y: CGFloat(n) * -5)
                }
            }
        }
        .shadow(color: .black.opacity(0.5), radius: 5, y: 3)
    }
}
