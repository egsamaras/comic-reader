import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import ComicCore
import ComicFixtures

struct LabelledPage: Codable { var file: String, kind: String, panels: [CGRect]? }
struct RawBoxes: Codable { var boxes: [String: [[Double]]], ms: Double }

func loadImage(_ path: String) throws -> CGImage {
    guard let p = ImageDecoder.decode(try Data(contentsOf: URL(fileURLWithPath: path)), scale: { min(1, 1600 / max($0.width, $0.height)) }) else { throw ComicError.damaged("not a picture") }
    return p.image
}
func savePNG(_ i: CGImage, _ path: String) throws { try Fixtures.encode(i, as: path.hasSuffix("jpg") ? .jpeg : .png).write(to: URL(fileURLWithPath: path)) }

func makeSet(_ dir: String, seed: Int, each: Int) throws {
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let jobs = SyntheticPages.Layout.allCases.flatMap { l in (0..<each).map { (l, seed + $0) } }
    DispatchQueue.concurrentPerform(iterations: jobs.count) { i in try! savePNG(SyntheticPages.make(jobs[i].0, seed: jobs[i].1).image, "\(dir)/\(jobs[i].0.rawValue)-\(jobs[i].1).jpg") }
    let labels = jobs.map { LabelledPage(file: "\($0.0.rawValue)-\($0.1).jpg", kind: $0.0.rawValue, panels: SyntheticPages.make($0.0, seed: $0.1).panels) }
    try JSONEncoder().encode(labels).write(to: URL(fileURLWithPath: "\(dir)/pages.json"))
}

/// Copies chosen pages out of comics, reduced, for the detectors to work on. The comics are only read.
func pullPages(_ list: String, into dir: String) throws {
    struct Item: Codable { var file: String, page: Int }
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let items = try JSONDecoder().decode([Item].self, from: Data(contentsOf: URL(fileURLWithPath: list)))
    var pages: [LabelledPage] = []
    for (n, i) in items.enumerated() {
        let comic = try Comic(url: URL.downloadsDirectory.appendingPathComponent(i.file))
        let d = try comic.source(ofPage: i.page - 1).decode { min(1, 1600 / max($0.width, $0.height)) }!
        let name = String(format: "%02d.jpg", n + 1)
        try savePNG(d.image, "\(dir)/\(name)")
        pages.append(LabelledPage(file: name, kind: "real", panels: nil))
    }
    try JSONEncoder().encode(pages).write(to: URL(fileURLWithPath: "\(dir)/pages.json"))
}

/// Draws pages at random from every comic directly in Downloads, leaving out pages already used. Opens only comic archives.
func pickPages(_ n: Int, seed: Int, to out: String, excluding: [String]) throws {
    struct Item: Codable, Hashable { var file: String, page: Int }
    let used = Set(try excluding.flatMap { try JSONDecoder().decode([Item].self, from: Data(contentsOf: URL(fileURLWithPath: $0))) })
    let files = try FileManager.default.contentsOfDirectory(at: .downloadsDirectory, includingPropertiesForKeys: nil).filter(Neighbours.isComic).sorted { $0.path < $1.path }
    var all: [Item] = []
    for f in files { all += try Comic(url: f).pages.indices.map { Item(file: f.lastPathComponent, page: $0 + 1) }.filter { !used.contains($0) } }
    var state = UInt64(seed)
    func random(_ below: Int) -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int((state >> 33) % UInt64(below)) }
    for i in 0..<n { all.swapAt(i, i + random(all.count - i)) }
    try JSONEncoder().encode(Array(all.prefix(n))).write(to: URL(fileURLWithPath: out))
    print("\(n) of \(all.count) unused pages in \(files.count) comics, from \(Set(all.prefix(n).map(\.file)).count) of them")
}

enum Verdict { case right, safe, wrong }
func judge(_ r: PanelResult, _ truth: [CGRect], iou: Double = 0.75) -> Verdict {
    let s = r.steps
    if truth.count < 2 { return s.isEmpty ? .right : .wrong }
    if s.isEmpty { return .safe }
    return s.count == truth.count && zip(s, truth).allSatisfy { $0.iou($1) >= iou } ? .right : .wrong
}

