import Foundation

public enum FitMode: String, Codable, CaseIterable, Sendable {
    case page, height, width, actual

    public var title: String {
        switch self {
        case .page: "Fit Whole Page"
        case .height: "Fit Height"
        case .width: "Fit Width"
        case .actual: "Actual Size"
        }
    }
}

/// Where the page sits in the window. Pure geometry in points, y pointing down.
public struct Viewport: Equatable, Sendable {
    public var viewSize: CGSize { didSet { clamp() } }
    /// Image pixels per screen point on this display (2 on Retina).
    public var backing: CGFloat { didSet { clamp() } }
    public private(set) var pageSize: CGSize
    public private(set) var mode: FitMode
    /// Multiplier on top of the fit mode; 1 means "exactly as the mode says".
    public private(set) var zoom: CGFloat
    /// The spot on the page, as a fraction of its size, held at the centre of the window.
    public private(set) var anchor = CGPoint(x: 0.5, y: 0.5)
    /// The part of the page (0...1) to fit to the window instead of following the fit mode. Used by panel mode and editing.
    public private(set) var focus: CGRect?
    /// Share of the window kept clear on each side of the focus.
    public private(set) var margin: CGFloat = 0

    public init(viewSize: CGSize, backing: CGFloat = 2, pageSize: CGSize, mode: FitMode = .page, zoom: CGFloat = 1) {
        self.viewSize = viewSize; self.backing = backing; self.pageSize = pageSize; self.mode = mode; self.zoom = zoom
        clamp()
    }

    /// Which top corner a page wider than the window starts from.
    public var rightToLeft = false

    // MARK: Scale (screen points per image pixel)

    private var usable: Bool { pageSize.width > 0 && pageSize.height > 0 && viewSize.width > 0 && viewSize.height > 0 }
    private var wholePageScale: CGFloat { min(viewSize.width / pageSize.width, viewSize.height / pageSize.height) }
    public var baseScale: CGFloat {
        guard usable else { return 1 }
        if let f = focus {
            return (1 - 2 * margin) * min(viewSize.width / (f.width * pageSize.width), viewSize.height / (f.height * pageSize.height))
        }
        switch mode {
        case .page: return wholePageScale
        case .height: return viewSize.height / pageSize.height
        case .width: return viewSize.width / pageSize.width
        case .actual: return 1 / backing
        }
    }
    public var scale: CGFloat { baseScale * zoom }
    /// Screen pixels per image pixel: how sharp a decode is needed. 1 or more means the full image.
    public var pixelScale: CGFloat { scale * backing }

    public static let zoomSteps: CGFloat = 1.25
    private var zoomRange: ClosedRange<CGFloat> {
        guard usable else { return 1...1 }
        let low = focus == nil ? min(1, wholePageScale / baseScale) : 1
        return low...max(6, 4 / backing / baseScale)
    }

    // MARK: Position

    public var size: CGSize { CGSize(width: pageSize.width * scale, height: pageSize.height * scale) }
    /// The part of the page the window may be moved over.
    private var bounds: CGRect { focus ?? CGRect(x: 0, y: 0, width: 1, height: 1) }
    public var overflowsX: Bool { bounds.width * size.width > viewSize.width + 0.5 }
    public var overflowsY: Bool { bounds.height * size.height > viewSize.height + 0.5 }
    public var frame: CGRect {
        CGRect(origin: CGPoint(x: viewSize.width / 2 - anchor.x * size.width, y: viewSize.height / 2 - anchor.y * size.height), size: size)
    }

    private mutating func clamp() {
        guard usable else { return }
        zoom = min(max(zoom, zoomRange.lowerBound), zoomRange.upperBound)
        func axis(_ a: CGFloat, _ low: CGFloat, _ high: CGFloat, _ page: CGFloat, _ view: CGFloat) -> CGFloat {
            guard (high - low) * page > view + 0.5 else { return (low + high) / 2 }
            let half = view / 2 / page
            return min(max(a, low + half), high - half)
        }
        let b = bounds
        anchor = CGPoint(x: axis(anchor.x, b.minX, b.maxX, size.width, viewSize.width), y: axis(anchor.y, b.minY, b.maxY, size.height, viewSize.height))
    }

    public enum Edge: Sendable { case top, bottom, keep }

