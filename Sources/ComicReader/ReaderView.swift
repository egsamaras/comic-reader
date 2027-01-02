import SwiftUI
import ComicCore

struct ReaderView: View {
    @Bindable var model: ReaderModel

    var body: some View {
        VStack(spacing: 0) {
            reading
            if model.edit != nil { EditBar(model: model) }
            // Below the page, not over it: the page refits to the space left.
            if model.comic != nil, model.stripVisible, !model.shelf.isVisible { PageStrip(model: model) }
        }
        .navigationTitle(model.shelf.isVisible ? "Bookshelf" : model.comic?.title ?? Prefs.appName)
        .preferredColorScheme(.dark)
        .frame(minWidth: 520, minHeight: 400)
    }

    private var reading: some View {
        ZStack {
            PageSurface(model: model)
            if model.shelf.isVisible { ShelfView(model: model) }
            else if model.comic == nil, !model.isOpening, model.message == nil { welcome }
            if let m = model.message { card { Text(m).multilineTextAlignment(.center); Button("OK") { _ = model.dismiss() } } }
            if let offer = model.offer { OfferCard(model: model, offer: offer) }
            if let typed = model.goToText { GoToCard(typed: typed, count: model.pageCount) }
            if model.helpVisible { HelpCard(rightToLeft: model.rightToLeft) }
        }
        .overlay(alignment: .bottom) {
            if model.comic != nil, model.edit == nil, !model.helpVisible, !model.shelf.isVisible {   // the list of keys needs the room
                ZStack { if model.controlsVisible { ViewThatFits(in: .horizontal) { ControlBar(model: model); ControlBar(model: model, compact: true) }.transition(.opacity) } }
                    .padding(.bottom, 14)
                    .animation(.easeOut(duration: 0.25), value: model.controlsVisible)
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 8) {
            Text("Drop a comic here").font(.title2)
            Text("or press ⌘O, or B for the bookshelf").foregroundStyle(.secondary)
        }.allowsHitTesting(false)
    }
}

@MainActor private func card(@ViewBuilder _ content: () -> some View) -> some View {
    VStack(spacing: 14, content: content)
        .padding(22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .frame(maxWidth: 520)
}

struct ControlBar: View {
    let model: ReaderModel
    /// For narrow windows: leaves out the fit and rotate buttons, which also have keys and menu items.
    var compact = false
    /// The button under the pointer, by its icon. Its title shows above it.
    @State var hovered: String?
    @AppStorage(Prefs.cinemaPace) private var pace = 1.0

    var body: some View {
        HStack(spacing: compact ? 11 : 16) {
            arrow("chevron.left", "←", on: model.rightToLeft)
            VStack(spacing: 5) {
                Text("\(model.pageText.split(separator: " ").last!) of \(model.pageCount)").monospacedDigit().font(.callout).fixedSize()
                if model.panelMode { Text(panelText).monospacedDigit().font(.caption).foregroundStyle(.secondary).fixedSize() }
                if model.double, model.pairs == nil { Text("Measuring pages…").font(.caption).foregroundStyle(.secondary).fixedSize() }
                ProgressView(value: Double(model.sheet.pages.last! + 1), total: Double(max(model.pageCount, 1))).progressViewStyle(.linear).frame(width: compact ? 110 : 150).controlSize(.mini)
                    .environment(\.layoutDirection, model.rightToLeft ? .rightToLeft : .leftToRight)
            }
            .contentShape(Rectangle())
            .onTapGesture { model.askForPage() }
            .modifier(Titled(title: "Go to page (G)", id: "page", hovered: $hovered))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(model.pageText) of \(model.pageCount)" + (model.panelMode ? ", \(panelText)" : ""))
            arrow("chevron.right", "→", on: !model.rightToLeft)
            button(model.isPlaying ? "pause.fill" : "play.fill", model.isPlaying ? "Pause (any key)" : "Play (C)", id: "play") { model.togglePlay() }.foregroundStyle(model.isPlaying ? Color.accentColor : .primary)
            if model.isPlaying {
                // Round and round: after the fastest comes the slowest.
                Button { if pace >= Cinema.paces.last! { pace = Cinema.paces.first! } else { model.changePace(faster: true) } } label: { Text(Prefs.paceText(pace)).font(.callout).monospacedDigit().fixedSize().contentShape(Rectangle()) }
                    .buttonStyle(.plain).focusable(false).accessibilityLabel("Pace \(Prefs.paceText(pace))")
                    .modifier(Titled(title: "Pace (, slower  . faster)", id: "pace", hovered: $hovered))
            }
            Divider().frame(height: 20)
            if !compact {
                ForEach(Array([(FitMode.page, "rectangle.portrait.arrowtriangle.2.inward"), (.height, "arrow.up.and.down"), (.width, "arrow.left.and.right"), (.actual, "1.magnifyingglass")].enumerated()), id: \.element.0) { n, fit in
                    button(fit.1, fit.0.title.prefix(1) + fit.0.title.dropFirst().lowercased() + (model.panelMode ? ": not in panel mode" : " (\(n + 1))"), off: model.panelMode) { model.setFit(fit.0) }
                        .foregroundStyle(model.fitMode == fit.0 ? Color.accentColor : .primary)
                }
                Divider().frame(height: 20)
                button("rotate.left", "Rotate left (⇧R)") { model.rotate(-1) }.foregroundStyle(model.rotation == .none ? .primary : Color.accentColor)
                button("rotate.right", "Rotate right (R)") { model.rotate(1) }.foregroundStyle(model.rotation == .none ? .primary : Color.accentColor)
                Divider().frame(height: 20)
            }
            button("book", "Two pages (D)") { model.toggleDouble() }.foregroundStyle(model.double ? Color.accentColor : .primary)
            if model.double { button("arrow.left.arrow.right", "Shift the pairs by one page (S)") { model.shiftPairs() } }
            button("viewfinder", "Panel mode (P)") { model.togglePanelMode() }.foregroundStyle(model.panelMode ? Color.accentColor : .primary)
            button("pencil", "Edit panels (E)") { model.toggleEdit() }
            // While playing, a narrow bar has the pace in this place.
            if !compact || !model.isPlaying { button("books.vertical", "Bookshelf (B)") { model.showShelf() } }
            button("rectangle.split.3x1", "Page strip (T)") { model.stripVisible.toggle() }
            button("arrow.up.left.and.arrow.down.right", "Full screen (F)") { NSApp.keyWindow?.toggleFullScreen(nil) }
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlayPreferenceValue(Titled.Key.self) { place in
            GeometryReader { bar in
                if let place {
                    AboveBar(x: bar[place.bounds].midX) {
                        Text(place.title).font(.callout).fixedSize()
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.regularMaterial, in: Capsule())
                    }
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .onHover { model.pointerOnControls = $0; model.wakeControls() }
        .onDisappear { model.pointerOnControls = false }
    }

    private var panelText: String { model.stepText }

    private func arrow(_ icon: String, _ key: String, on: Bool) -> some View {
        button(icon, "\(on ? "Next" : "Previous") \(model.panelMode ? "panel" : "page") (\(key))") { if on { model.next() } else { model.previous() } }
    }

    private func button(_ icon: String, _ title: String, id: String? = nil, off: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain).focusable(false).disabled(off).accessibilityLabel(title)
            .modifier(Titled(title: title, id: id ?? icon, hovered: $hovered))
    }
}

/// Notes when the pointer is on a control, and where that control is. The bar then shows its title straight away; the system's own tooltips take a second or more.
private struct Titled: ViewModifier {
    struct Place { let title: String, bounds: Anchor<CGRect> }
    struct Key: PreferenceKey {
        static var defaultValue: Place? { nil }
        static func reduce(value: inout Place?, nextValue: () -> Place?) { value = value ?? nextValue() }
    }
    let title: String, id: String
    @Binding var hovered: String?

    func body(content: Content) -> some View {
        content
            .onHover { inside in if inside { hovered = id } else if hovered == id { hovered = nil } }
            .anchorPreference(key: Key.self, value: .bounds) { hovered == id ? Place(title: title, bounds: $0) : nil }
    }
}

/// Puts one view just above the space it is given, centred on `x` but never past either end.
struct AboveBar: Layout {
    let x: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            v.place(at: CGPoint(x: bounds.minX + Self.left(x, width: size.width, within: bounds.width), y: bounds.minY - size.height - 7), proposal: .unspecified)
        }
    }
    static func left(_ x: CGFloat, width: CGFloat, within room: CGFloat) -> CGFloat { max(0, min(x - width / 2, room - width)) }
}

/// Under the page while panels are being edited.
private struct EditBar: View {
    let model: ReaderModel

    private var status: String {
        let n = model.edit?.panels.count ?? 0, panels = n == 1 ? "1 panel" : "\(n) panels"
        return switch model.editSource {
        case .looking: "Finding panels…"
        case .found: "\(panels), found automatically"
        case .unsure: n == 0 ? "No panels found, so the page is read whole or in two halves" : "Not sure about these \(panels), so they are not used"
        case .corrected: n == 0 ? "Set by you: whole page" : "\(panels), set by you"
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text("Page \(model.page + 1)").bold().monospacedDigit()
                Text(status).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                if model.editSource == .unsure, model.edit?.panels.isEmpty == false { Button("Use These Panels") { model.acceptPanels() } }
                Button("Delete") { model.editing { $0.deleteSelected() } }.disabled(model.edit?.selected == nil)
                Button("Whole Page") { model.editWholePage() }
                Button("Use Detected") { model.useDetected() }.disabled(model.editSource != .corrected)
                Button("Done") { model.toggleEdit() }.buttonStyle(.borderedProminent)
            }
            Text("Drag to draw a panel. Click one to select it, then drag to move or resize, press 1–9 to set its place in the order ( [ and ] for one earlier or later ), or ⌫ to delete. ← → turn the page.")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        .focusable(false)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.regularMaterial)
    }
}

private struct PageStrip: View {
    let model: ReaderModel

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(0..<model.pageCount, id: \.self) { n in
                        if let loader = model.thumbnails { Thumbnail(number: n, isCurrent: model.sheet.pages.contains(n), rotation: model.rotation, loader: loader) { model.go(to: n) }.id(n) }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .environment(\.layoutDirection, model.rightToLeft ? .rightToLeft : .leftToRight)
            .frame(height: 158)
            .background(.regularMaterial)
            .onAppear { scroll.scrollTo(model.page, anchor: .center) }
            .onChange(of: model.page) { _, n in scroll.scrollTo(n, anchor: .center) }
        }
        .id("\(model.comic?.key ?? "") \(model.rightToLeft)")
    }
}

