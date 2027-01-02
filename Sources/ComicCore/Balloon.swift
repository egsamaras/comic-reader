import CoreGraphics

/// A speech balloon or caption on a page, cut out along its own outline.
public struct Balloon: @unchecked Sendable {   // CGImage is immutable
    /// Where it is on the page as it is in the file (0...1, y down).
    public let place: CGRect
    /// As large as `place`: opaque where the balloon is, clear around it.
    public let mask: CGImage
    /// Height of a line of its lettering, as a fraction of the page's height, or of its width for lines running down.
    public let lineHeight: CGFloat
    /// False when no outline was found, and the lettering was cut out in a plain box.
    public let hasOutline: Bool

    /// How much to enlarge a balloon that is this large on screen so that it reads easily, or nil if that would make no real difference.
    /// A balloon always grows a good deal. Lettering on open art (`hasOutline` false) only if it is small: a sound effect is large enough.
    public static func zoom(size: CGSize, line: CGFloat, hasOutline: Bool = true, in view: CGSize) -> CGFloat? {
        guard size.width > 0, size.height > 0, line > 0 else { return nil }
        let wanted = min(max(comfortable / line, hasOutline ? 1.6 : 1), 4)
        let k = min(wanted, (view.width - 2 * margin) / size.width, (view.height - 2 * margin) / size.height)
        return k >= 1.25 ? k : nil
    }
    /// Where it goes: as near to its own place as the window's edges allow.
    public static func enlarged(_ home: CGRect, by k: CGFloat, in view: CGSize) -> CGRect {
        let w = home.width * k, h = home.height * k
        func near(_ mid: CGFloat, _ size: CGFloat, _ room: CGFloat) -> CGFloat { min(max(mid - size / 2, margin), max(margin, room - margin - size)) }
        return CGRect(x: near(home.midX, w, view.width), y: near(home.midY, h, view.height), width: w, height: h)
    }
    static let margin: CGFloat = 20
    /// Points from the top of one line to the bottom of it that read well from where one sits.
    static let comfortable: CGFloat = 34

    /// The balloon at a point of the page, or nil where there is no lettering. `lines` is the lettering found on the page;
    /// both are given as in the file (0...1, y down).
    public static func find(in image: CGImage, at point: CGPoint, lines: [CGRect]) -> Balloon? {
        guard let page = Picture(image) else { return nil }
        let w = CGFloat(page.width), h = CGFloat(page.height), p = CGPoint(x: point.x * w, y: point.y * h)
        let lines = lines.map { CGRect(x: $0.minX * w, y: $0.minY * h, width: $0.width * w, height: $0.height * h) }.filter { min($0.width, $0.height) >= 4 }
        // The balloon can be much larger than its words, so lettering some way off is tried too.
        let near = lines.map { ($0, distance(p, $0)) }.filter { $0.1 < 5 * $0.0.thickness }.sorted { $0.1 < $1.1 }.prefix(3)
        for (line, _) in near { if let cut = outline(around: line, lines, p, page) { return made(cut, page, hasOutline: true) } }
        for (line, _) in near {
            let t = line.thickness, box = cluster(line, lines).reduce(line) { $0.union($1) }.insetBy(dx: -0.7 * t, dy: -0.6 * t)
            if box.contains(p) { return made(plain(box, t, page), page, hasOutline: false) }
        }
        return nil
    }

