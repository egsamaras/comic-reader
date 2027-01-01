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
            if shelf.folders.items.isEmpty { empty } else { comics }
        }
        .background(Color(white: 0.09))
        .dropDestination(for: URL.self) { urls, _ in _ = model.droppedOnShelf(urls) }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { shelf.columns = Self.columns(in: $0) }
    }

    static func columns(in width: CGFloat) -> Int { max(1, Int((width - 2 * edge + gap) / (cover.width + gap))) }

    private var header: some View {
        HStack(spacing: 14) {
            Text("Bookshelf").font(.title2.bold())
            if shelf.toDo > 0 {
                ProgressView().controlSize(.small)
                Text("Making covers, \(shelf.toDo) to go").font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if !shelf.folders.items.isEmpty {
                Menu("Folders") {
                    Button("Add Folder…") { model.chooseShelfFolder() }
                    Divider()
                    ForEach(shelf.folders.items, id: \.path) { f in Button("Take “\(f.name)” Off the Shelf") { shelf.remove(f) }.help(f.path) }
                }.fixedSize()
            }
            if let c = model.comic { Button("Back to “\(Self.brief(ShelfComic.shortTitle(c.title)))”") { model.closeShelf() }.lineLimit(1).truncationMode(.middle).layoutPriority(-1) }
        }
        .focusable(false)
        .padding(.horizontal, Self.edge).padding(.vertical, 12)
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
        .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var comics: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    ForEach(shelf.missing, id: \.path) { f in
                        Label("“\(f.name)” cannot be read. It may be on a disk that is not connected, or macOS may not be letting \(Prefs.appName) look in it.", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).padding(.horizontal, Self.edge)
                    }
                    if !shelf.underWay.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            title("Continue Reading", nil)
                            ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: Self.gap) { cells(0, shelf.underWay) }.padding(.horizontal, Self.edge).padding(.vertical, 4) }.scrollIndicators(.never)
                        }
                    }
                    ForEach(Array(shelf.sections.enumerated()), id: \.element.id) { n, s in
                        VStack(alignment: .leading, spacing: 12) {
                            title(s.title, s.comics.count)
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cover.width), spacing: Self.gap, alignment: .top), count: shelf.columns), alignment: .leading, spacing: 22) { cells(n + 1, s.comics) }.padding(.horizontal, Self.edge)
                        }
                    }
                    if shelf.isLooking { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(40) }
                    else if shelf.sections.isEmpty, shelf.missing.isEmpty { Text("There are no .cbz, .cbr or .cb7 files in \(shelf.folders.items.count == 1 ? "this folder" : "these folders").").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(40) }
                }
                .padding(.vertical, 22)
            }
            .onChange(of: shelf.selected) { _, p in if let p, let c = shelf.comic(p) { withAnimation(.easeOut(duration: 0.15)) { scroll.scrollTo(Self.id(p.section, c), anchor: nil) } } }
        }
    }

    private func title(_ t: String, _ count: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(t).font(.headline).lineLimit(1).truncationMode(.middle)
            if let count { Text("\(count)").font(.callout).foregroundStyle(.secondary).monospacedDigit() }
        }.padding(.horizontal, Self.edge).accessibilityAddTraits(.isHeader)
    }

    private func cells(_ section: Int, _ comics: [ShelfComic]) -> some View {
        ForEach(Array(comics.enumerated()), id: \.element.id) { i, c in ShelfCell(model: model, comic: c, isSelected: shelf.selected == .init(section, i)).id(Self.id(section, c)) }
    }
    /// By comic, not by place: a comic that moves along must not leave its cover behind. One can be on the shelf twice, so the section counts too.
    private static func id(_ section: Int, _ c: ShelfComic) -> String { "\(section) \(c.id)" }
}

private struct ShelfCell: View {
    let model: ReaderModel, comic: ShelfComic, isSelected: Bool
    @State private var image: CGImage?
    @State private var hovered = false

    private var entry: ShelfEntry? { model.shelf.entries[comic.id] }
    private var record: ComicRecord? { model.shelf.record(comic) }
    private var state: String {
        guard let r = record else { return comic.isInCloud ? "In iCloud" : entry.map { $0.key == nil ? "Cannot be read" : $0.pages == 1 ? "1 page" : "\($0.pages) pages" } ?? " " }
        return r.isFinished ? "Finished" : r.isUnderWay ? "Page \(r.page + 1) of \(r.pageCount)" : "\(r.pageCount) pages"
    }

    var body: some View {
        Button { model.openFromShelf(comic) } label: {
            VStack(spacing: 7) {
                cover.frame(width: ShelfView.cover.width, height: ShelfView.cover.height, alignment: .bottom)
                VStack(spacing: 2) {
                    Text(comic.title).font(.callout).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
                    Text(state).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }.frame(height: 52, alignment: .top)
            }
            .frame(width: ShelfView.cover.width)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .onHover { hovered = $0 }
        .help(comic.fullName)
        .contextMenu {
            Button("Open") { model.openFromShelf(comic) }
            Button("Open from the Beginning") { model.openFromShelf(comic, fromStart: true) }
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([comic.url]) }
        }
        .accessibilityLabel("\(comic.title), \(state)")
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
        .overlay(alignment: .bottomTrailing) { if record?.isFinished == true { Image(systemName: "checkmark.circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, Color.accentColor).shadow(radius: 3).padding(6) } }
        .overlay { shape.inset(by: -3).stroke(isSelected ? Color.accentColor : .white.opacity(hovered ? 0.5 : 0), lineWidth: isSelected ? 3 : 1.5) }
        .shadow(color: .black.opacity(0.5), radius: 5, y: 3)
    }
}
