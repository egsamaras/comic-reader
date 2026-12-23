import SwiftUI
import ComicCore

struct ReaderView: View {
    @Bindable var model: ReaderModel

    var body: some View {
        VStack(spacing: 0) {
            reading
            if model.edit != nil { EditBar(model: model) }
            // Below the page, not over it: the page refits to the space left.
            if model.comic != nil, model.stripVisible { PageStrip(model: model) }
        }
        .navigationTitle(model.comic?.title ?? "Comic Reader")
        .preferredColorScheme(.dark)
        .frame(minWidth: 520, minHeight: 400)
    }

    private var reading: some View {
        ZStack {
            PageSurface(model: model)
            if model.comic == nil, !model.isOpening, model.message == nil { welcome }
            if let m = model.message { card { Text(m).multilineTextAlignment(.center); Button("OK") { _ = model.dismiss() } } }
            if let offer = model.offer { OfferCard(model: model, offer: offer) }
            if let typed = model.goToText { GoToCard(typed: typed, count: model.pageCount) }
            if model.helpVisible { HelpCard() }
        }
        .overlay(alignment: .bottom) {
            if model.comic != nil, model.edit == nil {
                ZStack { if model.controlsVisible { ViewThatFits(in: .horizontal) { ControlBar(model: model); ControlBar(model: model, compact: true) }.transition(.opacity) } }
                    .padding(.bottom, 14)
                    .animation(.easeOut(duration: 0.25), value: model.controlsVisible)
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 8) {
            Text("Drop a comic here").font(.title2)
            Text("or press ⌘O").foregroundStyle(.secondary)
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

    var body: some View {
        HStack(spacing: compact ? 11 : 16) {
            button("chevron.left", model.panelMode ? "Previous panel" : "Previous page") { model.previous() }
            VStack(spacing: 5) {
                Text("\(model.pageText.split(separator: " ").last!) of \(model.pageCount)").monospacedDigit().font(.callout).fixedSize()
                if model.panelMode { Text(panelText).monospacedDigit().font(.caption).foregroundStyle(.secondary).fixedSize() }
                if model.double, model.pairs == nil { Text("Measuring pages…").font(.caption).foregroundStyle(.secondary).fixedSize() }
                ProgressView(value: Double(model.sheet.pages.last! + 1), total: Double(max(model.pageCount, 1))).progressViewStyle(.linear).frame(width: compact ? 110 : 150).controlSize(.mini)
            }
            .onTapGesture { model.askForPage() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(model.pageText) of \(model.pageCount)" + (model.panelMode ? ", \(panelText)" : ""))
            button("chevron.right", model.panelMode ? "Next panel" : "Next page") { model.next() }
            Divider().frame(height: 20)
            if !compact {
                ForEach([(FitMode.page, "rectangle.portrait.arrowtriangle.2.inward"), (.height, "arrow.up.and.down"), (.width, "arrow.left.and.right"), (.actual, "1.magnifyingglass")], id: \.0) { mode, icon in
                    button(icon, mode.title) { model.setFit(mode) }.foregroundStyle(model.fitMode == mode ? Color.accentColor : .primary)
                }
                .disabled(model.panelMode)
                Divider().frame(height: 20)
                button("rotate.left", "Rotate left (⇧R)") { model.rotate(-1) }.foregroundStyle(model.rotation == .none ? .primary : Color.accentColor)
                button("rotate.right", "Rotate right (R)") { model.rotate(1) }.foregroundStyle(model.rotation == .none ? .primary : Color.accentColor)
                Divider().frame(height: 20)
            }
            button("book", "Two pages (D)") { model.toggleDouble() }.foregroundStyle(model.double ? Color.accentColor : .primary)
            if model.double { button("arrow.left.arrow.right", "Shift the pairs by one page (S)") { model.shiftPairs() } }
            button("viewfinder", "Panel mode (P)") { model.togglePanelMode() }.foregroundStyle(model.panelMode ? Color.accentColor : .primary)
            button("pencil", "Edit panels (E)") { model.toggleEdit() }
            button("rectangle.split.3x1", "Page strip") { model.stripVisible.toggle() }
            button("arrow.up.left.and.arrow.down.right", "Full screen") { NSApp.keyWindow?.toggleFullScreen(nil) }
        }
        .padding(.horizontal, 18).padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .onHover { model.pointerOnControls = $0; model.wakeControls() }
        .onDisappear { model.pointerOnControls = false }
    }

    private var panelText: String { model.stepText }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 22, height: 22).contentShape(Rectangle()) }
            .buttonStyle(.plain).focusable(false).help(label).accessibilityLabel(label)
    }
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
            .frame(height: 158)
            .background(.regularMaterial)
            .onAppear { scroll.scrollTo(model.page, anchor: .center) }
            .onChange(of: model.page) { _, n in scroll.scrollTo(n, anchor: .center) }
        }
        .id(model.comic?.key)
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
            case .blocked(let folder):
                Text("macOS is not letting Comic Reader look in “\(folder)”").font(.headline)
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
    private let rows = [
        ("→  ←", "Next, previous page (also swipe sideways)"), ("Space  ⇧Space", "Scroll down or up, then turn the page"),
        ("Home  End", "First, last page (fn ← and fn → on a MacBook)"), ("G", "Go to page"),
        ("P", "Panel mode: → ← then step through panels (fn ↑ ↓ still turn pages)"), ("Z", "In panel mode, whole page and back (also pinch out and in)"), ("E", "Edit this page's panels"),
        ("D", "Two pages side by side"), ("S", "Shift the pairs by one page, when the wrong pages face each other"),
        ("R  ⇧R", "Rotate every page right, left (stays until you change it)"), ("T", "Page strip"),
        ("1  2  3  4", "Whole page, fit height, fit width, actual size"), ("+  −  0", "Zoom in, out, reset (also pinch)"),
        ("⇧ + arrows", "Move around when zoomed (also two-finger drag)"), ("Hold L", "Loupe under the pointer"),
        ("⌘C", "Copy text selected on the page (drag over the lettering)"),
        ("F", "Full screen"), ("Esc", "Close whatever is open, then leave full screen"), ("⌘[  ⌘]", "Previous, next comic in the folder"),
    ]
    var body: some View {
        card {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                ForEach(rows, id: \.0) { key, what in GridRow { Text(key).bold().gridColumnAlignment(.trailing); Text(what) } }
            }
        }.allowsHitTesting(false)
    }
}