    /// All the lettering of a page, put together into balloons and captions. `lines`, and what is returned, are as in the file (0...1, y down).
    public static func speech(in image: CGImage, lines: [PageWords.Line]) -> [Speech] {
        guard let page = Picture(image) else { return [] }
        let w = CGFloat(page.width), h = CGFloat(page.height)
        var left = lines.filter { $0.words > 0 }.map { l in (place: CGRect(x: l.place.minX * w, y: l.place.minY * h, width: l.place.width * w, height: l.place.height * h), words: l.words, isSure: l.isSure) }.filter { min($0.place.width, $0.place.height) >= 4 }
        guard !left.isEmpty else { return [] }
        let all = left.map(\.place), usual = median(left.flatMap { l in Array(repeating: l.place.thickness, count: min(l.words, 20)) })
        var out: [Speech] = []
        left.sort { $0.words > $1.words }   // the surest first
        while let first = left.first {
            var members = cluster(first.place, left.map(\.place)), box: CGRect?
            for line in members.sorted(by: { $0.width * $0.height > $1.width * $1.height }).prefix(2) {
                guard let cut = outline(around: line, all, CGPoint(x: line.midX, y: line.midY), page) else { continue }
                // Two balloons that touch are one shape, and read in one go.
                members = left.map(\.place).filter { cut.share(of: $0) > 0.5 }
                if !members.contains(line) { members.append(line) }
                box = CGRect(x: cut.x, y: cut.y, width: cut.width, height: cut.height).intersection(CGRect(x: 0, y: 0, width: w, height: h))
                break
            }
            let own = left.filter { members.contains($0.place) }, words = own.map(\.words).reduce(0, +), t = median(members.map(\.thickness))
            left.removeAll { members.contains($0.place) }
            let place = box ?? members.dropFirst().reduce(members[0]) { $0.union($1) }.insetBy(dx: -0.7 * t, dy: -0.6 * t)
            guard own.contains(where: \.isSure) else { continue }
            // Letters much larger than usual are a sound, unless they fill a balloon.
            let size = t / usual, fills = members.map { $0.width * $0.height }.reduce(0, +) / (place.width * place.height) > 0.2
            out.append(Speech(place: CGRect(x: place.minX / w, y: place.minY / h, width: place.width / w, height: place.height / h), words: words, line: t / min(place.width, place.height),
                              hasOutline: box != nil, isRead: box != nil ? size < 2.2 || fills : words > 1 && size < 2.2 && size > 0.45))
        }
        // A sign that was found in pieces lying over one another.
        var i = 0
        while i < out.count {
            let a = out[i].place
            if let j = out.indices.first(where: { j in
                let s = a.intersection(out[j].place), b = out[j].place
                return j != i && !(out[i].hasOutline && out[j].hasOutline) && !s.isNull && s.width * s.height > 0.5 * min(a.width * a.height, b.width * b.height)
            }) {
                let all = a.union(out[j].place), t = out[i].words >= out[j].words ? i : j, line = out[t].line * min(out[t].place.width * w, out[t].place.height * h)
                out[i] = Speech(place: all, words: out[i].words + out[j].words, line: line / min(all.width * w, all.height * h), hasOutline: out[i].hasOutline || out[j].hasOutline, isRead: out[i].isRead || out[j].isRead)
                out.remove(at: j); i = 0
            } else { i += 1 }
        }
        return out
    }

