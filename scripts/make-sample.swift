// Draws "The Lamp Keeper", the four-page comic in the README's pictures, so they show nobody else's artwork.
// usage: swift make-sample.swift <folder>
import AppKit

let W = 1000.0, H = 1540.0, out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func hex(_ v: Int, _ a: Double = 1) -> NSColor { NSColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: a) }
let ink = hex(0x14182B), night = [hex(0x0E1638), hex(0x2B3F78)], dusk = [hex(0x2A2556), hex(0xC8586B)], room = [hex(0x5B3B4E), hex(0x8E5A54)], glow = [hex(0xF7B84B), hex(0xF26B4E)]
let gold = hex(0xFFD766), steel = hex(0x7FB7B0), steelDark = hex(0x4C827F), red = hex(0xD9483B), cream = hex(0xFFF6E0)
func R(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> NSRect { NSRect(x: x, y: y, width: w, height: h) }
func P(_ x: Double, _ y: Double) -> NSPoint { NSPoint(x: x, y: y) }

func shape(_ p: NSBezierPath, _ c: NSColor, _ line: Double = 4) { c.setFill(); p.fill(); if line > 0 { ink.setStroke(); p.lineWidth = line; p.lineJoinStyle = .round; p.stroke() } }
func poly(_ pts: [NSPoint], _ c: NSColor, _ line: Double = 4) { let p = NSBezierPath(); p.move(to: pts[0]); pts.dropFirst().forEach { p.line(to: $0) }; p.close(); shape(p, c, line) }
func oval(_ r: NSRect, _ c: NSColor, _ line: Double = 4) { shape(NSBezierPath(ovalIn: r), c, line) }
func box(_ r: NSRect, _ c: NSColor, _ line: Double = 4, round: Double = 0) { shape(NSBezierPath(roundedRect: r, xRadius: round, yRadius: round), c, line) }
func stroke(_ a: NSPoint, _ b: NSPoint, _ w: Double, _ c: NSColor = ink) { let p = NSBezierPath(); p.move(to: a); p.line(to: b); p.lineWidth = w; p.lineCapStyle = .round; c.setStroke(); p.stroke() }
func fade(_ r: NSRect, _ c: [NSColor]) { NSGradient(colors: c)!.draw(in: r, angle: 90) }

func stars(_ r: NSRect, _ n: Int, seed: Int) {
    var s = UInt64(seed) &* 0x9E3779B97F4A7C15 | 1
    func next() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 10_000) / 10_000 }
    for _ in 0..<n { let d = 2 + next() * 4; oval(R(r.minX + next() * r.width, r.minY + next() * r.height, d, d), cream.withAlphaComponent(0.5 + next() / 2), 0) }
}
func star(_ c: NSPoint, _ r: Double, halo: Bool = true) {
    if halo { for k in [2.6, 1.9, 1.4] { oval(R(c.x - r * k, c.y - r * k, r * k * 2, r * k * 2), gold.withAlphaComponent(0.16), 0) } }
    poly((0..<10).map { let a = Double($0) * .pi / 5 - .pi / 2, q = $0 % 2 == 0 ? r : r * 0.48; return P(c.x + cos(a) * q, c.y + sin(a) * q) }, gold, max(2, r / 14))
}
func sea(_ r: NSRect, _ top: Double) {
    fade(R(r.minX, top, r.width, r.maxY - top), [hex(0x1C5470), hex(0x0D2743)])
    for i in 0..<5 { let y = top + (r.maxY - top) * (0.12 + 0.19 * Double(i)); var x = r.minX + Double(i * 47 % 90) - 60
        while x < r.maxX { let p = NSBezierPath(); p.move(to: P(x, y)); p.curve(to: P(x + 60, y), controlPoint1: P(x + 18, y - 12), controlPoint2: P(x + 42, y - 12)); p.lineWidth = 4; hex(0x7CC0CC, 0.6).setStroke(); p.stroke(); x += 118 } }
}
func lighthouse(_ x: Double, _ base: Double, _ h: Double, lit: Bool) {
    let w = h * 0.24, t = w * 0.62, top = base - h * 0.76
    func half(_ k: Double) -> Double { (w + (t - w) * k) / 2 }
    poly([P(x - w * 1.5, base + h * 0.12), P(x - w * 0.9, base - h * 0.03), P(x + w * 0.8, base - h * 0.04), P(x + w * 1.6, base + h * 0.12)], hex(0x3A3F55))
    for i in 0..<5 { let a = Double(i) / 5, b = Double(i + 1) / 5, y = { (k: Double) in base + (top - base) * k }
        poly([P(x - half(a), y(a)), P(x + half(a), y(a)), P(x + half(b), y(b)), P(x - half(b), y(b))], i % 2 == 0 ? cream : red) }
    box(R(x - t * 0.7, top - h * 0.025, t * 1.4, h * 0.035), ink)
    box(R(x - t * 0.36, top - h * 0.145, t * 0.72, h * 0.12), lit ? gold : hex(0x2C3658))
    poly([P(x - t * 0.52, top - h * 0.145), P(x + t * 0.52, top - h * 0.145), P(x, top - h * 0.235)], red)
    box(R(x - w * 0.15, base - h * 0.13, w * 0.3, h * 0.11), hex(0x5B3B2E), 4, round: w * 0.1)
}
/// The keeper. `h` is the full height; arms are given as directions in robot widths.
func keeper(_ x: Double, _ base: Double, _ h: Double, left: NSPoint = P(-0.55, 0.35), right: NSPoint = P(0.55, 0.35), look: Double = 0, happy: Bool = false) {
    let w = h * 0.5, line = max(3, h / 70), head = R(x - w * 0.5, base - h * 0.88, w, h * 0.4), body = R(x - w * 0.38, base - h * 0.46, w * 0.76, h * 0.32)
    for s in [-1.0, 1] { stroke(P(x + s * w * 0.2, body.maxY), P(x + s * w * 0.2, base - h * 0.03), h * 0.05); box(R(x + s * w * 0.2 - w * 0.16, base - h * 0.06, w * 0.32, h * 0.06), ink, 0, round: h * 0.02) }
    for (s, a) in [(-1.0, left), (1.0, right)] { let from = P(x + s * w * 0.36, body.minY + h * 0.07), to = P(from.x + a.x * w, from.y + a.y * w)
        stroke(from, to, h * 0.055); stroke(from, to, h * 0.028, steelDark); oval(R(to.x - h * 0.035, to.y - h * 0.035, h * 0.07, h * 0.07), steel, line) }
    box(body, steelDark, line, round: h * 0.04); oval(R(x - h * 0.045, body.midY - h * 0.045, h * 0.09, h * 0.09), gold, line)
    stroke(P(x, head.minY), P(x, head.minY - h * 0.07), line * 1.5); oval(R(x - h * 0.025, head.minY - h * 0.12, h * 0.05, h * 0.05), red, line)
    box(head, steel, line, round: h * 0.09)
    for s in [-1.0, 1] { let e = h * 0.115, c = P(x + s * w * 0.22 + look * w * 0.05, head.midY - h * 0.03)
        oval(R(c.x - e / 2, c.y - e / 2, e, e), cream, line); let q = e * 0.48; oval(R(c.x - q / 2 + look * e * 0.2, c.y - q / 2, q, q), ink, 0) }
    let m = NSBezierPath(), my = head.maxY - h * 0.085, k = happy ? h * 0.05 : 0
    m.move(to: P(x - w * 0.14 + look * w * 0.05, my)); m.curve(to: P(x + w * 0.14 + look * w * 0.05, my), controlPoint1: P(x - w * 0.06, my + k), controlPoint2: P(x + w * 0.06, my + k)); m.lineWidth = line * 1.3; m.lineCapStyle = .round; ink.setStroke(); m.stroke()
}
func boat(_ x: Double, _ y: Double, _ s: Double) {
    stroke(P(x, y), P(x, y - s * 1.15), s * 0.05)
    poly([P(x + s * 0.06, y - s * 1.1), P(x + s * 0.72, y - s * 0.2), P(x + s * 0.06, y - s * 0.2)], cream); poly([P(x - s * 0.06, y - s * 0.95), P(x - s * 0.5, y - s * 0.2), P(x - s * 0.06, y - s * 0.2)], red)
    poly([P(x - s * 0.8, y - s * 0.12), P(x + s * 0.85, y - s * 0.12), P(x + s * 0.55, y + s * 0.28), P(x - s * 0.55, y + s * 0.28)], hex(0x8A5A3B))
}
func lamp(_ x: Double, _ base: Double, _ h: Double, lit: Bool) {
    if lit { for k in [1.5, 1.15, 0.85] { oval(R(x - h * k, base - h * 0.55 - h * k, h * k * 2, h * k * 2), gold.withAlphaComponent(0.18), 0) } }
    box(R(x - h * 0.4, base - h * 0.14, h * 0.8, h * 0.14), hex(0x6A4A2C), 5, round: 8)
    box(R(x - h * 0.3, base - h * 0.82, h * 0.6, h * 0.68), lit ? hex(0xFFE9A8) : hex(0x39456B), 5, round: h * 0.1)
    for s in [-0.1, 0.1] { stroke(P(x + h * s, base - h * 0.82), P(x + h * s, base - h * 0.14), 3) }
    poly([P(x - h * 0.38, base - h * 0.82), P(x + h * 0.38, base - h * 0.82), P(x + h * 0.16, base - h), P(x - h * 0.16, base - h)], hex(0x6A4A2C), 5)
    if lit { star(P(x, base - h * 0.47), h * 0.2, halo: false) }
}

