import Foundation
import CoreGraphics

/// Editing one page's panels: draw, move, resize, delete, reorder, undo. Positions are fractions of the page, y down.
public struct PanelEdit: Equatable, Sendable {
    public struct Edges: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
        /// All four edges together: the panel moves.
        public static let all: Edges = [.left, .right, .top, .bottom]
        public static let handles: [Edges] = [[.left, .top], .top, [.right, .top], .right, [.right, .bottom], .bottom, [.left, .bottom], .left]

        public func point(on r: CGRect) -> CGPoint {
            CGPoint(x: contains(.left) ? r.minX : contains(.right) ? r.maxX : r.midX, y: contains(.top) ? r.minY : contains(.bottom) ? r.maxY : r.midY)
        }
    }
    private enum Drag: Equatable, Sendable { case drawing, adjusting(Edges, CGRect) }

    public static let smallest: CGFloat = 0.02

    public private(set) var panels: [CGRect]
    public private(set) var selected: Int?
    /// The outline being drawn right now.
    public private(set) var draft: CGRect?
    private var undone: [[CGRect]] = [], done: [[CGRect]] = []
    private var drag: Drag?, start = CGPoint.zero, before: [CGRect] = [], moved = false

    private let rightToLeft: Bool

    public init(_ panels: [CGRect], rightToLeft: Bool = false) { self.panels = panels; self.rightToLeft = rightToLeft }

    public var canUndo: Bool { !done.isEmpty }
    public var canRedo: Bool { !undone.isEmpty }
    public var isDragging: Bool { drag != nil }

    // MARK: Pointer

    /// The smallest panel under a point, so an inset can be picked out of the panel around it.
    public func panel(at p: CGPoint) -> Int? { panels.indices.filter { panels[$0].contains(p) }.min { panels[$0].area < panels[$1].area } }

    /// What pressing here would take hold of: a handle or the inside of the selected panel. `reach` is how close counts as touching.
    public func grip(at p: CGPoint, reach: CGSize) -> Edges? {
        guard let selected else { return nil }
        let r = panels[selected]
        let near = Edges.handles.filter { let h = $0.point(on: r); return abs(h.x - p.x) <= reach.width && abs(h.y - p.y) <= reach.height }
        if let handle = near.min(by: { distance($0.point(on: r), p) < distance($1.point(on: r), p) }) { return handle }
        return r.contains(p) ? .all : nil
    }
    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    public mutating func press(_ p: CGPoint, reach: CGSize) {
        start = p; before = panels; moved = false
        drag = grip(at: p, reach: reach).map { .adjusting($0, panels[selected!]) } ?? .drawing
    }

    public mutating func drag(to p: CGPoint) {
        guard let drag else { return }
        let dx = p.x - start.x, dy = p.y - start.y
        if !moved, abs(dx) < 0.004, abs(dy) < 0.004 { return }   // a click that wobbled
        moved = true
        switch drag {
        case .drawing:
            let page = CGRect(x: 0, y: 0, width: 1, height: 1)
            let r = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(dx), height: abs(dy)).intersection(page)
            draft = r.isNull ? nil : r
        case .adjusting(.all, let r):
            panels[selected!].origin = CGPoint(x: min(max(r.minX + dx, 0), 1 - r.width), y: min(max(r.minY + dy, 0), 1 - r.height))
        case .adjusting(let edges, let r):
            var (x0, x1, y0, y1) = (r.minX, r.maxX, r.minY, r.maxY)
            let m = Self.smallest
            if edges.contains(.left) { x0 = min(max(x0 + dx, 0), x1 - m) } else if edges.contains(.right) { x1 = max(min(x1 + dx, 1), x0 + m) }
            if edges.contains(.top) { y0 = min(max(y0 + dy, 0), y1 - m) } else if edges.contains(.bottom) { y1 = max(min(y1 + dy, 1), y0 + m) }
            panels[selected!] = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }

    public mutating func release() {
        guard let drag else { return }
        self.drag = nil
        if !moved { selected = panel(at: start) }
        else if drag == .drawing, let r = draft, r.width >= Self.smallest, r.height >= Self.smallest {
            let i = place(for: r)
            panels.insert(r, at: i); selected = i
        }
        draft = nil
        remember(before)
    }

    /// A new panel goes after the one read just before it, leaving any order already chosen alone.
    private func place(for r: CGRect) -> Int {
        let order = PanelOrder.sort(panels + [r], rightToLeft: rightToLeft)
        guard let i = order.firstIndex(of: r), i > 0 else { return 0 }
        return (panels.firstIndex(of: order[i - 1]) ?? panels.count - 1) + 1
    }

    // MARK: Commands

    public mutating func deselect() { selected = nil }

    public mutating func deleteSelected() {
        guard let i = selected else { return }
        change { $0.remove(at: i) }
        selected = nil
    }

    /// Makes the selected panel number `n`, counted from 1.
    public mutating func moveSelected(toPlace n: Int) {
        guard let i = selected else { return }
        let to = min(max(n - 1, 0), panels.count - 1)
        change { $0.insert($0.remove(at: i), at: to) }
        selected = to
    }

    public mutating func replaceAll(_ new: [CGRect]) { change { $0 = new }; selected = nil }

    public mutating func undo() {
        guard let last = done.popLast() else { return }
        undone.append(panels); panels = last; selected = nil
    }
    public mutating func redo() {
        guard let next = undone.popLast() else { return }
        done.append(panels); panels = next; selected = nil
    }

    private mutating func change(_ f: (inout [CGRect]) -> Void) { let old = panels; f(&panels); remember(old) }
    private mutating func remember(_ old: [CGRect]) {
        guard old != panels else { return }
        done.append(old); undone = []
    }
}
