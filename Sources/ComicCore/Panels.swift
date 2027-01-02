import Foundation
import CoreGraphics

/// Panels found on a page, as fractions of the page (0...1, y down), in reading order.
public struct PanelResult: Codable, Equatable, Sendable {
    public var panels: [CGRect]
    /// False means "do not trust this; show the whole page".
    public var confident: Bool
    /// Why, in words, for debugging.
    public var note: String
    /// For a page shown whole: the parts to read it in, close up. Nil or empty means it is best seen whole.
    public var closeUps: [CGRect]? = nil
    /// The page's proportions, kept with the parts so that how much they gain is known before the page is loaded.
    public var shape: CGSize? = nil
    public init(panels: [CGRect], confident: Bool, note: String = "") { self.panels = panels; self.confident = confident; self.note = note }

    /// What the reader would step through: the panels, or nothing for a whole-page step.
    public var steps: [CGRect] { confident && panels.count >= 2 ? panels : [] }
}

extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
    func overlap(_ o: CGRect) -> CGFloat { intersection(o).area }
    public func iou(_ o: CGRect) -> CGFloat { let i = overlap(o); return i > 0 ? i / (area + o.area - i) : 0 }
    /// How much of this rectangle lies inside another.
    func fraction(inside o: CGRect) -> CGFloat { area > 0 ? overlap(o) / area : 0 }
}

/// Puts panels in left-to-right, top-to-bottom reading order.
///
/// Splits the page along any clear horizontal line first, then any clear vertical line, and repeats inside each part.
/// So a tall panel beside a stack is read before the stack, and staggered rows stay together.
public enum PanelOrder {
    /// Right to left is the same order on the page seen in a mirror.
    public static func sort(_ panels: [CGRect], rightToLeft: Bool) -> [CGRect] {
        guard rightToLeft else { return sort(panels) }
        let mirrored = panels.map { CGRect(x: 1 - $0.maxX, y: $0.minY, width: $0.width, height: $0.height) }
        var left = Array(panels.indices)   // hands back the rectangles given, not ones mirrored twice and off by a hair
        return sort(mirrored).map { m in panels[left.remove(at: left.firstIndex { mirrored[$0] == m }!)] }
    }

