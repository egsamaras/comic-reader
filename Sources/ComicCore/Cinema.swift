import Foundation
import CoreGraphics

/// Playing a comic by itself: how long each panel stays, how the view moves across it, and the glow around it. Pure arithmetic.
public enum Cinema {
    // MARK: How long

    /// Speeds to choose from; 1 is meant for comfortable reading.
    public static let paces: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2]
    public static func pace(_ now: Double, faster: Bool) -> Double {
        faster ? paces.first { $0 > now + 0.01 } ?? paces.last! : paces.last { $0 < now - 0.01 } ?? paces.first!
    }

    /// A moment to take in the picture, then about 170 words a minute: capitals in balloons read slower than a book.
    /// A panel that is followed along its length needs longer, as its lettering is only read while the view is still.
    static func look(wholePage: Bool, followed: Bool = false) -> Double { wholePage ? 3.5 : followed ? 4 : 2.5 }
    /// For the eye to find the lettering.
    static let settle = 0.4
    static let perWord = 1 / 2.8

    /// Seconds a step stays on screen. `words` is nil while the lettering has not been read: then an average panel is assumed.
    /// A whole page full of words is nearly always credits or a summary, which few want to sit through.
    public static func dwell(words: Int?, wholePage: Bool, followed: Bool = false, pace: Double) -> TimeInterval {
        min(look(wholePage: wholePage, followed: followed) + Double(words ?? 12) * perWord, wholePage ? 20 : 60) / max(pace, 0.1)
    }

    // MARK: Movement

    /// Where the view is: everything enlarged about the middle of the window, then moved.
    public struct Shot: Equatable, Sendable {
        public var zoom: CGFloat, x: CGFloat, y: CGFloat
        public init(zoom: CGFloat = 1, x: CGFloat = 0, y: CGFloat = 0) { self.zoom = zoom; self.x = x; self.y = y }
        public static let still = Shot()
        public func apply(_ r: CGRect, in view: CGSize) -> CGRect {
            CGRect(x: view.width / 2 + (r.minX - view.width / 2) * zoom + x, y: view.height / 2 + (r.minY - view.height / 2) * zoom + y, width: r.width * zoom, height: r.height * zoom)
        }
    }

    /// Nothing is ever enlarged more than this, so pages are decoded sharp enough for it.
    public static let mostZoom: CGFloat = 1.5

    /// How a panel is shown: the first view held for a while, then moved to the last, which is held until the end. Times are in seconds.
    public struct Take: Equatable, Sendable {
        public var from = Shot.still, to = Shot.still
        public var holdFirst: TimeInterval = 0, holdLast: TimeInterval = 0
        public init(from: Shot = .still, to: Shot = .still, holdFirst: TimeInterval = 0, holdLast: TimeInterval = 0) { self.from = from; self.to = to; self.holdFirst = holdFirst; self.holdLast = holdLast }
    }

    /// Whether a panel is so much longer than the window that the view goes along it.
    public static func isFollowed(panel: CGSize, view: CGSize) -> Bool {
        guard panel.width > 0, panel.height > 0, view.width > 0, view.height > 0 else { return false }
        let across = view.width / panel.width, down = view.height / panel.height
        return max(across, down) > 1.25 * min(across, down)
    }

    /// Plans the view of a panel that sits in the middle of the window at `panel` size and stays for `seconds`.
    /// One much wider or taller than the window is shown larger and followed along its length. Any other is moved in on, as far as it still fits.
    /// A whole page starts a little close and ends showing all of it.
    ///
    /// `lines` is the lettering, placed on the panel (0...1). The view moves only when nobody is reading: what is in the window at first gets its time
    /// before the view sets off, and the rest once it has come to rest. A balloon is never split between the two.
    public static func take(panel: CGSize, view: CGSize, wholePage: Bool, rightToLeft: Bool, seconds: TimeInterval, lines: [PageWords.Line] = []) -> Take {
        guard panel.width > 0, panel.height > 0, view.width > 0, view.height > 0 else { return Take() }
        if wholePage { return Take(from: Shot(zoom: 1.06)) }
        let across = view.width / panel.width, down = view.height / panel.height
        let fits = min(across, down)   // a little over 1: the margin round the panel
        let whole = Take(to: Shot(zoom: max(1, min(fits, 1.05))))
        guard isFollowed(panel: panel, view: view) else { return whole }

        let sideways = across < down, backwards = sideways && rightToLeft
        // Balloons and signs: from where to where each reaches along the panel, in the order the view goes, and its words.
        var texts: [(from: CGFloat, to: CGFloat, words: Int)] = [], left = lines.map { (place: CGRect(x: $0.place.minX * panel.width, y: $0.place.minY * panel.height, width: $0.place.width * panel.width, height: $0.place.height * panel.height), words: $0.words) }
        while let line = left.first?.place {
            let text = Balloon.cluster(line, left.map(\.place)), all = text.dropFirst().reduce(line) { $0.union($1) }
            let words = left.filter { text.contains($0.place) }.map(\.words).reduce(0, +)
            left.removeAll { text.contains($0.place) }
            let (a, b) = sideways ? (all.minX / panel.width, all.maxX / panel.width) : (all.minY / panel.height, all.maxY / panel.height)
            guard words > 0 else { continue }
            texts.append((max(0, (backwards ? 1 - b : a) - 0.02), min(1, (backwards ? 1 - a : b) + 0.02), words))
        }
        // At either end the window misses this much of the panel's length. Never so much that a text is cut at both: nobody can read while the view moves.
        let edge = 1 + (fits - 1) / 2   // how much longer than the panel the window is, on the side it starts from
        let missed = texts.reduce(1 - edge / min(max(across, down) / fits, mostZoom)) { min($0, max($1.from, 1 - $1.to)) }
        let most = edge / (1 - missed)
        guard most > 1.05 else { return whole }

        let share = seconds / (look(wholePage: false, followed: true) + Double(lines.map(\.words).reduce(0, +)) * perWord)
        func reading(_ t: [(from: CGFloat, to: CGFloat, words: Int)]) -> TimeInterval { t.isEmpty ? 0 : (Double(t.map(\.words).reduce(0, +)) * perWord + settle) * share }
        let first = reading(texts.filter { $0.to <= 1 - missed + 1e-6 }), last = reading(texts.filter { $0.to > 1 - missed + 1e-6 })
        // No more than a twelfth of its length in a second.
        let zoom = min(most, 1 + CGFloat(max(0, seconds - first - last)) / 12), along = (zoom - 1) / 2 * (backwards ? -1 : 1)
        let way = sideways ? CGPoint(x: along * panel.width, y: 0) : CGPoint(x: 0, y: along * panel.height)
        return Take(from: Shot(zoom: zoom, x: way.x, y: way.y), to: Shot(zoom: zoom, x: -way.x, y: -way.y), holdFirst: first, holdLast: last)
    }

    /// How far what stands in front has moved on the page when the view has gone from `first` to `now`, as it looks before the view itself is enlarged:
    /// at first not at all, so that the panel starts as it was drawn; then a little towards the reader, and along with the view.
    public static func nearer(_ now: Shot, since take: Take, panel: CGSize) -> Shot {
        guard now != take.from else { return .still }
        let most = 0.02 * max(panel.width, panel.height)
        func along(_ a: CGFloat, _ b: CGFloat) -> CGFloat { min(max((b - a) / now.zoom * 0.05, -most), most) }
        return Shot(zoom: 1.04, x: along(take.from.x, now.x), y: along(take.from.y, now.y))
    }

    // MARK: Glow

    /// A small, soft, dark picture in the colours of one part of a page, to be stretched behind it.
    public static func glow(of image: CGImage, part: CGRect) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height), size = 12
        guard let crop = image.cropping(to: CGRect(x: part.minX * w, y: part.minY * h, width: part.width * w, height: part.height * h).integral),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        func canvas(_ n: Int) -> CGContext? { CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 4 * n, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) }
        // Averaged in two goes: one big jump would pick out single dots of a printed page.
        guard let mid = canvas(96), let small = canvas(size) else { return nil }
        mid.interpolationQuality = .medium; mid.draw(crop, in: CGRect(x: 0, y: 0, width: 96, height: 96))
        guard let m = mid.makeImage() else { return nil }
        small.interpolationQuality = .high; small.draw(m, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let p = small.data?.bindMemory(to: UInt8.self, capacity: 4 * size * size) else { return nil }
        var c = (0..<size * size).map { i in SIMD3(Double(p[4 * i]), Double(p[4 * i + 1]), Double(p[4 * i + 2])) / 255 }
        for _ in 0..<2 {   // blur
            c = c.indices.map { i in
                let x = i % size, y = i / size
                var sum = SIMD3<Double>(), n = 0.0
                for dy in -1...1 { for dx in -1...1 where (0..<size).contains(x + dx) && (0..<size).contains(y + dy) { sum += c[(y + dy) * size + x + dx]; n += 1 } }
                return sum / n
            }
        }
        for i in c.indices {
            let grey = (c[i] * SIMD3(0.2126, 0.7152, 0.0722)).sum()
            var v = SIMD3(repeating: grey) + (c[i] - SIMD3(repeating: grey)) * 1.7   // richer, as darkening dulls colours
            v = v.clamped(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 1))
            // White paper would otherwise glow brightest of all.
            let x = Double(i % size) / Double(size - 1) * 2 - 1, y = Double(i / size) / Double(size - 1) * 2 - 1
            let fade = max(0, 1 - 0.4 * (x * x + y * y) / 2)
            v *= 0.5 * fade / max(1, grey / 0.4)
            c[i] = v
        }
        // Enlarged here, smoothly, with a grain too fine to see: in so dark a picture each step from one shade to the next would show.
        let n = 256
        guard let big = canvas(n), let out = big.data?.bindMemory(to: UInt8.self, capacity: 4 * n * n) else { return nil }
        /// The four nearest of the small picture's rows or columns, and how much each counts (a cubic B-spline).
        let near = (0..<n).map { k -> [(Int, Double)] in
            let at = (Double(k) + 0.5) / Double(n) * Double(size) - 0.5, t = at - at.rounded(.down), u = 1 - t, i = Int(at.rounded(.down))
            return zip(-1...2, [u * u * u, 3 * t * t * t - 6 * t * t + 4, 3 * u * u * u - 6 * u * u + 4, t * t * t]).map { (min(max(i + $0, 0), size - 1), $1 / 6) }
        }
        var grain = SystemRandomNumberGenerator()
        for y in 0..<n {
            let row = (0..<size).map { x in near[y].reduce(SIMD3<Double>()) { $0 + c[$1.0 * size + x] * $1.1 } }
            for x in 0..<n {
                let v = near[x].reduce(SIMD3<Double>()) { $0 + row[$1.0] * $1.1 } * 255
                for k in 0..<3 { out[4 * (y * n + x) + k] = UInt8(min(max(v[k] + Double.random(in: 0..<1, using: &grain), 0), 255)) }
            }
        }
        return big.makeImage()
    }
}

