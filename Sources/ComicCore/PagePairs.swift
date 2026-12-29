import Foundation
import CoreGraphics

/// What is on screen at once: one page, or two side by side drawn at the same height.
public struct Sheet: Equatable, Sendable {
    public static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// One or two page numbers, in reading order.
    public let pages: [Int]
    /// How the whole sheet is turned; the pages of a pair turn together, like a book.
    public let rotation: Rotation
    /// Size of the whole sheet as shown, in image pixels; nil for a single page not measured yet.
    public let canvas: CGSize?
    /// Where each page sits on the sheet (0...1).
    public let parts: [CGRect]
    public var isPair: Bool { pages.count == 2 }

    public init(_ page: Int, size: CGSize? = nil, rotation: Rotation = .none) {
        pages = [page]; self.rotation = rotation; canvas = size.map(rotation.apply); parts = [Self.whole]
    }

    /// Two facing pages, the first of them on the left, or on the right in a comic read right to left.
    /// A page that could not be measured takes its partner's shape.
    public init(first: Int, _ a: CGSize?, second: Int, _ b: CGSize?, rotation: Rotation = .none, rightToLeft: Bool = false) {
        let a = a ?? b ?? CGSize(width: 1000, height: 1500), b = b ?? a
        let height = max(a.height, b.height), aw = a.width * height / a.height, bw = b.width * height / b.height
        let share = aw / (aw + bw)
        pages = [first, second]
        self.rotation = rotation
        canvas = rotation.apply(CGSize(width: aw + bw, height: height))
        parts = [CGRect(x: rightToLeft ? 1 - share : 0, y: 0, width: share, height: 1),
                 CGRect(x: rightToLeft ? 0 : share, y: 0, width: 1 - share, height: 1)].map(rotation.apply)
    }

    public func part(_ page: Int) -> CGRect { pages.firstIndex(of: page).map { parts[$0] } ?? Self.whole }
    /// Turns a place on one page, as it is in the file, into a place on the sheet.
    public func place(_ r: CGRect, on page: Int) -> CGRect {
        let p = part(page), r = rotation.apply(r)
        return CGRect(x: p.minX + r.minX * p.width, y: p.minY + r.minY * p.height, width: r.width * p.width, height: r.height * p.height)
    }
}

/// Which pages of a comic face each other.
///
/// The cover is alone, and so is every page wider than it is tall. The pages between those are paired. A wide page always
/// begins on the side a pair begins on, so a run that ends at one is paired back from it; the last run is paired forward.
public struct PagePairs: Equatable, Sendable {
    public let sizes: [CGSize?]
    public private(set) var sheets: [Sheet] = []
    private var sheetOf: [Int] = []
    private var runs: [Range<Int>] = []

    /// `shifted` holds the first page of every run whose pairing is moved along by one page.
    public init(sizes: [CGSize?], shifted: Set<Int> = [], rotation: Rotation = .none, rightToLeft: Bool = false) {
        self.sizes = sizes
        func isWide(_ n: Int) -> Bool { sizes[n].map { $0.width > $0.height } ?? false }
        func alone(_ n: Int) { sheets.append(Sheet(n, size: sizes[n], rotation: rotation)) }
        var n = 0
        while n < sizes.count {
            if n == 0 || isWide(n) { alone(n); n += 1; continue }
            let end = (n..<sizes.count).first(where: isWide) ?? sizes.count
            runs.append(n..<end)
            let pairsBack = end < sizes.count && (end - n) % 2 == 1
            var i = n
            if pairsBack != shifted.contains(n) { alone(i); i += 1 }
            while i + 1 < end { sheets.append(Sheet(first: i, sizes[i], second: i + 1, sizes[i + 1], rotation: rotation, rightToLeft: rightToLeft)); i += 2 }
            if i < end { alone(i) }
            n = end
        }
        sheetOf = Array(repeating: 0, count: sizes.count)
        for (k, s) in sheets.enumerated() { for p in s.pages { sheetOf[p] = k } }
    }

    public func index(of page: Int) -> Int { sheetOf[page] }
    public func sheet(with page: Int) -> Sheet { sheets[sheetOf[page]] }

    /// The first page of the run to shift when `page` is showing: its own run, or from a cover or wide page the one after it.
    public func run(at page: Int) -> Int? { (runs.first { $0.upperBound > page } ?? runs.last)?.lowerBound }
}

/// Page sizes of one comic, kept because measuring a tightly packed archive takes a few seconds.
public struct PageSizes: Codable, Equatable, Sendable {
    public var pages: [String: CGSize] = [:]

    public init(_ comic: Comic, _ sizes: [CGSize?]) { for (p, s) in zip(comic.pages, sizes) { pages[p.id] = s } }
    public func sizes(for comic: Comic) -> [CGSize?] { comic.pages.map { pages[$0.id] } }
}
