import Foundation
import CoreGraphics
import Accelerate

/// A panel taken apart, so that what stands in front can move a little more than what is behind it.
///
/// Laid on each other at rest, `back`, `front` and `top` look like the panel itself.
public struct Depth: @unchecked Sendable {   // CGImage is immutable
    /// The part of the page these pictures cover (0...1, y down), on whole pixels.
    public let part: CGRect
    /// What `front` may cover: the panel without its drawn frame, as a part of `part` (0...1, y down).
    public let inside: CGRect
    /// The panel with what stands in front painted over.
    public let back: CGImage
    /// Only what stands in front, clear around it. It goes on under the balloons.
    public let front: CGImage
    /// The balloons and captions, which stay on the page so they are easy to read; nil without any.
    public let top: CGImage?
    /// The soft shadow of what stands in front. Not part of the drawing, so it is seen only while the front is lifted off the page.
    public var shadow: CGImage?
    /// The middle of what stands in front, as a part of `part`. Enlarged from there it covers the place it was cut from.
    public var middle = CGPoint(x: 0.5, y: 0.5)
    /// How much larger it can become before it hides lettering, or too much shows that had to be made up.
    public var lift: CGFloat = Cinema.lift

    /// Takes a panel apart, or returns nil where that would not look right.
    ///
    /// `subject` is given the panel and returns a grey picture of it, white where something stands in front. `lines` is the lettering on the page (0...1, y down).
    public static func split(_ page: CGImage, part: CGRect, lines: [CGRect] = [], subject: (CGImage) -> CGImage?) -> Depth? {
        let W = CGFloat(page.width), H = CGFloat(page.height)
        // Most of a page is a splash, or panels that run into each other, and nobody can say what is in front there.
        guard part.width * part.height < 0.8 else { return nil }
        let px = CGRect(x: part.minX * W, y: part.minY * H, width: part.width * W, height: part.height * H).integral.intersection(CGRect(x: 0, y: 0, width: W, height: H))
        guard px.width >= 120, px.height >= 120, let panel = page.cropping(to: px), let found = subject(panel) else { return nil }
        let part = CGRect(x: px.minX / W, y: px.minY / H, width: px.width / W, height: px.height / H)

        // What is painted in is soft anyway, so a small copy will do to work it out.
        let k = min(1, (700_000 / (px.width * px.height)).squareRoot()), w = Int(px.width * k), h = Int(px.height * k), n = w * h
        let unit = max(1, Double(n).squareRoot() / 400)
        func steps(_ u: Double) -> Int { max(1, Int((u * unit).rounded())) }
        var m = Grey(found, w, h)
        let some = m.v.count { $0 > 0.1 }, doubt = m.v.count { $0 > 0.15 && $0 < 0.85 }
        guard some * 100 > n * 8, some * 100 < n * 75, doubt * 100 < some * 9 else { return nil }

        var balloons = Grey(w, h), any = false
        var known: [CGRect] = []
        for l in lines where part.contains(CGPoint(x: l.midX, y: l.midY)) && !known.contains(where: { $0.contains(CGPoint(x: l.midX, y: l.midY)) }) {
            guard let b = Balloon.find(in: page, at: CGPoint(x: l.midX, y: l.midY), lines: lines), b.hasOutline else { continue }
            let p = CGRect(x: (b.place.minX - part.minX) / part.width, y: (b.place.minY - part.minY) / part.height, width: b.place.width / part.width, height: b.place.height / part.height)
            balloons.add(b.mask, at: p); known.append(b.place); any = true
        }
        if any { balloons = balloons.grown(steps(1) + 1) }   // with their outlines
        let wide = any ? balloons.grown(steps(1)) : balloons

        // A letter held up to the reader, or lettering over most of a figure: too much would have to be made up.
        if any {
            var covered = 0, subject = 0
            for i in 0..<n where m.v[i] > 0.5 { subject += 1; if wide.v[i] > 0.02 { covered += 1 } }
            guard covered * 5 < subject * 2 else { return nil }
        }

        guard let small = Pixels(panel, w, h) else { return nil }
        let edge = small.frame()
        func isInside(_ i: Int) -> Bool { let x = i % w, y = i / w; return x >= edge.left && x < w - edge.right && y >= edge.top && y < h - edge.bottom }

        m.v = m.v.map { min(max(($0 - 0.2) / 0.5, 0), 1) }
        // Under a balloon, whatever is round it goes on a little, so that no gap shows along its edge.
        if any { m.v = Self.painted((0..<n).map { wide.v[$0] > 0.02 ? .zero : SIMD4(m.v[$0], 0, 0, 1) }, w, h).map(\.x) }
        let hole = m.grown(steps(1.5))
        let skin = Self.painted((0..<n).map { m.v[$0] > 0.6 && wide.v[$0] <= 0.02 && isInside($0) ? small[$0] : .zero }, w, h)
        let fill = Self.painted((0..<n).map { hole.v[$0] > 0.02 || wide.v[$0] > 0.02 || !isInside($0) ? .zero : small[$0] }, w, h)   // the frame's black would run in

        // Put together at full size: the drawing itself, and what was painted only where there is none.
        let whole = CGRect(origin: .zero, size: px.size)
        var drawn = Grey(w, h), kept = Grey(w, h)
        for i in 0..<n {
            let inside = isInside(i)
            drawn.v[i] = inside ? 1 - wide.v[i] : 0
            kept.v[i] = inside ? 1 - max(hole.v[i], wide.v[i]) : 1 - wide.v[i]
        }
        guard let skinned = Pixels.image(skin, w, h), let filled = Pixels.image(fill, w, h), let over = drawn.image, let keep = kept.image,
              let shape = Pixels.image(m.v.map { SIMD4(repeating: $0) }, w, h), let f = Pixels.canvas(panel.width, panel.height), let b = Pixels.canvas(panel.width, panel.height) else { return nil }
        f.draw(skinned, in: whole)
        f.saveGState(); f.clip(to: whole, mask: over); f.draw(panel, in: whole); f.restoreGState()
        f.setBlendMode(.destinationIn); f.draw(shape, in: whole)
        b.draw(filled, in: whole)
        b.clip(to: whole, mask: keep); b.draw(panel, in: whole)
        var top: CGImage?
        if any, let cut = balloons.image, let t = Pixels.canvas(panel.width, panel.height) { t.clip(to: whole, mask: cut); t.draw(panel, in: whole); top = t.makeImage() }
        guard let front = f.makeImage(), let back = b.makeImage() else { return nil }
        let sx = 1 / CGFloat(w), sy = 1 / CGFloat(h)
        var mass = 0.0, mx = 0.0, my = 0.0
        for y in 0..<h { for x in 0..<w { let v = Double(m.v[y * w + x]); mass += v; mx += v * Double(x); my += v * Double(y) } }
        let middle = mass > 0 ? CGPoint(x: (mx / mass + 0.5) / Double(w), y: (my / mass + 0.5) / Double(h)) : CGPoint(x: 0.5, y: 0.5)
        // What could be hidden is lettering that is not in a balloon; balloons are kept on top.
        let loose = lines.filter { l in part.contains(CGPoint(x: l.midX, y: l.midY)) && !known.contains { $0.contains(CGPoint(x: l.midX, y: l.midY)) } }.map { l in
            CGRect(x: (l.minX - part.minX) / part.width * CGFloat(w), y: (l.minY - part.minY) / part.height * CGFloat(h), width: l.width / part.width * CGFloat(w), height: l.height / part.height * CGFloat(h)) }
        func stands(_ x: Double, _ y: Double) -> Int? {
            let x = Int(x.rounded()), y = Int(y.rounded())
            return x >= 0 && y >= 0 && x < w && y < h && m.v[y * w + x] > 0.5 ? y * w + x : nil
        }
        let cx = Double(middle.x) * Double(w), cy = Double(middle.y) * Double(h)
        func isGood(_ z: Double) -> Bool {
            func below(_ x: Int, _ y: Int) -> Int? { stands(cx + (Double(x) - cx) / z, cy + (Double(y) - cy) / z) }
            for l in loose {
                var hidden = 0, all = 0
                for y in stride(from: max(0, Int(l.minY)), to: min(h, Int(l.maxY)), by: 2) { for x in stride(from: max(0, Int(l.minX)), to: min(w, Int(l.maxX)), by: 2) {
                    all += 1; if m.v[y * w + x] <= 0.5, below(x, y) != nil { hidden += 1 }
                } }
                if hidden * 12 > all { return false }
            }
            var madeUp = 0
            for y in stride(from: edge.top, to: h - edge.bottom, by: 2) { for x in stride(from: edge.left, to: w - edge.right, by: 2) where wide.v[y * w + x] <= 0.02 {
                if let i = below(x, y) { if wide.v[i] > 0.02 { madeUp += 1 } } else if m.v[y * w + x] > 0.5 { madeUp += 1 }
            } }
            return madeUp * 4 * 1000 < n * 12
        }
        let lift = [Double(Cinema.lift), 1.075, 1.06].first(where: isGood) ?? 1.05   // less would hardly be seen, and it is for a moment only
        let shadow = Pixels.image(m.softened(steps(7)).v.map { SIMD4(0, 0, 0, $0) }, w, h)
        return Depth(part: part, inside: CGRect(x: CGFloat(edge.left) * sx, y: CGFloat(edge.top) * sy, width: CGFloat(w - edge.left - edge.right) * sx, height: CGFloat(h - edge.top - edge.bottom) * sy),
                     back: back, front: front, top: top, shadow: shadow, middle: middle, lift: CGFloat(lift))
    }