    /// The balloon alone, from a picture of the whole page at any size.
    public func cutOut(of page: CGImage) -> CGImage? {
        let w = CGFloat(page.width), h = CGFloat(page.height)
        let part = CGRect(x: place.minX * w, y: place.minY * h, width: place.width * w, height: place.height * h)
        // Never smaller than its outline was found at, or that would turn jagged.
        let k = max(1, CGFloat(mask.width) / max(part.width, 1)), width = Int((part.width * k).rounded()), height = Int((part.height * k).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.interpolationQuality = .high
        c.draw(page, in: CGRect(x: -part.minX * k, y: part.maxY * k - h * k, width: w * k, height: h * k))
        c.setBlendMode(.destinationIn)
        c.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
        return c.makeImage()
    }

    // MARK: Pixels

    /// The page as plain colours, no taller than finding an outline needs.
    private struct Picture {
        let width: Int, height: Int, data: [UInt8]
        init?(_ image: CGImage) {
            let k = min(1, 1900 / Double(max(image.height, 1))), w = max(1, Int(Double(image.width) * k)), h = max(1, Int(Double(image.height) * k))
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            var bytes = [UInt8](repeating: 0, count: 4 * w * h)
            let drawn = bytes.withUnsafeMutableBytes { b -> Bool in
                guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                c.interpolationQuality = .medium
                c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drawn else { return nil }
            width = w; height = h; data = bytes
        }
    }

    /// A black-and-white picture of part of the page.
    private struct Shape {
        var x: Int, y: Int, width: Int, height: Int, on: [Bool]
        var lineHeight: CGFloat = 0
        init(x: Int, y: Int, width: Int, height: Int, on: [Bool]? = nil) { self.x = x; self.y = y; self.width = width; self.height = height; self.on = on ?? [Bool](repeating: false, count: width * height) }

        /// Grown by `r` on every side, or shrunk where `r` is negative. What lies beyond the edge counts as off.
        func grown(_ r: Int) -> Shape {
            guard r != 0 else { return self }
            let n = abs(r), mark = r > 0
            var out = self
            // Along rows and then columns: how far back the last pixel that spreads was, from either side.
            func sweep(_ count: Int, _ length: Int, _ at: (Int, Int) -> Int, _ from: [Bool], _ to: inout [Bool]) {
                for i in 0..<count {
                    for forward in [true, false] {
                        var last = mark ? -n - 1 : -1   // the edge itself spreads "off"
                        for j in 0..<length {
                            let k = at(i, forward ? j : length - 1 - j)
                            if from[k] == mark { last = j }
                            if j - last <= n { to[k] = mark }
                        }
                    }
                }
            }
            sweep(height, width, { $0 * width + $1 }, on, &out.on)
            let half = out.on
            sweep(width, height, { $1 * width + $0 }, half, &out.on)
            return out
        }
        func has(_ p: CGPoint) -> Bool {
            let i = Int(p.x) - x, j = Int(p.y) - y
            return i >= 0 && j >= 0 && i < width && j < height && on[j * width + i]
        }
        var count: Int { on.reduce(0) { $0 + ($1 ? 1 : 0) } }
        /// How much of a rectangle it covers.
        func share(of r: CGRect) -> CGFloat {
            var n = 0, all = 0
            for j in stride(from: Int(r.minY), to: Int(r.maxY), by: 2) { for i in stride(from: Int(r.minX), to: Int(r.maxX), by: 2) { all += 1; if has(CGPoint(x: i, y: j)) { n += 1 } } }
            return all == 0 ? 0 : CGFloat(n) / CGFloat(all)
        }
    }

    /// Spreads from the lettering through the colour it is printed on, until the outline stops it.
    private static func outline(around line: CGRect, _ lines: [CGRect], _ p: CGPoint, _ page: Picture) -> Shape? {
        let t = line.thickness, words = cluster(line, lines), text = words.reduce(line) { $0.union($1) }
        guard let paper = paper(around: line, page) else { return nil }
        // More than this is a sky, a wall or the page itself, not a balloon, not even several joined together.
        let most = min(30 * t * t + 6 * text.width * text.height, 0.25 * CGFloat(page.width * page.height))
        let reach = most.squareRoot() * 1.2, area = text.insetBy(dx: -reach, dy: -reach).intersection(CGRect(x: 0, y: 0, width: page.width, height: page.height)).integral
        let x0 = Int(area.minX), y0 = Int(area.minY), w = min(Int(area.width), page.width - x0), h = min(Int(area.height), page.height - y0)
        guard w > 8, h > 8 else { return nil }
        // First as printed. If that runs out through a gap in the outline, close gaps, or be stricter about the colour.
        let gap = max(1, Int(t * 0.08))
        for (allowed, narrow) in [(44, 0), (44, gap), (44, 2 * gap), (26, 0), (26, 2 * gap), (14, gap)] {
            let open = same(as: paper, allowed, x0, y0, w, h, page).grown(-narrow)
            guard var flooded = flood(open, from: line, limit: Int(most), page) else { continue }
            flooded = flooded.grown(narrow)
            // Letters that touch the outline would leave dents; closing the shape a little fills them.
            let close = max(1, Int(t * 0.3))
            var full = filled(padded(flooded, close + 2, page).grown(close).grown(-close))
            // Heavy lettering can join the frame of a caption all along its edge. A caption is a plain rectangle, so what is missing is known.
            let wide = Int(2 * t), solid = filled(padded(full, wide + 2, page).grown(wide).grown(-wide)), tight = padded(solid, 0, page)
            let isCaption = CGFloat(solid.count) > 0.94 * CGFloat(tight.width * tight.height)
            if isCaption { full = solid }
            // Judged by the middle of each line: the corners of a slanted one stick out of its balloon.
            func share(_ l: CGRect) -> CGFloat { full.share(of: l.width > l.height ? l.insetBy(dx: 0.1 * l.width, dy: 0.35 * l.height) : l.insetBy(dx: 0.35 * l.width, dy: 0.1 * l.height)) }
            // A line is in it or in the balloon beside it. Half a line means that letters touching the outline were lost with it.
            guard share(line) > 0.9, words.allSatisfy({ share($0) < 0.2 || share($0) > 0.7 }) else { continue }
            let inside = words.filter { full.share(of: $0) > 0.8 }
            // Lettering fills much of a balloon. Where it does not, this is the art it is printed on.
            var left = lines.filter { full.share(of: $0) > 0.8 }, room = 0.0
            if !left.contains(line) { left.append(line) }
            while let first = left.first {
                let group = cluster(first, left), box = group.reduce(first) { $0.union($1) }, s = median(group.map(\.thickness))
                room += 22 * s * s + 4 * box.width * box.height
                left.removeAll(where: group.contains)
            }
            guard CGFloat(full.count) < room else { continue }
            // Nor is there anything but paper between its words.
            let printed = lines.map { $0.insetBy(dx: -0.35 * $0.thickness, dy: -0.35 * $0.thickness) }
            var drawn = 0, looked = 0
            for y in stride(from: full.y, to: full.y + full.height, by: 2) { for x in stride(from: full.x, to: full.x + full.width, by: 2) {
                let q = CGPoint(x: x, y: y)
                guard full.has(q) else { continue }
                looked += 1
                if !flooded.has(q), !printed.contains(where: { $0.contains(q) }) { drawn += 1 }
            } }
            guard drawn * (isCaption ? 4 : 10) < looked else { continue }
            let edge = max(2, Int((t * 0.1).rounded()))   // the drawn line around it
            full = padded(full, edge + 1, page).grown(edge)
            guard full.has(p) else { return nil }
            full.lineHeight = median(inside.map(\.thickness) + [t])
            return full
        }
        return nil
    }

    /// Where part of the page has this colour, give or take.
    private static func same(as paper: (Int, Int, Int), _ allowed: Int, _ x0: Int, _ y0: Int, _ w: Int, _ h: Int, _ page: Picture) -> Shape {
        var out = Shape(x: x0, y: y0, width: w, height: h)
        page.data.withUnsafeBufferPointer { d in
            for j in 0..<h {
                var k = 4 * ((y0 + j) * page.width + x0)
                for i in 0..<w {
                    if abs(Int(d[k]) - paper.0) <= allowed, abs(Int(d[k + 1]) - paper.1) <= allowed, abs(Int(d[k + 2]) - paper.2) <= allowed { out.on[j * w + i] = true }
                    k += 4
                }
            }
        }
        return out
    }

    /// The colour most of the space between and around the letters has.
    private static func paper(around line: CGRect, _ page: Picture) -> (Int, Int, Int)? {
        let r = line.insetBy(dx: -0.3 * line.thickness, dy: -0.3 * line.thickness).intersection(CGRect(x: 0, y: 0, width: page.width, height: page.height))
        guard !r.isNull else { return nil }
        var bins = [Int: (n: Int, r: Int, g: Int, b: Int)]()
        for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) {
            let k = 4 * (y * page.width + x), c = (Int(page.data[k]), Int(page.data[k + 1]), Int(page.data[k + 2]))
            let old = bins[(c.0 / 24) * 256 + (c.1 / 24) * 16 + c.2 / 24] ?? (0, 0, 0, 0)
            bins[(c.0 / 24) * 256 + (c.1 / 24) * 16 + c.2 / 24] = (old.n + 1, old.r + c.0, old.g + c.1, old.b + c.2)
        } }
        return bins.values.max { $0.n < $1.n }.map { ($0.r / $0.n, $0.g / $0.n, $0.b / $0.n) }
    }

