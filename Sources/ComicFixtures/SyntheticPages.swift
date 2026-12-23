import Foundation
import CoreGraphics
import CoreText

/// Pages with known panel positions, for measuring panel detection.
public enum SyntheticPages {
    public enum Layout: String, CaseIterable, Codable, Sendable {
        case grid, unevenRows, blackGutters, colouredGutters, borderless, inset, splash, breakout, fullBleed, slanted
    }
    public struct Page: @unchecked Sendable { public var layout: Layout, image: CGImage, panels: [CGRect] }

    struct Random { var s: UInt64
        mutating func next() -> Double { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53) }
        mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
        mutating func int(_ a: Int, _ b: Int) -> Int { min(b, a + Int(next() * Double(b - a + 1))) }
        mutating func chance(_ p: Double) -> Bool { next() < p }
    }

    /// Drawn y-down at 1000 x 1540, like a typical comic page.
    public static func make(_ layout: Layout, seed: Int) -> Page {
        var r = Random(s: UInt64(seed) &* 1_000_003 &+ UInt64(Layout.allCases.firstIndex(of: layout)!) &* 7919)
        let W = 1000.0, H = 1540.0
        let c = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.translateBy(x: 0, y: H); c.scaleBy(x: 1, y: -1)
        let paper: CGColor = switch layout {
        case .blackGutters: CGColor(gray: r.range(0, 0.04), alpha: 1)
        case .colouredGutters: CGColor(red: r.range(0.1, 0.95), green: r.range(0.1, 0.9), blue: r.range(0.1, 0.9), alpha: 1)
        default: CGColor(gray: r.range(0.97, 1), alpha: 1)
        }
        c.setFillColor(paper); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        let margin = layout == .fullBleed ? 0 : r.range(30, 75), gap = r.range(9, 24)
        let inner = CGRect(x: margin, y: margin, width: W - 2 * margin, height: H - 2 * margin)
        var panels = [CGRect]()

        switch layout {
        case .splash: panels = []
            let whole = r.chance(0.6) ? CGRect(x: 0, y: 0, width: W, height: H) : inner
            art(whole, &r, c); frame(whole, c, 4); captions(whole, &r, c)
        case .grid:
            let rows = r.int(2, 4), cols = r.int(1, 3)
            let w = (inner.width - gap * Double(cols - 1)) / Double(cols), h = (inner.height - gap * Double(rows - 1)) / Double(rows)
            for y in 0..<rows { for x in 0..<cols { panels.append(CGRect(x: inner.minX + Double(x) * (w + gap), y: inner.minY + Double(y) * (h + gap), width: w, height: h)) } }
            for p in panels { panel(p, &r, c) }
        case .slanted:
            var y = inner.minY
            let rows = r.int(2, 4), h = (inner.height - 30 * Double(rows - 1)) / Double(rows)
            for _ in 0..<rows {
                let cols = r.int(1, 3), tilt = r.range(12, 45)
                let w = (inner.width - (gap + tilt) * Double(cols - 1)) / Double(cols)
                for k in 0..<cols {
                    let x0 = inner.minX + Double(k) * (w + gap + tilt), a = k == 0 ? 0 : tilt / 2, b = k == cols - 1 ? 0 : tilt / 2
                    let path = CGMutablePath()
                    path.addLines(between: [CGPoint(x: x0 - a, y: y), CGPoint(x: x0 + w + b, y: y), CGPoint(x: x0 + w - b, y: y + h), CGPoint(x: x0 + a, y: y + h)]); path.closeSubpath()
                    c.saveGState(); c.addPath(path); c.clip(); art(path.boundingBox, &r, c); c.restoreGState()
                    c.setStrokeColor(.black); c.setLineWidth(4); c.addPath(path); c.strokePath()
                    panels.append(path.boundingBox)
                }
                y += h + 30
            }
        default:
            panels = irregular(inner, gap, &r)
            let open = layout == .borderless ? Set((0..<r.int(1, 2)).map { _ in r.int(0, panels.count - 1) }) : []
            for (i, p) in panels.enumerated() {
                if open.contains(i) { figures(p.insetBy(dx: p.width * 0.03, dy: p.height * 0.03), &r, c, count: max(3, Int(p.width / 110))); balloon(CGRect(x: p.minX + 8, y: p.minY + 6, width: p.width * 0.4, height: p.height * 0.28), &r, c) }
                else { panel(p, &r, c, framed: layout != .blackGutters || r.chance(0.5)) }
            }
            if layout == .inset {
                let i = panels.indices.max { panels[$0].width * panels[$0].height < panels[$1].width * panels[$1].height }!, big = panels[i]
                let w = big.width * r.range(0.25, 0.4), h = big.height * r.range(0.28, 0.42)
                let p = CGRect(x: r.chance(0.5) ? big.minX + 18 : big.maxX - w - 18, y: r.chance(0.5) ? big.minY + 18 : big.maxY - h - 18, width: w, height: h)
                if r.chance(0.6) { c.setFillColor(.white); c.fill(p.insetBy(dx: -8, dy: -8)) }
                let opens = p.minX - big.minX < big.width * 0.12 && p.minY - big.minY < big.height * 0.12
                panel(p, &r, c); panels.insert(p, at: opens ? i : i + 1)   // an inset in the top-left corner is read first
            }
            if layout == .breakout {
                for _ in 0..<r.int(1, 2) {
                    let p = panels[r.int(0, panels.count - 1)]
                    let q = CGPoint(x: r.chance(0.5) ? p.minX : p.maxX, y: r.range(p.minY + p.height * 0.3, p.maxY))
                    figure(CGRect(x: q.x - 55, y: q.y - 80, width: 110, height: 210), &r, c)
                }
                let p = panels[r.int(0, panels.count - 1)]
                balloon(CGRect(x: p.midX - 90, y: p.maxY - 40, width: 180, height: 90), &r, c)
            }
        }
        let unit = panels.map { CGRect(x: $0.minX / W, y: $0.minY / H, width: $0.width / W, height: $0.height / H) }
        return Page(layout: layout, image: c.makeImage()!, panels: unit)
    }

    /// Rows of differing heights; some rows hold a tall panel beside a stack.
    private static func irregular(_ area: CGRect, _ gap: Double, _ r: inout Random) -> [CGRect] {
        let rows = r.int(2, 4), weights = (0..<rows).map { _ in r.range(0.7, 1.6) }, total = weights.reduce(0, +), space = area.height - gap * Double(rows - 1)
        var y = area.minY, out: [CGRect] = []
        for k in weights {
            let h = space * k / total, row = CGRect(x: area.minX, y: y, width: area.width, height: h)
            let cols = r.int(1, 3)
            if h > 380, r.chance(0.35) {
                let w = area.width * r.range(0.35, 0.6), n = r.int(2, 3), s = (h - gap * Double(n - 1)) / Double(n)
                let tallLeft = r.chance(0.6), x = tallLeft ? row.minX : row.maxX - w, sx = tallLeft ? x + w + gap : row.minX, sw = area.width - w - gap
                let stack = (0..<n).map { CGRect(x: sx, y: y + Double($0) * (s + gap), width: sw, height: s) }, tall = CGRect(x: x, y: y, width: w, height: h)
                out += tallLeft ? [tall] + stack : stack + [tall]
            } else {
                let ws = (0..<cols).map { _ in r.range(0.7, 1.5) }, t = ws.reduce(0, +), sp = area.width - gap * Double(cols - 1)
                var x = row.minX
                for q in ws { out.append(CGRect(x: x, y: y, width: sp * q / t, height: h)); x += sp * q / t + gap }
            }
            y += h + gap
        }
        return out
    }

    private static func colour(_ r: inout Random, _ lo: Double = 0.1, _ hi: Double = 0.9) -> CGColor { CGColor(red: r.range(lo, hi), green: r.range(lo, hi), blue: r.range(lo, hi), alpha: 1) }

    private static func panel(_ p: CGRect, _ r: inout Random, _ c: CGContext, framed: Bool = true) {
        c.saveGState(); c.clip(to: p); art(p, &r, c); captions(p, &r, c); c.restoreGState()
        if framed { frame(p, c, r.range(2, 5)) }
    }
    private static func frame(_ p: CGRect, _ c: CGContext, _ w: Double) { c.setStrokeColor(.black); c.setLineWidth(w); c.stroke(p.insetBy(dx: w / 2, dy: w / 2)) }

    /// Sky, ground, figures, speed lines and sometimes near-white or near-black backgrounds, which is what fools detectors.
    private static func art(_ p: CGRect, _ r: inout Random, _ c: CGContext) {
        let kind = r.next()
        let a = kind < 0.15 ? CGColor(gray: r.range(0.94, 1), alpha: 1) : kind < 0.27 ? CGColor(gray: r.range(0, 0.07), alpha: 1) : colour(&r), b = kind < 0.27 ? a : colour(&r)
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [a, b] as CFArray, locations: nil)!
        c.saveGState(); c.clip(to: p)
        c.drawLinearGradient(g, start: CGPoint(x: p.minX, y: p.minY), end: CGPoint(x: p.minX + p.width * r.range(0, 1), y: p.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        if r.chance(0.4) { c.setFillColor(colour(&r)); c.fill(CGRect(x: p.minX, y: p.minY + p.height * r.range(0.55, 0.85), width: p.width, height: p.height)) }
        if r.chance(0.35) { for _ in 0..<r.int(2, 5) { c.setFillColor(colour(&r)); let w = p.width * r.range(0.08, 0.25), h = p.height * r.range(0.3, 0.8); c.fill(CGRect(x: r.range(p.minX, p.maxX - w), y: p.maxY - h, width: w, height: h)) } }
        c.setStrokeColor(CGColor(gray: r.chance(0.7) ? 0 : 1, alpha: 0.8))
        for _ in 0..<r.int(10, 60) { c.setLineWidth(r.range(0.5, 2.5)); let x = r.range(p.minX, p.maxX), y = r.range(p.minY, p.maxY); c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + r.range(-90, 90), y: y + r.range(-60, 60))) ; c.strokePath() }
        figures(p, &r, c, count: r.int(1, 3))
        c.restoreGState()
    }
    private static func figures(_ p: CGRect, _ r: inout Random, _ c: CGContext, count: Int) {
        for i in 0..<count { let w = min(p.width / Double(count), p.height * 0.55), slot = p.width / Double(count); figure(CGRect(x: p.minX + slot * Double(i) + (slot - w) / 2, y: p.minY + p.height * r.range(0.02, 0.15), width: w, height: p.height * 0.86), &r, c) }
    }
    private static func figure(_ f: CGRect, _ r: inout Random, _ c: CGContext) {
        c.setStrokeColor(.black); c.setLineWidth(3)
        c.setFillColor(colour(&r)); let body = CGRect(x: f.minX, y: f.minY + f.height * 0.28, width: f.width, height: f.height * 0.72); c.fillEllipse(in: body); c.strokeEllipse(in: body)
        c.setFillColor(colour(&r, 0.4, 0.95)); let head = CGRect(x: f.midX - f.width * 0.24, y: f.minY, width: f.width * 0.48, height: f.height * 0.34); c.fillEllipse(in: head); c.strokeEllipse(in: head)
    }
    private static func balloon(_ b: CGRect, _ r: inout Random, _ c: CGContext) {
        c.setFillColor(.white); c.setStrokeColor(.black); c.setLineWidth(2.5); c.fillEllipse(in: b); c.strokeEllipse(in: b)
        c.setLineWidth(3)
        for k in 0..<3 { let y = b.midY + Double(k - 1) * b.height * 0.17, w = b.width * r.range(0.35, 0.6); c.move(to: CGPoint(x: b.midX - w / 2, y: y)); c.addLine(to: CGPoint(x: b.midX + w / 2, y: y)); c.strokePath() }
    }
    private static func captions(_ p: CGRect, _ r: inout Random, _ c: CGContext) {
        for _ in 0..<r.int(0, 2) { let w = min(p.width * 0.5, 210), h = min(p.height * 0.3, 100); balloon(CGRect(x: r.range(p.minX + 6, max(p.minX + 7, p.maxX - w - 6)), y: r.range(p.minY + 6, max(p.minY + 7, p.minY + p.height * 0.4 - h)), width: w, height: h), &r, c) }
        if r.chance(0.25) { let b = CGRect(x: p.minX + 8, y: p.minY + 8, width: min(170, p.width * 0.5), height: 40); c.setFillColor(CGColor(red: 1, green: 0.95, blue: 0.6, alpha: 1)); c.fill(b); c.setStrokeColor(.black); c.setLineWidth(2); c.stroke(b) }
    }
}
