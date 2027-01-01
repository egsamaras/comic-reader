import AppKit
import ComicCore

/// Shows one balloon or caption larger, over the page, after a click on it. `PageView` decides when; this finds it, draws it and puts it back.
@MainActor final class Enlarger {
    /// A place on one page that was clicked.
    struct Spot: Equatable {
        let page: Int
        /// Where that page is in the view, and how it is turned there.
        let frame: CGRect, rotation: Rotation
        /// On the page as it is in the file (0...1, y down).
        let point: CGPoint
        /// On screen, for a part of the page.
        func onScreen(_ place: CGRect) -> CGRect {
            let r = rotation.apply(place)
            return CGRect(x: frame.minX + r.minX * frame.width, y: frame.minY + r.minY * frame.height, width: r.width * frame.width, height: r.height * frame.height)
        }
    }
    private struct Shown { let spot: Spot, balloon: Balloon, home: CGRect, place: CGRect }

    /// Covers the view: the page a little darker, and the balloon on top.
    let layer = CALayer()
    /// Shown when the lettering takes long to read, which happens the first time after the app is installed.
    let note = CATextLayer()
    private let shade = CALayer(), card = CALayer(), picture = CALayer()
    private var shown: Shown?
    private var work: Task<Void, Never>?, patience: Task<Void, Never>?
    private var wanted: Spot?

    init() {
        shade.backgroundColor = CGColor(gray: 0, alpha: 0.45)
        card.shadowOpacity = 0.6; card.shadowRadius = 14; card.shadowOffset = CGSize(width: 0, height: 4)
        picture.contentsGravity = .resize; picture.magnificationFilter = .trilinear; picture.minificationFilter = .trilinear
        card.addSublayer(picture)
        layer.addSublayer(shade); layer.addSublayer(card)
        layer.zPosition = 10   // over the selectable text
        layer.isHidden = true
        note.string = "Getting ready to read the lettering…"; note.fontSize = 13; note.alignmentMode = .center
        note.foregroundColor = .white; note.backgroundColor = CGColor(gray: 0.1, alpha: 0.85); note.cornerRadius = 6
        note.zPosition = 10; note.isHidden = true
    }

    static var isOn: Bool { UserDefaults.standard.bool(forKey: Prefs.enlarge) }
    var isShown: Bool { shown != nil }
    var isLooking: Bool { work != nil }
    /// Where the enlarged balloon is, and the page it came from.
    var place: CGRect? { shown?.place }
    var spot: Spot? { shown?.spot ?? wanted }
    var pictureWidth: Int { (picture.contents as! CGImage?)?.width ?? 0 }

    /// Looks for a balloon at a spot, and shows it if there is one. `isCurrent` says whether the page is still where it was.
    func enlarge(_ spot: Spot, in view: CGSize, backing: CGFloat, comic: Comic, image: CGImage, lettering: @escaping () async -> PageWords?, isCurrent: @escaping (Spot) -> Bool) {
        cancel()
        wanted = spot
        patience = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled else { return }
            let at = spot.onScreen(CGRect(origin: spot.point, size: .zero)).origin, size = CGSize(width: 250, height: 20)
            self.quietly {
                self.note.frame = CGRect(origin: CGPoint(x: min(max(at.x - size.width / 2, 10), max(view.width - size.width - 10, 10)), y: at.y > 50 ? at.y - 40 : at.y + 20), size: size)
                self.note.isHidden = false
            }
        }
        work = Task { [weak self] in
            let words = await lettering()
            if !Task.isCancelled { self?.stopWaiting() }
            let balloon = await Self.find(spot, image, words)
            guard let self, !Task.isCancelled else { return }
            self.work = nil; self.wanted = nil
            guard let balloon, isCurrent(spot) else { return }
            let home = spot.onScreen(balloon.place), line = balloon.lineHeight * spot.rotation.apply(spot.frame.size).height
            guard let k = Balloon.zoom(size: home.size, line: line, hasOutline: balloon.hasOutline, in: view), let cut = balloon.cutOut(of: image) else { return }
            self.show(Shown(spot: spot, balloon: balloon, home: home, place: Balloon.enlarged(home, by: k, in: view)), cut, view)
            // At once from the picture on screen, then from one sharp enough for this size.
            let wanted = spot.rotation.apply(spot.frame.size).height * backing * k
            guard wanted > CGFloat(image.height) * 1.1 else { return }
            self.work = Task { [weak self] in
                let sharp = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                    guard let p = (try? comic.source(ofPage: spot.page))?.decode(scale: { min(1, wanted / $0.height) }), p.image.height > image.height else { return nil }
                    return balloon.cutOut(of: p.image)
                }.value
                guard let self, !Task.isCancelled else { return }
                self.work = nil
                if let sharp, self.shown?.spot == spot { self.quietly { self.picture.contents = sharp } }
            }
        }
    }

    private nonisolated static func find(_ spot: Spot, _ image: CGImage, _ words: PageWords?) async -> Balloon? {
        await Task.detached(priority: .userInitiated) { await Lettering.balloon(at: spot.point, in: image, lines: words?.lines.map { spot.rotation.undone.apply($0.place) } ?? [], spot.rotation) }.value
    }

    func cancel() { work?.cancel(); work = nil; wanted = nil; stopWaiting() }
    private func stopWaiting() { patience?.cancel(); patience = nil; quietly { note.isHidden = true } }

    /// Puts the balloon back where it came from.
    func close(animated: Bool = true) {
        cancel()
        guard let s = shown else { return }
        shown = nil
        guard animated else { card.removeAllAnimations(); shade.removeAllAnimations(); quietly { layer.isHidden = true; picture.contents = nil }; return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { if let self, self.shown == nil { self.quietly { self.layer.isHidden = true; self.picture.contents = nil } } } }
        move(s, opening: false)
        CATransaction.commit()
    }

    private func show(_ s: Shown, _ cut: CGImage, _ view: CGSize) {
        shown = s
        quietly {
            layer.frame = CGRect(origin: .zero, size: view); shade.frame = layer.bounds
            card.transform = CATransform3DIdentity
            card.frame = s.place
            picture.setAffineTransform(s.spot.rotation.transform)
            picture.bounds = CGRect(origin: .zero, size: s.spot.rotation.apply(s.place.size))
            picture.position = CGPoint(x: s.place.width / 2, y: s.place.height / 2)
            picture.contents = cut
            layer.isHidden = false
        }
        move(s, opening: true)
    }

    private func move(_ s: Shown, opening: Bool) {
        func run(_ l: CALayer, _ key: String, _ away: Any, _ there: Any) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = opening ? away : l.presentation()?.value(forKeyPath: key) ?? there; a.toValue = opening ? there : away
            a.duration = opening ? 0.24 : 0.18
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            a.fillMode = .forwards; a.isRemovedOnCompletion = opening
            l.add(a, forKey: key)
        }
        if opening { [card, shade].forEach { $0.removeAllAnimations() } }
        run(shade, "opacity", 0.0, 1.0)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return run(card, "opacity", 0.0, 1.0) }
        run(card, "position", CGPoint(x: s.home.midX, y: s.home.midY), CGPoint(x: s.place.midX, y: s.place.midY))
        run(card, "transform.scale", s.home.width / s.place.width, 1.0)
        run(card, "shadowOpacity", 0.0, 0.6)
    }

    private func quietly(_ change: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit() }
}
