import AppKit
import Vision
import ComicCore

/// Cinema mode: the comic plays by itself, panel by panel. `PageView` does the moving; this keeps the time.
extension ReaderModel {
    /// What is kept while a comic plays.
    struct Playback {
        /// Seconds the current step has been on screen, and how long it was last meant to stay.
        var spent: TimeInterval = 0, planned: TimeInterval = 0
        /// How the view moves meanwhile.
        var take = Cinema.Take(still: 0)
        /// The view has started to move across this step.
        var rolling = false
        /// The lettering of pages already read; an inner nil is one that could not be.
        var words: [Int: PageWords?] = [:]
        /// The same put together into balloons.
        var speech: [Int: [Speech]?] = [:]
        var wordsFor: (comic: String, rotation: Rotation)?
        var isReadingWords = false
        /// Pages being read for something other than playing.
        var readings: [Int: Task<PageWords?, Never>] = [:]
        /// Panels taken apart for the depth effect: the current one and the next. `depth` is nil where that would not look right.
        var depths: [(page: Int, part: CGRect, width: Int, depth: Depth?)] = []
        var isSplitting = false
        var ticker: Task<Void, Never>?
        var awake: NSObjectProtocol?
    }
    /// Moving from one panel to the next comes on top of the time it stays.
    static let glide: TimeInterval = 0.7

    func togglePlay() { if isPlaying { pause() } else { play() } }