    public static func sort(_ panels: [CGRect]) -> [CGRect] {
        // An inset is read straight after the panel it sits in, unless it opens that panel from the top-left corner.
        // Insets in one row or stack with that opening one are read with it, so the big picture never interrupts them.
        // Everything inside a top-level panel goes with it; the recursion sorts out insets within insets.
        let parent = panels.indices.map { i in
            panels.indices.filter { $0 != i && panels[$0].area > panels[i].area * 1.3 && panels[i].fraction(inside: panels[$0]) > 0.8 }.min { panels[$0].area < panels[$1].area }
        }
        var children: [Int: [CGRect]] = [:], top: [Int] = []
        for i in panels.indices {
            guard var root = parent[i] else { top.append(i); continue }
            while let up = parent[root] { root = up }
            children[root, default: []].append(panels[i])
        }
        // A picture lying across several panels says nothing about how the page divides. It is read after the last of them.
        let across = top.filter { i in
            let under = top.filter { $0 != i && panels[$0].area > panels[i].area * 1.3 }
            return under.count { panels[$0].overlap(panels[i]) > 0.1 * panels[i].area } > 1 && under.reduce(0) { $0 + panels[$1].overlap(panels[i]) } > 0.75 * panels[i].area
        }
        var order = cut(top.filter { !across.contains($0) })
        for i in across {
            let last = order.lastIndex { panels[$0].overlap(panels[i]) > 0.1 * panels[i].area } ?? order.count - 1
            order.insert(i, at: last + 1)
        }
        return order.flatMap { i -> [CGRect] in
            let p = panels[i], inside = sort(children[i] ?? [])
            let opens = { (c: CGRect) in c.minX - p.minX < p.width * 0.12 && c.minY - p.minY < p.height * 0.12 }
            var first = Set(inside.indices.filter { opens(inside[$0]) }), found = true
            while found {
                let more = inside.indices.filter { i in !first.contains(i) && first.contains { goTogether(inside[$0], inside[i]) } }
                first.formUnion(more); found = !more.isEmpty
            }
            return inside.indices.filter(first.contains).map { inside[$0] } + [p] + inside.indices.filter { !first.contains($0) }.map { inside[$0] }
        }

        /// Side by side in a row, or one close below the other.
        func goTogether(_ a: CGRect, _ b: CGRect) -> Bool {
            let across = min(a.maxX, b.maxX) - max(a.minX, b.minX), down = min(a.maxY, b.maxY) - max(a.minY, b.minY)
            return down > 0.6 * min(a.height, b.height) && across > -0.1 || across > 0.6 * min(a.width, b.width) && down > -0.04
        }

        func cut(_ set: [Int]) -> [Int] {
            if set.count < 2 { return set }
            for vertical in [false, true] {
                let groups = split(set, vertical)
                if groups.count > 1 { return (vertical ? rows(groups) : groups).flatMap(cut) }
            }
            // No clean line anywhere: go by the top-left corner, treating nearly level tops as one row.
            let first = set.min { score(panels[$0]) < score(panels[$1]) }!
            return [first] + cut(set.filter { $0 != first })
        }
        func score(_ r: CGRect) -> CGFloat { r.minY * 1.0 + r.minX * 0.45 }

        /// Neighbouring columns that line up in rows are read across, so a block of four beside a tall panel is not read down its columns.
        func rows(_ columns: [[Int]]) -> [[Int]] {
            var out: [[Int]] = [], i = 0
            while i < columns.count {
                let end = (i + 1..<max(i + 1, columns.count)).last { j in split(columns[i...j].flatMap { $0 }, false).count > 1 && columns[i...j].allSatisfy { $0.count > 1 } } ?? i
                out.append(columns[i...end].flatMap { $0 }); i = end + 1
            }
            return out
        }

        /// Groups separated by a line that no panel crosses by more than a sixth of its own size.
        func split(_ set: [Int], _ vertical: Bool) -> [[Int]] {
            func span(_ r: CGRect) -> (CGFloat, CGFloat) {
                let (a, b) = vertical ? (r.minX, r.maxX) : (r.minY, r.maxY), inset = (b - a) / 6
                return (a + inset, b - inset)
            }
            let ordered = set.sorted { span(panels[$0]).0 < span(panels[$1]).0 }
            var groups: [[Int]] = [], reach = -CGFloat.infinity
            for i in ordered {
                let s = span(panels[i])
                if s.0 >= reach, !groups.isEmpty || reach == -.infinity { groups.append([i]) } else { groups[groups.count - 1].append(i) }
                reach = max(reach, s.1)
            }
            return groups
        }
    }
}

/// A small RGB copy of a page with quick "how much of this area is gutter colour" sums.
struct PageRaster {
    let width: Int, height: Int
    var pixels: [UInt8]   // RGBX

    init?(_ image: CGImage, longest: Int) {
        let k = min(1, CGFloat(longest) / CGFloat(max(image.width, image.height)))
        width = max(1, Int(CGFloat(image.width) * k)); height = max(1, Int(CGFloat(image.height) * k))
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        let w = width, h = height
        let ok = pixels.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !ok { return nil }
    }

    /// True where a pixel is close to `colour`.
    func mask(_ colour: (Int, Int, Int), tolerance: Int) -> [Bool] {
        var m = [Bool](repeating: false, count: width * height)
        pixels.withUnsafeBufferPointer { p in
            for i in 0..<m.count {
                m[i] = abs(Int(p[4 * i]) - colour.0) <= tolerance && abs(Int(p[4 * i + 1]) - colour.1) <= tolerance && abs(Int(p[4 * i + 2]) - colour.2) <= tolerance
            }
        }
        return m
    }

    /// Whether the page's outer edge is mostly one colour, so that colour can be taken for the paper.
    var hasPlainBorder: Bool {
        let m = mask(edgeColour, tolerance: 30)
        var hit = 0, n = 0
        for y in 0..<height { for x in [1, width - 2] { n += 1; if m[y * width + max(0, x)] { hit += 1 } } }
        for x in 0..<width { for y in [1, height - 2] { n += 1; if m[max(0, y) * width + x] { hit += 1 } } }
        return Double(hit) > 0.6 * Double(n)   // one bled panel still leaves a plain border
    }