func bench(_ dir: String, models: String, debug: String?, only: Set<String>) throws {
    let pages = try JSONDecoder().decode([LabelledPage].self, from: Data(contentsOf: URL(fileURLWithPath: "\(dir)/pages.json")))
    let images = try pages.map { try loadImage("\(dir)/\($0.file)") }
    var results: [(String, [PanelResult], Double)] = []
    func time(_ f: (CGImage) throws -> PanelResult) rethrows -> ([PanelResult], Double) {
        _ = try f(images[0])
        let t = Date(); let r = try images.map(f)
        return (r, -t.timeIntervalSinceNow * 1000 / Double(images.count))
    }
    let g = time(GutterDetector.detect); results.append(("gutter", g.0, g.1))
    let start = Date(), rf = try ModelDetector(package: URL(fileURLWithPath: "\(models)/rfdetr/manga-panel-rfdetr-med-576-fp16.mlmodelc"))
    let loading = -start.timeIntervalSinceNow
    let m = try time { try rf.detect($0, threshold: Double(ProcessInfo.processInfo.environment["RFDETR_THRESHOLD"] ?? "0.5")!) }; results.append(("rfdetr", m.0, m.1))
    if let d = try? Data(contentsOf: URL(fileURLWithPath: "\(dir)/inkwell.json")) {
        let raw = try JSONDecoder().decode(RawBoxes.self, from: d)
        results.append(("inkwell", zip(pages, images).map { p, i in
            PanelCleanup.clean((raw.boxes[p.file] ?? []).map { .init(rect: CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]), score: $0[4]) }, threshold: Double(ProcessInfo.processInfo.environment["INKWELL_THRESHOLD"] ?? "0.35")!, image: i)
        }, raw.ms))
    }
    print(String(format: "%d pages; RF-DETR model load %.1f s", pages.count, loading))
    let kinds = pages.map(\.kind).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    print("right/safe/wrong".padding(toLength: 18, withPad: " ", startingAt: 0) + results.map { $0.0.padding(toLength: 14, withPad: " ", startingAt: 0) }.joined())
    for k in kinds + ["TOTAL"] {
        var row = k.padding(toLength: 18, withPad: " ", startingAt: 0)
        for (_, r, _) in results {
            var n = [0, 0, 0]
            for (i, p) in pages.enumerated() where (k == "TOTAL" || p.kind == k) { if let t = p.panels { switch judge(r[i], t) { case .right: n[0] += 1; case .safe: n[1] += 1; case .wrong: n[2] += 1 } } }
            row += "\(n[0])/\(n[1])/\(n[2])".padding(toLength: 14, withPad: " ", startingAt: 0)
        }
        print(row)
    }
    print("ms per page".padding(toLength: 18, withPad: " ", startingAt: 0) + results.map { String(format: "%.0f", $0.2).padding(toLength: 14, withPad: " ", startingAt: 0) }.joined())
    for (name, r, _) in results {
        let bad = pages.indices.filter { i in pages[i].panels.map { judge(r[i], $0) != .right } ?? false }
        if !bad.isEmpty { print("\(name) not right:", bad.map { "\(pages[$0].file.dropLast(4))\(judge(r[$0], pages[$0].panels!) == .safe ? "(safe)" : "")" }.joined(separator: " ")) }
    }
    try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: results.map { r in (r.0, Dictionary(uniqueKeysWithValues: zip(pages.map(\.file), r.1))) })).write(to: URL(fileURLWithPath: "\(dir)/results.json"))
    if let debug {
        try FileManager.default.createDirectory(atPath: debug, withIntermediateDirectories: true)
        for (i, p) in pages.enumerated() where only.isEmpty || only.contains(String(p.file.dropLast(4))) {
            let shots = results.map { PanelDebug.draw($0.1[i], on: images[i], title: "\($0.0) \(p.file.dropLast(4))") }
            let w = shots.map(\.width).reduce(0, +) + 10 * (shots.count - 1), h = shots[0].height
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            var x = 0
            for s in shots { c.draw(s, in: CGRect(x: x, y: 0, width: s.width, height: s.height)); x += s.width + 10 }
            try savePNG(c.makeImage()!, "\(debug)/\(p.file)")
            for (n, r, _) in results { print("  \(p.file) \(n): \(r[i].note)") }
        }
    }
}