func text(_ s: String, _ size: Double, _ c: NSColor = ink, _ font: String = "ChalkboardSE-Bold") -> NSAttributedString {
    let p = NSMutableParagraphStyle(); p.alignment = .center; p.lineSpacing = -2
    return NSAttributedString(string: s, attributes: [.font: NSFont(name: font, size: size)!, .foregroundColor: c, .paragraphStyle: p])
}
func say(_ s: String, _ c: NSPoint, tail: NSPoint, _ size: Double = 27) {
    let t = text(s, size), z = t.size(), r = R(c.x - z.width * 0.72, c.y - z.height * 0.8, z.width * 1.44, z.height * 1.6)
    let k = NSBezierPath(), dx = tail.x - c.x, dy = tail.y - c.y, n = max(1, hypot(dx, dy)), q = P(-dy / n * 15, dx / n * 15)
    k.move(to: P(c.x + q.x, c.y + q.y)); k.line(to: tail); k.line(to: P(c.x - q.x, c.y - q.y)); k.close()
    shape(k, .white, 6); shape(NSBezierPath(ovalIn: r), .white, 3); NSColor.white.setFill(); k.fill()
    t.draw(in: R(c.x - z.width / 2 - 4, c.y - z.height / 2, z.width + 8, z.height + 4))
}
func caption(_ s: String, _ at: NSPoint, _ size: Double = 25) { let t = text(s, size), z = t.size(); box(R(at.x, at.y, z.width + 28, z.height + 14), hex(0xFFF0B8), 3); t.draw(at: P(at.x + 14, at.y + 7)) }

