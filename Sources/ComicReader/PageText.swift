import AppKit
import VisionKit
import ComicCore

/// Makes the lettering on the pages on screen selectable, using the text recognition built into macOS.
/// Pages are read only once they have been on screen for a moment, so turning pages is never slowed down.
@MainActor final class PageText: NSObject, @MainActor ImageAnalysisOverlayViewDelegate {
    /// One for each page of a pair, laid exactly over it.
    let overlays = [ImageAnalysisOverlayView(), ImageAnalysisOverlayView()]
    private var known: [(page: Int, rotation: Rotation, width: Int, text: ImageAnalysis)] = []
    private var shown: [Int] = [], rotation = Rotation.none
    private var waiting: Task<Void, Never>?
    static let analyzer = ImageAnalyzer()
    static let delay = Duration.milliseconds(500)

    override init() {
        super.init()
        for o in overlays {
            o.preferredInteractionTypes = .textSelection
            o.isSupplementaryInterfaceHidden = true   // no Live Text button over the art
            o.delegate = self
            o.isHidden = true
        }
    }

    static var isOn: Bool { ImageAnalyzer.isSupported && UserDefaults.standard.bool(forKey: Prefs.selectText) }

    /// Forgets everything, for a different comic.
    func clear() { known = []; show([], turned: .none) }

    func show(_ pages: [(number: Int, image: CGImage?)], turned r: Rotation) {
        waiting?.cancel()
        let numbers = pages.map(\.number)
        let isNew = numbers != shown || r != rotation
        shown = numbers; rotation = r
        for (i, o) in overlays.enumerated() {
            let text = Self.isOn && i < pages.count ? known.first { $0.page == pages[i].number && $0.rotation == r }?.text : nil
            if isNew || text == nil { o.resetSelection() }
            if o.analysis !== text { o.analysis = text }
            o.isHidden = text == nil
        }
        guard Self.isOn else { return }
        // A page is read again when a clearly sharper picture of it arrives, unless it was sharp enough already.
        let work = pages.compactMap { p in p.image.map { (p.number, $0) } }.filter { n, image in
            known.first { $0.page == n && $0.rotation == r }.map { $0.width < 1400 && Double(image.width) > Double($0.width) * 1.4 } ?? true
        }
        guard !work.isEmpty else { return }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: Self.delay)
            for (n, image) in work {
                if Task.isCancelled { return }
                guard let text = await Self.read(image, r) else { continue }
                guard let self, !Task.isCancelled else { return }
                self.known.removeAll { $0.page == n && $0.rotation == r }
                self.known.append((n, r, image.width, text))
                if self.known.count > 12 { self.known.removeFirst() }
                if let i = self.shown.firstIndex(of: n), !self.overlays[i].hasActiveTextSelection { self.overlays[i].analysis = text; self.overlays[i].isHidden = false }
            }
        }
    }

    /// "No text" is checked once more before it is believed: it has been seen, rarely, on a page that has some.
    private static func read(_ image: CGImage, _ r: Rotation) async -> ImageAnalysis? {
        func once() async -> ImageAnalysis? { try? await analyzer.analyze(image, orientation: r.orientation, configuration: .init([.text])) }
        let first = await once()
        if first?.hasResults(for: .text) == true { return first }
        try? await Task.sleep(for: .milliseconds(400))
        return Task.isCancelled ? first : await once() ?? first
    }

    func place(_ frames: [CGRect]) { for (o, f) in zip(overlays, frames) where o.frame != f { o.frame = f; o.setContentsRectNeedsUpdate() } }
    func deselect() { overlays.forEach { if $0.hasActiveTextSelection { $0.resetSelection() } } }
    var hasSelection: Bool { overlays.contains { $0.hasActiveTextSelection } }

    /// Whether a point (in the page view) is on lettering. Everywhere else the mouse keeps its usual meaning.
    func isText(at p: CGPoint) -> Bool {
        // The overlay's own coordinates run upwards, but it wants this point measured from its top left.
        overlays.contains { !$0.isHidden && $0.frame.contains(p) && $0.hasInteractiveItem(at: CGPoint(x: p.x - $0.frame.minX, y: p.y - $0.frame.minY)) }
    }

    /// Keys go on to the page view, so arrows still turn pages while something is selected. Copy comes from the menu.
    func overlayView(_ overlayView: ImageAnalysisOverlayView, shouldHandleKeyDownEvent event: NSEvent) -> Bool { false }
}
