import CoreGraphics
import ImageIO

/// How far the pages of a comic are turned on screen, clockwise. The comic file itself never changes.
public enum Rotation: Int, Codable, Sendable {
    case none, right, over, left

    /// `by` is 1 for a quarter turn to the right, -1 for one to the left.
    public func turned(_ by: Int) -> Rotation { Rotation(rawValue: ((rawValue + by) % 4 + 4) % 4)! }
    public var isSideways: Bool { self == .right || self == .left }
    public var undone: Rotation { turned(-2 * rawValue) }

    public func apply(_ s: CGSize) -> CGSize { isSideways ? CGSize(width: s.height, height: s.width) : s }
    /// Where a part of the page (0...1, y down) ends up once the page is turned.
    public func apply(_ r: CGRect) -> CGRect {
        switch self {
        case .none: r
        case .right: CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
        case .over: CGRect(x: 1 - r.maxX, y: 1 - r.maxY, width: r.width, height: r.height)
        case .left: CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
        }
    }
    /// For drawing where y runs down. Whole numbers, so edges stay exactly on their pixels.
    public var transform: CGAffineTransform {
        switch self {
        case .none: .identity
        case .right: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        case .over: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
        case .left: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
        }
    }
    public var orientation: CGImagePropertyOrientation {
        switch self {
        case .none: .up
        case .right: .right
        case .over: .down
        case .left: .left
        }
    }
}
