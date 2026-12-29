import Testing
import AppKit
import SwiftUI
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Draws the App Store pictures (2880 × 1800) from the app's own views. Not a test; run it with
/// SAMPLE="/path/The Lamp Keeper.cbz" STORE_PICTURES=<folder> swift test --filter StorePictures
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["STORE_PICTURES"] != nil)) struct StorePictures {
    @Test func draw() async throws {
        let env = ProcessInfo.processInfo.environment, out = URL(fileURLWithPath: try #require(env["STORE_PICTURES"])), sample = URL(fileURLWithPath: try #require(env["SAMPLE"]))
        Prefs.register()
        for k in [Prefs.swipeAnimation, Prefs.panelAnimation, Prefs.panelWholeFirst] { UserDefaults.standard.set(false, forKey: k) }
        UserDefaults.standard.set(0.6, forKey: Prefs.panelDim)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let detector = try ModelDetector(package: root.appendingPathComponent("build/Comic Reader.app/Contents/Resources/manga-panel-rfdetr-med-576-fp16.mlmodelc"))
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: data) }
        let model = ReaderModel(store: ProgressStore(folder: data), panelStores: PanelStores(folder: data)) { try detector.detect($0) }
        let size = CGSize(width: 1440, height: 900)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: ReaderView(model: model).frame(width: size.width, height: size.height))
        window.contentView = host; window.orderFrontRegardless(); defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))

        func wait(_ what: String, _ ok: () -> Bool) async throws {
            for _ in 0..<4000 { if ok() { return }; try await Task.sleep(for: .milliseconds(5)) }
            Issue.record("timed out waiting for \(what)")
        }
        func picture(_ name: String, controls: Bool) async throws {
            try await wait("sharp pages") { model.sheet.pages.allSatisfy { model.loader?.page($0) != nil } && !model.loader!.usage.busy }
            model.controlsVisible = controls
            try await Task.sleep(for: .milliseconds(700)); model.controlsVisible = controls; CATransaction.flush()
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2880, pixelsHigh: 1800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            // The store does not accept see-through pictures.
            let c = CGContext(data: nil, width: 2880, height: 1800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: 2880, height: 1800))
            try Fixtures.encode(c.makeImage()!, as: .png).write(to: out.appendingPathComponent("\(name).png"))
        }

        model.open(sample)
        try await wait("open") { model.comic != nil && !model.isOpening }
        model.go(to: 1)
        try await picture("whole page", controls: true)
        model.togglePanelMode(); try await wait("panels") { model.steps != nil }
        model.next()
        try await picture("panel mode", controls: false)
        model.toggleEdit()
        try await picture("panel editor", controls: false)
        model.toggleEdit(); model.togglePanelMode()
        model.toggleDouble(); try await wait("pairs") { model.pairs != nil }
        model.go(to: 1)
        try await picture("two pages", controls: true)
        model.toggleDouble(); model.stripVisible = true; model.go(to: 2)
        try await picture("page strip", controls: false)
        model.stripVisible = false; model.go(to: 0)
        try await picture("cover", controls: false)
    }
}
