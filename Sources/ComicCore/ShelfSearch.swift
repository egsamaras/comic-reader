import Foundation

/// Finds comics on the shelf by what is typed: every word must be in the name, in any order. "ferry 12" finds "Night Ferry 012".
public struct ShelfSearch: Sendable {
    private let titles: [(title: ShelfTitle, words: [Word], comics: [(comic: ShelfComic, words: [Word])])]

    /// Goes through every name, so make this off the main thread.
    public init(_ all: [ShelfTitle] = []) {
        titles = all.map { t in (t, Self.words(t.title), t.comics.map { ($0, Self.words($0.title)) }) }
    }

    /// Titles that fit, and comics that fit by themselves while their title does not.
    public func find(_ typed: String) -> (titles: [ShelfTitle], comics: [ShelfComic]) {
        let wanted = Self.words(typed)
        guard !wanted.isEmpty else { return ([], []) }
        func fits(_ words: [Word]) -> Bool { wanted.allSatisfy { w in words.contains(where: w.fits) } }
        var out: (titles: [ShelfTitle], comics: [ShelfComic]) = ([], [])
        for t in titles {
            if fits(t.words) { out.titles.append(t.title) } else if t.comics.count > 1 { out.comics += t.comics.filter { fits($0.words) }.map(\.comic) }
        }
        return out
    }

    /// "v04" is the letters "v" and the number 4; "ferry" has no number, and "012" no letters.
    private struct Word: Sendable {
        let text: String, letters: String, number: Int?
        init(_ s: String) {
            text = s
            let digits = s.reversed().prefix { $0.isASCII && $0.isNumber }.count
            number = digits > 0 ? Int(s.suffix(digits)) : nil
            letters = number == nil ? s : String(s.dropLast(digits))
        }
        /// Whether this, as typed so far, stands for a word of a name.
        func fits(_ word: Word) -> Bool {
            if let number {
                // A number is meant as a whole: 1 is not 10. The beginning of a year will do.
                if word.number == number, letters.isEmpty || letters == word.letters { return true }
                return letters.isEmpty && text.count == 3 && word.text.count == 4 && word.text.hasPrefix(text)
            }
            return word.text.hasPrefix(text) || text.count > 2 && word.text.contains(text)
        }
    }
    private static func words(_ s: String) -> [Word] { SeriesName.words(s).map(Word.init) }
}

/// What to read after a comic that is finished.
public enum UpNext {
    /// For each series in which the comic read last is finished: the one after it, and when that was. The latest first.
    public static func find(in titles: [ShelfTitle], record: (ShelfComic) -> ComicRecord?) -> [(comic: ShelfComic, since: Date)] {
        titles.flatMap(\.runs).compactMap { run -> (comic: ShelfComic, since: Date)? in
            let read = run.indices.compactMap { i in record(run[i]).flatMap { $0.isStarted ? (place: i, record: $0) : nil } }
            guard let last = read.max(by: { $0.record.lastRead < $1.record.lastRead }), last.record.isFinished else { return nil }
            let name = run[last.place].title
            // The same number can be there twice, in two files.
            return run[(last.place + 1)...].first { record($0)?.isFinished != true && $0.title != name }.map { ($0, last.record.lastRead) }
        }.sorted { $0.since > $1.since }
    }
}
