import Foundation
import CoreML
import CoreVideo
import CoreGraphics
import CoreText

/// Turns raw boxes from any learned detector into a result safe to read by.
public enum PanelCleanup {
    public struct Box: Codable, Sendable { public var rect: CGRect; public var score: Double; public init(rect: CGRect, score: Double) { self.rect = rect; self.score = score } }

    /// Boxes scoring under 0.2 are hints: they only show where a box that is already known to be wrong comes apart.
    public static func clean(_ all: [Box], text: [CGRect] = [], faintText: [CGRect] = [], threshold: Double, image: CGImage, fillGaps: Bool = true) -> PanelResult {
        let raw = all.filter { $0.score >= 0.2 }, hints = all.filter { $0.score < threshold }
        var r = steps(raw, hints: hints, text: text, threshold: threshold, image: image, fillGaps: fillGaps)
        // Last of all, so that wider panels change neither their order nor whether they are trusted.
        r.panels = fitLettering(dropPieces(r.panels, raw: raw), text: text + faintText)
        return r
    }

    private static func steps(_ raw: [Box], hints: [Box], text: [CGRect], threshold: Double, image: CGImage, fillGaps: Bool) -> PanelResult {
        let page = CGRect(x: 0, y: 0, width: 1, height: 1)
        var kept: [Box] = []
        for b in raw.sorted(by: { $0.score > $1.score }) where b.score >= threshold {
            let r = b.rect.intersection(page)
            guard !r.isNull, r.area > 0.008, r.width > 0.05, r.height > 0.03, !kept.contains(where: { $0.rect.iou(r) > 0.6 }) else { continue }
            kept.append(Box(rect: r, score: b.score))
        }
        kept = joinHalves(kept)
        // A box that is just several others joined together adds nothing.
        kept = kept.enumerated().filter { i, b in
            let inside = kept.enumerated().filter { $0.offset != i && $0.element.rect.fraction(inside: b.rect) > 0.85 }.map(\.element.rect)
            return inside.count < 2 || inside.reduce(0) { $0 + $1.area } < 0.75 * b.rect.area
        }.map(\.element)
        kept = takeApart(kept, hints: hints, image: image)
        let insets = likelyInsets(raw, in: kept, below: threshold, image: image)
        let certain = kept.map { $0.score >= 0.9 }
        // Lettering in a panel the model only half saw belongs there, not to the neighbour that was found.
        let faint = raw.filter { b in b.score >= 0.3 && b.score < threshold && b.rect.area > 0.04 && kept.allSatisfy { b.rect.overlap($0.rect) < 0.1 * min(b.rect.area, $0.rect.area) } }.map(\.rect)
        let plain = finish(kept.map(\.rect) + insets, certain: certain, faint: faint, text: text, lowest: kept.map(\.score).min() ?? 0, sure: sure, image: image)
        // Only a page that would be shown whole is given a second chance, so filling gaps cannot spoil one that was right.
        guard fillGaps, !plain.confident, let raster = PageRaster(image, longest: 900) else { return plain }
        func filled(_ gap: CGRect, behindAnother: Bool = false) -> PanelResult? {
            // A space mostly taken up by lettering is an article or a credits block, not a picture.
            guard text.reduce(0, { $0 + $1.overlap(gap) }) < 0.5 * gap.area else { return nil }
            // Nothing but background there: leave it out, and do not hold it against the page.
            if raster.isBlank(gap) {
                let rest = finish(kept.map(\.rect) + insets, certain: certain, faint: faint, text: text, lowest: kept.map(\.score).min()!, sure: sure, guessed: true, empty: [gap], image: image)
                return rest.confident && isTidy(rest.panels, on: raster) ? rest : nil
            }
            // Weak scores are forgiven only when the model itself faintly saw a panel in that very place.
            let seen = raw.contains { $0.rect.iou(gap) > 0.7 }
            var boxes = kept.map(\.rect)
            // The space may be the rest of the picture beside it.
            if !behindAnother, let i = boxes.indices.first(where: { continues(boxes[$0], into: gap, raw: raw, seen: seen, raster: raster) }) { boxes[i] = boxes[i].union(gap) } else { boxes.append(gap) }
            var out = finish(boxes + insets, certain: certain, text: text, lowest: kept.map(\.score).min()!, sure: seen ? sureBesideGap : sure, guessed: true, image: image)
            out.note += seen ? ", gap filled (faintly seen)" : ", gap filled"
            return out.confident && isTidy(out.panels, on: raster) ? out : nil
        }
        if let gap = gap(in: kept.map(\.rect), image: image), let out = filled(gap) { return out }
        // The missing picture may be a big one with a small panel lying on it, which leaves no empty box where it is.
        for i in kept.indices where raster.framed(kept[i].rect) {
            let others = kept.indices.filter { $0 != i }.map { kept[$0].rect }, small = kept[i].rect
            if let gap = gap(in: others, image: image), small.fraction(inside: gap) > 0.9, small.area < 0.5 * gap.area,
               // Where the model saw nothing at all, the space must be full of art, or it may be only what is left between the panels.
               raw.contains(where: { $0.rect.iou(gap) > 0.7 }) || inked(gap, image) > 0.9, var out = filled(gap, behindAnother: true) { out.note += " below a panel"; return out }
        }
        // A big picture with a small panel lying on it often comes back doubtful and a little too small. Take it for a hint instead, and see whether the space there is a panel.
        // Only then: any other doubtful box means the whole page, as covers and credits have them too.
        let doubtful = kept.filter { $0.score < sure }
        if doubtful.count == 1, kept.contains(where: { $0.score >= sure && $0.rect.fraction(inside: doubtful[0].rect) > 0.9 && raster.framed($0.rect) }), let i = raw.firstIndex(where: { $0.score == doubtful[0].score && $0.rect.iou(doubtful[0].rect) > 0.9 }) {
            var again = raw
            again[i].score = threshold - 0.001
            let out = steps(again, hints: hints, text: text, threshold: threshold, image: image, fillGaps: true)
            if out.confident, out.panels.contains(where: { $0.iou(raw[i].rect) > 0.7 }) { return out }
        }
        return plain
    }

