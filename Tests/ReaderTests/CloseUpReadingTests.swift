import Testing
import AppKit
@testable import ComicReader
@testable import ComicCore
import ComicFixtures

/// Pages without panels, read in two halves. Pages 1 and 3 have three panels, page 2 only halves, page 4 nothing.
extension PanelModeTests {
    nonisolated static let halves = [CGRect(x: 0.02, y: 0.02, width: 0.96, height: 0.5), CGRect(x: 0.02, y: 0.48, width: 0.96, height: 0.5)]

    private func reader(_ data: String = "closeup") -> ReaderModel {
        let data = folder.appendingPathComponent(data)
        let m = ReaderModel(store: ProgressStore(folder: data), panelStores: PanelStores(folder: data)) { image in
            guard image.width == 790 else { return PanelResult(panels: image.width == 800 ? Self.three : [], confident: image.width == 800) }
            var r = PanelResult(panels: Self.three, confident: false)
            r.closeUps = Self.halves; r.shape = CGSize(width: 790, height: 1200)
            return r
        }
        m.pageView = view
        return m
    }
    private func openInPanels(_ m: ReaderModel, _ v: PageView) async throws {
        m.open(folder.appendingPathComponent("A 1.cbz"))
        try await wait("open") { m.comic != nil && !m.isOpening && m.loader?.page(m.page) != nil }
        if !m.panelMode { m.togglePanelMode() }
        try await wait("panels") { (0...3).allSatisfy { m.finder?.steps($0) != nil } && m.steps != nil }
    }
    private func place(_ m: ReaderModel) -> String { "\(m.page)" + (m.step.index.map { ".\($0)" } ?? "w") }

    @Test func aPageWithoutPanelsIsReadInHalves() async throws {
        UserDefaults.standard.set(true, forKey: Prefs.closeUp)
        let m = reader(), v = PageView(model: m); m.pageView = v; v.frame = view.frame
        try await openInPanels(m, v)
        var seen = [place(m)]
        for _ in 0..<8 { m.next(); try await wait("steps") { m.steps != nil }; seen.append(place(m)) }
        #expect(seen == ["0.0", "0.1", "0.2", "1.0", "1.1", "2.0", "2.1", "2.2", "3w"])
        for _ in 0..<4 { m.previous(); try await wait("steps") { m.steps != nil } }
        #expect(place(m) == "1.1" && m.closeUp && m.stepText == "Part 2 of 2" && v.viewport.focus == Self.halves[1])
        m.togglePeek(); #expect(m.peeking && v.viewport.focus == CGRect(x: 0, y: 0, width: 1, height: 1)); m.togglePeek()
        m.previous(); m.previous(); #expect(place(m) == "0.2" && !m.closeUp && m.stepText == "Panel 3 of 3")

        // Off in Settings: the whole page again.
        UserDefaults.standard.set(false, forKey: Prefs.closeUp); defer { UserDefaults.standard.set(true, forKey: Prefs.closeUp) }
        m.next(); #expect(place(m) == "1w" && !m.closeUp)
    }

    @Test func halvesGiveWayToTheReadersChoiceAndToTheWindow() async throws {
        UserDefaults.standard.set(true, forKey: Prefs.closeUp)
        let m = reader("closeup2"), v = PageView(model: m); m.pageView = v; v.frame = view.frame
        try await openInPanels(m, v)
        m.go(to: 1); #expect(place(m) == "1.0")
        // On its side the page already fills the window.
        m.rotate(1); m.go(to: 2); m.go(to: 1); #expect(place(m) == "1w")
        m.rotate(-1); m.go(to: 2); m.go(to: 1); #expect(place(m) == "1.0")
        // Nothing to gain in a narrow window.
        v.frame = CGRect(x: 0, y: 0, width: 400, height: 700); m.go(to: 2); m.go(to: 1); #expect(place(m) == "1w")
        v.frame = view.frame; m.go(to: 2); m.go(to: 1); #expect(place(m) == "1.0")
        // "Whole Page" in the editor means whole; panels drawn there are used as panels.
        m.toggleEdit(); m.editWholePage(); m.toggleEdit(); #expect(place(m) == "1w" && m.steps == [])
        m.toggleEdit(); m.useDetected(); m.toggleEdit(); #expect(place(m) == "1.0" && m.closeUp)
        m.toggleEdit(); m.acceptPanels(); m.toggleEdit(); #expect(m.steps == Self.three && !m.closeUp)
    }

    @Test func theHalfBeingReadIsFoundAgainAfterReopening() async throws {
        UserDefaults.standard.set(true, forKey: Prefs.closeUp)
        let m = reader("closeup3"), v = PageView(model: m); m.pageView = v; v.frame = view.frame
        try await openInPanels(m, v)
        m.go(to: 1); m.next(); #expect(place(m) == "1.1")
        m.saveNow()
        let again = reader("closeup3"), v2 = PageView(model: again); again.pageView = v2; v2.frame = view.frame
        again.open(folder.appendingPathComponent("A 1.cbz"))
        try await wait("reopen") { again.comic != nil && !again.isOpening && again.steps != nil }
        #expect(place(again) == "1.1" && again.closeUp)
    }
}