    func play() {
        guard comic != nil, !isPlaying else { return }
        if edit != nil { toggleEdit() }
        offer = nil; goToText = nil; helpVisible = false; message = nil; peeking = false
        isPlaying = true
        playback.awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Playing a comic")   // nobody touches the Mac meanwhile
        if panelMode { pageView?.refocus(animated: true) } else { togglePanelMode() }
        wakeControls()
        playback.ticker = Task { [weak self] in
            let clock = ContinuousClock()
            var last = clock.now, unseen: TimeInterval = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, self.isPlaying, !Task.isCancelled else { return }
                let now = clock.now, dt = min((now - last) / .seconds(1), 0.25)   // a Mac that was asleep has not been showing anything
                last = now
                // Waits while the window cannot be seen, and stops if that is more than a moment.
                if self.pageView?.window?.occlusionState.contains(.visible) == true { unseen = 0; self.tick(dt) } else { unseen += dt; if unseen > 1.5 { self.pause() } }
            }
        }
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        playback.ticker?.cancel(); playback.ticker = nil
        if let a = playback.awake { ProcessInfo.processInfo.endActivity(a); playback.awake = nil }
        pageView?.settle()
        playback.depths = []
        wakeControls()
    }

    func changePace(faster: Bool) {
        UserDefaults.standard.set(Cinema.pace(Prefs.pace, faster: faster), forKey: Prefs.cinemaPace)
        wakeControls()
    }

    /// A step, or page, has just come on screen: its time starts now.
    func stepShown() {
        playback.spent = 0; playback.rolling = false
        tick(0)
    }

    /// Lets `seconds` of playing time go by.
    func tick(_ seconds: TimeInterval) {
        guard isPlaying else { return }
        if offer != nil || message != nil || goToText != nil || helpVisible || edit != nil { return pause() }
        readWords(); splitPanels()
        // The clock waits for the picture and its panels, however long they take.
        guard steps != nil, let loader, loader.page(page) != nil || loader.hasFailed(page) else { return }
        let take = pageView?.plan() ?? Cinema.Take(still: 5), due = take.seconds + Self.glide
        if !playback.rolling || take != playback.take {
            let starting = !playback.rolling
            if !starting, playback.spent > Self.glide { playback.spent = Self.glide + take.resume(playback.take, at: playback.spent - Self.glide) }
            playback.rolling = true; playback.take = take; playback.planned = due
            pageView?.drift(starting: starting)
        }
        playback.spent += seconds
        if playback.spent >= due {
            next()
            if offer != nil { pause() }   // the end of the comic
        }
    }

    // MARK: Depth

    /// Whether anything moves while playing, and whether what is in front moves more.
    static var moves: Bool { UserDefaults.standard.bool(forKey: Prefs.cinemaDrift) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var hasDepth: Bool { moves && UserDefaults.standard.bool(forKey: Prefs.cinemaDepth) }

    /// The current panel taken apart, once that is done and if it can be.
    var depthOfStep: Depth? {
        guard Self.hasDepth, !closeUp, let i = step.index, let steps, steps.indices.contains(i) else { return nil }
        return playback.depths.first { $0.page == page && $0.part == steps[i] }?.depth
    }

    /// The panel on screen and the one after it, in the order they are needed.
    private var comingPanels: [(page: Int, part: CGRect)] {
        guard let steps else { return [] }
        var all: [(Int, CGRect)] = []
        let i = step.index ?? -1
        if !closeUp { all = [i, i + 1].filter(steps.indices.contains).map { (page, steps[$0]) } }
        if i + 1 >= steps.count, page + 1 < pageCount, case let after = readingSteps(page + 1), !after.closeUp, let first = after.steps?.first { all.append((page + 1, first)) }
        return all
    }

    /// Takes the coming panels apart, one at a time, so that each is ready before its turn.
    private func splitPanels() {
        guard Self.hasDepth, !playback.isSplitting, let comic, let loader else { return }
        let coming = comingPanels
        playback.depths.removeAll { d in !coming.contains { $0.page == d.page && $0.part == d.part } }
        for (n, part) in coming {
            // Waits for the lettering, as balloons have to stay whole; done again if the page has become much sharper.
            guard let image = loader.page(n)?.image, let words = playback.words[n],
                  !playback.depths.contains(where: { $0.page == n && $0.part == part && $0.width * 11 >= image.width * 10 }) else { continue }
            playback.isSplitting = true
            let lines = words?.lines.map { rotation.undone.apply($0.place) }
            Task.detached(priority: n == page ? .userInitiated : .medium) { [weak self] in
                let d = lines.flatMap { Depth.split(image, part: part, lines: $0, subject: Subject.find) }
                await self?.panelSplit(d, n, part, image.width, comic.key)
            }
            return
        }
    }
    private func panelSplit(_ d: Depth?, _ n: Int, _ part: CGRect, _ width: Int, _ key: String) {
        playback.isSplitting = false
        guard isPlaying, comic?.key == key else { return }
        playback.depths.removeAll { $0.page == n && $0.part == part }
        playback.depths.append((n, part, width, d))
        if n == page { pageView?.lift() }
    }

    // MARK: Lettering

    /// The balloons of the current step as shown, or nil while they are not known.
    var speechInStep: [Speech]? {
        guard let known = playback.speech[page], let known, let steps else { return nil }
        if let i = step.index { return Speech.of(known, in: steps.map(rotation.apply), i) }
        // A page without panels is gone through too, if it has balloons. Covers, credits and a page whose panels come next are only looked at.
        let isScene = steps.isEmpty && page > 0 && known.map(\.words).reduce(0, +) <= 150
        return known.map { s in var s = s; s.isRead = s.isRead && s.hasOutline && isScene; return s }
    }

    /// Reads the lettering of this page and the next two, one at a time.
    private func readWords() {
        guard let comic, let loader else { return }
        forgetOldWords(comic.key)
        guard !playback.isReadingWords else { return }
        for n in page..<min(page + 3, pageCount) where playback.speech[n] == nil {
            guard let image = loader.page(n)?.image else { continue }
            playback.isReadingWords = true
            let rotation = rotation, known = playback.words[n]
            Task.detached(priority: n == page ? .userInitiated : .utility) { [weak self] in
                let found = if let known { known } else { await Lettering.readPage(image, rotation) }
                await self?.wordsFound(found, found.map { Lettering.speech($0, in: image, rotation) }, on: n, comic.key, rotation)
            }
            return
        }
    }
    private func forgetOldWords(_ key: String) {
        if playback.wordsFor?.comic != key || playback.wordsFor?.rotation != rotation { playback.words = [:]; playback.speech = [:]; playback.readings = [:]; playback.wordsFor = (key, rotation) }
    }
    /// The lettering of one page, read now if it has not been yet, or if that failed.
    func lettering(on n: Int) async -> PageWords? {
        guard let comic else { return nil }
        forgetOldWords(comic.key)
        if let known = playback.words[n], let known { return known }
        if let reading = playback.readings[n] { return await reading.value }
        guard let image = loader?.page(n)?.image else { return nil }
        let rotation = rotation, reading = Task.detached(priority: .userInitiated) { await Lettering.readPage(image, rotation) }
        playback.readings[n] = reading
        let found = await reading.value
        if playback.wordsFor?.comic == comic.key, playback.wordsFor?.rotation == rotation { playback.words[n] = .some(found); playback.readings[n] = nil }
        return found
    }
    private func wordsFound(_ w: PageWords?, _ s: [Speech]?, on n: Int, _ key: String, _ r: Rotation) {
        playback.isReadingWords = false
        if playback.wordsFor?.comic == key, playback.wordsFor?.rotation == r { playback.words[n] = .some(w); playback.speech[n] = .some(s) }
    }
}