    /// Two panels with only black between them can come back as one box, which then covers part of the panel beside the upper one.
    /// That overlap shows something is wrong, and a faint box filling the rest of the row shows where the box comes apart.
    /// The page must have a plain line there: a tall picture with others lying on its side looks just the same to the model.
    static func takeApart(_ kept: [Box], hints: [Box], image: CGImage) -> [Box] {
        func crosses(_ a: CGRect, _ b: CGRect) -> Bool { let s = a.overlap(b) / min(a.area, b.area); return s > 0.15 && s < 0.9 }
        guard !hints.isEmpty, kept.indices.contains(where: { i in kept[(i + 1)...].contains { crosses(kept[i].rect, $0.rect) } }), let raster = PageRaster(image, longest: 900) else { return kept }
        var out = kept
        for i in kept.indices {
            let a = kept[i].rect
            func apart() -> [CGRect]? {
                for b in kept.indices.filter({ $0 != i }).map({ kept[$0].rect }) where crosses(a, b) {
                    for c in hints where c.rect.fraction(inside: a) > 0.9 && c.rect.overlap(b) < 0.1 * min(c.rect.area, b.area) { for across in [true, false] {
                        // Along the row, and from its top to its bottom; a column is a row on its side.
                        func lie(_ r: CGRect) -> CGRect { across ? r : CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width) }
                        let (a, b, c) = (lie(a), lie(b), lie(c.rect))
                        func near(_ p: CGFloat, _ q: CGFloat) -> Bool { abs(p - q) < 0.03 }
                        guard near(c.minY, max(a.minY, b.minY)), near(c.maxY, min(a.maxY, b.maxY)) else { continue }
                        let left = b.minX < c.minX   // the neighbour is on this side
                        guard left ? near(b.maxX, c.minX) && near(c.maxX, a.maxX) : near(b.minX, c.maxX) && near(c.minX, a.minX) else { continue }
                        let x0 = left ? c.minX : a.minX, x1 = left ? a.maxX : c.maxX, atTop = near(c.minY, a.minY)
                        guard atTop != near(c.maxY, a.maxY) else { continue }
                        let cut = atTop ? c.maxY : c.minY, width = x1 - x0
                        let piece = atTop ? CGRect(x: x0, y: a.minY, width: width, height: cut - a.minY) : CGRect(x: x0, y: cut, width: width, height: a.maxY - cut)
                        let rest = atTop ? CGRect(x: a.minX, y: cut, width: a.width, height: a.maxY - cut) : CGRect(x: a.minX, y: a.minY, width: a.width, height: cut - a.minY)
                        if min(piece.width, piece.height, rest.width, rest.height) > 0.08, raster.isDivided(lie(a), at: cut, vertical: !across) { return [lie(piece), lie(rest)] }
                    } }
                }
                return nil
            }
            if let parts = apart() { out[i].rect = parts[0]; out.append(Box(rect: parts[1], score: kept[i].score)) }
        }
        return out
    }

    /// Side by side with at most a sliver shared, or one inside the other. Panels that cut across each other mean the page was misread,
    /// unless the page shows the whole frame of the smaller one, lying on another. When it lies wholly across two or more, nobody can tell when it is to be read.
    static func isTidy(_ panels: [CGRect], on raster: PageRaster? = nil) -> Bool {
        panels.indices.allSatisfy { i in
            let a = panels[i], crossed = panels.indices.filter { j in
                let shared = a.overlap(panels[j]) / min(a.area, panels[j].area)
                return j != i && (a.area, i) < (panels[j].area, j) && shared >= 0.15 && shared <= 0.9
            }
            let wholly = crossed.count > 1 && crossed.reduce(0) { $0 + panels[$1].overlap(a) } > 0.75 * a.area
            return crossed.isEmpty || !wholly && raster?.framed(a) == true
        }
    }

    /// Whether a panel and the empty space beside it are one picture: they line up, and either nothing divides them on the page or the model faintly saw them as one.
    static func continues(_ panel: CGRect, into gap: CGRect, raw: [Box], seen: Bool, raster: PageRaster) -> Bool {
        let across = gap.maxY < panel.minY + 0.02 || gap.minY > panel.maxY - 0.02, along = gap.maxX < panel.minX + 0.02 || gap.minX > panel.maxX - 0.02
        guard across != along else { return false }
        let (a0, a1, b0, b1) = across ? (panel.minX, panel.maxX, gap.minX, gap.maxX) : (panel.minY, panel.maxY, gap.minY, gap.maxY)
        guard abs(a0 - b0) < 0.04, abs(a1 - b1) < 0.04 else { return false }
        let near = across ? (gap.minY < panel.minY ? (gap.maxY, panel.minY) : (panel.maxY, gap.minY)) : (gap.minX < panel.minX ? (gap.maxX, panel.minX) : (panel.maxX, gap.minX))
        guard abs(near.1 - near.0) < 0.03 else { return false }
        if !seen, raw.contains(where: { $0.rect.iou(panel.union(gap)) > 0.85 }) { return true }
        // A panel the model faintly saw there needs a stronger reason: not even a soft edge between them.
        let border = raster.border(at: min(near.0, near.1)...max(near.0, near.1), from: max(a0, b0), to: min(a1, b1), vertical: !across, contrast: seen ? 120 : 300)
        return border < (seen ? 0.2 : 0.5)
    }

    /// Splits, grows and trims the boxes until they are fit to read by, and decides whether they can be trusted.
    private static func finish(_ found: [CGRect], certain: [Bool], faint: [CGRect] = [], text: [CGRect], lowest: Double, sure: Double, guessed: Bool = false, empty: [CGRect] = [], image: CGImage) -> PanelResult {
        let page = CGRect(x: 0, y: 0, width: 1, height: 1)
        var rects = GutterDetector.split(found, certain: certain, text: text, image: image)
        // Balloons and captions poking out of a panel, or sitting just outside one, are shown with it.
        var lost = 0.0
        for t in text + GutterDetector.strays(outside: rects, image: image) where !rects.isEmpty && !rects.contains(where: { t.fraction(inside: $0) > 0.92 }) {
            func gap(_ p: CGRect) -> CGFloat { max(0, p.minX - t.maxX, t.minX - p.maxX) + max(0, p.minY - t.maxY, t.minY - p.maxY) }
            // Taking it in must not make the panel swell over its neighbours, as a heading across a whole row would.
            func swells(_ i: Int) -> Bool {
                let bigger = rects[i].union(t)
                return rects.indices.contains { $0 != i && rects[$0].fraction(inside: rects[i]) < 0.8 && bigger.overlap(rects[$0]) - rects[i].overlap(rects[$0]) > 0.12 * rects[$0].area }
            }
            // A block of text as big as the picture beside it is an article, not a caption.
            let near = text.contains(t) && faint.contains(where: { t.fraction(inside: $0) > 0.8 && t.area < 0.5 * $0.area }) ? [] : rects.indices.filter { gap(rects[$0]) < 0.05 && !swells($0) && rects[$0].union(t).area < 1.6 * rects[$0].area }
            if let i = near.max(by: { (t.overlap(rects[$0]), -gap(rects[$0])) < (t.overlap(rects[$1]), -gap(rects[$1])) }) { rects[i] = rects[i].union(t).intersection(page) }
            else { lost = max(lost, t.area * (1 - (rects.map { t.fraction(inside: $0) }.max() ?? 0))) }
        }
        rects = GutterDetector.growToGutters(rects, image: image)
        // Trimming must not leave art out: a little of the neighbour in view is better than a strip of the page nobody sees.
        let raster = PageRaster(image, longest: 900), trimmed = trimCovered(rects, raster: raster)
        func shown(_ t: CGRect, _ r: [CGRect]) -> CGFloat { r.map { t.fraction(inside: $0) }.max() ?? 0 }
        func judged(_ rects: [CGRect]) -> PanelResult {
            let panels = PanelOrder.sort(rects), missed = uncovered(panels + empty, image)
            // When one "panel" is the page itself, the others lie on it. Splash first and then the insets only makes sense when they are all low on the page.
            let pageItself = panels.contains { p in p.area > 0.75 && panels.contains { $0 != p && $0.fraction(inside: p) > 0.8 && $0.minY < 0.6 } }
            let ok = panels.count >= 2 && missed < 0.06 && lost < 0.01 && !pageItself && (lowest >= sure || !guessed && panels.count >= 4 && lowest >= sureWhenComplete && missed < 0.02 && isTidy(panels, on: raster))
            return PanelResult(panels: panels, confident: ok, note: String(format: "missed %.2f stray %.3f lowest score %.2f", missed, lost, lowest))
        }
        guard uncovered(trimmed, image) < uncovered(rects, image) + 0.02, text.allSatisfy({ shown($0, trimmed) > min(0.9, shown($0, rects) - 0.05) }) else { return judged(rects) }
        let tight = judged(trimmed)
        guard !tight.confident else { return tight }
        // What the trimming left over may be all that is wrong.
        let loose = judged(rects)
        return loose.confident ? loose : tight
    }

    /// If the model is less sure than this about any panel, the whole page is shown.
    static let sure = 0.7
    /// The same when four or more panels fit together and leave nothing of the page over, which wrong ones hardly ever do. Not used beside a filled gap, which would always fit. Two or three doubtful ones are more often a cover or a page of credits.
    static let sureWhenComplete = 0.5
    /// The same on a page completed by filling a gap where the model had faintly seen a panel.
    static let sureBesideGap = 0.55

    /// The one place on the page with room for a missing panel: the largest empty box between the panels found, if it is full of art.
    static func gap(in panels: [CGRect], image: CGImage) -> CGRect? {
        guard panels.count >= 2, let r = PageRaster(image, longest: 300) else { return nil }
        let ground = r.mask(r.edgeColour, tolerance: 34), white = r.mask((252, 252, 252), tolerance: 30), w = r.width, h = r.height
        // Ink counted from the top left corner, so any box can be measured at once.
        var sum = [Int](repeating: 0, count: (w + 1) * (h + 1))
        for y in 0..<h { for x in 0..<w { sum[(y + 1) * (w + 1) + x + 1] = sum[y * (w + 1) + x + 1] + sum[(y + 1) * (w + 1) + x] - sum[y * (w + 1) + x] + (ground[y * w + x] || white[y * w + x] ? 0 : 1) } }
        func ink(_ q: CGRect) -> Double {
            let x0 = Int((q.minX * Double(w)).rounded()), x1 = Int((q.maxX * Double(w)).rounded()), y0 = Int((q.minY * Double(h)).rounded()), y1 = Int((q.maxY * Double(h)).rounded())
            guard x1 > x0, y1 > y0 else { return 0 }
            return Double(sum[y1 * (w + 1) + x1] - sum[y0 * (w + 1) + x1] - sum[y1 * (w + 1) + x0] + sum[y0 * (w + 1) + x0]) / Double((x1 - x0) * (y1 - y0))
        }
        let xs = ([0, 1] + panels.flatMap { [$0.minX, $0.maxX] }).sorted(), ys = ([0, 1] + panels.flatMap { [$0.minY, $0.maxY] }).sorted()
        var best: CGRect?
        for x0 in xs { for x1 in xs where x1 - x0 > 0.15 { for y0 in ys { for y1 in ys where y1 - y0 > 0.08 {
            let q = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            if q.area > max(0.04, best?.area ?? 0), panels.allSatisfy({ let o = q.intersection($0); return o.isNull || min(o.width, o.height) < 0.02 }) { best = q }
        } } } }
        guard var q = best else { return nil }
        // Leave out the gutters and margins round it.
        let step = 1 / Double(max(w, h))
        while q.width > 0.1, ink(CGRect(x: q.minX, y: q.minY, width: 2 * step, height: q.height)) < 0.05 { q.origin.x += step; q.size.width -= step }
        while q.width > 0.1, ink(CGRect(x: q.maxX - 2 * step, y: q.minY, width: 2 * step, height: q.height)) < 0.05 { q.size.width -= step }
        while q.height > 0.05, ink(CGRect(x: q.minX, y: q.minY, width: q.width, height: 2 * step)) < 0.05 { q.origin.y += step; q.size.height -= step }
        while q.height > 0.05, ink(CGRect(x: q.minX, y: q.maxY - 2 * step, width: q.width, height: 2 * step)) < 0.05 { q.size.height -= step }
        return q.width > 0.15 && q.height > 0.08 && q.area > 0.04 && ink(q) > 0.4 ? q : nil
    }

    /// How much of a part of the page is anything but paper.
    private static func inked(_ q: CGRect, _ image: CGImage) -> Double {
        guard let r = PageRaster(image, longest: 300) else { return 0 }
        let ground = r.mask(r.edgeColour, tolerance: 34), white = r.mask((252, 252, 252), tolerance: 30)
        var ink = 0, all = 0
        for y in Int(q.minY * CGFloat(r.height))..<min(r.height, Int(q.maxY * CGFloat(r.height))) { for x in Int(q.minX * CGFloat(r.width))..<min(r.width, Int(q.maxX * CGFloat(r.width))) {
            all += 1
            if !ground[y * r.width + x] && !white[y * r.width + x] { ink += 1 }
        } }
        return Double(ink) / Double(max(1, all))
    }

    /// Widens panels so that no balloon or caption is cut by a panel's edge. A little of the neighbour in view is better than half a sentence.
    static func fitLettering(_ panels: [CGRect], text: [CGRect]) -> [CGRect] {
        var out = panels
        let page = CGRect(x: 0, y: 0, width: 1, height: 1)
        /// Whether panel `i` can take the lettering in without becoming mostly something else.
        func widened(_ i: Int, _ t: CGRect) -> CGRect? {
            let bigger = out[i].union(t.insetBy(dx: -0.004, dy: -0.003)).intersection(page)
            guard bigger.area < 1.6 * panels[i].area else { return nil }
            let fits = panels.indices.allSatisfy { j in
                // Nothing changes for a panel lying on this one, or one that this one lies on.
                j == i || panels[j].fraction(inside: panels[i]) > 0.8 || panels[i].fraction(inside: panels[j]) > 0.8
                    || bigger.overlap(panels[j]) - panels[i].overlap(panels[j]) < 0.4 * panels[j].area
            }
            return fits ? bigger : nil
        }
        for t in text where t.area > 0 {
            func cut(_ i: Int) -> Bool { t.fraction(inside: out[i]) < 0.985 }
            // Lettering just outside a panel counts as touching it.
            let touching = panels.indices.filter { t.overlap(panels[$0].insetBy(dx: -0.015, dy: -0.01)) > 0.05 * t.area }.sorted { t.fraction(inside: panels[$0]) > t.fraction(inside: panels[$1]) }
            if touching.allSatisfy(cut) {
                for i in touching { if let r = widened(i, t) { out[i] = r; break } }
            } else {
                // Whole in the big picture, but cut by the edge of an inset that it belongs to.
                for i in touching where cut(i) && t.fraction(inside: panels[i]) > 0.4 && panels.contains(where: { $0 != panels[i] && panels[i].fraction(inside: $0) > 0.8 }) {
                    if let r = widened(i, t) { out[i] = r }
                }
            }
        }
        return out
    }

    /// Where neighbours cover the whole of one side of a panel, that side belongs to them: pull the panel's edge back to theirs.
    /// Not when the page shows the panel's own frame there, and none at theirs: then it is the panel that lies on top.
    static func trimCovered(_ rects: [CGRect], raster: PageRaster? = nil) -> [CGRect] {
        func along(_ r: CGRect, _ vertical: Bool) -> (CGFloat, CGFloat) { vertical ? (r.minY, r.maxY) : (r.minX, r.maxX) }
        var out = rects
        for i in rects.indices { for vertical in [true, false] { for low in [true, false] {
            let p = out[i], (a, b) = along(p, vertical), (c, d) = along(p, !vertical)
            // A picture lying on top of others is shown whole.
            if rects.indices.reduce(0, { $1 == i ? $0 : $0 + rects[$1].overlap(rects[i]) }) > 0.75 * rects[i].area { continue }
            // Others reaching this side without going as far as the middle.
            let over = rects.indices.filter { j in
                let (e, f) = along(rects[j], vertical)
                return j != i && rects[j].overlap(p) > 0 && (low ? e < a + 0.02 && f < (a + b) / 2 : f > b - 0.02 && e > (a + b) / 2)
            }.map { rects[$0] }
            var covered: CGFloat = 0, reach = c
            for (e, f) in over.map({ along($0, !vertical) }).sorted(by: { $0.0 < $1.0 }) { covered += max(0, min(f, d) - max(e, reach)); reach = max(reach, f) }
            guard covered > 0.85 * (d - c) else { continue }
            let edge = low ? over.map { along($0, vertical).1 }.min()! : over.map { along($0, vertical).0 }.max()!
            if let raster {
                let side = low ? a : b, mine = raster.border(at: side...side, from: c, to: d, vertical: !vertical)
                if mine > 0.45, mine > raster.border(at: edge...edge, from: c, to: d, vertical: !vertical) + 0.2 { continue }
            }
            let (x, y) = low ? (max(a, edge), b) : (a, min(b, edge))
            out[i] = vertical ? CGRect(x: p.minX, y: x, width: p.width, height: y - x) : CGRect(x: x, y: p.minY, width: y - x, height: p.height)
        } } }
        return out
    }

    /// One panel sometimes comes back as two overlapping parts of the same width or height. Separate panels hardly ever overlap like that.
    static func joinHalves(_ boxes: [Box]) -> [Box] {
        var boxes = boxes
        while true {
            var pair: (Int, Int)?
            for i in boxes.indices { for j in boxes.indices where j > i && min(boxes[i].score, boxes[j].score) < 0.8 {
                let a = boxes[i].rect, b = boxes[j].rect, shared = a.overlap(b) / min(a.area, b.area)
                func along(_ a0: CGFloat, _ a1: CGFloat, _ b0: CGFloat, _ b1: CGFloat) -> CGFloat { (min(a1, b1) - max(a0, b0)) / (max(a1, b1) - min(a0, b0)) }
                if shared > 0.15, shared < 0.8, max(along(a.minX, a.maxX, b.minX, b.maxX), along(a.minY, a.maxY, b.minY, b.maxY)) > 0.9 { pair = pair ?? (i, j) }
            } }
            guard let (i, j) = pair else { return boxes }
            boxes[i] = Box(rect: boxes[i].rect.union(boxes[j].rect), score: max(boxes[i].score, boxes[j].score))
            boxes.remove(at: j)
        }
    }

    /// A picture sometimes comes back whole and also as a doubtful piece of itself: as high or as wide as the picture and reaching one end of it.
    /// Reading both would show that part twice, and the whole leaves nothing out.
    static func dropPieces(_ panels: [CGRect], raw: [Box]) -> [CGRect] {
        panels.filter { p in
            let score = raw.max { $0.rect.iou(p) < $1.rect.iou(p) }?.score ?? 1
            return score >= sure || !panels.contains { whole in
                p.area < 0.85 * whole.area && p.fraction(inside: whole) > 0.9
                    && [p.minX - whole.minX, whole.maxX - p.maxX, p.minY - whole.minY, whole.maxY - p.maxY].filter { abs($0) < 0.02 }.count == 3
            }
        }
    }

    /// Insets the model half noticed, kept only when the page really has a frame there with a gutter round it, or in line with one that was found.
    /// Posters, windows and tables have straight edges as well. An inset left out is still seen in the panel it lies on.
    static func likelyInsets(_ raw: [Box], in kept: [Box], below threshold: Double, image: CGImage) -> [CGRect] {
        let maybe = raw.filter { b in
            b.score < threshold && b.score >= 0.2 && b.rect.area > 0.012 && b.rect.width > 0.08 && b.rect.height > 0.05
                // Clear of its parent's own edges: a straight line right across a panel is usually a wall or a window.
                && kept.contains { $0.rect.insetBy(dx: 0.006, dy: 0.006).contains(b.rect) && b.rect.area < 0.5 * $0.rect.area }
                // Not the same picture over again.
                && !kept.contains { $0.rect.iou(b.rect) > 0.5 }
                && kept.allSatisfy { b.rect.fraction(inside: $0.rect) > 0.95 || b.rect.overlap($0.rect) < 0.05 * min(b.rect.area, $0.rect.area) }
        }.sorted { $0.score > $1.score }
        guard !maybe.isEmpty, let r = PageRaster(image, longest: 900) else { return [] }
        /// Beside a panel that was found, as high as that one and level with it.
        func isInRow(_ q: CGRect) -> Bool {
            kept.contains { k in abs(k.rect.minY - q.minY) < 0.015 && abs(k.rect.maxY - q.maxY) < 0.015 && max(k.rect.minX - q.maxX, q.minX - k.rect.maxX) < 0.04 && k.rect.overlap(q) < 0.05 * q.area }
        }
        var out: [CGRect] = []
        for b in maybe where !out.contains(where: { $0.overlap(b.rect) > 0 }) && r.framed(b.rect) && (r.hasGutter(round: b.rect) || isInRow(b.rect)) { out.append(b.rect) }
        return out
    }

    /// Share of the page's art lying outside every panel. This is what stops panel mode silently skipping something.
    static func uncovered(_ panels: [CGRect], _ image: CGImage) -> Double {
        guard let r = PageRaster(image, longest: 300) else { return 1 }
        let mask = r.mask(r.edgeColour, tolerance: 34), white = r.mask((252, 252, 252), tolerance: 30)
        var ink = 0, out = 0
        for y in 0..<r.height { for x in 0..<r.width where !mask[y * r.width + x] && !white[y * r.width + x] {
            ink += 1
            let p = CGPoint(x: (Double(x) + 0.5) / Double(r.width), y: (Double(y) + 0.5) / Double(r.height))
            if !panels.contains(where: { $0.insetBy(dx: -0.012, dy: -0.012).contains(p) }) { out += 1 }
        } }
        return ink > 0 ? Double(out) / Double(ink) : 0
    }
}

