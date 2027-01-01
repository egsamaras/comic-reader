import SwiftUI
import ComicCore
import UniformTypeIdentifiers

/// How a comic that has not been read before opens. One that has keeps its own way.
enum NewComic: String, CaseIterable {
    case asLast, off, on
    func choose(_ last: Bool) -> Bool { switch self { case .asLast: last; case .off: false; case .on: true } }
}

enum Prefs {
    /// Launched with throwaway data (scripts/launch-test.sh), which must not show up among the real recent comics.
    static let isTestRun = ProcessInfo.processInfo.environment["COMICREADER_DATA"] != nil
    /// "Comic Reader", or the name it has in the App Store.
    static let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Comic Reader"
    static let folders = "allowedFolders"
    static let shelfFolders = isTestRun ? "shelfFoldersTest" : "shelfFolders"
    static let recents = isTestRun ? "recentComicsTest" : "recentComics"
    static let swipeAnimation = "swipeAnimation", swipeSensitivity = "swipeSensitivity", scrollSpeed = "scrollSpeed",
               panelAnimation = "panelAnimation", panelDim = "panelDim", panelWholeFirst = "panelWholeFirst", closeUp = "closeUpWithoutPanels",
               fit = "newComicFit", pages = "newComicPages", panels = "newComicPanels", cinemaPace = "cinemaPace", cinemaDrift = "cinemaDrift", cinemaDepth = "cinemaDepth", direction = "newComicDirection", background = "background", selectText = "selectText", enlarge = "enlargeBalloons"
    static let defaults: [String: any Sendable] = [
        swipeAnimation: true, swipeSensitivity: 1.0, scrollSpeed: 1.0, panelAnimation: true, panelDim: 0.6, panelWholeFirst: false, closeUp: true, cinemaPace: 1.0, cinemaDrift: true, cinemaDepth: true,
        fit: FitMode.page.rawValue, pages: NewComic.asLast.rawValue, panels: NewComic.asLast.rawValue, direction: NewComic.off.rawValue, background: "141414", selectText: true, enlarge: true,
    ]
    static func register() { UserDefaults.standard.register(defaults: defaults) }
    static func reset() { defaults.keys.forEach(UserDefaults.standard.removeObject) }

    private static func string(_ key: String) -> String { UserDefaults.standard.string(forKey: key) ?? "" }
    static var newFit: FitMode { FitMode(rawValue: string(fit)) ?? .page }
    static var newPages: NewComic { NewComic(rawValue: string(pages)) ?? .asLast }
    static var newPanels: NewComic { NewComic(rawValue: string(panels)) ?? .asLast }
    static var newDirection: NewComic { NewComic(rawValue: string(direction)) ?? .off }
    static var pace: Double { UserDefaults.standard.double(forKey: cinemaPace) }
    /// "1.25×"
    static func paceText(_ p: Double) -> String { p.formatted(.number.precision(.fractionLength(0...2))) + "×" }
    static var backgroundColour: NSColor { colour(string(background)) }

    /// Colours are kept as six hex digits, so the setting stays readable.
    static func colour(_ hex: String) -> NSColor {
        guard hex.count == 6, let v = Int(hex, radix: 16) else { return NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1) }
        return NSColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    static func hex(_ c: NSColor) -> String {
        guard let c = c.usingColorSpace(.sRGB) else { return "141414" }
        return [c.redComponent, c.greenComponent, c.blueComponent].map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }
}

/// Asks macOS to open comics with this app. macOS shows its own confirmation, so nothing changes without a yes.
/// The App Store version explains how to do it in Finder instead: an app in the sandbox may not change what opens other files.
enum DefaultApp {
    static var types: [UTType] { Neighbours.comicExtensions.sorted().compactMap { UTType(filenameExtension: $0) } }
    static var isSet: Bool {
        types.allSatisfy { t in NSWorkspace.shared.urlForApplication(toOpen: t).flatMap { Bundle(url: $0)?.bundleIdentifier } == Bundle.main.bundleIdentifier }
    }
    static func set() async { for t in types { try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: t) } }
}