/// Counts the words on a page with the text recognition built into macOS.
enum Lettering {
    static func read(_ image: CGImage, _ r: Rotation) async -> PageWords? {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = false   // only counted, never shown
        guard let found = try? await request.perform(on: image, orientation: r.orientation) else { return nil }
        return PageWords(found.compactMap { o in
            guard let best = o.topCandidates(1).first else { return nil }
            let b = o.boundingBox.cgRect   // measured from the bottom of the page
            return .init(place: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height), words: PageWords.words(in: best.string), isSure: best.confidence > 0.4)
        })
    }

    /// A whole page, and then again in three bands: read in one go, a page with small lettering loses up to a fifth of it.
    static func readPage(_ image: CGImage, _ r: Rotation) async -> PageWords? {
        guard var all = await read(image, r) else { return nil }
        let h = CGFloat(image.height)
        for i in 0..<3 {
            let band = CGRect(x: 0, y: (CGFloat(i) / 3 - 0.05) * h, width: CGFloat(image.width), height: (1.0 / 3 + 0.1) * h).intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
            guard image.height > 600, let cut = image.cropping(to: band), let more = await read(cut, r) else { continue }
            all.add(more.lines.map { l in
                let b = r.undone.apply(l.place)
                return .init(place: r.apply(CGRect(x: b.minX, y: (band.minY + b.minY * band.height) / h, width: b.width, height: b.height * band.height / h)), words: l.words, isSure: l.isSure)
            })
        }
        return all
    }

    /// The lettering put together into balloons, as the page is shown.
    static func speech(_ w: PageWords, in image: CGImage, _ r: Rotation) -> [Speech] {
        Balloon.speech(in: image, lines: w.lines.map { .init(place: r.undone.apply($0.place), words: $0.words, isSure: $0.isSure) }).map { s in var s = s; s.place = r.apply(s.place); return s }
    }

    /// The balloon or caption at a point. Small lettering is often missed when a whole page is read, so if nothing good is found
    /// the part round the point is read again, larger. `lines` and `point` are as in the file (0...1, y down).
    static func balloon(at point: CGPoint, in image: CGImage, lines: [CGRect], _ r: Rotation) async -> Balloon? {
        let first = Balloon.find(in: image, at: point, lines: lines)
        if let first, first.hasOutline { return first }
        let more = await read(near: point, in: image, r).filter { l in
            !lines.contains { let s = $0.intersection(l); return !s.isNull && s.width * s.height > 0.3 * min(l.width * l.height, $0.width * $0.height) }
        }
        guard !more.isEmpty, let second = Balloon.find(in: image, at: point, lines: lines + more) else { return first }
        return second.hasOutline || first == nil ? second : first
    }

    private static func read(near p: CGPoint, in image: CGImage, _ r: Rotation) async -> [CGRect] {
        let w = CGFloat(image.width), h = CGFloat(image.height), side = 0.2 * max(w, h)
        let part = CGRect(x: p.x * w - side, y: p.y * h - side, width: 2 * side, height: 2 * side).intersection(CGRect(x: 0, y: 0, width: w, height: h)).integral
        let k = min(max(1400 / max(part.width, part.height, 1), 1), 3)
        guard part.width > 20, part.height > 20, let cut = image.cropping(to: part), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: Int(part.width * k), height: Int(part.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
        c.interpolationQuality = .high
        c.draw(cut, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        guard let larger = c.makeImage(), let words = await read(larger, r) else { return [] }
        return words.lines.map {
            let b = r.undone.apply($0.place)
            return CGRect(x: (part.minX + b.minX * part.width) / w, y: (part.minY + b.minY * part.height) / h, width: b.width * part.width / w, height: b.height * part.height / h)
        }
    }

    /// The first time an app reads text, macOS takes up to a minute to get ready; afterwards a page takes a fraction of a second.
    /// Done quietly after the app starts, so it is over before anything is played.
    static func prepare() {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(3))
            guard let c = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
            c.textPosition = CGPoint(x: 40, y: 80)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "READY", attributes: [.font: NSFont.boldSystemFont(ofSize: 60)])), c)
            if let image = c.makeImage() { _ = await read(image, .none) }
        }
    }
}