    /// Paints where nothing is known from what is round it, coarse to fine. Each colour is multiplied by how well it is known (the fourth number).
    static func painted(_ v: [SIMD4<Float>], _ w: Int, _ h: Int) -> [SIMD4<Float>] {
        if w <= 2 || h <= 2 {
            let s = v.reduce(SIMD4<Float>()) { $0 + $1 }
            return [SIMD4<Float>](repeating: s.w > 0 ? s / s.w : SIMD4(0.5, 0.5, 0.5, 1), count: w * h)
        }
        let W = (w + 1) / 2, H = (h + 1) / 2
        var half = [SIMD4<Float>](repeating: .zero, count: W * H)
        for y in 0..<h { for x in 0..<w { half[y / 2 * W + x / 2] += v[y * w + x] } }
        for i in half.indices where half[i].w > 1 { half[i] /= half[i].w }
        let low = painted(half, W, H)
        var out = v
        for y in 0..<h { for x in 0..<w where v[y * w + x].w < 1 {
            let fx = max(0, (Float(x) - 0.5) / 2), fy = max(0, (Float(y) - 0.5) / 2), x0 = min(Int(fx), W - 1), y0 = min(Int(fy), H - 1), x1 = min(x0 + 1, W - 1), y1 = min(y0 + 1, H - 1)
            let tx = fx - Float(x0), ty = fy - Float(y0)
            let a = low[y0 * W + x0] * (1 - tx) + low[y0 * W + x1] * tx, b = low[y1 * W + x0] * (1 - tx) + low[y1 * W + x1] * tx
            out[y * w + x] += (a * (1 - ty) + b * ty) * (1 - v[y * w + x].w)
        } }
        return out
    }

