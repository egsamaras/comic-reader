import Foundation

/// What a comic belongs to, going by its file name: "Night Ferry - Low Water 012 (2012).cbr" is of the title "Night Ferry" and the series "Night Ferry - Low Water".
public struct SeriesName: Hashable, Sendable {
    public var title: String, series: String
    /// Whether the name says which one of the series it is.
    public var isNumbered: Bool

    // Made once, as that takes longer than using them. They are never changed.
    nonisolated(unsafe) private static let brackets = /\([^()]*\)|\[[^\[\]]*\]/, dash = /(?:^|\s)[-–—]+(?:\s|$)/
    nonisolated(unsafe) private static let onlyNumber = /(?:#|v|vol\.?|volume|book|part|tome|issue|no\.?|ch|chapter|c)?\s*[\d.]{0,}/.ignoresCase()
    nonisolated(unsafe) private static let named = /\s+(?:#|v|vol\.?|volume|book|part|tome|issue|no\.?|ch|chapter|c)\s*\d+(?:\.\d+)?(?=[\s,:]|$).{0,}/.ignoresCase()
    nonisolated(unsafe) private static let padded = /\s+0\d+(?:\.\d+)?[a-z]?(?=[\s,:]|$).{0,}/.ignoresCase(), last = /\s+#?\d{1,4}(?:\.\d+)?$/

    /// Nil when the name is only a number, as in "012.cbz".
    public init?(_ name: String) {
        let plain = name.replacing("_", with: " ").replacing(Self.brackets, with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let parts = plain.split(separator: Self.dash).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = parts.first else { return nil }
        let (main, hadNumber) = Self.withoutNumber(first)
        // "52 001" is the first of "52"; "Chapter 3" is the third of something it does not say.
        guard !Self.isOnlyNumber(main) || hadNumber && main.contains(where: \.isNumber) else { return nil }
        title = main; series = main; isNumbered = hadNumber
        if !hadNumber, parts.count > 1 {
            let (sub, numbered) = Self.withoutNumber(parts[1])
            isNumbered = numbered
            if numbered, !Self.isOnlyNumber(sub) { series = main + " - " + sub }
        }
    }

    private static func isOnlyNumber(_ s: String) -> Bool { s.wholeMatch(of: onlyNumber) != nil }

    /// Cuts the name at its number: "v01", "Volume 1", "#3", "001" anywhere, or a plain number at the end. A number that is part of the title, as in "100 Lanterns 005", stays.
    private static func withoutNumber(_ s: String) -> (String, Bool) {
        var out = s, cut = false
        if let m = out.firstMatch(of: padded) { out.removeSubrange(m.range); cut = true }
        if let m = out.firstMatch(of: named) { out.removeSubrange(m.range); cut = true }
        if !cut, let m = out.firstMatch(of: last) { out.removeSubrange(m.range); cut = true }
        return (out.trimmingCharacters(in: CharacterSet(charactersIn: " ,:-")), cut)
    }

    /// Two spellings of one title are the same: capitals, accents, full stops, apostrophes and a "The" in front do not count.
    public static func key(_ title: String) -> String {
        let words = words(title)
        return (words.count > 1 && words[0] == "the" ? words.dropFirst() : words[...]).joined(separator: " ")
    }
    /// The words of a name, as they are compared.
    static func words(_ name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).replacing("&", with: " and ")
            .split(separator: " ").map { $0.filter { $0.isLetter || $0.isNumber || $0 == "+" } }.filter { !$0.isEmpty }
    }
}

/// Every comic of one title. Most often that is one comic, or the numbers of one series; a title with several series has a section for each.
public struct ShelfTitle: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let sections: [ShelfSection]
    /// The numbered comics of each series, in order: what can be read one after another.
    public var runs: [[ShelfComic]] = []
    public var comics: [ShelfComic] { sections.flatMap(\.comics) }

    /// Puts the comics of all folders together by title, in alphabetical order.
    public static func sort(_ folders: [ShelfSection]) -> [ShelfTitle] {
        var groups: [String: [(name: SeriesName, comic: ShelfComic)]] = [:]
        for f in folders { for c in f.comics {
            // A file that is only a number is named by its folder.
            var name = SeriesName(c.fullName)
            if name == nil { name = f.folder.flatMap(SeriesName.init); name?.isNumbered = true }
            groups[name.map { SeriesName.key($0.title) } ?? "/" + c.id, default: []].append((name ?? SeriesName(title: c.title, series: c.title), c))
        } }
        func before(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        return groups.map { key, all in
            let title = all.count == 1 ? all[0].comic.title : common(all.map(\.name.title))
            let bySeries = Dictionary(grouping: all) { SeriesName.key($0.name.series) }
            // What is not one of several goes under the title itself.
            func isOwn(_ k: String) -> Bool { k == key || bySeries[k]!.count == 1 }
            func inOrder(_ comics: [ShelfComic]) -> [ShelfComic] { comics.sorted { $0.url.lastPathComponent == $1.url.lastPathComponent ? $0.id < $1.id : before($0.url.lastPathComponent, $1.url.lastPathComponent) } }
            func section(_ id: String, _ title: String, _ comics: [ShelfComic]) -> ShelfSection { ShelfSection(id: key + "/" + id, title: title, comics: inOrder(comics)) }
            let own = bySeries.filter { isOwn($0.key) }.flatMap(\.value)
            let rest = bySeries.filter { !isOwn($0.key) }.map { k, v in section(k, common(v.map(\.name.series)), v.map(\.comic)) }.sorted { before($0.title, $1.title) }
            return ShelfTitle(id: key, title: title, sections: (own.isEmpty ? [] : [section("", title, own.map(\.comic))]) + rest,
                              runs: bySeries.keys.sorted().map { inOrder(bySeries[$0]!.filter(\.name.isNumbered).map(\.comic)) }.filter { $0.count > 1 })
        }.sorted { $0.title == $1.title ? $0.id < $1.id : before($0.title, $1.title) }
    }
    /// The spelling used most.
    private static func common(_ names: [String]) -> String { Dictionary(grouping: names) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.key }
}
extension SeriesName { init(title: String, series: String) { self.title = title; self.series = series; isNumbered = false } }