    /// Shows a different page, starting at its top (reading on) or bottom (reading back).
    /// `zoom` restores the reader's chosen zoom, which a smaller page may have limited.
    public mutating func show(pageSize new: CGSize, zoom wanted: CGFloat? = nil, at edge: Edge) {
        pageSize = new
        if let wanted { zoom = wanted }
        switch edge {
        case .top: anchor = CGPoint(x: rightToLeft ? 1 : 0, y: 0)
        case .bottom: anchor = CGPoint(x: rightToLeft ? 0 : 1, y: 1)
        case .keep: break
        }
        clamp()
    }

    public mutating func setMode(_ m: FitMode, zoom z: CGFloat = 1) {
        mode = m; zoom = z
        anchor = CGPoint(x: anchor.x, y: 0)
        clamp()
    }

    /// Fits one part of the page to the window; nil goes back to the fit mode at the given zoom.
    public mutating func setFocus(_ part: CGRect?, margin m: CGFloat = 0, zoom z: CGFloat = 1) {
        let leaving = focus != nil && part == nil
        focus = part.flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil }
        margin = m; zoom = z
        if let part { anchor = CGPoint(x: part.midX, y: part.midY) } else if leaving { anchor = CGPoint(x: anchor.x, y: 0) }
        clamp()
    }

    /// Where a part of the page (0...1) is on screen, and the other way round.
    public func onScreen(_ part: CGRect) -> CGRect {
        let f = frame
        return CGRect(x: f.minX + part.minX * f.width, y: f.minY + part.minY * f.height, width: part.width * f.width, height: part.height * f.height)
    }
    public func onPage(_ p: CGPoint) -> CGPoint {
        let f = frame
        return f.width > 0 && f.height > 0 ? CGPoint(x: (p.x - f.minX) / f.width, y: (p.y - f.minY) / f.height) : .zero
    }

    public mutating func pan(dx: CGFloat, dy: CGFloat) {
        guard usable else { return }
        anchor.x -= dx / size.width
        anchor.y -= dy / size.height
        clamp()
    }

    /// Zooms while keeping whatever is under `point` in place.
    public mutating func zoom(by factor: CGFloat, at point: CGPoint) {
        guard usable, factor > 0 else { return }
        let f = frame
        let onPage = CGPoint(x: (point.x - f.minX) / f.width, y: (point.y - f.minY) / f.height)
        zoom = min(max(zoom * factor, zoomRange.lowerBound), zoomRange.upperBound)
        anchor = CGPoint(x: onPage.x - (point.x - viewSize.width / 2) / size.width, y: onPage.y - (point.y - viewSize.height / 2) / size.height)
        clamp()
    }

    /// Scrolls most of a window height. Returns false when already at that end, meaning "turn the page".
    public mutating func scrollScreen(down: Bool) -> Bool {
        guard overflowsY else { return false }
        let before = frame.minY
        pan(dx: 0, dy: (down ? -1 : 1) * viewSize.height * 0.9)
        return abs(frame.minY - before) > 1
    }
}

/// Turns a two-finger trackpad movement into at most one page turn.
public struct SwipeTracker: Sendable {
    public enum Phase: Sendable { case began, changed, ended }
    /// Named for where the page comes in from; which of them is the next page depends on the reading direction.
    public enum Turn: Sendable { case fromRight, fromLeft }
    private enum Axis { case undecided, horizontal, vertical }

    /// How far the fingers must travel, in points.
    public var threshold: CGFloat
    private var x: CGFloat = 0, y: CGFloat = 0
    private var axis = Axis.undecided
    private var done = false

    public init(threshold: CGFloat = 60) { self.threshold = threshold }

    public var isHorizontal: Bool { axis == .horizontal }

    /// `dx` follows scrolling: negative reveals what is to the right.
    public mutating func feed(_ phase: Phase, dx: CGFloat, dy: CGFloat) -> Turn? {
        if phase == .began { x = 0; y = 0; axis = .undecided; done = false }
        x += dx; y += dy
        if axis == .undecided, max(abs(x), abs(y)) > 6 { axis = abs(x) > abs(y) * 1.2 ? .horizontal : .vertical }
        guard axis == .horizontal, !done, abs(x) >= threshold else { return nil }
        done = true
        return x < 0 ? .fromRight : .fromLeft
    }
}
