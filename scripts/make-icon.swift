// Draws the app icon, an open comic, and writes it as an .icns file.
// usage: swift scripts/make-icon.swift Resources/AppIcon.icns
import AppKit
import SwiftUI

func colour(_ hex: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }
let paper = colour(0xFFF8E9), yellow = colour(0xFFC928), red = colour(0xF0433A), blue = colour(0x2E7CF6), slate = colour(0x3A4480), night = colour(0x151A3C)
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// The book on a 1024 square, y down. `simple` has fewer, larger panels, for sizes where the full drawing would blur.
func draw(_ g: CGContext, simple: Bool) {
    func fill(_ p: CGPath, _ c: CGColor) { g.addPath(p); g.setFillColor(c); g.fillPath() }
    g.drawLinearGradient(CGGradient(colorsSpace: sRGB, colors: [colour(0x36408A), night] as CFArray, locations: [0, 1])!, start: .zero, end: CGPoint(x: 0, y: 1024), options: [])
    for right in [false, true] {
        /// A place on the page: u runs from the outer edge to the spine, v from top to bottom, following the bend of the paper.
        func at(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            let x = 108 + 404 * u, top = 226 + 42 * u - 62 * sin(.pi * u) * (1 - 0.25 * u)
            return CGPoint(x: right ? 1024 - x : x, y: top + 540 * v)
        }
        func piece(_ u0: CGFloat, _ v0: CGFloat, _ u1: CGFloat, _ v1: CGFloat) -> CGPath {
            let n = 24, us = (0...n).map { u0 + (u1 - u0) * CGFloat($0) / CGFloat(n) }, p = CGMutablePath()
            p.addLines(between: us.map { at($0, v0) } + us.reversed().map { at($0, v1) }); p.closeSubpath()
            return p
        }
        fill(piece(0, 0.02, 1, 1.07), red)   // the cover, showing below the pages
        fill(piece(0, 0, 1, 1), paper)
        switch (right, simple) {
        case (false, false): fill(piece(0.12, 0.09, 0.9, 0.36), blue); fill(piece(0.12, 0.43, 0.47, 0.92), red); fill(piece(0.55, 0.43, 0.9, 0.92), slate)
        case (true, false): fill(piece(0.12, 0.09, 0.9, 0.56), yellow); fill(piece(0.12, 0.63, 0.47, 0.92), slate); fill(piece(0.55, 0.63, 0.9, 0.92), red)
        case (false, true): fill(piece(0.15, 0.13, 0.85, 0.42), blue); fill(piece(0.15, 0.56, 0.85, 0.88), red)
        case (true, true): fill(piece(0.15, 0.13, 0.85, 0.88), yellow)
        }
    }
    g.setStrokeColor(colour(0x151A3C, 0.55)); g.setLineWidth(simple ? 26 : 12)
    g.strokeLineSegments(between: [CGPoint(x: 512, y: 270), CGPoint(x: 512, y: 840)])
}

/// The square cut to the macOS icon shape, with the usual clear space round it.
func icon(_ px: Int) -> Data {
    let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.translateBy(x: 0, y: CGFloat(px)); g.scaleBy(x: CGFloat(px) / 1024, y: -CGFloat(px) / 1024)
    g.addPath(RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: CGRect(x: 100, y: 100, width: 824, height: 824)).cgPath); g.clip()
    g.translateBy(x: 100, y: 100); g.scaleBy(x: 824 / 1024, y: 824 / 1024)
    draw(g, simple: px <= 64)
    return NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1]), set = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
// Nothing below 64 pixels: macOS cannot make out the shape of a smaller picture and puts it in a dark frame. It shrinks this one well.
for s in [32, 128, 256, 512] { for k in [1, 2] where s * k >= 64 { try icon(s * k).write(to: set.appendingPathComponent("icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png")) } }
let tool = Process(); tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); tool.arguments = ["-c", "icns", set.path, "-o", out.path]
try tool.run(); tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