/// The spike's basic tool: one page in, rectangles and a numbered picture out.
func panels(_ path: String, method: String, output: String?, models: String) throws {
    let image = try loadImage(path)
    let r = method == "rfdetr" ? try ModelDetector(package: URL(fileURLWithPath: "\(models)/rfdetr/manga-panel-rfdetr-med-576-fp16.mlmodelc")).detect(image) : GutterDetector.detect(image)
    for (i, p) in r.panels.enumerated() { print(String(format: "%d  x %.3f  y %.3f  w %.3f  h %.3f", i + 1, p.minX, p.minY, p.width, p.height)) }
    print(r.steps.isEmpty ? "-> show the whole page" : "-> \(r.panels.count) steps", "(\(r.note))")
    if let output { try savePNG(PanelDebug.draw(r, on: image), output) }
}

/// What the model proposes before any clean-up, for working out why a page went wrong.
func rawBoxes(_ paths: [String], models: String) throws {
    let model = try ModelDetector(package: URL(fileURLWithPath: "\(models)/rfdetr/manga-panel-rfdetr-med-576-fp16.mlmodelc"))
    for path in paths {
        let image = try loadImage(path), b = try model.boxes(image)
        print((path as NSString).lastPathComponent)
        for (kind, list) in [("panel", b.panels), ("text", b.text)] { for x in list.sorted(by: { $0.score > $1.score }) where x.score > (kind == "text" ? 0.5 : 0.2) {
            print(String(format: "  %@ %.2f  x %.3f-%.3f  y %.3f-%.3f", kind, x.score, x.rect.minX, x.rect.maxX, x.rect.minY, x.rect.maxY))
        } }
        for q in try model.detect(image).panels { print(String(format: "  -> x %.3f-%.3f  y %.3f-%.3f", q.minX, q.maxX, q.minY, q.maxY)) }
    }
}

/// Runs the app's detector over a folder of pages, writing a numbered picture of each and printing how many steps it has.
func countPanels(_ dir: String, into out: String, models: String) throws {
    try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    let model = try ModelDetector(package: URL(fileURLWithPath: "\(models)/rfdetr/manga-panel-rfdetr-med-576-fp16.mlmodelc"))
    let files = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".jpg") }.sorted(), lock = NSLock()
    nonisolated(unsafe) var lines = [String](repeating: "", count: files.count)
    DispatchQueue.concurrentPerform(iterations: files.count) { i in autoreleasepool {
        let image = try! loadImage("\(dir)/\(files[i])"), r = try! model.detect(image)
        try! savePNG(PanelDebug.draw(r, on: image), "\(out)/\(files[i])")
        lock.withLock { lines[i] = "\(files[i].dropLast(4)) \(r.steps.count) \(r.panels.count) \(r.note)" }
    } }
    lines.forEach { print($0) }
}

/// What the model said about one page, kept so that clean-up rules can be tried again without running it.
struct ScannedPage: Codable { var file: String, panels: [PanelCleanup.Box], text: [CGRect] }

/// Looks at pages spread through the comics given and keeps those that would be shown whole. Opens only comic archives, and only reads them.
func scan(_ dir: String, every: Int, from: Int, comics: [String], models: String) throws {
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let model = try ModelDetector(package: URL(fileURLWithPath: "\(models)/rfdetr/manga-panel-rfdetr-med-576-fp16.mlmodelc")), lock = NSLock()
    nonisolated(unsafe) var kept: [ScannedPage] = [], total = 0
    for path in comics where Neighbours.isComic(URL(fileURLWithPath: path)) {
        let comic = try Comic(url: URL(fileURLWithPath: path)), pages = Array(stride(from: from, to: comic.pages.count, by: every))
        let name = String(comic.key.prefix(6))
        DispatchQueue.concurrentPerform(iterations: pages.count) { i in autoreleasepool {
            guard let image = (try? comic.source(ofPage: pages[i]))?.decode(scale: { min(1, 1600 / max($0.width, $0.height)) })?.image, let b = try? model.boxes(image) else { return }
            let text = b.text.filter { $0.score > 0.5 }.map(\.rect), whole = PanelCleanup.clean(b.panels, text: text, threshold: 0.5, image: image).steps.isEmpty
            let file = "\(name)-\(String(format: "%03d", pages[i] + 1)).jpg"
            if whole { try? savePNG(image, "\(dir)/\(file)") }
            lock.withLock { total += 1; if whole { kept.append(.init(file: file, panels: b.panels, text: text)) } }
        } }
    }
    try JSONEncoder().encode(kept.sorted { $0.file < $1.file }).write(to: URL(fileURLWithPath: "\(dir)/scan.json"))
    print("\(total) pages, \(kept.count) shown whole")
}