/// The lettering of one page: how many words, and where (0...1, y down).
public struct PageWords: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public var place: CGRect, words: Int
        public init(place: CGRect, words: Int) { self.place = place; self.words = words }
    }
    public var lines: [Line]
    public init(_ lines: [Line]) { self.lines = lines }

    /// The lines in a part of the page, placed on that part.
    public func lines(in part: CGRect) -> [Line] {
        guard part.width > 0, part.height > 0 else { return [] }
        return lines.filter { part.contains(CGPoint(x: $0.place.midX, y: $0.place.midY)) }.map { l in
            Line(place: CGRect(x: (l.place.minX - part.minX) / part.width, y: (l.place.minY - part.minY) / part.height, width: l.place.width / part.width, height: l.place.height / part.height), words: l.words)
        }
    }
    public func count(in part: CGRect) -> Int { lines(in: part).map(\.words).reduce(0, +) }

    /// Words in a line of text. Chinese and Japanese have no spaces; about two characters are read as fast as one word.
    public static func words(in text: String) -> Int {
        var signs = 0, rest = ""
        for c in text.unicodeScalars {
            switch c.value {
            case 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF: signs += 1; rest.append(" ")
            default: rest.unicodeScalars.append(c)
            }
        }
        return (signs + 1) / 2 + rest.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }.count
    }
}