    /// Nil when it grows past `limit`, or runs off the part of the page looked at.
    private static func flood(_ open: Shape, from line: CGRect, limit: Int, _ page: Picture) -> Shape? {
        let w = open.width, h = open.height
        var out = Shape(x: open.x, y: open.y, width: w, height: h), queue: [Int] = []
        for y in max(0, Int(line.minY) - open.y)..<min(h, Int(line.maxY) - open.y) { for x in max(0, Int(line.minX) - open.x)..<min(w, Int(line.maxX) - open.x) where open.on[y * w + x] { out.on[y * w + x] = true; queue.append(y * w + x) } }
        var next = 0
        while next < queue.count {
            let k = queue[next], x = k % w, y = k / w
            next += 1
            // The edge of the page is as good as an outline; the edge of what is looked at is not.
            if (x == 0 && open.x > 0) || (y == 0 && open.y > 0) || (x == w - 1 && open.x + w < page.width) || (y == h - 1 && open.y + h < page.height) { return nil }
            if x > 0, open.on[k - 1], !out.on[k - 1] { out.on[k - 1] = true; queue.append(k - 1) }
            if x < w - 1, open.on[k + 1], !out.on[k + 1] { out.on[k + 1] = true; queue.append(k + 1) }
            if y > 0, open.on[k - w], !out.on[k - w] { out.on[k - w] = true; queue.append(k - w) }
            if y < h - 1, open.on[k + w], !out.on[k + w] { out.on[k + w] = true; queue.append(k + w) }
            if queue.count > limit { return nil }
        }
        return queue.isEmpty ? nil : out
    }