/// RF-DETR panel detector (forkger, Apache-2.0) through Core ML.
public final class ModelDetector: @unchecked Sendable {   // MLModel predictions are thread-safe
    private let model: MLModel
    private static let side = 576

    public init(package: URL, units: MLComputeUnits = .all) throws {
        let c = MLModelConfiguration()
        c.computeUnits = units
        model = try MLModel(contentsOf: package.pathExtension == "mlmodelc" ? package : MLModel.compileModel(at: package), configuration: c)
    }

    /// Everything the model proposes, as panels and as speech or caption boxes.
    public func boxes(_ image: CGImage, above least: Double = 0.2) throws -> (panels: [PanelCleanup.Box], text: [PanelCleanup.Box]) {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, Self.side, Self.side, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        guard let buffer else { throw ComicError.unreadable("no memory for the detector") }
        CVPixelBufferLockBaseAddress(buffer, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Self.side, height: Self.side, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)]))
        let arrays = out.featureNames.compactMap { out.featureValue(for: $0)?.multiArrayValue }
        guard let dets = arrays.first(where: { $0.shape.last == 4 }), let logits = arrays.first(where: { $0.shape.last == 5 }) else { throw ComicError.unsupported("unexpected detector output") }
        var found: [[PanelCleanup.Box]] = [[], []]
        for i in 0..<dets.shape[1].intValue {
            func d(_ k: Int) -> Double { dets[[0, i, k] as [NSNumber]].doubleValue }
            for kind in 0...1 {   // channel 1 is panel, 2 is text
                let score = 1 / (1 + exp(-logits[[0, i, kind + 1] as [NSNumber]].doubleValue))
                if score > least { found[kind].append(.init(rect: CGRect(x: d(0) - d(2) / 2, y: d(1) - d(3) / 2, width: d(2), height: d(3)), score: score)) }
            }
        }
        return (found[0], found[1])
    }

    public func detect(_ image: CGImage, threshold: Double = 0.5) throws -> PanelResult {
        let all = try boxes(image, above: 0.08), b = (panels: all.panels.filter { $0.score > 0.2 }, text: all.text.filter { $0.score > 0.2 })
        var r = PanelCleanup.clean(all.panels, text: b.text.filter { $0.score > 0.5 }.map(\.rect), faintText: b.text.filter { $0.score > 0.3 && $0.score <= 0.5 }.map(\.rect), threshold: threshold, image: image)
        if r.steps.isEmpty {
            r.closeUps = CloseUp.parts(panels: b.panels, text: b.text, image: image)
            r.shape = CGSize(width: image.width, height: image.height)
        }
        return r
    }
}

