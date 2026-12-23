import AppKit
import ComicCore

/// Draws numbered panel outlines, and handles on the selected one, over the page being edited.
final class EditorLayer: CALayer {
    private static let plain = CGColor(red: 0.1, green: 0.85, blue: 0.35, alpha: 1), picked = CGColor(red: 1, green: 0.62, blue: 0.05, alpha: 1)

    func show(_ edit: PanelEdit?, in port: Viewport) {
        sublayers = nil
        guard let edit else { return }
        for (i, p) in edit.panels.enumerated() where i != edit.selected { outline(port.onScreen(p), "\(i + 1)", Self.plain, port.backing) }
        if let i = edit.selected {   // last, so it is on top
            let r = port.onScreen(edit.panels[i])
            outline(r, "\(i + 1)", Self.picked, port.backing)
            for h in PanelEdit.Edges.handles {
                let c = h.point(on: r), l = CALayer()
                l.frame = CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)
                l.cornerRadius = 5; l.backgroundColor = CGColor(gray: 1, alpha: 1); l.borderColor = Self.picked; l.borderWidth = 2
                addSublayer(l)
            }
        }
        if let d = edit.draft { outline(port.onScreen(d), nil, Self.picked, port.backing) }
    }

    private func outline(_ r: CGRect, _ number: String?, _ colour: CGColor, _ backing: CGFloat) {
        for (width, c) in [(6.0, CGColor(gray: 0, alpha: 0.7)), (3.0, colour)] {   // dark edge keeps it visible on any art
            let l = CAShapeLayer()
            l.path = CGPath(rect: r, transform: nil)
            l.fillColor = width == 3 ? colour.copy(alpha: 0.1) : nil
            l.strokeColor = c; l.lineWidth = width
            addSublayer(l)
        }
        guard let number else { return }
        let badge = CALayer(), text = CATextLayer(), w: CGFloat = number.count > 1 ? 42 : 32
        // A panel's number sits a little inside its corner, so that an inset's number does not cover its parent's.
        badge.frame = CGRect(x: r.minX + 8, y: r.minY + 8, width: w, height: 32)
        badge.cornerRadius = 8; badge.backgroundColor = colour
        text.frame = CGRect(x: 0, y: 3, width: w, height: 26)
        text.string = number; text.fontSize = 21; text.font = NSFont.boldSystemFont(ofSize: 21)
        text.alignmentMode = .center; text.foregroundColor = CGColor(gray: 0, alpha: 1); text.contentsScale = backing
        badge.addSublayer(text)
        addSublayer(badge)
    }
}