    /// The straightest sharp edge running between two places, found within a few pixels, as a share of its length.
    /// `at` is where it should be across the page and `from`...`to` the stretch it should cover, all as fractions of the page.
    func border(at: ClosedRange<CGFloat>, from: CGFloat, to: CGFloat, vertical: Bool, contrast: Int = 300) -> Double {
        func light(_ x: Int, _ y: Int) -> Int { let i = 4 * (y * width + x); return Int(pixels[i]) * 3 + Int(pixels[i + 1]) * 6 + Int(pixels[i + 2]) }
        let across = CGFloat(vertical ? width : height), along = CGFloat(vertical ? height : width), limit = vertical ? width : height, reach = 5
        let a = max(0, Int(from * along)), b = min(vertical ? height : width, Int(to * along))
        var best = 0
        let low = max(1, min(limit - 2, Int(at.lowerBound * across) - reach)), high = max(low, min(limit - 2, Int(at.upperBound * across) + reach))
        for k in low...high {
            var n = 0
            for i in a..<max(a, b) { if abs(vertical ? light(k + 1, i) - light(k - 1, i) : light(i, k + 1) - light(i, k - 1)) > contrast { n += 1 } }
            best = max(best, n)
        }
        return Double(best) / Double(max(1, b - a))
    }

    /// How much of each side of a rectangle (left, right, top, bottom) has a sharp straight edge on or very near it.
    func edges(_ q: CGRect) -> [Double] {
        [border(at: q.minX...q.minX, from: q.minY, to: q.maxY, vertical: true), border(at: q.maxX...q.maxX, from: q.minY, to: q.maxY, vertical: true),
         border(at: q.minY...q.minY, from: q.minX, to: q.maxX, vertical: false), border(at: q.maxY...q.maxY, from: q.minX, to: q.maxX, vertical: false)]
    }
    func framed(_ q: CGRect) -> Bool { let e = edges(q).sorted(); return e[1] > 0.6 && e.reduce(0, +) > 2.4 }

    /// 1 for a line of plain white, -1 for a line of black, 0 for anything else. Balloons may lie across it here and there.
    private func plain(_ k: Int, _ a: Int, _ b: Int, vertical: Bool, share: Double = 0.8) -> Int {
        let a = max(0, a), b = min(b, vertical ? height : width)
        guard k >= 0, k < (vertical ? width : height), b > a else { return 0 }
        var black = 0, white = 0
        for i in a..<b {
            let p = 4 * (vertical ? i * width + k : k * width + i), c = (pixels[p], pixels[p + 1], pixels[p + 2])
            if max(c.0, c.1, c.2) < 50 { black += 1 } else if min(c.0, c.1, c.2) > 215 { white += 1 }
        }
        return Double(white) > share * Double(b - a) ? 1 : Double(black) > share * Double(b - a) ? -1 : 0
    }

    /// Whether a plain black or white line runs across a rectangle, at or very near a height (or, if vertical, a place along its width).
    func isDivided(_ q: CGRect, at: CGFloat, vertical: Bool) -> Bool {
        let (a, b) = vertical ? (Int(q.minY * CGFloat(height)), Int(q.maxY * CGFloat(height))) : (Int(q.minX * CGFloat(width)), Int(q.maxX * CGFloat(width)))
        let k = Int(at * CGFloat(vertical ? width : height)), reach = max(width, height) / 90
        // Not counting the ends, which lie in the panel's own frame.
        return (k - reach...k + reach).contains { plain($0, a + 6, b - 6, vertical: vertical, share: 0.9) != 0 }
    }

