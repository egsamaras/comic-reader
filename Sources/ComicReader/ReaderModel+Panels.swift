import SwiftUI
import ComicCore

/// Panel mode and panel editing.
extension ReaderModel {
    /// Where to start on a page that has just been turned to.
    enum Arrival { case first, last, at(Int) }
    /// Where the panels in the editor came from.
    enum EditSource { case looking, found, unsure, corrected }

    static let wholePage = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// Of a pair, both pages are shown once, before the panels of the first.
    private var wholeFirst: Bool { UserDefaults.standard.bool(forKey: Prefs.panelWholeFirst) && page == sheet.pages.first }

    /// The part of the sheet to light up: a panel, or one page of a pair when that whole page is the step. Nil when everything is showing.
    var spotlight: CGRect? { peeking ? nil : target }
    private var target: CGRect? {
        guard panelMode, edit == nil else { return nil }
        let sheet = sheet
        if let i = step.index { return steps.flatMap { $0.indices.contains(i) ? sheet.place($0[i], on: page) : nil } }
        return sheet.isPair && !wholeFirst ? sheet.part(page) : nil
    }
    /// The part of the sheet to fit to the window; nil outside panel mode and editing.
    var focus: (part: CGRect, margin: CGFloat)? {
        if edit != nil { return (Self.wholePage, 0.03) }
        guard panelMode else { return nil }
        return spotlight.map { ($0, step.index == nil ? 0 : 0.025) } ?? (Self.wholePage, 0)
    }
    /// Whether there is anything to zoom out from.
    var canPeek: Bool { target != nil }

    // MARK: Stepping

    func togglePanelMode() {
        guard comic != nil, edit == nil else { return }
        if panelMode { pause() }
        panelMode.toggle()
        if panelMode { arrive(.first); lookForPanels() } else { peeking = false; finder?.rest() }
        pageView?.refocus(animated: true)
        remember()
        wakeControls()
    }

    /// Moves one panel on or back. False means there is no such panel, so the page should turn.
    func stepPanel(_ by: Int) -> Bool {
        guard comic != nil, panelMode, edit == nil, offer == nil else { return false }
        let zoomedOut = peeking
        peeking = false
        guard let to = PanelWalk.move(from: step, by: by, panels: steps?.count ?? 0, wholeFirst: wholeFirst) else {
            if sheet.pages.contains(page + by) {   // on to the page beside this one
                go(to: page + by, arriving: by > 0 ? .first : .last)
                return true
            }
            if zoomedOut { pageView?.refocus(animated: true) }
            return false
        }
        step = to
        pageView?.refocus(animated: true)
        remember()
        return true
    }

    /// Zooms out to the whole page and back in. Does nothing where the whole page is the step.
    func togglePeek() {
        guard canPeek else { return }
        pause()
        peeking.toggle()
        pageView?.refocus(animated: true)
    }

    /// Sets the first step for the current page from what is known now; `panelsReady` finishes the job when nothing is.
    func arrive(_ a: Arrival) {
        arrival = a
        peeking = false
        if edit != nil { loadEdit() }
        guard panelMode else { return }
        (steps, closeUp) = readingSteps(page)
        let all = PanelWalk.sequence(panels: steps?.count ?? 0, wholeFirst: wholeFirst)
        step = switch a {
        case .first: all.first!
        case .last: all.last!
        case .at(let i): all.contains(.panel(i)) ? .panel(i) : all.last!
        }
    }

    /// A page's panels; without any, its two halves where that makes them clearly bigger in this window.
    func readingSteps(_ n: Int) -> (steps: [CGRect]?, closeUp: Bool) {
        let panels = finder?.steps(n)
        guard panels?.isEmpty == true, UserDefaults.standard.bool(forKey: Prefs.closeUp), let halves = finder?.closeUps(n), let view = pageView?.bounds.size,
              CloseUp.gain(halves.parts.map { sheet.place($0, on: n) }, over: sheet.part(n), canvas: sheet.canvas ?? sheet.rotation.apply(halves.shape), in: view) >= CloseUp.worthwhile
        else { return (panels, false) }
        return (halves.parts, true)
    }

    /// Where the reader is on the page, in words.
    var stepText: String {
        guard let steps else { return "Finding panels…" }
        return step.index.map { "\(closeUp ? "Part" : "Panel") \($0 + 1) of \(steps.count)" } ?? "Whole page"
    }

    func lookForPanels() { if panelMode || edit != nil { finder?.focus(on: page, forward: goingForward) } }

    func panelsReady(_ n: Int, of c: Comic) {
        guard c === comic else { return }
        if n != page { if panelMode, sheet.pages.contains(n) { pageView?.panelsKnown() }; return }
        if edit != nil, editSource == .looking { loadEdit(); pageView?.editChanged() }
        if panelMode, steps == nil {
            arrive(arrival)
            pageView?.refocus(animated: true)
        }
        if let problem = PanelDetector.shared.problem, message == nil, !toldAboutDetector { toldAboutDetector = true; message = problem }
    }

    // MARK: Editing

    func toggleEdit() {
        guard comic != nil else { return }
        pause()
        if edit == nil {
            offer = nil; goToText = nil; helpVisible = false; peeking = false
            edit = PanelEdit([])
            loadEdit()
            lookForPanels()
        } else {
            edit = nil
            if panelMode { arrive(step.index.map { .at($0) } ?? .first) } else { finder?.rest() }
        }
        pageView?.refocus(animated: true)
        pageView?.editChanged()
        pageView?.takeKeys()
    }

    private func loadEdit() {
        let corrected = finder?.correction(page), found = finder?.detected(page)
        edit = PanelEdit((corrected ?? found?.panels ?? []).map(rotation.apply), rightToLeft: rightToLeft)
        editStart = corrected
        savedPanels = edit!.panels
        editSource = corrected != nil ? .corrected : found.map(source) ?? .looking
    }
    private func source(_ r: PanelResult) -> EditSource { r.steps.isEmpty ? .unsure : .found }

    /// The editor works on the page as shown; what is saved are places on the page in the file.
    private func correct(_ panels: [CGRect]?) { finder?.correct(page, panels?.map(rotation.undone.apply)) }

    /// Every finished change is saved straight away.
    func editing(_ change: (inout PanelEdit) -> Void) {
        guard var e = edit else { return }
        change(&e)
        edit = e
        if !e.isDragging, e.panels != savedPanels {
            savedPanels = e.panels
            // Undoing everything on an untouched page leaves no correction behind.
            let backToStart = !e.canUndo && editStart == nil
            correct(backToStart ? nil : e.panels)
            editSource = backToStart ? finder?.detected(page).map(source) ?? .looking : .corrected
        }
        pageView?.editChanged()
    }

    /// Keeps the panels on screen as they are, for when detection was unsure but right.
    func acceptPanels() {
        guard let edit else { return }
        correct(edit.panels)
        editStart = edit.panels   // undoing later changes comes back to this, not to no correction
        editSource = .corrected
    }

    /// Marks the page to be shown whole.
    func editWholePage() {
        editing { $0.replaceAll([]) }
        acceptPanels()
    }

    /// Drops the correction and goes back to what was detected.
    func useDetected() {
        let found = finder?.detected(page)
        editing { $0.replaceAll((found?.panels ?? []).map(rotation.apply)) }
        correct(nil)
        editSource = found.map(source) ?? .looking
    }
}