func page(_ n: Int, _ paper: NSColor = .white, _ draw: () -> Void) {
    let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * 2), pixelsHigh: Int(H * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: b)!; g.cgContext.translateBy(x: 0, y: H * 2); g.cgContext.scaleBy(x: 2, y: -2)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g.cgContext, flipped: true)
    paper.setFill(); R(0, 0, W, H).fill(); draw()
    try! b.representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: out.appendingPathComponent("page \(n).jpg"))
}
func panel(_ r: NSRect, _ sky: [NSColor], _ draw: (NSRect) -> Void) {
    NSGraphicsContext.saveGraphicsState(); r.clip(); fade(r, sky); draw(r); NSGraphicsContext.restoreGraphicsState()
    ink.setStroke(); let p = NSBezierPath(rect: r); p.lineWidth = 6; p.stroke()
}

page(1) {
    let r = R(0, 0, W, H); fade(r, dusk); stars(R(0, 0, W, 900), 110, seed: 3)
    sea(r, 1180); lighthouse(700, 1230, 760, lit: false); poly([P(-10, 1345), P(500, 1345), P(560, 1560), P(-10, 1560)], hex(0x4A3345)); keeper(330, 1365, 420, left: P(-0.5, 0.4), right: P(0.6, -0.75), look: 1, happy: true); star(P(505, 1025), 46)
    let t = text("THE LAMP\nKEEPER", 150, gold, "Futura-CondensedExtraBold"), z = t.size(); t.draw(in: R(W / 2 - z.width / 2 - 5, 70, z.width + 10, z.height + 10))
}
page(2) {
    panel(R(50, 50, 900, 470), night) { r in stars(R(50, 50, 900, 260), 60, seed: 8); sea(r, 390); lighthouse(720, 420, 330, lit: false); boat(250, 430, 85); caption("The night the lamp went out...", P(75, 75)) }
    panel(R(50, 545, 435, 430), room) { r in keeper(270, 1130, 560, look: 1); say("Hm. Much\ntoo dark.", P(165, 630), tail: P(205, 672)) }
    panel(R(510, 545, 440, 430), room) { r in
        for i in 0..<7 { box(R(510 + Double(i) * 66, 930 - Double(i) * 52, 460, 400), hex(i % 2 == 0 ? 0x7A4C4A : 0x8A5850), 4) }
        keeper(668, 838, 210, left: P(-0.5, 0.2), right: P(0.6, -0.2), look: 1); say("Ninety-nine\nsteps...", P(800, 612), tail: P(712, 668), 25) }
    panel(R(50, 1000, 900, 490), night) { r in stars(R(50, 1000, 900, 300), 45, seed: 5); box(R(40, 1400, 920, 100), hex(0x4A3345)); lamp(640, 1405, 330, lit: false); keeper(300, 1420, 340, left: P(-0.5, 0.35), right: P(0.7, -0.1), look: 1); say("Empty! It needs a new star.", P(330, 1050), tail: P(305, 1105)) }
}
page(3) {
    panel(R(50, 50, 400, 900), night) { r in stars(r, 70, seed: 12)
        for x in [190.0, 290] { stroke(P(x, 330), P(x, 960), 14); stroke(P(x, 330), P(x, 960), 7, hex(0xB98552)) }
        for i in 0..<9 { stroke(P(190, 385 + Double(i) * 68), P(290, 385 + Double(i) * 68), 12, hex(0xB98552)) }
        keeper(240, 740, 330, left: P(-0.35, 0.5), right: P(0.35, -0.95), look: 1); star(P(350, 235), 52); caption("So up it went.", P(70, 75)) }
    panel(R(475, 50, 475, 437), night) { r in stars(r, 40, seed: 21); star(P(815, 310), 85); keeper(610, 650, 480, left: P(-0.5, 0.4), right: P(0.5, -0.15), look: 1); say("Excuse me. Are\nyou busy tonight?", P(790, 115), tail: P(690, 215), 25) }
    panel(R(475, 512, 475, 438), glow) { r in for i in 0..<18 { let a = Double(i) * .pi / 9; stroke(P(712 + cos(a) * 190, 750 + sin(a) * 190), P(712 + cos(a) * 420, 750 + sin(a) * 420), 7, cream.withAlphaComponent(0.7)) }; star(P(712, 750), 130); say("Not at all!", P(590, 575), tail: P(665, 660), 29) }
    panel(R(50, 975, 900, 515), room) { r in box(R(40, 1400, 920, 100), hex(0x4A3345)); lamp(610, 1405, 340, lit: true); keeper(300, 1425, 350, left: P(-0.5, 0.3), right: P(0.8, -0.2), look: 1, happy: true); say("There. Snug?", P(200, 1035), tail: P(265, 1105)); say("Very!", P(840, 1060), tail: P(685, 1185), 29) }
}
page(4) {
    panel(R(50, 50, 900, 620), night) { r in stars(R(50, 50, 900, 350), 70, seed: 31); sea(r, 540)
        poly([P(676, 262), P(50, 90), P(50, 420)], gold.withAlphaComponent(0.45), 0); poly([P(724, 262), P(950, 190), P(950, 350)], gold.withAlphaComponent(0.45), 0)
        lighthouse(700, 570, 420, lit: true); boat(235, 575, 95); caption("And everyone found their way home.", P(75, 610)) }
    panel(R(50, 695, 435, 380), dusk) { r in sea(r, 960); boat(290, 985, 175); say("Thank you!", P(160, 755), tail: P(250, 900), 29) }
    panel(R(510, 695, 440, 380), night) { r in stars(r, 35, seed: 44); keeper(730, 1180, 420, left: P(-0.5, 0.35), right: P(0.6, -0.7), look: -1, happy: true); say("Any time.", P(612, 755), tail: P(670, 825), 29) }
    panel(R(50, 1100, 900, 390), dusk) { r in sea(r, 1390); lighthouse(780, 1410, 260, lit: true); box(R(40, 1440, 640, 60), hex(0x3A3F55)); keeper(280, 1450, 250, look: 1, happy: true); star(P(440, 1395), 48); say("Same again tomorrow?", P(330, 1155), tail: P(300, 1215)) }
}
