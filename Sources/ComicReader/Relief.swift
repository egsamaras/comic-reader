import AppKit
import Vision
import CoreImage
import ComicCore

/// One panel on screen in layers, over the page it is part of: what is behind, what stands in front, and the balloons.
@MainActor final class Relief {
    let page: Int, part: CGRect
    let layer = CALayer()
    /// Moves a little more than the rest. It never leaves `window`, the panel without its frame.
    let front = CALayer()
    private let window = CALayer(), top = CALayer()
    private let rotation: Rotation

    init(_ d: Depth, page: Int, rotation: Rotation) {
        self.page = page; part = d.part; self.rotation = rotation
        let size = CGSize(width: d.back.width, height: d.back.height), all = CGRect(origin: .zero, size: size)
        layer.bounds = all; top.frame = all
        window.frame = CGRect(x: d.inside.minX * size.width, y: d.inside.minY * size.height, width: d.inside.width * size.width, height: d.inside.height * size.height)
        window.masksToBounds = true
        front.frame = all.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        window.addSublayer(front); layer.addSublayer(window); layer.addSublayer(top)
        for l in [layer, front, top] { l.contentsGravity = .resize; l.minificationFilter = .trilinear; l.magnificationFilter = .linear; l.edgeAntialiasingMask = [] }
        show(d)
    }
    /// The same panel again, when the page has become sharper.
    func show(_ d: Depth) { layer.contents = d.back; front.contents = d.front; top.contents = d.top }

    /// Size and turn that lay it over `frame` on screen.
    private func lying(over frame: CGRect) -> CGAffineTransform {
        let s = rotation.apply(frame.size)
        return CGAffineTransform(scaleX: s.width / layer.bounds.width, y: s.height / layer.bounds.height).concatenating(rotation.transform)
    }
    func target(_ frame: CGRect) -> (position: CGPoint, transform: CATransform3D) { (CGPoint(x: frame.midX, y: frame.midY), CATransform3DMakeAffineTransform(lying(over: frame))) }
    func put(over frame: CGRect) { let t = target(frame); layer.position = t.position; layer.transform = t.transform }

    /// How the front lies on the panel, for a shot given as it looks on screen.
    func transform(_ s: Cinema.Shot, on frame: CGRect) -> CATransform3D {
        let l = lying(over: frame)
        guard abs(l.a * l.d - l.b * l.c) > 1e-9 else { return CATransform3DIdentity }
        let by = CGPoint(x: s.x, y: s.y).applying(l.inverted())
        return CATransform3DScale(CATransform3DMakeTranslation(by.x, by.y, 0), s.zoom, s.zoom, 1)
    }
}

/// Finds what stands in front in a drawing with the subject recognition built into macOS.
enum Subject {
    private static let context = CIContext()
    /// A grey picture, white where something stands in front, or nil where nothing does.
    static func find(_ panel: CGImage) -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: panel)
        guard (try? handler.perform([request])) != nil, let o = request.results?.first, let b = try? o.generateScaledMaskForImage(forInstances: o.allInstances, from: handler) else { return nil }
        let mask = CIImage(cvPixelBuffer: b)
        return context.createCGImage(mask, from: mask.extent, format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
    }
}