struct SettingsView: View {
    @State var tab = 0
    @AppStorage(Prefs.fit) private var fit = FitMode.page
    @AppStorage(Prefs.pages) private var pages = NewComic.asLast
    @AppStorage(Prefs.panels) private var panels = NewComic.asLast
    @AppStorage(Prefs.direction) private var direction = NewComic.off
    @AppStorage(Prefs.background) private var background = "141414"
    @AppStorage(Prefs.selectText) private var selectText = true
    @AppStorage(Prefs.enlarge) private var enlarge = true
    @AppStorage(Prefs.swipeAnimation) private var animate = true
    @AppStorage(Prefs.swipeSensitivity) private var swipe = 1.0
    @AppStorage(Prefs.scrollSpeed) private var scroll = 1.0
    @AppStorage(Prefs.panelAnimation) private var panelAnimation = true
    @AppStorage(Prefs.panelDim) private var dim = 0.6
    @AppStorage(Prefs.panelWholeFirst) private var wholeFirst = false
    @AppStorage(Prefs.closeUp) private var closeUp = true
    @AppStorage(Prefs.cinemaPace) private var pace = 1.0
    @AppStorage(Prefs.cinemaDrift) private var drift = true
    @AppStorage(Prefs.cinemaDepth) private var depth = true
    @State private var isDefault = DefaultApp.isSet

    private func choices(_ title: String, _ value: Binding<NewComic>, off: String, on: String) -> some View {
        Picker(title, selection: value) { Text("Same as the last comic").tag(NewComic.asLast); Text(off).tag(NewComic.off); Text(on).tag(NewComic.on) }
    }

    private func form(@ViewBuilder _ sections: () -> some View) -> some View { Form(content: sections).formStyle(.grouped).frame(width: 480).fixedSize() }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Reading", systemImage: "book", value: 0) { form { reading } }
            Tab("Panels", systemImage: "viewfinder", value: 1) { form { panelsAndPlaying } }
        }
        .onAppear { isDefault = DefaultApp.isSet }
    }

    @ViewBuilder private var reading: some View {
        Section {
            Picker("Fit", selection: $fit) { ForEach(FitMode.allCases, id: \.self) { Text($0.title).tag($0) } }
            choices("Pages", $pages, off: "One at a time", on: "Two side by side")
            choices("Panel mode", $panels, off: "Off", on: "On")
            choices("Reading direction", $direction, off: "Left to right", on: "Right to left")
        } header: { Text("Comics you have not read before") } footer: { Text("Every other comic opens the way you left it.").foregroundStyle(.secondary) }
        Section("Page") {
            ColorPicker("Background", selection: Binding(get: { Color(nsColor: Prefs.colour(background)) }, set: { background = Prefs.hex(NSColor($0)) }), supportsOpacity: false)
            Toggle("Enlarge a speech balloon or caption when you click it", isOn: $enlarge)
            Toggle("Select and copy text on the page", isOn: $selectText)
        }
        Section("Trackpad") {
            Toggle("Animate page turns when swiping", isOn: $animate)
            Slider(value: $swipe, in: 0.4...2.5) { Text("Swipe sensitivity") } minimumValueLabel: { Text("Firm") } maximumValueLabel: { Text("Light") }
            Slider(value: $scroll, in: 0.4...2.5) { Text("Scroll speed") } minimumValueLabel: { Text("Slow") } maximumValueLabel: { Text("Fast") }
        }
        Section {
            HStack {
                if isDefault { Text("\(Prefs.appName) opens your comics by default.").foregroundStyle(.secondary) }
                else if FileScope.isSandboxed { Text("To open comics here by default, select one in Finder, choose File › Get Info, pick \(Prefs.appName) under “Open with”, then “Change All…”.").font(.callout).foregroundStyle(.secondary) }
                else { Button("Open Comics With \(Prefs.appName)…") { Task { await DefaultApp.set(); isDefault = DefaultApp.isSet } }.help("For .cbz, .cbr and .cb7 files. macOS will ask you to confirm.") }
                Spacer()
                Button("Restore Defaults") { Prefs.reset() }.help("In both tabs.")
            }
        }
    }

    @ViewBuilder private var panelsAndPlaying: some View {
        Section("Panel mode") {
            Toggle("Animate the move between panels", isOn: $panelAnimation)
            Toggle("Show the whole page before its first panel", isOn: $wholeFirst)
            Toggle("Read pages without panels in two halves", isOn: $closeUp).help("Only pages with lettering to read. Covers and full-page pictures stay whole.")
            Slider(value: $dim, in: 0...1) { Text("Dim the rest of the page") } minimumValueLabel: { Text("Off") } maximumValueLabel: { Text("Black") }
        }
        Section("Playing") {
            Picker("Pace", selection: $pace) { ForEach(Cinema.paces, id: \.self) { Text(Prefs.paceText($0)).tag($0) } }
            Toggle("Move slowly across each panel", isOn: $drift).help("Always off while Reduce Motion is on in System Settings.")
            Toggle("Bring characters forward from the background", isOn: $depth).disabled(!drift).help("Panels where it is not clear what is in front are shown as they are.")
        }
    }
}