    // MARK: Small pictures

    /// A grey picture, 0...1.
    private struct Grey {
        var v: [Float]
        let w: Int, h: Int
        init(_ w: Int, _ h: Int) { self.w = w; self.h = h; v = [Float](repeating: 0, count: w * h) }
        init(_ image: CGImage, _ w: Int, _ h: Int) { self.init(w, h); add(image, at: CGRect(x: 0, y: 0, width: 1, height: 1)) }

        /// Adds a grey picture, or the opaque part of any other, where it is lighter.
        mutating func add(_ image: CGImage, at p: CGRect) {
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.draw(image, in: CGRect(x: p.minX * CGFloat(w), y: (1 - p.maxY) * CGFloat(h), width: p.width * CGFloat(w), height: p.height * CGFloat(h)))
            guard let q = c.data?.bindMemory(to: UInt8.self, capacity: w * h) else { return }
            for i in 0..<w * h { v[i] = max(v[i], Float(q[i]) / 255) }
        }
        /// The lightest within `r` steps.
        func grown(_ r: Int) -> Grey {
            var out = self
            let side = vImagePixelCount(2 * r + 1)
            v.withUnsafeBufferPointer { a in out.v.withUnsafeMutableBufferPointer { b in
                var from = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: a.baseAddress!), height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: 4 * w)
                var to = vImage_Buffer(data: b.baseAddress!, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: 4 * w)
                vImageMax_PlanarF(&from, &to, nil, 0, 0, side, side, vImage_Flags(kvImageNoFlags))
            } }
            return out
        }
        /// Blurred: twice the mean of `r` steps to either side, along and then down. Past the edge it goes on as at the edge.
        func softened(_ r: Int) -> Grey {
            var out = self
            func run(_ start: Int, _ step: Int, _ count: Int, _ line: inout [Float]) {
                for i in 0..<count { line[i] = out.v[start + i * step] }
                var sum = Float(0)
                for i in -r...r { sum += line[min(max(i, 0), count - 1)] }
                for i in 0..<count {
                    out.v[start + i * step] = sum / Float(2 * r + 1)
                    sum += line[min(i + r + 1, count - 1)] - line[max(i - r, 0)]
                }
            }
            var line = [Float](repeating: 0, count: max(w, h))
            for _ in 0..<2 { for y in 0..<h { run(y * w, 1, w, &line) }; for x in 0..<w { run(x, w, h, &line) } }
            return out
        }
        var image: CGImage? {
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let q = c.data?.bindMemory(to: UInt8.self, capacity: w * h) else { return nil }
            for i in 0..<w * h { q[i] = UInt8(min(max(v[i] * 255 + 0.5, 0), 255)) }
            return c.makeImage()
        }
    }

    private struct Pixels {
        let p: [UInt8], w: Int, h: Int
        init?(_ image: CGImage, _ w: Int, _ h: Int) {
            guard let c = Self.canvas(w, h) else { return nil }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let d = c.data else { return nil }
            p = [UInt8](UnsafeRawBufferPointer(start: d, count: 4 * w * h)); self.w = w; self.h = h
        }
        subscript(i: Int) -> SIMD4<Float> { SIMD4(Float(p[4 * i]), Float(p[4 * i + 1]), Float(p[4 * i + 2]), 255) / 255 }

        /// How far the black frame drawn round a panel reaches in from each side; 0 where there is none.
        func frame() -> (left: Int, right: Int, top: Int, bottom: Int) {
            func isDark(_ x: Int, _ y: Int) -> Bool { let i = 4 * (y * w + x); return Int(p[i]) + Int(p[i + 1]) + Int(p[i + 2]) < 190 }
            func reach(_ long: Int, _ dark: (_ depth: Int, _ along: Int) -> Bool) -> Int {
                var last = 0
                for d in 0..<max(4, min(w, h) / 35) where stride(from: 0, to: long, by: 3).count(where: { dark(d, $0) }) * 30 > long * 7 { last = d + 2 }
                return last
            }
            return (reach(h) { isDark($0, $1) }, reach(h) { isDark(w - 1 - $0, $1) }, reach(w) { isDark($1, $0) }, reach(w) { isDark($1, h - 1 - $0) })
        }

        static func canvas(_ w: Int, _ h: Int) -> CGContext? {
            let c = CGColorSpace(name: CGColorSpace.sRGB).flatMap { CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w, space: $0, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) }
            c?.interpolationQuality = .high
            return c
        }
        static func image(_ v: [SIMD4<Float>], _ w: Int, _ h: Int) -> CGImage? {
            guard let c = canvas(w, h), let q = c.data?.bindMemory(to: UInt8.self, capacity: 4 * w * h) else { return nil }
            for i in 0..<w * h { let x = (v[i] * 255 + 0.5).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255)); for k in 0..<4 { q[4 * i + k] = UInt8(x[k]) } }
            return c.makeImage()
        }
    }
}
