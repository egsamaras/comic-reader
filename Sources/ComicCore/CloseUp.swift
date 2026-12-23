import Foundation
import CoreGraphics

/// Reading a page without panels at a size where its lettering is clear: the printed part in two halves, top then bottom.
public enum CloseUp {
    /// The two halves as fractions of the page, or nothing when the page is better seen whole: a cover, a splash, a sketch.
    /// `panels` and `text` are what the detector proposed, before any clean-up.
    public static func parts(panels: [PanelCleanup.Box], text: [PanelCleanup.Box], image: CGImage) -> [CGRect] {
        let panels = panels.filter { $0.score >= 0.5 && $0.rect.area < 0.8 }.map(\.rect), text = text.filter { $0.score > 0.3 }.map(\.rect)
        guard isStory(panels: panels.count, text: text.count), let r = PageRaster(image, longest: 400) else { return [] }
        let art = printed(r, text: text)
        guard art.height > 0.4, art.width > 0.5 else { return [] }
        let cut = cut(art, panels: panels, text: text, raster: r)
        // Lettering across the cut is shown whole in both halves; where a picture is cut, a strip of it is too.
        let across = text.filter { $0.minY < cut && $0.maxY > cut }
        let strip: CGFloat = panels.contains { $0.minY < cut - 0.02 && $0.maxY > cut + 0.02 } || panels.isEmpty ? 0.03 : 0.004
        let most = 0.68 * art.height
        let low = min(max(cut + strip, (across.map(\.maxY).max() ?? 0) + 0.008), art.minY + most, art.maxY), high = max(min(cut - strip, (across.map(\.minY).min() ?? 1) - 0.008), art.maxY - most, art.minY)
        return [CGRect(x: art.minX, y: art.minY, width: art.width, height: low - art.minY), CGRect(x: art.minX, y: high, width: art.width, height: art.maxY - high)]
    }

    /// Pages worth reading closely have pictures with lettering, or a good deal of lettering, or many pictures: the detector misses every balloon on some pages.
    static func isStory(panels: Int, text: Int) -> Bool { text >= 1 && panels >= 2 || text >= 4 || panels >= 4 }

    /// The page without its blank margins. Lettering in a margin counts as printed.
    static func printed(_ r: PageRaster, text: [CGRect]) -> CGRect {
        let ground = r.mask(r.edgeColour, tolerance: 34), w = r.width, h = r.height
        var rows = [Int](repeating: 0, count: h), columns = [Int](repeating: 0, count: w)
        for y in 0..<h { for x in 0..<w where !ground[y * w + x] { rows[y] += 1; columns[x] += 1 } }
        // A page number is not worth making everything smaller for.
        guard let y0 = rows.firstIndex(where: { $0 > w / 12 }), let y1 = rows.lastIndex(where: { $0 > w / 12 }),
              let x0 = columns.firstIndex(where: { $0 > h / 40 }), let x1 = columns.lastIndex(where: { $0 > h / 40 }) else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let art = CGRect(x: Double(x0) / Double(w), y: Double(y0) / Double(h), width: Double(x1 + 1 - x0) / Double(w), height: Double(y1 + 1 - y0) / Double(h))
        return text.reduce(art) { $0.union($1) }.insetBy(dx: -0.008, dy: -0.006).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// Where to cut: near the middle, in a gutter if there is one, and not through lettering.
    static func cut(_ art: CGRect, panels: [CGRect], text: [CGRect], raster r: PageRaster) -> CGFloat {
        let ground = r.mask(r.edgeColour, tolerance: 34), white = r.mask((252, 252, 252), tolerance: 30)
        let x0 = Int(art.minX * CGFloat(r.width)), x1 = min(r.width, Int(art.maxX * CGFloat(r.width)))
        var best = (cost: Double.infinity, y: art.midY)
        for row in Int((art.minY + 0.34 * art.height) * CGFloat(r.height))...Int((art.minY + 0.66 * art.height) * CGFloat(r.height)) where row < r.height {
            let y = (CGFloat(row) + 0.5) / CGFloat(r.height)
            /// How deep the cut goes into a box, 0 at its edge and 1 in its middle, times the box's width.
            func through(_ b: CGRect) -> Double { b.minY < y && b.maxY > y ? Double(min(1, min(y - b.minY, b.maxY - y) / 0.03) * b.width) : 0 }
            let blank = Double((x0..<x1).count { ground[row * r.width + $0] || white[row * r.width + $0] }) / Double(max(1, x1 - x0))
            let cost = 1.5 * abs(Double((y - art.midY) / art.height)) + 3 * text.map(through).reduce(0, +) + panels.map(through).reduce(0, +) + 0.4 * (1 - blank)
            if cost < best.cost { best = (cost, y) }
        }
        return best.y
    }

    /// How much bigger the smaller of the parts would be than the whole, in a window of this size. Parts and whole are on the same canvas.
    public static func gain(_ parts: [CGRect], over whole: CGRect, canvas: CGSize, in view: CGSize) -> CGFloat {
        guard view.width > 0, view.height > 0, canvas.width > 0, canvas.height > 0 else { return 1 }
        func scale(_ r: CGRect) -> CGFloat { min(view.width / (r.width * canvas.width), view.height / (r.height * canvas.height)) }
        return (parts.map(scale).min() ?? 1) / scale(whole)
    }
    /// Less than this is not worth an extra step. It rules out wide pages, and pages turned on their side.
    public static let worthwhile: CGFloat = 1.25
}