private struct Thumbnail: View {
    let number: Int, isCurrent: Bool, rotation: Rotation, loader: ThumbnailLoader
    let action: () -> Void
    @State private var image: CGImage?
    private var orientation: Image.Orientation { switch rotation { case .none: .up; case .right: .right; case .over: .down; case .left: .left } }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if let image { Image(decorative: image, scale: 2, orientation: orientation).resizable().aspectRatio(contentMode: .fit) } else { Rectangle().fill(.quaternary).frame(width: 74) }
                }
                .frame(height: 112)
                .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: isCurrent ? 3 : 0))
                Text("\(number + 1)").font(.caption2).monospacedDigit().foregroundStyle(isCurrent ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .accessibilityLabel("Page \(number + 1)")
        .task { image = await loader.thumbnail(number) }
    }
}

private struct OfferCard: View {
    let model: ReaderModel, offer: ReaderModel.Offer
    private var next: Bool { offer.step > 0 }

    var body: some View {
        card {
            switch offer.status {
            case .searching:
                Text("Looking for the \(next ? "next" : "previous") comic…")
            case .found(let url):
                Text(next ? "Next comic in this folder" : "Previous comic in this folder").foregroundStyle(.secondary)
                Text(url.deletingPathExtension().lastPathComponent).font(.title3).multilineTextAlignment(.center)
                HStack {
                    Button("Stay Here") { model.offer = nil }
                    Button("Open") { model.acceptOffer() }.buttonStyle(.borderedProminent)
                }
                Text("Turn the page again to open it, or press Esc to stay").font(.caption).foregroundStyle(.secondary)
            case .none:
                Text(next ? "This is the last comic in the folder" : "This is the first comic in the folder")
                Button("OK") { model.offer = nil }
            case .blocked(let folder) where FileScope.isSandboxed:
                Text("May \(Prefs.appName) look in “\(folder)”?").font(.headline)
                Text("It needs your permission to find the \(next ? "next" : "previous") comic. You are asked once for each folder.").multilineTextAlignment(.center).foregroundStyle(.secondary)
                HStack {
                    Button("Not Now") { model.offer = nil }
                    Button("Choose Folder…") { model.allowFolder() }.buttonStyle(.borderedProminent)
                }
            case .blocked(let folder):
                Text("macOS is not letting \(Prefs.appName) look in “\(folder)”").font(.headline)
                Text("Allow it in System Settings > Privacy & Security > Files and Folders, then try again.").multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("OK") { model.offer = nil }
            }
        }
        .focusable(false)
    }
}