/// Tries gap-filling on pages kept by `scan`, and draws every page it changes.
func tryGaps(_ dirs: [String], into out: String) throws {
    try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    let pages = try dirs.flatMap { d in try JSONDecoder().decode([ScannedPage].self, from: Data(contentsOf: URL(fileURLWithPath: "\(d)/scan.json"))).map { (d, $0) } }, lock = NSLock()
    nonisolated(unsafe) var lines: [String] = []
    DispatchQueue.concurrentPerform(iterations: pages.count) { i in autoreleasepool {
        let (d, p) = pages[i]
        guard let image = try? loadImage("\(d)/\(p.file)") else { return }
        let r = PanelCleanup.clean(p.panels, text: p.text, threshold: 0.5, image: image)
        guard !r.steps.isEmpty else { return }
        try? savePNG(PanelDebug.draw(r, on: image, longest: 700, title: String(p.file.dropLast(4))), "\(out)/\(p.file)")
        lock.withLock { lines.append("\(p.file.dropLast(4)) \(r.panels.count) \(r.note)") }
    } }
    lines.sorted().forEach { print($0) }
    print("\(lines.count) of \(pages.count) pages shown whole now have panels")
}

/// Every page of a comic exactly as the app looks at it, with the raw boxes of any page that is shown whole.
func comicPanels(_ path: String, models: String) throws {
    let comic = try Comic(url: URL(fileURLWithPath: path)), model = try ModelDetector(package: URL(fileURLWithPath: "\(models)/rfdetr/manga-panel-rfdetr-med-576-fp16.mlmodelc"))
    for n in comic.pages.indices { try autoreleasepool {
        guard let image = try comic.source(ofPage: n).decode(scale: { 1600 / max($0.width, $0.height) })?.image else { return }
        let r = try model.detect(image)
        print("page \(n + 1): \(r.steps.count) steps, \(r.panels.count) panels, \(r.note)")
        if r.steps.isEmpty { for b in try model.boxes(image).panels.sorted(by: { $0.score > $1.score }) {
            print(String(format: "    %.2f  x %.3f-%.3f  y %.3f-%.3f", b.score, b.rect.minX, b.rect.maxX, b.rect.minY, b.rect.maxY))
        } }
    } }
}

/// Draws the close-up halves of every page kept by `scan`: orange for the top, blue for the bottom. Pages left whole go in a folder of their own.
func closeUps(_ dirs: [String], into out: String, models: String) throws {
    for d in ["two", "whole"] { try FileManager.default.createDirectory(atPath: "\(out)/\(d)", withIntermediateDirectories: true) }
    let model = try ModelDetector(package: URL(fileURLWithPath: "\(models)/rfdetr/manga-panel-rfdetr-med-576-fp16.mlmodelc")), lock = NSLock()
    let files = try dirs.flatMap { d in try FileManager.default.contentsOfDirectory(atPath: d).filter { $0.hasSuffix(".jpg") }.map { "\(d)/\($0)" } }
    nonisolated(unsafe) var lines: [String] = []
    DispatchQueue.concurrentPerform(iterations: files.count) { i in autoreleasepool {
        guard let image = try? loadImage(files[i]), let r = try? model.detect(image), r.steps.isEmpty, let b = try? model.boxes(image) else { return }
        let parts = r.closeUps ?? [], name = (files[i] as NSString).lastPathComponent, k = 700 / CGFloat(max(image.width, image.height)), w = CGFloat(image.width) * k, h = CGFloat(image.height) * k
        let c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.interpolationQuality = .high; c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for (p, colour) in zip(parts, [CGColor(red: 1, green: 0.4, blue: 0, alpha: 1), CGColor(red: 0, green: 0.5, blue: 1, alpha: 1)]) {
            let q = CGRect(x: p.minX * w, y: (1 - p.maxY) * h, width: p.width * w, height: p.height * h).insetBy(dx: 3, dy: 2)
            c.setStrokeColor(colour); c.setLineWidth(6); c.stroke(q)
        }
        try? savePNG(c.makeImage()!, "\(out)/\(parts.isEmpty ? "whole" : "two")/\(name)")
        lock.withLock { lines.append("\(name.dropLast(4)) \(parts.count) text \(b.text.filter { $0.score > 0.3 }.count) panels \(b.panels.filter { $0.score >= 0.5 }.count) " + parts.map { String(format: "%.2f-%.2f", $0.minY, $0.maxY) }.joined(separator: " ")) }
    } }
    lines.sorted().forEach { print($0) }
}