    /// Whether a strip of plain black or white runs along every side of a rectangle, just outside it.
    func hasGutter(round q: CGRect) -> Bool {
        let x0 = Int(q.minX * CGFloat(width)), x1 = Int(q.maxX * CGFloat(width)), y0 = Int(q.minY * CGFloat(height)), y1 = Int(q.maxY * CGFloat(height))
        let wide = max(width, height) / 180   // more than a drawn outline
        func side(_ edge: Int, _ step: Int, _ a: Int, _ b: Int, vertical: Bool) -> Bool {
            var run = 0, last = 0
            for d in -2...(3 * wide) { let c = plain(edge + step * d, a, b, vertical: vertical); run = c != 0 && c == last ? run + 1 : c != 0 ? 1 : 0; last = c; if run >= wide { return true } }
            return false
        }
        return side(x0, -1, y0, y1, vertical: true) && side(x1, 1, y0, y1, vertical: true) && side(y0, -1, x0, x1, vertical: false) && side(y1, 1, x0, x1, vertical: false)
    }

    /// Whether there is nothing to see in a part of the page: no lines, and no frame round it either.
    func isBlank(_ q: CGRect) -> Bool {
        // The neighbours' frames may run just inside it.
        let i = q.insetBy(dx: 0.012, dy: 0.012)
        let x0 = max(1, Int(i.minX * Double(width))), x1 = min(width - 1, Int(i.maxX * Double(width))), y0 = max(1, Int(i.minY * Double(height))), y1 = min(height - 1, Int(i.maxY * Double(height)))
        guard x1 > x0, y1 > y0 else { return true }
        func light(_ x: Int, _ y: Int) -> Int { let i = 4 * (y * width + x); return Int(pixels[i]) * 3 + Int(pixels[i + 1]) * 6 + Int(pixels[i + 2]) }
        var lines = 0
        for y in y0..<y1 { for x in x0..<x1 where abs(light(x + 1, y) - light(x - 1, y)) > 200 || abs(light(x, y + 1) - light(x, y - 1)) > 200 { lines += 1 } }
        return Double(lines) < 0.01 * Double((x1 - x0) * (y1 - y0)) && edges(q).filter { $0 > 0.6 }.count < 3
    }

    /// The most common colour around the page's outer edge.
    var edgeColour: (Int, Int, Int) {
        var bins: [Int: (n: Int, r: Int, g: Int, b: Int)] = [:]
        let d = max(2, width / 60)
        for y in 0..<height { for x in 0..<width where x < d || y < d || x >= width - d || y >= height - d {
            let i = 4 * (y * width + x), r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let key = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4)
            let o = bins[key] ?? (0, 0, 0, 0)
            bins[key] = (o.n + 1, o.r + r, o.g + g, o.b + b)
        } }
        let top = bins.values.max { $0.n < $1.n }!
        return (top.r / top.n, top.g / top.n, top.b / top.n)
    }
}

/// Finds panels by looking for the empty strips between them. Apple frameworks only.
public enum GutterDetector {
    struct Box: Equatable { var x0: Int, y0: Int, x1: Int, y1: Int; var w: Int { x1 - x0 }; var h: Int { y1 - y0 }; var area: Int { max(0, w) * max(0, h) } }

    public static func detect(_ image: CGImage) -> PanelResult {
        guard let r = PageRaster(image, longest: 900) else { return PanelResult(panels: [], confident: false, note: "no image") }
        var best: (PanelResult, Double)?
        var tried: [(Int, Int, Int)] = []
        for c in [r.edgeColour, (252, 252, 252), (6, 6, 6)] where !tried.contains(where: { abs($0.0 - c.0) + abs($0.1 - c.1) + abs($0.2 - c.2) < 45 }) {
            tried.append(c)
            let (result, score) = Pass(r, c).run()
            if best == nil || score > best!.1 { best = (result, score) }
        }
        return best!.0
    }