    /// Only as large as what is on, with `by` pixels to spare on each side where the page allows.
    private static func padded(_ s: Shape, _ by: Int, _ page: Picture) -> Shape {
        var x0 = s.width, x1 = -1, y0 = s.height, y1 = -1
        for y in 0..<s.height { for x in 0..<s.width where s.on[y * s.width + x] { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= 0 else { return s }
        // May reach past the edge of the page; `made` cuts that off again.
        var out = Shape(x: s.x + x0 - by, y: s.y + y0 - by, width: x1 - x0 + 1 + 2 * by, height: y1 - y0 + 1 + 2 * by)
        out.lineHeight = s.lineHeight
        for y in y0...y1 { for x in x0...x1 where s.on[y * s.width + x] { out.on[(y - y0 + by) * out.width + x - x0 + by] = true } }
        return out
    }

    /// Letters, and anything else the outline goes right round, belong to the balloon.
    private static func filled(_ s: Shape) -> Shape {
        let w = s.width, h = s.height
        var outside = [Bool](repeating: false, count: w * h), queue: [Int] = []
        func reach(_ k: Int) { if !s.on[k], !outside[k] { outside[k] = true; queue.append(k) } }
        for x in 0..<w { reach(x); reach((h - 1) * w + x) }
        for y in 0..<h { reach(y * w); reach(y * w + w - 1) }
        var next = 0
        while next < queue.count {
            let k = queue[next], x = k % w, y = k / w
            next += 1
            if x > 0 { reach(k - 1) }
            if x < w - 1 { reach(k + 1) }
            if y > 0 { reach(k - w) }
            if y < h - 1 { reach(k + w) }
        }
        var out = s
        out.on = outside.map { !$0 }
        return out
    }

    private static func plain(_ box: CGRect, _ t: CGFloat, _ page: Picture) -> Shape {
        let b = box.integral, w = Int(b.width), h = Int(b.height), r = min(t * 0.7, b.width / 2, b.height / 2)
        var s = Shape(x: Int(b.minX), y: Int(b.minY), width: w, height: h)
        for y in 0..<h { for x in 0..<w {
            let dx = max(r - CGFloat(x) - 0.5, CGFloat(x) + 0.5 - (b.width - r), 0), dy = max(r - CGFloat(y) - 0.5, CGFloat(y) + 0.5 - (b.height - r), 0)
            s.on[y * w + x] = dx * dx + dy * dy <= r * r
        } }
        s.lineHeight = t
        return s
    }

    private static func made(_ s: Shape, _ page: Picture, hasOutline: Bool) -> Balloon? {
        let x0 = max(0, s.x), y0 = max(0, s.y), x1 = min(page.width, s.x + s.width), y1 = min(page.height, s.y + s.height), w = x1 - x0, h = y1 - y0
        guard w > 2, h > 2, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let out = c.data?.bindMemory(to: UInt8.self, capacity: 4 * w * h) else { return nil }
        // Each pixel takes the average of those around it, for an edge that stays smooth when enlarged.
        for y in 0..<h { for x in 0..<w {
            var n = 0
            for dy in -1...1 { for dx in -1...1 {
                let i = min(max(x + dx, 0), w - 1) + x0 - s.x, j = min(max(y + dy, 0), h - 1) + y0 - s.y
                if s.on[j * s.width + i] { n += 1 }
            } }
            for k in 0..<4 { out[4 * (y * w + x) + k] = UInt8(n * 255 / 9) }
        } }
        guard let mask = c.makeImage() else { return nil }
        let pw = CGFloat(page.width), ph = CGFloat(page.height)
        return Balloon(place: CGRect(x: CGFloat(x0) / pw, y: CGFloat(y0) / ph, width: CGFloat(w) / pw, height: CGFloat(h) / ph), mask: mask, lineHeight: s.lineHeight / ph, hasOutline: hasOutline)
    }

    // MARK: Lettering

    /// The lines that read on from this one: close above or below, overlapping it, and of much the same size.
    static func cluster(_ line: CGRect, _ lines: [CGRect]) -> [CGRect] {
        var found = [line], next = 0
        while next < found.count {
            let a = found[next], t = a.thickness
            next += 1
            for b in lines where !found.contains(b) {
                guard max(t, b.thickness) < 1.8 * min(t, b.thickness) else { continue }
                let gapX = max(a.minX, b.minX) - min(a.maxX, b.maxX), gapY = max(a.minY, b.minY) - min(a.maxY, b.maxY)
                if gapX < 0.5 * t, gapY < 0.8 * t, min(gapX, gapY) < 0 { found.append(b) }
            }
        }
        return found
    }
    private static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat { hypot(max(r.minX - p.x, p.x - r.maxX, 0), max(r.minY - p.y, p.y - r.maxY, 0)) }
    private static func median(_ v: [CGFloat]) -> CGFloat { v.sorted()[v.count / 2] }
}

private extension CGRect {
    /// A line's own height, whichever way it runs.
    var thickness: CGFloat { min(width, height) }
}