struct KeptPage: Codable { var file: String, panels: [PanelCleanup.Box], text: [PanelCleanup.Box] }

/// Copies pages spread through the comics given into a folder, with what the model saw on them, so that changes to the clean-up can be tried quickly on many pages.
func keepPages(_ dir: String, every: Int, from: Int, comics: [String], models: String) throws {
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let model = try ModelDetector(package: URL(fileURLWithPath: "\(models)/rfdetr/manga-panel-rfdetr-med-576-fp16.mlmodelc")), lock = NSLock()
    nonisolated(unsafe) var kept: [KeptPage] = []
    for path in comics where Neighbours.isComic(URL(fileURLWithPath: path)) {
        guard let comic = try? Comic(url: URL(fileURLWithPath: path)) else { continue }
        let pages = Array(stride(from: from, to: comic.pages.count, by: every)), name = String(comic.key.prefix(6))
        DispatchQueue.concurrentPerform(iterations: pages.count) { i in autoreleasepool {
            guard let image = (try? comic.source(ofPage: pages[i]))?.decode(scale: { min(1, 1200 / max($0.width, $0.height)) })?.image, let b = try? model.boxes(image, above: 0.08) else { return }
            let file = "\(name)-\(String(format: "%03d", pages[i] + 1)).jpg"
            guard let to = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "\(dir)/\(file)") as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(to) else { return }
            lock.withLock { kept.append(.init(file: file, panels: b.panels, text: b.text)) }
        } }
    }
    try JSONEncoder().encode(kept.sorted { $0.file < $1.file }).write(to: URL(fileURLWithPath: "\(dir)/kept-\(from)-\(every)-\(ProcessInfo.processInfo.processIdentifier).json"))
    print("\(kept.count) pages")
}

/// Cleans up the kept pages again. Compared with earlier results, it draws each page that came out differently, before and after.
func lookAgain(_ dir: String, into out: String, comparedWith earlier: String?, results: String) throws {
    try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    let pages = try FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasPrefix("kept-") }.flatMap { try JSONDecoder().decode([KeptPage].self, from: Data(contentsOf: URL(fileURLWithPath: "\(dir)/\($0)"))) }.sorted { $0.file < $1.file }
    let before = try earlier.map { try JSONDecoder().decode([String: PanelResult].self, from: Data(contentsOf: URL(fileURLWithPath: $0))) }, lock = NSLock()
    nonisolated(unsafe) var all: [String: PanelResult] = [:], lines: [String] = []
    DispatchQueue.concurrentPerform(iterations: pages.count) { i in autoreleasepool {
        let p = pages[i]
        guard let image = try? loadImage("\(dir)/\(p.file)") else { return }
        let r = PanelCleanup.clean(p.panels, text: p.text.filter { $0.score > 0.5 }.map(\.rect), faintText: p.text.filter { $0.score > 0.3 && $0.score <= 0.5 }.map(\.rect), threshold: 0.5, image: image)
        lock.withLock { all[p.file] = r }
        guard let b = before?[p.file], b.steps.count != r.steps.count || zip(b.steps, r.steps).contains(where: { $0.iou($1) < 0.97 }) else { return }
        let shots = [b, r].map { PanelDebug.draw($0, on: image, longest: 700, title: String(p.file.dropLast(4))) }, w = shots[0].width
        let c = CGContext(data: nil, width: 2 * w + 10, height: shots[0].height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for (n, s) in shots.enumerated() { c.draw(s, in: CGRect(x: n * (w + 10), y: 0, width: w, height: s.height)) }
        try? savePNG(c.makeImage()!, "\(out)/\(p.file)")
        lock.withLock { lines.append("\(p.file.dropLast(4)) \(b.steps.count) -> \(r.steps.count)  \(r.note)") }
    } }
    try JSONEncoder().encode(all).write(to: URL(fileURLWithPath: results))
    lines.sorted().forEach { print($0) }
    print("\(pages.count) pages, \(all.values.count { $0.steps.isEmpty }) shown whole" + (before == nil ? "" : ", \(lines.count) changed"))
}