private struct GoToCard: View {
    let typed: String, count: Int

    var body: some View {
        card {
            HStack {
                Text("Go to page")
                Text(typed.isEmpty ? " " : typed).monospacedDigit().bold().frame(width: 64, height: 26)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
                Text("of \(count)").foregroundStyle(.secondary)
            }
            Text("Type a number and press Return").font(.caption).foregroundStyle(.secondary)
        }.allowsHitTesting(false)
    }
}

private struct HelpCard: View {
    let rightToLeft: Bool
    private var rows: [(String, String)] { [
        (rightToLeft ? "←  →" : "→  ←", "Next, previous page (also swipe sideways)"), ("Space  ⇧Space", "Scroll down or up, then turn the page"),
        ("Home  End", "First, last page (fn ← and fn → on a MacBook)"), ("G", "Go to page"),
        ("B", "Bookshelf (there: type to find a comic, arrows and Return to open, Esc to go back)"),
        ("P", "Panel mode: \(rightToLeft ? "← →" : "→ ←") then step through panels (fn ↑ ↓ still turn pages)"), ("Z", "In panel mode, whole page and back (also pinch out and in)"), ("E", "Edit this page's panels"),
        ("C", "Play; any key, click or swipe pauses"), (",  .", "While playing, slower and faster"),
        ("D", "Two pages side by side"), ("S", "Shift the pairs by one page, when the wrong pages face each other"),
        ("M", "Read right to left, like manga, and back"),
        ("R  ⇧R", "Rotate every page right, left (stays until you change it)"), ("T", "Page strip"),
        ("1  2  3  4", "Whole page, fit height, fit width, actual size"), ("+  −  0", "Zoom in, out, reset (also pinch)"),
        ("⇧ + arrows", "Move around when zoomed (also two-finger drag)"), ("Hold L", "Loupe under the pointer"),
        ("Click", "On a balloon or caption: enlarge it, and put it back"),
        ("⌘C", "Copy text selected on the page (drag over the lettering)"),
        ("F", "Full screen"), ("Esc", "Close whatever is open, then leave full screen"), ("⌘[  ⌘]", "Previous, next comic in the folder"),
    ] }
    var body: some View {
        card {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                ForEach(rows, id: \.0) { key, what in GridRow { Text(key).bold().gridColumnAlignment(.trailing); Text(what) } }
            }
        }.allowsHitTesting(false)
    }
}
