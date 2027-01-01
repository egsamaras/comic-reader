import AppKit
import Vision
import ComicCore

/// Cinema mode: the comic plays by itself, panel by panel. `PageView` does the moving; this keeps the time.
extension ReaderModel {
    /// What is kept while a comic plays.
    struct Playback {
        /// Seconds the current step has been on screen, and how long it was last meant to stay.
        var spent: TimeInterval = 0, planned: TimeInterval = 0
        /// The view has started to move across this step.
        var rolling = false
        /// The lettering of pages already read; an inner nil is one that could not be.
        var words: [Int: PageWords?] = [:]
        var wordsFor: (comic: String, rotation: Rotation)?
        var isReadingWords = false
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
        readWords()
        // The clock waits for the picture and its panels, however long they take.
        guard steps != nil, let loader, loader.page(page) != nil || loader.hasFailed(page) else { return }
        let due = Cinema.dwell(words: linesInStep.map { $0.map(\.words).reduce(0, +) }, wholePage: step.index == nil, pace: Prefs.pace) + Self.glide
        if !playback.rolling || abs(due - playback.planned) > 0.3 {
            let starting = !playback.rolling
            playback.rolling = true; playback.planned = due
            pageView?.drift(starting: starting)
        }
        playback.spent += seconds
        if playback.spent >= due {
            next()
            if offer != nil { pause() }   // the end of the comic
        }
    }

    // MARK: Lettering

    /// The lettering of the current step as shown, or nil while it is not known.
    var linesInStep: [PageWords.Line]? {
        guard let words = playback.words[page] ?? nil else { return nil }
        let part = step.index.flatMap { i in steps.flatMap { $0.indices.contains(i) ? $0[i] : nil } } ?? Self.wholePage
        return words.lines(in: rotation.apply(part))
    }

    /// Reads the lettering of this page and the next two, one at a time.
    private func readWords() {
        guard let comic, let loader else { return }
        if playback.wordsFor?.comic != comic.key || playback.wordsFor?.rotation != rotation { playback.words = [:]; playback.wordsFor = (comic.key, rotation) }
        guard !playback.isReadingWords else { return }
        for n in page..<min(page + 3, pageCount) where playback.words[n] == nil {
            guard let image = loader.page(n)?.image else { continue }
            playback.isReadingWords = true
            let rotation = rotation
            Task.detached(priority: n == page ? .userInitiated : .utility) { [weak self] in
                let found = await Lettering.read(image, rotation)
                await self?.wordsFound(found, on: n, comic.key, rotation)
            }
            return
        }
    }
    private func wordsFound(_ w: PageWords?, on n: Int, _ key: String, _ r: Rotation) {
        playback.isReadingWords = false
        if playback.wordsFor?.comic == key, playback.wordsFor?.rotation == r { playback.words[n] = .some(w) }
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
            guard let text = o.topCandidates(1).first?.string else { return nil }
            let b = o.boundingBox.cgRect   // measured from the bottom of the page
            return .init(place: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height), words: PageWords.words(in: text))
        })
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
