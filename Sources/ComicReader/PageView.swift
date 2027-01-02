import AppKit
import SwiftUI
import ComicCore

/// One page on screen, with its copy in the loupe and the words shown when it cannot be read.
@MainActor private struct Leaf {
    let page = CALayer(), loupe = CALayer(), notice = CATextLayer()
    init() {
        for l in [page, loupe] {
            l.contentsGravity = .resize
            l.minificationFilter = .trilinear
            l.magnificationFilter = .linear
            l.edgeAntialiasingMask = []   // softened edges would show as a thin line where two pages meet, most of all while moving
        }
        notice.fontSize = 15; notice.alignmentMode = .center; notice.isWrapped = true
        notice.foregroundColor = CGColor(gray: 0.65, alpha: 1); notice.isHidden = true
    }
    func show(_ image: CGImage?) { page.contents = image; loupe.contents = image }
    /// Lays a layer over `frame`, turned; its own bounds stay the shape of the page in the file.
    static func put(_ l: CALayer, over frame: CGRect, _ r: Rotation) {
        l.setAffineTransform(r.transform)
        l.bounds = CGRect(origin: .zero, size: r.apply(frame.size))
        l.position = CGPoint(x: frame.midX, y: frame.midY)
    }
    static func isPut(_ l: CALayer, over frame: CGRect, _ r: Rotation) -> Bool {
        l.position == CGPoint(x: frame.midX, y: frame.midY) && l.bounds.size == r.apply(frame.size)
    }
}

/// Draws the page, or pair of pages, and handles keys, trackpad and drops. AppKit because SwiftUI has no access to
/// gesture phases, key-up events or Core Animation layers.
final class PageView: NSView {
    private let model: ReaderModel
    private var port = Viewport(viewSize: .zero, pageSize: .zero)
    /// Holds the page and the dimming, so both can fade together.
    private let stage = CALayer(), dim = CAShapeLayer(), editor = EditorLayer()
    /// Inside the stage, holding the same things: what moves slowly while a comic plays. The glow lies over all but the current panel.
    private let camera = CALayer(), reliefs = CALayer(), glow = CALayer(), glowPicture = CALayer(), glowHole = CAShapeLayer()
    /// The pages of the sheet on screen; the second is empty unless that is a pair.
    private let leaves = [Leaf(), Leaf()], pages = CALayer(), loupe = CALayer()
    private var sheet = Sheet(0)
    let text = PageText(), enlarger = Enlarger()
    private var shown: (comic: ObjectIdentifier, pages: [Int])?
    private var landing = Viewport.Edge.top
    private var swipe = SwipeTracker()
    private var sharpen: DispatchWorkItem?
    private var spinner: NSProgressIndicator?
    private var loupeOn = false
    private var forward = true