    /// Separate bits of the page, such as footnotes, that lie outside every panel. Page numbers are too small to count.
    static func strays(outside panels: [CGRect], image: CGImage) -> [CGRect] {
        guard let r = PageRaster(image, longest: 900), r.hasPlainBorder else { return [] }
        let w = Double(r.width), h = Double(r.height)
        let inner = CGRect(x: 0.006, y: 0.006, width: 0.988, height: 0.988)
        var bits = Pass(r, r.edgeColour).cut(Box(x0: 0, y0: 0, x1: r.width, y1: r.height), least: 40_000)
            .map { CGRect(x: Double($0.x0) / w, y: Double($0.y0) / h, width: Double($0.w) / w, height: Double($0.h) / h) }
            // Lettering never touches the page edge; slivers of bled art do.
            .filter { q in inner.contains(q) && panels.allSatisfy { q.fraction(inside: $0) < 0.2 } }
        // The cutting separates a line of lettering into words, so put lines back together before judging size.
        var joined = true
        while joined {
            joined = false
            search: for i in bits.indices { for j in bits.indices where j > i && bits[i].insetBy(dx: -0.012, dy: -0.004).intersects(bits[j].insetBy(dx: -0.012, dy: -0.004)) {
                bits[i] = bits[i].union(bits[j]); bits.remove(at: j); joined = true
                break search
            } }
        }
        return bits.filter { $0.width > 0.08 && $0.height > 0.005 && $0.area > 0.0007 }
    }

