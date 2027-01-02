import SwiftUI
import ComicCore

@main
struct ComicReaderApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let model = ReaderModel.shared

    var body: some Scene {
        Window(Prefs.appName, id: "reader") {
            ReaderView(model: model)
        }
        .defaultSize(width: 1000, height: 860)
        .commands { ReaderCommands(model: model) }

        Settings { SettingsView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var openedSomething = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        Prefs.register()
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    /// Finder, the Dock icon and "Open With" all arrive here.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: \.isFileURL) else { return }
        openedSomething = true
        ReaderModel.shared.open(url)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Give a file passed at launch the chance to arrive before showing what was read last.
        DispatchQueue.main.async { [self] in
            if !openedSomething { ReaderModel.shared.start() }
        }
        Lettering.prepare()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { ReaderModel.shared.saveNow() }
    /// Comics may have been added in Finder meanwhile.
    func applicationDidBecomeActive(_ notification: Notification) { if ReaderModel.shared.shelf.isVisible { ReaderModel.shared.shelf.refresh() } }
    func applicationDidResignActive(_ notification: Notification) { ReaderModel.shared.saveNow() }
}

struct ReaderCommands: Commands {
    let model: ReaderModel
    /// Nothing to act on: no comic, or the bookshelf is in front of it.
    private var away: Bool { model.comic == nil || model.shelf.isVisible }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { model.showOpenPanel() }.keyboardShortcut("o")
            Menu("Open Recent") {
                ForEach(model.recents.items, id: \.self) { item in Button(item.name) { model.openRecent(item) } }
                Divider()
                Button("Clear Menu") { model.clearRecents() }.disabled(model.recents.items.isEmpty)
            }
            Divider()
            Button("Find Comic…") { model.showShelf() }.keyboardShortcut("f").disabled(model.shelf.folders.items.isEmpty)
            Button("Add Folder to Bookshelf…") { model.showShelf(); model.chooseShelfFolder() }
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo Panel Change") { model.editing { $0.undo() } }.keyboardShortcut("z").disabled(model.edit?.canUndo != true)
            Button("Redo Panel Change") { model.editing { $0.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(model.edit?.canRedo != true)
        }
        CommandGroup(replacing: .sidebar) {
            Toggle("Bookshelf", isOn: Binding(get: { model.shelf.isVisible }, set: { _ in model.toggleShelf() })).keyboardShortcut("b").disabled(model.shelf.isVisible && model.comic == nil)
            Divider()
            ForEach(Array(FitMode.allCases.enumerated()), id: \.element) { i, mode in
                Toggle(mode.title, isOn: Binding(get: { model.fitMode == mode }, set: { _ in model.setFit(mode) }))
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")))
            }
            Divider()
            Toggle("Two Pages", isOn: Binding(get: { model.double }, set: { _ in model.toggleDouble() })).keyboardShortcut("d").disabled(away || model.edit != nil)
            Button("Shift Pairs by One Page") { model.shiftPairs() }.disabled(!model.double || model.pairs == nil || model.edit != nil)
            Toggle("Read Right to Left", isOn: Binding(get: { model.rightToLeft }, set: { _ in model.toggleDirection() })).disabled(away || model.edit != nil)
            Divider()
            Button("Rotate Left") { model.rotate(-1) }.keyboardShortcut("l").disabled(away || model.edit != nil)
            Button("Rotate Right") { model.rotate(1) }.keyboardShortcut("r").disabled(away || model.edit != nil)
            Divider()
            Button("Zoom In") { model.zoomStep(in: true) }.keyboardShortcut("+")
            Button("Zoom Out") { model.zoomStep(in: false) }.keyboardShortcut("-")
            Button("Reset Zoom") { model.setFit(model.fitMode) }.keyboardShortcut("0")
            Divider()
            Button(model.stripVisible ? "Hide Page Strip" : "Show Page Strip") { model.stripVisible.toggle() }
                .keyboardShortcut("t", modifiers: [.command, .option])
            Divider()
        }
        CommandMenu("Panels") {
            Group {
                Toggle("Panel Mode", isOn: Binding(get: { model.panelMode }, set: { _ in model.togglePanelMode() })).keyboardShortcut("p", modifiers: [.command, .shift]).disabled(model.edit != nil)
                Button(model.peeking ? "Back to Panel" : "Show Whole Page") { model.togglePeek() }.disabled(!model.canPeek)
                Divider()
                Button(model.isPlaying ? "Pause" : "Play") { model.togglePlay() }.keyboardShortcut("p", modifiers: [.command, .option])
                Button("Play Faster") { model.changePace(faster: true) }
                Button("Play Slower") { model.changePace(faster: false) }
                Divider()
                Button(model.edit == nil ? "Edit Panels" : "Finish Editing") { model.toggleEdit() }.keyboardShortcut("e")
            }.disabled(away)
        }
        CommandMenu("Go") {
            Group {
                Button("Next Page") { model.turn(1) }
                Button("Previous Page") { model.turn(-1) }
                Button("First Page") { model.go(to: 0) }.keyboardShortcut(.upArrow)
                Button("Last Page") { model.go(to: model.pageCount - 1) }.keyboardShortcut(.downArrow)
                Button("Go to Page…") { model.askForPage() }.keyboardShortcut("g", modifiers: [.command, .option])
                Divider()
                Button("Next Comic in Folder") { model.offerNeighbour(1) }.keyboardShortcut("]")
                Button("Previous Comic in Folder") { model.offerNeighbour(-1) }.keyboardShortcut("[")
            }.disabled(away)
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard and Trackpad") { model.helpVisible.toggle() }.keyboardShortcut("/")
        }
    }
}