    init(model: ReaderModel) {
        self.model = model
        super.init(frame: .zero)
        let root = CALayer()
        root.isGeometryFlipped = true
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        loupe.masksToBounds = true
        loupe.borderColor = CGColor(gray: 1, alpha: 0.85); loupe.borderWidth = 3
        loupe.isHidden = true
        for l in leaves { pages.addSublayer(l.page); loupe.addSublayer(l.loupe) }
        dim.fillRule = .evenOdd
        dim.fillColor = CGColor(gray: 0, alpha: 1)
        glowHole.fillRule = .evenOdd
        glow.mask = glowHole; glow.opacity = 0
        glow.addSublayer(glowPicture)
        [pages, reliefs, dim, glow].forEach(camera.addSublayer)
        stage.addSublayer(camera)
        ([stage, editor] + leaves.map(\.notice) + [enlarger.layer, enlarger.note, loupe]).forEach(root.addSublayer)
        text.overlays.forEach(addSubview)
        paintBackground()
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged), name: UserDefaults.didChangeNotification, object: nil)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Comic page")
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    func takeKeys() { window?.makeFirstResponder(self) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.backgroundColor = Prefs.backgroundColour
        window.appearance = NSAppearance(named: .darkAqua)
        window.acceptsMouseMovedEvents = true
        DispatchQueue.main.async { self.takeKeys() }
        backingChanged()
        watchClicksOnText()
    }

    // MARK: Layout

    private func backingChanged() {
        let b = window?.backingScaleFactor ?? 2
        port.backing = b
        ([loupe, enlarger.note] + leaves.flatMap { [$0.page, $0.loupe, $0.notice] }).forEach { $0.contentsScale = b }
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); backingChanged(); place(); request() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize != port.viewSize else { return }
        port.viewSize = newSize
        place()
        if model.isPlaying, model.playback.rolling { model.tick(0) }   // plans the moves again
        requestSoon()   // the page stays put; only its sharpness may need to catch up
    }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); change(); CATransaction.commit()
    }

    func place(animated: Bool = false) {
        let hole = holePath, glowing = model.isPlaying ? holeForGlow : hole
        let frames = frames
        let moves = zip(leaves, frames).contains { !Leaf.isPut($0.page, over: $1, sheet.rotation) } || dim.path != hole || glowHole.path != glowing
        if animated, moves, hasPicture { glide(to: frames, hole, glowing) }
        else if moves { (leaves.map(\.page) + standing.map(\.layer) + [dim, glowHole]).forEach { $0.removeAnimation(forKey: "glide") } }
        quietly {
            stage.frame = bounds; dim.frame = bounds; pages.frame = bounds; reliefs.frame = bounds
            camera.bounds = bounds; camera.position = CGPoint(x: bounds.midX, y: bounds.midY)   // it may be enlarged, when it has no frame to set
            glow.frame = bounds; glowHole.frame = bounds; glowHole.path = glowing
            Leaf.put(glowPicture, over: bounds.insetBy(dx: -4, dy: -4), sheet.rotation)
            for (l, f) in zip(leaves, frames) {
                Leaf.put(l.page, over: f, sheet.rotation)
                let over = sheet.isPair ? f : bounds
                l.notice.frame = CGRect(x: over.minX, y: over.midY - 12, width: over.width, height: 48)
            }
            for r in standing { r.put(over: onScreen(r)) }
            dim.path = hole
            dim.opacity = Float(min(max(UserDefaults.standard.double(forKey: Prefs.panelDim), 0), 1))
        }
        text.place(model.edit == nil && !model.isPlaying && !model.shelf.isVisible ? frames : [.zero, .zero])   // out of the way of the mouse while panels are edited or playing, or behind the shelf
        moveLoupe()
        editChanged()
        if let s = enlarger.spot, !isCurrent(s) { enlarger.close(animated: false) }
    }

    private func paintBackground() {
        let c = Prefs.backgroundColour
        let bright = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent > 0.45
        quietly {
            layer?.backgroundColor = c.cgColor; loupe.backgroundColor = c.cgColor
            leaves.forEach { $0.notice.foregroundColor = CGColor(gray: bright ? 0.2 : 0.65, alpha: 1) }
        }
        window?.backgroundColor = c
    }
    private var textWasOn = true

    private var hasPicture: Bool { leaves.contains { $0.page.contents != nil } }

    /// Where the pages go. Two facing pages meet on a whole pixel, so no line of background shows between them.
    private var frames: [CGRect] {
        guard sheet.isPair else { return [port.frame, .zero] }
        var f = sheet.parts.map(port.onScreen)
        func whole(_ x: CGFloat) -> CGFloat { (x * port.backing).rounded() / port.backing }
        if sheet.rotation.isSideways {   // one above the other
            let (a, b) = f[0].minY < f[1].minY ? (0, 1) : (1, 0), seam = whole(f[b].minY)
            f[a].size.height = seam - f[a].minY
            f[b].size.height = f[b].maxY - seam; f[b].origin.y = seam
        } else {
            let (a, b) = f[0].minX < f[1].minX ? (0, 1) : (1, 0), seam = whole(f[b].minX)
            f[a].size.width = seam - f[a].minX
            f[b].size.width = f[b].maxX - seam; f[b].origin.x = seam
        }
        return f
    }

    // MARK: Panels

    /// Everything but the current panel. With no panel lit the hole takes in the whole window, so nothing is dimmed.
    private var holePath: CGPath {
        let p = CGMutablePath()
        p.addRect(bounds.insetBy(dx: -4, dy: -4))
        p.addRect(model.spotlight.map(port.onScreen) ?? port.frame.union(bounds).insetBy(dx: -8, dy: -8))
        return p
    }

    private var animatesPanels: Bool { UserDefaults.standard.bool(forKey: Prefs.panelAnimation) }

    /// Moves smoothly from wherever the page is on screen right now, even halfway through the last move.
    private func glide(to frames: [CGRect], _ hole: CGPath, _ glowing: CGPath) {
        func run(_ layer: CALayer, _ changes: [(String, Any?, Any?)]) {
            let g = CAAnimationGroup()
            g.animations = changes.map { key, from, to in
                let a = CABasicAnimation(keyPath: key)
                a.fromValue = from; a.toValue = to
                return a
            }
            g.duration = model.isPlaying ? ReaderModel.glide : 0.32
            g.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(g, forKey: "glide")
        }
        for (l, f) in zip(leaves, frames) where l.page.contents != nil {
            let now = l.page.presentation() ?? l.page
            run(l.page, [("position", now.position, CGPoint(x: f.midX, y: f.midY)), ("bounds", now.bounds, CGRect(origin: .zero, size: sheet.rotation.apply(f.size)))])
        }
        for r in standing {
            let now = r.layer.presentation() ?? r.layer, to = r.target(onScreen(r))
            run(r.layer, [("position", now.position, to.position), ("transform", now.transform, to.transform)])
        }
        run(dim, [("path", (dim.presentation() ?? dim).path, hole)])
        run(glowHole, [("path", (glowHole.presentation() ?? glowHole).path, glowing)])
    }

    // MARK: Playing

    /// A new page has come up while playing, so the view starts at its first panel instead of moving there.
    private var isFreshPage = false
    private var glowingFor: (page: Int, step: PanelStep)?

    /// As `holePath`, but a whole page also glows, in the space beside it.
    private var holeForGlow: CGPath {
        let p = CGMutablePath()
        p.addRect(bounds.insetBy(dx: -4, dy: -4))
        p.addRect(model.focus.map { port.onScreen($0.part) } ?? bounds)
        return p
    }

    private func transform(_ s: Cinema.Shot) -> CATransform3D { CATransform3DScale(CATransform3DMakeTranslation(s.x, s.y, 0), s.zoom, s.zoom, 1) }

    /// How the view is to move while the current step plays.
    func plan() -> Cinema.Take? {
        guard let focus = model.focus else { return nil }
        let speech = model.speechInStep, isPage = model.step.index == nil
        guard ReaderModel.moves else { return .init(still: Cinema.dwell(words: speech.map { $0.map(\.words).reduce(0, +) }, wholePage: isPage, pace: Prefs.pace)) }
        return Cinema.take(panel: port.onScreen(focus.part).size, view: bounds.size, wholePage: isPage, rightToLeft: model.rightToLeft, pace: Prefs.pace, speech: speech)
    }
    private var take: Cinema.Take { model.playback.take }
    /// How the page is enlarged and moved at this moment, for tests.
    var cameraNow: CATransform3D { camera.presentation()?.transform ?? camera.transform }

    /// Starts the planned moves; `starting` when the step has only just become the current one.
    /// Otherwise it goes on from where it is, for the time that is left.
    func drift(starting: Bool) {
        let total = model.playback.planned, spent = starting ? 0 : min(model.playback.spent, total - 0.1), from = transform(take.views[0].shot)
        // A new page comes up at its first view; within a page the view glides there.
        let jumps = starting && (isFreshPage || !animatesPanels)
        move(camera, from: jumps ? from : camera.presentation()?.transform ?? camera.transform, keys { transform(take.views[$0].shot) }, spent, total)
        if starting { isFreshPage = false; lower(over: ReaderModel.glide) }
        if relief == nil { lift() } else { moveRelief() }
        light()
    }
    /// The planned views as (time, place), counted from when the step became the current one.
    private func keys<V>(_ place: (Int) -> V) -> [(TimeInterval, V)] {
        take.views.enumerated().flatMap { n, v in (v.end > v.start ? [v.start, v.end] : [v.end]).map { (ReaderModel.glide + $0, place(n)) } }
    }
    /// Sends a layer through a plan of (time, place), from where it is `spent` seconds into it.
    private func move(_ l: CALayer, from now: CATransform3D, _ plan: [(TimeInterval, CATransform3D)], _ spent: TimeInterval, _ total: TimeInterval) {
        quietly { l.transform = plan.last!.1 }
        l.add(along("transform", from: now, plan, spent, total), forKey: "drift")
    }
    private func along<V>(_ path: String, from now: V, _ plan: [(TimeInterval, V)], _ spent: TimeInterval, _ total: TimeInterval) -> CAAnimation {
        let keys = [(spent, now)] + plan.filter { $0.0 > spent }
        let a = CAKeyframeAnimation(keyPath: path)
        a.values = keys.map(\.1)
        a.keyTimes = keys.map { NSNumber(value: ($0.0 - spent) / (total - spent)) }
        a.timingFunctions = keys.dropFirst().map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
        a.duration = total - spent
        return a
    }

    // MARK: Depth

    /// The current panel in layers, and those of panels just left, which are on their way out.
    private(set) var relief: Relief?
    private var leaving: [Relief] = []
    private var standing: [Relief] { leaving + [relief].compactMap { $0 } }
    private func onScreen(_ r: Relief) -> CGRect { port.onScreen(sheet.place(r.part, on: r.page)) }

    /// Lays the layers of the current panel over the page, if they are ready. Nothing shows of that: they start as the panel looks.
    func lift() {
        guard model.isPlaying, model.playback.rolling, shown?.pages.contains(model.page) == true, let d = model.depthOfStep else { return }
        if let relief { return quietly { relief.show(d) } }   // now sharper
        // Too late once the view is moving: what is in front would have to jump.
        let spent = model.playback.spent, rests = ReaderModel.glide + take.views[0].end
        guard spent < rests + 0.3 else { return }
        let r = Relief(d, page: model.page, rotation: sheet.rotation)
        relief = r
        quietly { r.put(over: onScreen(r)); reliefs.addSublayer(r.layer) }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0; a.toValue = 1; a.duration = 0.25
        a.beginTime = CACurrentMediaTime() + max(0, ReaderModel.glide - spent); a.fillMode = .backwards   // after the view has come to rest on the panel
        r.layer.add(a, forKey: "fade")
        moveRelief()
    }
    private func moveRelief() {
        guard let r = relief else { return }
        let total = model.playback.planned, spent = min(model.playback.spent, total - 0.1), f = onScreen(r)
        func shot(_ n: Int) -> Cinema.Shot { Cinema.nearer(n, of: take, panel: f.size, lift: r.lift) }
        move(r.front, from: r.front.presentation()?.transform ?? r.front.transform, keys { r.transform(shot($0), on: f) }, spent, total)
        move(r.shadow, from: r.shadow.presentation()?.transform ?? r.shadow.transform, keys { r.shadowTransform(shot($0), on: f) }, spent, total)
        let dark = keys { Relief.darkness(shot($0)) }
        r.shadow.add(along("opacity", from: r.shadow.presentation()?.opacity ?? r.shadow.opacity, dark, spent, total), forKey: "dark")
        quietly { r.shadow.opacity = dark.last!.1 }
    }
    /// Puts what was in front back in its place, and then takes the layers away.
    private func lower(over seconds: TimeInterval) {
        guard let r = relief else { return }
        relief = nil; leaving.append(r)
        func settle(_ l: CALayer, _ path: String, _ from: Any, _ to: Any, _ key: String) {
            let a = CABasicAnimation(keyPath: path)
            a.fromValue = from; a.toValue = to; a.duration = seconds * 0.7; a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            l.add(a, forKey: key)
        }
        let front = r.front.presentation() ?? r.front, shadow = r.shadow.presentation() ?? r.shadow, lay = (front.transform, shadow.transform, shadow.opacity), fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = r.layer.presentation()?.opacity ?? 1; fade.toValue = 0
        fade.duration = seconds * 0.3; fade.beginTime = CACurrentMediaTime() + seconds * 0.7; fade.fillMode = .backwards
        quietly { r.front.transform = CATransform3DIdentity; r.shadow.transform = CATransform3DIdentity; r.shadow.opacity = 0; r.layer.opacity = 0 }
        settle(r.front, "transform", lay.0, CATransform3DIdentity, "drift")
        settle(r.shadow, "transform", lay.1, CATransform3DIdentity, "drift")
        settle(r.shadow, "opacity", lay.2, Float(0), "dark")
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { r.layer.removeFromSuperlayer(); self?.leaving.removeAll { $0 === r } } }
        r.layer.add(fade, forKey: "fade")
        CATransaction.commit()
    }
    private func removeReliefs() { standing.forEach { $0.layer.removeFromSuperlayer() }; relief = nil; leaving = [] }

    /// Fetches the glow for the current step, off the main thread, and fades it in.
    private func light() {
        let page = model.page, step = model.step
        guard glowingFor?.page != page || glowingFor?.step != step, let image = model.loader?.page(page)?.image else { return }
        glowingFor = (page, step)
        let part = step.index.flatMap { i in model.steps.flatMap { $0.indices.contains(i) ? $0[i] : nil } } ?? Sheet.whole
        Task.detached(priority: .userInitiated) { [weak self] in
            let picture = Cinema.glow(of: image, part: part)
            await MainActor.run {
                guard let self, self.model.isPlaying, self.glowingFor?.page == page, self.glowingFor?.step == step else { return }
                self.fade { self.glowPicture.contents = picture; self.glow.opacity = picture == nil ? 0 : 1 }
            }
        }
    }
    private func fade(_ change: () -> Void) { CATransaction.begin(); CATransaction.setAnimationDuration(ReaderModel.glide); change(); CATransaction.commit() }

    /// Playing has stopped: back to the whole panel, standing still.
    func settle() {
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = camera.presentation()?.transform ?? camera.transform; a.toValue = CATransform3DIdentity
        a.duration = 0.35; a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        quietly { camera.transform = CATransform3DIdentity }
        camera.add(a, forKey: "drift")
        fade { glow.opacity = 0 }
        glowingFor = nil; isFreshPage = false
        lower(over: 0.35)
        place(); request(); findText()
    }

    /// Points the window at the panel, or whole page, that the model says is current.
    private func aim() {
        port.rightToLeft = model.rightToLeft
        if let f = model.focus { port.setFocus(f.part, margin: f.margin) }
        else if port.focus != nil { port.setFocus(nil, zoom: model.zoom) }
    }

    func refocus(animated: Bool) {
        aim()
        if shown.map({ $0.pages != model.sheet.pages }) ?? false {   // editing shows one page of a pair by itself
            landing = .top
            request()
            present(slide: 0)
        } else {
            isFreshPage = false
            place(animated: animated && animatesPanels)
            request()
        }
        if model.isPlaying { model.stepShown() }
        announce()
        hidePointerIfReading()
    }

    /// Different pages are now side by side, or no longer are, or they have been turned.
    func sheetsChanged() {
        aim()
        landing = .top
        if model.sheet.rotation != sheet.rotation { shown = nil }   // another shape, so placed afresh
        request()
        present(slide: 0)
    }
    /// Panels of the page beside the current one have been found; get it sharp enough for them.
    func panelsKnown() { request() }

    func editChanged() { quietly { editor.show(model.edit, in: port) } }

    @objc nonisolated private func preferencesChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            paintBackground(); place()
            if PageText.isOn != textWasOn { findText() }
        }
    }

    /// Offers the lettering of whatever is on screen for selection.
    private func findText() {
        textWasOn = PageText.isOn
        if model.isPlaying { return }   // nothing can be selected then; found when it stops
        let textHadKeys = text.overlays.contains { o in (window?.firstResponder as? NSView)?.isDescendant(of: o) ?? false }
        text.show(sheet.pages.map { ($0, model.loader?.page($0)?.image) }, turned: sheet.rotation)
        if textHadKeys, !text.hasSelection { takeKeys() }   // a hidden view would lose them to nobody
    }

    private func announce() {
        var s = model.pageText + " of \(model.pageCount)"
        if model.panelMode, model.step.index != nil { s += ", " + model.stepText.lowercased() }
        setAccessibilityValue(s)
    }

    // MARK: Loading

    private var display: PageLoader.Display {
        var panels: [Int: [CGRect]]?
        if model.panelMode, model.edit == nil {
            panels = [:]
            for p in model.sheet.pages { panels![p] = p == model.page ? model.steps : model.readingSteps(p).steps }
        }
        return .init(viewSize: port.viewSize, backing: port.backing, mode: model.edit == nil ? model.fitMode : .page, zoom: port.focus == nil ? model.zoom : port.zoom,
                     boost: loupeOn ? Self.loupePower : model.isPlaying ? Cinema.closest : 1, panels: panels)
    }
    private func request() { model.loader?.focus(on: model.sheet, nearby: model.nearby(forward: forward), display: display) }
    private func requestSoon() {
        sharpen?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.request() }
        sharpen = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }

    func comicChanged(at edge: Viewport.Edge) {
        landing = edge; forward = edge != .bottom
        shown = nil
        text.clear()
        port.setMode(model.fitMode, zoom: model.zoom)
        aim()
        request()
        present(slide: 0)
        takeKeys()
    }

    func pageChanged(forward f: Bool, animated: Bool, landAtBottom: Bool) {
        forward = f
        landing = landAtBottom ? .bottom : .top
        aim()
        request()
        present(slide: animated && UserDefaults.standard.bool(forKey: Prefs.swipeAnimation) ? (f != model.rightToLeft ? 1 : -1) : 0)
        hidePointerIfReading()
    }

    func pageReady() { present(slide: 0) }

    func fitChanged() {
        port.setMode(model.fitMode, zoom: model.zoom)
        place(); request()
    }

    /// Puts the best available version of the current page on screen: the real one, else its thumbnail, else nothing.
    /// A stale page is never left up.
    private func present(slide: CGFloat) {
        guard let comic = model.comic, let loader = model.loader else { return }
        sheet = model.sheet
        let isNew = shown?.pages != sheet.pages || shown?.comic != ObjectIdentifier(comic)
        let ready = sheet.pages.map(loader.page)
        let images = zip(sheet.pages, ready).map { $1?.image ?? model.thumbnails?.cached($0) }
        let failed = zip(sheet.pages, ready).map { $1 == nil && loader.hasFailed($0) }
        let first = images.lazy.compactMap { $0 }.first
        // A thumbnail stands in at the previous page's height until the real size is known.
        let real = sheet.isPair ? sheet.canvas : ready[0].map { sheet.rotation.apply($0.pageSize) } ?? sheet.canvas
        let size = real ?? first.map { i in
            let height = port.pageSize.height > 0 ? port.pageSize.height : 3000
            let s = sheet.rotation.apply(CGSize(width: i.width, height: i.height))
            return CGSize(width: height * s.width / s.height, height: height)
        }

        // In panel mode a new page fades in at its first panel: sliding a zoomed-in page says nothing about where you are.
        let slide = model.panelMode ? 0 : slide
        if model.panelMode, isNew, shown != nil, animatesPanels {
            let fade = CATransition()
            fade.duration = model.isPlaying ? ReaderModel.glide : 0.15
            stage.add(fade, forKey: "fade")
        }
        if isNew, model.isPlaying {
            camera.removeAnimation(forKey: "drift")
            quietly { camera.transform = CATransform3DIdentity }
            isFreshPage = true
        }
        if slide != 0, isNew, hasPicture { slideOut(slide) }
        quietly {
            if isNew { removeReliefs() }
            if let size, first != nil || sheet.isPair, isNew || sizeIsGuess {
                port.show(pageSize: size, zoom: port.focus == nil ? model.zoom : 1, at: isNew || !movedSinceShown ? landing : .keep)
            }
            for (i, l) in leaves.enumerated() {
                l.show(i < images.count ? images[i] : nil)
                l.notice.isHidden = !(i < failed.count && failed[i])
                if i < failed.count { l.notice.string = "Page \(sheet.pages[i] + 1) is damaged and cannot be shown" }
            }
            if first != nil {
                shown = (ObjectIdentifier(comic), sheet.pages)
                sizeIsGuess = real == nil
                if isNew { movedSinceShown = false }
            } else {
                shown = nil; sizeIsGuess = false
            }
        }
        place()
        if slide != 0, isNew, first != nil { slideIn(slide) }
        findText()
        spin(zip(ready, failed).contains { $0 == nil && !$1 })
        announce()
        if model.isPlaying { if isNew { model.stepShown() } else { model.tick(0) } }
    }
    private var sizeIsGuess = false, movedSinceShown = false

    private func spin(_ on: Bool) {
        if on, spinner == nil {
            let s = NSProgressIndicator()
            s.style = .spinning; s.controlSize = .small; s.isDisplayedWhenStopped = false
            spinner = s
            // Only appears when a page is genuinely slow.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak s] in
                guard let self, let s, s === self.spinner else { return }
                s.frame = CGRect(x: self.bounds.midX - 8, y: self.bounds.midY - 8, width: 16, height: 16)
                s.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
                self.addSubview(s); s.startAnimation(nil)
            }
        } else if !on { spinner?.removeFromSuperview(); spinner = nil }
    }

    // MARK: Swipe animation

    private func slideOut(_ direction: CGFloat) {
        let old = CALayer()
        quietly {
            old.frame = bounds
            for l in leaves where l.page.contents != nil {
                let copy = CALayer()
                copy.contents = l.page.contents; copy.contentsGravity = .resize
                copy.setAffineTransform(l.page.affineTransform()); copy.bounds = l.page.bounds; copy.position = l.page.position
                old.addSublayer(copy)
            }
            camera.insertSublayer(old, below: pages)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { old.removeFromSuperlayer() }
        old.add(move(from: 0, to: -direction * bounds.width), forKey: "slide")
        CATransaction.commit()
    }
    private func slideIn(_ direction: CGFloat) { pages.add(move(from: direction * bounds.width, to: 0), forKey: "slide") }
    private func move(from: CGFloat, to: CGFloat) -> CAAnimation {
        let a = CABasicAnimation(keyPath: "transform.translation.x")
        a.fromValue = from; a.toValue = to; a.duration = 0.22
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        a.fillMode = .forwards; a.isRemovedOnCompletion = to == 0
        return a
    }

    // MARK: Trackpad

    override func scrollWheel(with event: NSEvent) {
        guard model.comic != nil else { return }
        if event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 { enlarger.close(animated: false) }
        // The swipe that stops a playing comic does nothing else, all the way to its end.
        if model.isPlaying {
            if abs(event.scrollingDeltaX) + abs(event.scrollingDeltaY) > 1 { model.pause(); isSpent = !event.phase.isEmpty }
            return
        }
        if event.phase.contains(.began) || event.phase.isEmpty && event.momentumPhase.isEmpty { isSpent = false }
        if isSpent { return }
        let speed = UserDefaults.standard.double(forKey: Prefs.scrollSpeed)
        let line: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        let dx = event.scrollingDeltaX * line, dy = event.scrollingDeltaY * line

        // Sideways is a page turn unless the page is wider than the window, when it has to pan.
        if !port.overflowsX, event.momentumPhase.isEmpty, !event.phase.isEmpty {
            swipe.threshold = 60 / max(0.1, UserDefaults.standard.double(forKey: Prefs.swipeSensitivity))
            let phase: SwipeTracker.Phase = event.phase.contains(.began) ? .began : event.phase.isDisjoint(with: [.ended, .cancelled]) ? .changed : .ended
            if let turn = swipe.feed(phase, dx: dx, dy: dy) {
                sideways(right: turn == .fromRight, animated: true)
                return
            }
        }
        if swipe.isHorizontal, !port.overflowsX { return }
        guard port.overflowsX || port.overflowsY else { return }
        pan(dx * speed, dy * speed)
    }

    private var isSpent = false

    private func pan(_ dx: CGFloat, _ dy: CGFloat) {
        port.pan(dx: dx, dy: dy)
        movedSinceShown = true
        place()
    }

    override func magnify(with event: NSEvent) {
        if event.phase.contains(.began) { pinch = 0; pinchDone = false }
        if model.isPlaying { model.pause(); pinchDone = true; return }
        if pinchDone || model.edit != nil { return }
        // Pinching out past the panel shows the whole page, and pinching in goes back to the panel.
        if model.canPeek, model.peeking || (port.zoom <= 1.001 && event.magnification < 0) {
            pinch += event.magnification
            if model.peeking ? pinch > 0.12 : pinch < -0.12 { pinchDone = true; model.togglePeek() }
            return
        }
        zoom(1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }
    private var pinch: CGFloat = 0, pinchDone = false

    /// Two-finger double tap: zoom to where you tapped, or back out.
    override func smartMagnify(with event: NSEvent) {
        if model.edit != nil { return }
        if model.isPlaying { return model.pause() }
        if model.canPeek { return model.togglePeek() }
        if abs(port.zoom - 1) > 0.01 { model.setFit(model.fitMode) } else { zoom(2.2, at: convert(event.locationInWindow, from: nil)) }
    }

    func zoomFromKeyboard(_ factor: CGFloat) { zoom(factor, at: CGPoint(x: bounds.midX, y: bounds.midY)) }

    private func zoom(_ factor: CGFloat, at point: CGPoint) {
        guard model.comic != nil, model.edit == nil else { return }
        model.pause()
        port.zoom(by: factor, at: point)
        movedSinceShown = true
        if port.focus == nil { model.zoomChanged(to: port.zoom) }   // a closer look at one panel is not remembered
        place(); requestSoon()
    }

    // MARK: Loupe

    var pointerForTesting: CGPoint?
    var viewport: Viewport { port }
    private static let loupePower: CGFloat = 2.5, loupeRadius: CGFloat = 150

    private func setLoupe(_ on: Bool) {
        guard on != loupeOn, !on || model.edit == nil, !on || hasPicture else { return }
        loupeOn = on
        if on { enlarger.close() }
        quietly { loupe.isHidden = !on }
        if on { moveLoupe(); request(); NSCursor.crosshair.set() } else { requestSoon(); NSCursor.arrow.set() }
    }

    private func moveLoupe() {
        guard loupeOn, let window else { return }
        let p = pointerForTesting ?? convert(window.mouseLocationOutsideOfEventStream, from: nil), r = Self.loupeRadius, k = Self.loupePower
        quietly {
            loupe.frame = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
            loupe.cornerRadius = r
            for (l, f) in zip(leaves, frames) {
                Leaf.put(l.loupe, over: CGRect(x: r - (p.x - f.minX) * k, y: r - (p.y - f.minY) * k, width: f.width * k, height: f.height * k), sheet.rotation)
            }
        }
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        model.wakeControls(); moveLoupe(); readAhead()
        if let edit = model.edit { cursor(for: edit.grip(at: onPage(event), reach: reach)).set() }
    }
    /// The mouse belongs to the text only right on top of it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if model.shelf.isVisible { return nil }   // clicks and swipes are for the shelf, not for the comic behind it
        let hit = super.hitTest(point)
        if hit != nil, enlarger.isShown { return self }
        guard let hit, hit !== self, text.overlays.contains(where: { hit.isDescendant(of: $0) }) else { return hit }
        return model.edit == nil && !loupeOn && text.isText(at: convert(point, from: superview)) ? hit : self
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil), hadSelection = text.hasSelection
        // A click puts an enlarged balloon back. Beside it, the same click can enlarge another.
        press = event.clickCount == 1 && !hadSelection && !model.isPlaying && enlarger.place?.contains(p) != true ? p : nil
        enlarger.close()
        text.deselect()
        takeKeys(); model.wakeControls()
        if model.isPlaying { return model.pause() }
        if model.edit != nil { model.editing { $0.press(onPage(event), reach: reach) } }
    }
    override func mouseUp(with event: NSEvent) {
        if model.edit != nil { return model.editing { $0.release() } }
        if let p = press, isClick(from: p, event) { enlarge(at: p) }
        press = nil
    }

    // MARK: Enlarging a balloon

    /// Where the mouse went down, while that may still turn out to be a click.
    private var press: CGPoint?
    private func isClick(from p: CGPoint, _ event: NSEvent) -> Bool {
        let q = convert(event.locationInWindow, from: nil)
        return hypot(q.x - p.x, q.y - p.y) < 4
    }
    private var canEnlarge: Bool {
        Enlarger.isOn && model.comic != nil && !model.isPlaying && model.edit == nil && model.offer == nil && model.goToText == nil && !model.helpVisible && model.message == nil && !model.shelf.isVisible && !loupeOn
    }

    /// Enlarges the balloon or caption at a point of the view, if there is one.
    func enlarge(at p: CGPoint) {
        let frames = frames
        guard canEnlarge, let comic = model.comic, let i = sheet.pages.indices.first(where: { frames[$0].contains(p) }), let image = model.loader?.page(sheet.pages[i])?.image else { return }
        let f = frames[i], n = sheet.pages[i], onScreen = CGRect(x: (p.x - f.minX) / f.width, y: (p.y - f.minY) / f.height, width: 0, height: 0)
        let spot = Enlarger.Spot(page: n, frame: f, rotation: sheet.rotation, point: sheet.rotation.undone.apply(onScreen).origin)
        enlarger.enlarge(spot, in: bounds.size, backing: port.backing, comic: comic, image: image, lettering: { [model] in await model.lettering(on: n) },
                         isCurrent: { [weak self] in self?.isCurrent($0) == true && self?.model.comic === comic })
    }
    /// Whether that page is still just where it was, with nothing in front of it.
    private func isCurrent(_ s: Enlarger.Spot) -> Bool {
        guard canEnlarge, sheet.rotation == s.rotation, shown?.pages == sheet.pages, let i = sheet.pages.firstIndex(of: s.page) else { return false }
        return frames[i] == s.frame
    }

    /// Someone using the mouse may click a balloon, so the lettering is read by then. Reading with the keys alone never costs this.
    private func readAhead() {
        guard canEnlarge, let n = sheet.pages.first(where: { model.loader?.page($0) != nil && model.playback.words[$0] == nil && model.playback.readings[$0] == nil }) ?? nil, readAheadFor != n else { return }
        readAheadFor = n
        Task { [model] in _ = await model.lettering(on: n) }
    }
    private var readAheadFor: Int?

    /// On the lettering itself the mouse belongs to the selectable text. A plain click there is for the balloon all the same;
    /// a drag, or a double click on a word, still selects.
    private func watchClicksOnText() {
        guard clicks == nil else { return }
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window else { return event }
            return self.pressed(event, in: window) { window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: $0, inMode: .eventTracking, dequeue: $1) }
        }
    }
    /// Returns the event if it is for someone else. `next` looks at the next event of the mouse, or takes it.
    func pressed(_ event: NSEvent, in window: NSWindow, next: (Date, Bool) -> NSEvent?) -> NSEvent? {
        enlarger.cancel()
        if event.clickCount > 1 { enlarger.close(animated: false); return event }
        guard canEnlarge, !enlarger.isShown, !text.hasSelection, event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
              let hit = window.contentView?.hitTest(window.contentView?.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow), text.overlays.contains(where: { hit.isDescendant(of: $0) }) else { return event }
        let p = convert(event.locationInWindow, from: nil), limit = Date(timeIntervalSinceNow: 0.25)
        // Waits, briefly, to see which it is. The finger always shakes a little.
        while let e = next(limit, false) {
            guard isClick(from: p, e) else { return event }
            _ = next(limit, true)
            if e.type == .leftMouseUp { takeKeys(); model.wakeControls(); enlarge(at: p); return nil }
        }
        return event
    }
    private var clicks: Any?

    private func onPage(_ event: NSEvent) -> CGPoint { port.onPage(convert(event.locationInWindow, from: nil)) }
    /// How close to a handle counts as on it, as a fraction of the page.
    private var reach: CGSize { CGSize(width: 10 / max(port.frame.width, 1), height: 10 / max(port.frame.height, 1)) }
    private func cursor(for grip: PanelEdit.Edges?) -> NSCursor {
        guard let grip else { return .crosshair }
        if grip == .all { return .openHand }
        let at: NSCursor.FrameResizePosition = switch grip {
        case .left: .left
        case .right: .right
        case .top: .top
        case .bottom: .bottom
        case [.left, .top]: .topLeft
        case [.right, .top]: .topRight
        case [.left, .bottom]: .bottomLeft
        default: .bottomRight
        }
        return .frameResize(position: at, directions: .all)
    }

    override func mouseDragged(with event: NSEvent) {
        if model.edit != nil { return model.editing { $0.drag(to: onPage(event)) } }
        if let p = press, !isClick(from: p, event) { press = nil }
        if port.overflowsX || port.overflowsY { pan(event.deltaX, event.deltaY) }
    }

    func hidePointerIfReading() {
        guard let window, window.styleMask.contains(.fullScreen), window.isKeyWindow, !loupeOn, !model.shelf.isVisible else { return }
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // With Option, letters such as "é" are typed, which the bookshelf can use.
        guard mods.isDisjoint(with: model.shelf.isVisible ? [.command, .control] : [.command, .control, .option]) else { return super.keyDown(with: event) }
        let shift = mods.contains(.shift)
        // Holding a key down stops at the end of a comic instead of running on into the next one.
        if event.isARepeat, model.offer != nil || keyIsSpent { return }
        keyIsSpent = false
        if model.shelf.isVisible { if !shelfKey(event) { super.keyDown(with: event) }; return }
        if model.isPlaying, playKey(event) { return }
        // Any key puts an enlarged balloon back; Esc does nothing more.
        if enlarger.isShown, event.charactersIgnoringModifiers == "\u{1b}" { return enlarger.close() }
        enlarger.close(animated: false)
        if model.goToText != nil, typePageNumber(event) { return }
        if model.edit != nil, editKey(event) { return }
        if shift, let key = event.specialKey, [.leftArrow, .rightArrow, .upArrow, .downArrow].contains(key) {
            let s: CGFloat = 80
            switch key {
            case .leftArrow: pan(s, 0)
            case .rightArrow: pan(-s, 0)
            case .upArrow: pan(0, s)
            default: pan(0, -s)
            }
            return
        }
        switch event.specialKey {
        case .rightArrow: return sideways(right: true)
        case .leftArrow: return sideways(right: false)
        case .pageDown: return model.turn(1)   // a whole page at a time, even in panel mode
        case .pageUp: return model.turn(-1)
        case .downArrow: return port.overflowsY ? pan(0, -80) : model.next()
        case .upArrow: return port.overflowsY ? pan(0, 80) : model.previous()
        case .home: return model.go(to: 0)
        case .end: return model.go(to: model.pageCount - 1)
        case .carriageReturn, .enter: return model.offer != nil ? model.acceptOffer() : ()
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case " ": space(back: shift)
        case "\u{1b}" where text.hasSelection: text.deselect()
        case "\u{1b}": if !model.dismiss(), window?.styleMask.contains(.fullScreen) == true { window?.toggleFullScreen(nil) }
        case "f": if !event.isARepeat { window?.toggleFullScreen(nil) }
        case "t": if !event.isARepeat { model.stripVisible.toggle() }
        case "g": model.askForPage()
        case "p": if !event.isARepeat { model.togglePanelMode() }
        case "c": if !event.isARepeat { model.togglePlay() }
        case "b": if !event.isARepeat { model.showShelf() }
        case "z": if !event.isARepeat { model.togglePeek() }
        case "e": if !event.isARepeat { model.toggleEdit() }
        case "d": if !event.isARepeat { model.toggleDouble() }
        case "s": if !event.isARepeat { model.shiftPairs() }
        case "l": if !event.isARepeat { setLoupe(true) }
        case "m": if !event.isARepeat { model.toggleDirection() }
        case "r": if !event.isARepeat { model.rotate(shift ? -1 : 1) }
        case "?", "/": model.helpVisible.toggle()
        case "+", "=": model.zoomStep(in: true)
        case "-": model.zoomStep(in: false)
        case "0": model.setFit(model.fitMode)
        case "1": model.setFit(.page)
        case "2": model.setFit(.height)
        case "3": model.setFit(.width)
        case "4": model.setFit(.actual)
        default: super.keyDown(with: event)
        }
    }

    /// While the bookshelf is in front, no key reaches the comic behind it.
    private func shelfKey(_ event: NSEvent) -> Bool {
        let shelf = model.shelf
        func open() {
            switch shelf.selected.flatMap(shelf.item) {
            case .comic(let c): keyIsSpent = true; model.openFromShelf(c)
            case .title(let t): if !event.isARepeat { keyIsSpent = true; shelf.open(t) }
            case nil: break
            }
        }
        switch event.specialKey {
        case .rightArrow: shelf.select(.right); return true
        case .leftArrow: shelf.select(.left); return true
        case .upArrow: shelf.select(.up); return true
        case .downArrow: shelf.select(.down); return true
        case .carriageReturn, .enter: if model.message != nil { model.message = nil } else { open() }; return true
        default: break
        }
        switch event.characters {
        case " " where shelf.search.isEmpty: open()
        case "?" where shelf.search.isEmpty: model.helpVisible.toggle()
        case "\u{7f}": if !shelf.search.isEmpty { shelf.find(event.modifierFlags.contains(.option) ? "" : String(shelf.search.dropLast())) }
        case "\u{1b}":
            if model.message != nil { model.message = nil } else if model.helpVisible { model.helpVisible = false }
            else if shelf.endSearch() || shelf.closeTitle() {} else if model.comic != nil { model.closeShelf() } else if window?.styleMask.contains(.fullScreen) == true { window?.toggleFullScreen(nil) }
        // Whatever else is typed looks for a comic.
        case let typed? where !typed.isEmpty && typed.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }:
            if !model.helpVisible, model.message == nil, !shelf.folders.items.isEmpty { shelf.find(shelf.search + typed) }
        default: return false
        }
        return true
    }

    /// Any key pauses a playing comic and does nothing else, apart from the few that are useful while it plays.
    private func playKey(_ event: NSEvent) -> Bool {
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "f", "t": return false
        case ",", "<": model.changePace(faster: false)
        case ".", ">": model.changePace(faster: true)
        default: model.pause(); keyIsSpent = true   // held down, it must not go on to turn pages
        }
        return true
    }
    private var keyIsSpent = false

    /// While "Go to page" is open the number keys type a number instead of changing the fit.
    private func typePageNumber(_ event: NSEvent) -> Bool {
        guard let typed = model.goToText else { return false }
        switch event.specialKey {
        case .carriageReturn, .enter: model.submitGoTo(); return true
        case .delete, .backspace: model.goToText = String(typed.dropLast()); return true
        default: break
        }
        guard let c = event.characters, c.count == 1 else { return false }
        if ("0"..."9").contains(c) { if typed.count < 5 { model.goToText = typed + c }; return true }
        return c != "\u{1b}"   // Esc closes it; other keys do nothing meanwhile
    }

    /// Keys that mean something else, or nothing, while panels are being edited. The rest (page turning, go to page, full screen) work as usual.
    private func editKey(_ event: NSEvent) -> Bool {
        guard let edit = model.edit, model.offer == nil else { return false }
        switch event.specialKey {
        case .delete, .backspace, .deleteForward: model.editing { $0.deleteSelected() }; return true
        case .carriageReturn, .enter:
            if model.editSource == .unsure, !edit.panels.isEmpty { model.acceptPanels() } else { model.toggleEdit() }
            return true
        default: break
        }
        guard let c = event.charactersIgnoringModifiers?.lowercased(), c.count == 1 else { return false }
        switch c {
        case "1"..."9": model.editing { $0.moveSelected(toPlace: Int(c)!) }
        case "[", "]": if let i = edit.selected { model.editing { $0.moveSelected(toPlace: i + 1 + (c == "]" ? 1 : -1)) } }
        case "0", "+", "=", "-", "l", "p", "z", "d", "s", "r", "m", "c", "b", " ": break
        default: return false
        }
        return true
    }

    /// Towards one side of the page, which is on or back depending on the way the comic is read.
    private func sideways(right: Bool, animated: Bool = false) {
        if right != model.rightToLeft { model.next(animated: animated) } else { model.previous(animated: animated) }
    }

    private func space(back: Bool) {
        if model.offer == nil, !model.panelMode, port.scrollScreen(down: !back) { movedSinceShown = true; place(); return }
        if back { model.previous(landAtBottom: true) } else { model.next() }
    }

    override func keyUp(with event: NSEvent) {
        if event.charactersIgnoringModifiers?.lowercased() == "l" { setLoupe(false) }
    }
    override func resignFirstResponder() -> Bool { setLoupe(false); return super.resignFirstResponder() }

    // MARK: Drag and drop

    private func dropped(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first { Neighbours.isComic($0) || $0.hasDirectoryPath || ["zip", "pdf"].contains($0.pathExtension.lowercased()) }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropped(sender) == nil ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = dropped(sender) else { return false }
        if model.shelf.isVisible { _ = model.droppedOnShelf([url]) } else { model.open(url) }
        window?.makeKeyAndOrderFront(nil); NSApp.activate()
        return true
    }
}

struct PageSurface: NSViewRepresentable {
    let model: ReaderModel
    func makeNSView(context: Context) -> PageView {
        let v = PageView(model: model)
        model.pageView = v
        if model.comic != nil { v.comicChanged(at: .top) }
        return v
    }
    func updateNSView(_ v: PageView, context: Context) {}
}