    /// Moves each side of a panel out to the empty gutter around it, so a caption or balloon the box cut through is shown whole.
    static func growToGutters(_ rects: [CGRect], image: CGImage) -> [CGRect] {
        guard let r = PageRaster(image, longest: 900), r.hasPlainBorder else { return rects }
        let p = Pass(r, r.edgeColour), w = Double(r.width), h = Double(r.height)
        let boxes = rects.map { Box(x0: max(0, Int($0.minX * w)), y0: max(0, Int($0.minY * h)), x1: min(r.width, Int($0.maxX * w)), y1: min(r.height, Int($0.maxY * h))) }
        return boxes.enumerated().map { n, b in
            guard b.w > 20, b.h > 20 else { return rects[n] }
            /// How far one side can go: over ink and gaps as thin as those between lines of lettering, but never into another panel.
            func reach(vertical: Bool, from edge: Int, _ step: Int) -> Int {
                let end = vertical ? r.width : r.height, inset = 4
                var last = 0, empty = 0
                for k in 1...45 {
                    let at = step > 0 ? edge + k - 1 : edge - k
                    guard at > 2, at < end - 3 else { break }
                    let line = vertical ? Box(x0: at, y0: b.y0 + inset, x1: at + 1, y1: b.y1 - inset) : Box(x0: b.x0 + inset, y0: at, x1: b.x1 - inset, y1: at + 1)
                    if boxes.enumerated().contains(where: { m, o in m != n && min(o.x1, line.x1) - max(o.x0, line.x0) > 0 && min(o.y1, line.y1) - max(o.y0, line.y0) > 0 }) { break }
                    if p.gutter(line.x0, line.y0, line.x1, line.y1) > 0.985 { empty += 1; if empty > 5 { break } } else { last = k; empty = 0 }
                }
                return last
            }
            let left = reach(vertical: true, from: b.x0, -1), right = reach(vertical: true, from: b.x1, 1), up = reach(vertical: false, from: b.y0, -1), down = reach(vertical: false, from: b.y1, 1)
            let q = rects[n]
            return CGRect(x: q.minX - Double(left) / w, y: q.minY - Double(up) / h, width: q.width + Double(left + right) / w, height: q.height + Double(up + down) / h)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }

    /// Cuts a box in two or more where a hard-edged gutter runs right across it. For panels a learned detector joined together.
    /// `certain` marks boxes the detector was sure of. Those are cut only at a wide gutter: a thin plain line in them is a post, a shadow or the space between two balloons.
    static func split(_ rects: [CGRect], certain: [Bool] = [], text: [CGRect] = [], image: CGImage) -> [CGRect] {
        guard let r = PageRaster(image, longest: 900) else { return rects }
        let e = r.edgeColour, passes = (abs(e.0 - 252) + abs(e.1 - 252) + abs(e.2 - 252) < 45 ? [e] : [e, (252, 252, 252)]).map { Pass(r, $0) }
        let w = Double(r.width), h = Double(r.height)
        func halve(_ q: CGRect, _ depth: Int, _ sure: Bool) -> [CGRect] {
            // Look a little inside the box, so its own border does not count.
            let b = Box(x0: max(0, Int(q.minX * w) + 3), y0: max(0, Int(q.minY * h) + 3), x1: min(r.width, Int(q.maxX * w) - 3), y1: min(r.height, Int(q.maxY * h) - 3))
            guard depth < 4, b.w > 40, b.h > 40 else { return [q] }
            for pass in passes { for vertical in [false, true] {
                let size = vertical ? b.w : b.h
                // Neither part may be a sliver, and the gap must not run through lettering: lines of text look like tiny gutters.
                let least = max(size / 6, (vertical ? r.width : r.height) / 11)
                func throughText(_ g: (Int, Int)) -> Bool {
                    let strip = vertical ? CGRect(x: Double(b.x0 + g.0) / w, y: q.minY, width: Double(g.1 - g.0) / w, height: q.height)
                                         : CGRect(x: q.minX, y: Double(b.y0 + g.0) / h, width: q.width, height: Double(g.1 - g.0) / h)
                    return text.reduce(0) { $0 + $1.overlap(strip) } > 0.3 * strip.area
                }
                guard let (from, to) = pass.strips(b, vertical: vertical, loose: true).first(where: { $0.0 > least && $0.1 < size - least && (!sure || $0.1 - $0.0 >= max(r.width, r.height) / 150) && $0.1 - $0.0 < max(r.width, r.height) / 20 && !throughText($0) }) else { continue }
                if vertical {
                    let x0 = Double(b.x0 + from) / w, x1 = Double(b.x0 + to) / w
                    return halve(CGRect(x: q.minX, y: q.minY, width: x0 - q.minX, height: q.height), depth + 1, sure) + halve(CGRect(x: x1, y: q.minY, width: q.maxX - x1, height: q.height), depth + 1, sure)
                }
                let y0 = Double(b.y0 + from) / h, y1 = Double(b.y0 + to) / h
                return halve(CGRect(x: q.minX, y: q.minY, width: q.width, height: y0 - q.minY), depth + 1, sure) + halve(CGRect(x: q.minX, y: y1, width: q.width, height: q.maxY - y1), depth + 1, sure)
            } }
            return [q]
        }
        return rects.enumerated().flatMap { i, q in
            // A panel with others drawn on top of it is left alone.
            rects.enumerated().contains { $0.offset != i && $0.element.fraction(inside: q) > 0.5 } ? [q] : halve(q, 0, i < certain.count && certain[i])
        }
    }

    /// One attempt, assuming the gutters are a particular colour.
    private struct Pass {
        let w: Int, h: Int, mask: [Bool], colour: (Int, Int, Int)
        private var sum: [Int32]   // summed-area table of the mask

        init(_ r: PageRaster, _ c: (Int, Int, Int)) {
            w = r.width; h = r.height; colour = c
            mask = r.mask(c, tolerance: 30)
            sum = [Int32](repeating: 0, count: (w + 1) * (h + 1))
            for y in 0..<h {
                var row: Int32 = 0
                for x in 0..<w { if mask[y * w + x] { row += 1 }; sum[(y + 1) * (w + 1) + x + 1] = sum[y * (w + 1) + x + 1] + row }
            }
        }

        func gutter(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Double {
            let n = (x1 - x0) * (y1 - y0)
            guard n > 0 else { return 1 }
            let s = sum[y1 * (w + 1) + x1] - sum[y0 * (w + 1) + x1] - sum[y1 * (w + 1) + x0] + sum[y0 * (w + 1) + x0]
            return Double(s) / Double(n)
        }

        func trim(_ b: Box) -> Box {
            var b = b
            while b.h > 0, gutter(b.x0, b.y0, b.x1, b.y0 + 1) > 0.992 { b.y0 += 1 }
            while b.h > 0, gutter(b.x0, b.y1 - 1, b.x1, b.y1) > 0.992 { b.y1 -= 1 }
            while b.w > 0, gutter(b.x0, b.y0, b.x0 + 1, b.y1) > 0.992 { b.x0 += 1 }
            while b.w > 0, gutter(b.x1 - 1, b.y0, b.x1, b.y1) > 0.992 { b.x1 -= 1 }
            return b
        }

        /// Strips crossing the whole box that are gutter colour. `loose` lets art or a balloon poke across,
        /// but then insists on a hard edge on both sides so pale skies are not mistaken for gutters.
        func strips(_ b: Box, vertical: Bool, loose: Bool) -> [(Int, Int)] {
            let length = vertical ? b.w : b.h, across = vertical ? b.h : b.w
            let end = max(2, across / 70), need = loose ? 0.86 : 0.98, thick = max(2, max(w, h) / 330)
            func line(_ i: Int) -> Double { vertical ? gutter(b.x0 + i, b.y0, b.x0 + i + 1, b.y1) : gutter(b.x0, b.y0 + i, b.x1, b.y0 + i + 1) }
            // The strip has to reach both ends: a white patch inside a framed panel stops at the frame.
            func reaches(_ i: Int) -> Bool {
                vertical ? gutter(b.x0 + i, b.y0, b.x0 + i + 1, b.y0 + end) > 0.6 && gutter(b.x0 + i, b.y1 - end, b.x0 + i + 1, b.y1) > 0.6
                         : gutter(b.x0, b.y0 + i, b.x0 + end, b.y0 + i + 1) > 0.6 && gutter(b.x1 - end, b.y0 + i, b.x1, b.y0 + i + 1) > 0.6
            }
            var out: [(Int, Int)] = [], start: Int?
            for i in 0...length {
                let hit = i < length && line(i) >= need && reaches(i)
                if hit { if start == nil { start = i } } else if let s = start {
                    start = nil
                    guard i - s >= thick, s > 0, i < length else { continue }
                    if loose {
                        let before = (max(0, s - 5)..<s).map(line).min() ?? 1, after = (i..<min(length, i + 5)).map(line).min() ?? 1
                        guard before < 0.4, after < 0.4 else { continue }
                    }
                    out.append((s, i))
                }
            }
            return out
        }

        func cut(_ box: Box, depth: Int = 0, least: Int = 2000) -> [Box] {
            let b = trim(box)
            if b.area < w * h / least { return [] }
            guard depth < 12, b.w > 8, b.h > 8 else { return [b] }   // specks cannot be cut, and looking for strips in them would run off the page
            for loose in [false, true] { for vertical in [false, true] {
                let s = strips(b, vertical: vertical, loose: loose)
                if s.isEmpty { continue }
                var parts: [Box] = [], at = 0
                for (from, to) in s + [(vertical ? b.w : b.h, 0)] {
                    parts.append(vertical ? Box(x0: b.x0 + at, y0: b.y0, x1: b.x0 + from, y1: b.y1) : Box(x0: b.x0, y0: b.y0 + at, x1: b.x1, y1: b.y0 + from))
                    at = to
                }
                return parts.flatMap { cut($0, depth: depth + 1, least: least) }
            } }
            return pieces(b)
        }

        /// Separate islands of art, for slanted or staggered gutters that no straight line can follow.
        func pieces(_ b: Box) -> [Box] {
            let bw = b.w, bh = b.h
            guard bw > 8, bh > 8 else { return [b] }
            var label = [Int32](repeating: 0, count: bw * bh)   // 0 unseen, -1 gutter, >0 island
            var stack: [Int] = []
            func open(_ i: Int) -> Bool { label[i] == 0 && mask[(b.y0 + i / bw) * w + b.x0 + i % bw] }
            for x in 0..<bw { for y in [0, bh - 1] where open(y * bw + x) { label[y * bw + x] = -1; stack.append(y * bw + x) } }
            for y in 0..<bh { for x in [0, bw - 1] where open(y * bw + x) { label[y * bw + x] = -1; stack.append(y * bw + x) } }
            func spread(_ mark: Int32, _ ok: (Int) -> Bool) -> (Box, Int) {
                var box = Box(x0: bw, y0: bh, x1: 0, y1: 0), n = 0
                while let i = stack.popLast() {
                    let x = i % bw, y = i / bw
                    n += 1
                    box.x0 = min(box.x0, x); box.x1 = max(box.x1, x + 1); box.y0 = min(box.y0, y); box.y1 = max(box.y1, y + 1)
                    for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < bw && ny < bh {
                        let j = ny * bw + nx
                        if ok(j) { label[j] = mark; stack.append(j) }
                    }
                }
                return (box, n)
            }
            _ = spread(-1, open)
            var found: [(box: Box, filled: Int)] = [], next: Int32 = 1
            for i in 0..<(bw * bh) where label[i] == 0 {
                label[i] = next; stack = [i]
                let (box, n) = spread(next) { label[$0] == 0 }
                next += 1
                found.append((box, n))
            }
            let large = found.filter { $0.filled > w * h / 90 }
            guard large.count > 1 else { return [b] }
            // Islands must look like panels: mostly filling their own rectangle, and not tangled together.
            for (i, a) in large.enumerated() {
                if Double(a.filled) < 0.6 * Double(a.box.area) { return [b] }
                for c in large[(i + 1)...] {
                    let x = min(a.box.x1, c.box.x1) - max(a.box.x0, c.box.x0), y = min(a.box.y1, c.box.y1) - max(a.box.y0, c.box.y0)
                    if x > 0, y > 0, Double(x * y) > 0.35 * Double(min(a.box.area, c.box.area)) { return [b] }
                }
            }
            return large.map { Box(x0: b.x0 + $0.box.x0, y0: b.y0 + $0.box.y0, x1: b.x0 + $0.box.x1, y1: b.y0 + $0.box.y1) }
        }

        func run() -> (PanelResult, Double) {
            let page = Double(w * h)
            var small: [Box] = [], panels: [Box] = []
            for b in cut(Box(x0: 0, y0: 0, x1: w, y1: h)) {
                if b.w < w / 14 || b.h < h / 28 || Double(b.area) < page * 0.008 { small.append(b) } else { panels.append(b) }
            }
            // Captions or footnotes outside any panel join the nearest one, so nothing readable is skipped. Page numbers do not count.
            for s in small where Double(s.area) > page * 0.0015 && s.w > w / 12 {
                func gap(_ p: Box) -> Int { max(0, max(p.x0 - s.x1, s.x0 - p.x1)) + max(0, max(p.y0 - s.y1, s.y0 - p.y1)) }
                if let i = panels.indices.min(by: { gap(panels[$0]) < gap(panels[$1]) }), gap(panels[i]) < h / 20 {
                    panels[i] = Box(x0: min(panels[i].x0, s.x0), y0: min(panels[i].y0, s.y0), x1: max(panels[i].x1, s.x1), y1: max(panels[i].y1, s.y1))
                }
            }
            let inked = 1 - gutter(0, 0, w, h)
            var covered = 0.0
            var support = 1.0
            for p in panels {
                covered += (1 - gutter(p.x0, p.y0, p.x1, p.y1)) * Double(p.area) / page
                support = min(support, edges(p))
            }
            let coverage = inked > 0 ? min(1, covered / inked) : 0
            let largest = panels.map { Double($0.area) / page }.max() ?? 0
            let confident = panels.count >= 2 && coverage > 0.96 && support > 0.62 && largest < 0.88
            let rects = panels.map { CGRect(x: Double($0.x0) / Double(w), y: Double($0.y0) / Double(h), width: Double($0.w) / Double(w), height: Double($0.h) / Double(h)) }
            let note = String(format: "gutter %d,%d,%d coverage %.2f edges %.2f largest %.2f", colour.0, colour.1, colour.2, coverage, support, largest)
            let score = (confident ? 10 : 0) + coverage + support + Double(min(panels.count, 12)) * 0.15
            return (PanelResult(panels: PanelOrder.sort(rects), confident: confident, note: note), score)
        }

        /// How much of a panel's outline has gutter, or the edge of the page, just outside it.
        func edges(_ p: Box) -> Double {
            let d = 2, slack = max(3, w / 90)
            let top = p.y0 <= slack ? 1 : gutter(p.x0, p.y0 - d, p.x1, p.y0), bottom = p.y1 >= h - slack ? 1 : gutter(p.x0, p.y1, p.x1, p.y1 + d)
            let left = p.x0 <= slack ? 1 : gutter(p.x0 - d, p.y0, p.x0, p.y1), right = p.x1 >= w - slack ? 1 : gutter(p.x1, p.y0, p.x1 + d, p.y1)
            return (Double(p.w) * (top + bottom) + Double(p.h) * (left + right)) / Double(2 * (p.w + p.h))
        }
    }
}