/// Draws numbered outlines over a page, for looking at results.
public enum PanelDebug {
    public static func draw(_ result: PanelResult, on image: CGImage, longest: Int = 1100, title: String = "") -> CGImage {
        let k = min(1, CGFloat(longest) / CGFloat(max(image.width, image.height))), w = CGFloat(image.width) * k, h = CGFloat(image.height) * k
        let c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let colour = result.steps.isEmpty ? CGColor(red: 1, green: 0.55, blue: 0, alpha: 1) : CGColor(red: 0, green: 0.85, blue: 0.2, alpha: 1)
        for (i, p) in result.panels.enumerated() {
            let r = CGRect(x: p.minX * w, y: (1 - p.maxY) * h, width: p.width * w, height: p.height * h)
            c.setStrokeColor(CGColor(gray: 0, alpha: 1)); c.setLineWidth(9); c.stroke(r.insetBy(dx: 3, dy: 3))
            c.setStrokeColor(colour); c.setLineWidth(5); c.stroke(r.insetBy(dx: 3, dy: 3))
            label("\(i + 1)", CGPoint(x: r.midX, y: r.midY), 54, colour, c)
        }
        let verdict = result.steps.isEmpty ? "WHOLE PAGE" : "\(result.panels.count) panels"
        label("\(title) \(verdict)", CGPoint(x: w / 2, y: 18), 22, CGColor(gray: 1, alpha: 1), c)
        return c.makeImage()!
    }
    private static func label(_ s: String, _ p: CGPoint, _ size: CGFloat, _ colour: CGColor, _ c: CGContext) {
        let f = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.init(kCTFontAttributeName as String): f, .init(kCTForegroundColorAttributeName as String): colour]))
        let b = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        c.setFillColor(CGColor(gray: 0, alpha: 0.75))
        c.fill(CGRect(x: p.x - b.width / 2 - 8, y: p.y - size * 0.55, width: b.width + 16, height: size * 1.1))
        c.textPosition = CGPoint(x: p.x - b.width / 2, y: p.y - size * 0.35)
        CTLineDraw(line, c)
    }
}
