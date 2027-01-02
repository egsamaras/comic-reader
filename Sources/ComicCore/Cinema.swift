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
    /// A panel that is followed along its length needs longer.
    static func look(wholePage: Bool, followed: Bool = false) -> Double { wholePage ? 3.5 : followed ? 4 : 2.5 }
    static let perWord = 1 / 2.8

    /// Seconds a step without balloons to go to stays on screen. `words` is nil while the lettering has not been read: then an average panel is assumed.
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

    /// A silent panel is never enlarged more than this, and a balloon never more than `closest`, which is what pages are decoded sharp enough for.
    static let mostZoom: CGFloat = 1.5
    public static let closest: CGFloat = 2.5

    /// How a step is shown: one view after another, each held from one time to another, with the view moving in between. Times are in seconds from when the step has come to rest.
    public struct Take: Equatable, Sendable {
        public struct View: Equatable, Sendable {
            public var shot: Shot, start: TimeInterval, end: TimeInterval
        }
        public var views: [View], seconds: TimeInterval
        init(_ views: [View], _ seconds: TimeInterval) { self.views = views; self.seconds = seconds }
        /// From one view to another, without a stop.
        init(from: Shot, to: Shot, seconds: TimeInterval) { self.init([View(shot: from, start: 0, end: 0), View(shot: to, start: seconds, end: seconds)], seconds) }
        /// One view throughout.
        public init(still seconds: TimeInterval) { self.init([View(shot: .still, start: 0, end: seconds)], seconds) }

        /// When the first look at the whole scene is over.
        var scene: TimeInterval { views.count > 1 ? views[1].start : seconds }
        /// Where in this take to go on, after `spent` seconds of `old`. The same place, if only the pace or the window has changed.
        /// If the balloons have only just been found, no later than the end of the scene, so that none is passed over.
        public func resume(_ old: Take, at spent: TimeInterval) -> TimeInterval {
            views.count == old.views.count && old.seconds > 0 ? spent * seconds / old.seconds : min(spent, scene)
        }
    }

    /// Whether a panel is so much longer than the window that the view goes along it.
    public static func isFollowed(panel: CGSize, view: CGSize) -> Bool {
        guard panel.width > 0, panel.height > 0, view.width > 0, view.height > 0 else { return false }
        let across = view.width / panel.width, down = view.height / panel.height
        return max(across, down) > 1.25 * min(across, down)
    }

    /// Plans the view of a panel, or whole page, that sits in the middle of the window at `panel` size.
    /// With balloons to read it starts with the whole scene and then goes to one after another, in reading order.
    /// Without any, a panel much wider or taller than the window is shown larger and followed along its length; any other is moved in on, as far as it still fits;
    /// and a whole page starts a little close and ends showing all of it.
    ///
    /// `speech` is the lettering, placed on the panel (0...1), or nil while it is not known.
    public static func take(panel: CGSize, view: CGSize, wholePage: Bool, rightToLeft: Bool, pace: Double, speech: [Speech]?) -> Take {
        let words = speech.map { $0.map(\.words).reduce(0, +) }, followed = !wholePage && isFollowed(panel: panel, view: view)
        let seconds = dwell(words: words, wholePage: wholePage, followed: followed, pace: pace)
        guard panel.width > 0, panel.height > 0, view.width > 0, view.height > 0 else { return Take(still: seconds) }
        let across = view.width / panel.width, down = view.height / panel.height
        let fits = min(across, down)   // a little over 1: the margin round the panel
        let whole = Shot(zoom: max(1, min(fits, 1.05)))
        let stops = inOrder((speech ?? []).filter(\.isRead), rightToLeft: rightToLeft)
        if !stops.isEmpty {
            let aside = Double((words ?? 0) - stops.map(\.words).reduce(0, +)) * perWord
            return tour(stops, of: panel, in: view, scene: wholePage ? Take(from: Shot(zoom: 1.06), to: .still, seconds: sceneTime + 1 + aside) : Take(from: .still, to: whole, seconds: sceneTime + aside), pace: max(pace, 0.1))
        }
        if wholePage { return Take(from: Shot(zoom: 1.06), to: .still, seconds: seconds) }
        let edge = 1 + (fits - 1) / 2   // how much longer than the panel the window is, on the side it starts from
        // No more than a twelfth of its length in a second.
        let zoom = min(max(across, down) / fits, mostZoom, 1 + CGFloat(seconds) / 12)
        guard followed, zoom > 1.05 * edge else { return Take(from: .still, to: whole, seconds: seconds) }
        let sideways = across < down, along = (zoom - 1) / 2 * (sideways && rightToLeft ? -1 : 1)
        let way = sideways ? CGPoint(x: along * panel.width, y: 0) : CGPoint(x: 0, y: along * panel.height)
        return Take(from: Shot(zoom: zoom, x: way.x, y: way.y), to: Shot(zoom: zoom, x: -way.x, y: -way.y), seconds: seconds)
    }

    // MARK: Balloons

    /// Seconds for the scene before the first balloon, for the way to each, and for the eye to find its first word.
    static let sceneTime = 2.0, travel = 0.9, settle = 0.3
    /// Points from the top of one line of lettering to the bottom of it that read easily.
    static let comfortable: CGFloat = 32

    private static func tour(_ stops: [Speech], of panel: CGSize, in view: CGSize, scene: Take, pace: Double) -> Take {
        let places = stops.map { s in CGRect(x: (view.width - panel.width) / 2 + s.place.minX * panel.width, y: (view.height - panel.height) / 2 + s.place.minY * panel.height, width: s.place.width * panel.width, height: s.place.height * panel.height) }
        // All balloons are seen from equally near, unless one is too large for that.
        let lines = zip(stops, places).map { $0.line * min($1.width, $1.height) }.sorted(), near = min(max(comfortable / max(lines[lines.count / 2], 1), 1.7), closest)
        var views = scene.views, now = scene.seconds
        for (s, b) in zip(stops, places) {
            let zoom = max(1, min(near, 0.8 * view.width / max(b.width, 1), 0.8 * view.height / max(b.height, 1)))
            now += travel
            let reads = settle + max(Double(s.words) * perWord, 0.7)
            views.append(.init(shot: shot(of: b, zoom, panel: panel, in: view), start: now, end: now + reads))
            now += reads
        }
        let k = min(1, 120 / now) / pace   // never stuck
        return Take(views.map { .init(shot: $0.shot, start: $0.start * k, end: $0.end * k) }, now * k)
    }

    /// The view of a balloon, in the middle as far as the panel reaches: past its edge there is nothing to see.
    private static func shot(of b: CGRect, _ zoom: CGFloat, panel: CGSize, in view: CGSize) -> Shot {
        func along(_ mid: CGFloat, _ length: CGFloat, _ panel: CGFloat, _ view: CGFloat) -> CGFloat {
            let margin = 0.025 * view, room = max(0, (panel * zoom - view) / 2 + margin)   // how far the panel can move before it leaves a gap
            let wanted = (view / 2 - mid) * zoom, kept = panel * zoom + 2 * margin > view ? min(max(wanted, -room), room) : 0
            // A balloon may stick out of its panel. All of it is shown.
            let most = (view - length * zoom) / 2 - margin
            return min(max(kept, wanted - max(most, 0)), wanted + max(most, 0))
        }
        return Shot(zoom: zoom, x: along(b.midX, b.width, panel.width, view.width), y: along(b.midY, b.height, panel.height, view.height))
    }

    /// Balloons in the order they are read: from the top, but one beside the topmost, rather than below it, comes first if it is further left (or right, for manga).
    static func inOrder(_ all: [Speech], rightToLeft: Bool) -> [Speech] {
        var left = all.sorted { $0.place.minY < $1.place.minY }, out: [Speech] = []
        func isBeside(_ a: CGRect, _ b: CGRect) -> Bool { rightToLeft ? a.midX > b.midX && (a.minX > b.midX || a.midX > b.maxX) : a.midX < b.midX && (a.maxX < b.midX || a.midX < b.minX) }
        while let top = left.first?.place {
            var next = 0
            for i in left.indices where left[i].place.minY < top.minY + 0.7 * top.height && isBeside(left[i].place, top) && isBeside(left[i].place, left[next].place) { next = i }
            out.append(left.remove(at: next))
        }
        return out
    }

    /// How much larger what stands in front becomes, at most.
    public static let lift: CGFloat = 1.09
    /// How far what stands in front has moved on the page in one of the views of a take, as it looks before the view itself is enlarged:
    /// at first not at all, so that the panel starts as it was drawn; then a little towards the reader, and along with the view.
    /// At the balloons it is back in its place: seen from so near, what was painted in behind it would show.
    public static func nearer(_ n: Int, of take: Take, panel: CGSize, lift: CGFloat = lift) -> Shot {
        guard n == 1, take.views.count > 1 else { return .still }
        let from = take.views[0].shot, now = take.views[1].shot, k = (lift - 1) / (Self.lift - 1), most = 0.03 * k * max(panel.width, panel.height)
        func along(_ a: CGFloat, _ b: CGFloat) -> CGFloat { min(max((b - a) / now.zoom * 0.08 * k, -most), most) }
        return Shot(zoom: lift, x: along(from.x, now.x), y: along(from.y, now.y))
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
        /// False for what may not be lettering at all: grass, windows and medals have been read as words.
        public var isSure: Bool
        public init(place: CGRect, words: Int, isSure: Bool = true) { self.place = place; self.words = words; self.isSure = isSure }
    }
    public var lines: [Line]
    public init(_ lines: [Line]) { self.lines = lines }

    /// Adds lines found in another reading. Of two readings of the same line the longer one stays.
    public mutating func add(_ more: [Line]) {
        func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }
        for l in more {
            let same = lines.indices.filter { area(lines[$0].place.intersection(l.place)) > 0.3 * min(area(l.place), area(lines[$0].place)) }
            guard same.allSatisfy({ area(lines[$0].place) < area(l.place) && lines[$0].words <= l.words }) else { continue }
            lines = lines.indices.filter { !same.contains($0) }.map { lines[$0] } + [l]
        }
    }

    /// The lines in a part of the page, placed on that part.
    public func lines(in part: CGRect) -> [Line] {
        guard part.width > 0, part.height > 0 else { return [] }
        return lines.filter { part.contains(CGPoint(x: $0.place.midX, y: $0.place.midY)) }.map { l in
            Line(place: CGRect(x: (l.place.minX - part.minX) / part.width, y: (l.place.minY - part.minY) / part.height, width: l.place.width / part.width, height: l.place.height / part.height), words: l.words, isSure: l.isSure)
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

/// One balloon, caption or other piece of lettering.
public struct Speech: Equatable, Sendable {
    /// 0...1 on the page or panel, y down.
    public var place: CGRect
    public var words: Int
    /// Height of a line, as a fraction of the shorter side of `place`.
    public var line: CGFloat
    /// An outline was found around it.
    public var hasOutline: Bool
    /// Worth going to: not a sound drawn into the picture, or a speck taken for a letter.
    public var isRead: Bool
    public init(place: CGRect, words: Int, line: CGFloat, hasOutline: Bool = true, isRead: Bool = true) { self.place = place; self.words = words; self.line = line; self.hasOutline = hasOutline; self.isRead = isRead }

    /// Those that belong to one of the parts of a page, placed on that part. Each belongs to the part that shows most of it, and of a panel set into another to the inner one.
    public static func of(_ all: [Speech], in parts: [CGRect], _ n: Int) -> [Speech] {
        guard parts.indices.contains(n), parts[n].width > 0, parts[n].height > 0 else { return [] }
        let part = parts[n]
        return all.filter { s in
            func share(_ r: CGRect) -> CGFloat { let i = r.intersection(s.place); return i.isNull ? 0 : i.width * i.height / max(s.place.width * s.place.height, 1e-9) }
            let shares = parts.map(share), most = shares.max()!
            guard most > 0.2 else { return false }
            return parts.indices.filter { shares[$0] > most - 0.02 }.min { (parts[$0].width * parts[$0].height, $0) < (parts[$1].width * parts[$1].height, $1) } == n
        }.map { s in
            var s = s
            s.place = CGRect(x: (s.place.minX - part.minX) / part.width, y: (s.place.minY - part.minY) / part.height, width: s.place.width / part.width, height: s.place.height / part.height)
            return s
        }
    }
}
