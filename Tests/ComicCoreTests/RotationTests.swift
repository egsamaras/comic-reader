import Testing
import Foundation
import CoreGraphics
@testable import ComicCore

@Suite struct RotationTests {
    private let all: [Rotation] = [.none, .right, .over, .left]
    private func near(_ a: CGRect, _ b: CGRect) -> Bool { [a.minX - b.minX, a.minY - b.minY, a.maxX - b.maxX, a.maxY - b.maxY].allSatisfy { abs($0) < 1e-9 } }

    @Test func turnsAddUp() {
        #expect(all.map { $0.turned(1) } == [.right, .over, .left, .none] && all.map { $0.turned(-1) } == [.left, .none, .right, .over])
        let r = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.15)
        #expect(near(Rotation.right.apply(r), CGRect(x: 0.65, y: 0.1, width: 0.15, height: 0.3)))   // near the top left goes to the top right
        for t in all {
            #expect(near(t.undone.apply(t.apply(r)), r) && near(t.turned(1).apply(r), Rotation.right.apply(t.apply(r))))
            // The drawing transform and the arithmetic agree.
            let c = CGPoint(x: r.midX - 0.5, y: r.midY - 0.5).applying(t.transform), q = t.apply(r)
            #expect(abs(c.x + 0.5 - q.midX) < 1e-9 && abs(c.y + 0.5 - q.midY) < 1e-9)
        }
    }

    @Test func pairsTurnAsOne() {
        let tall = CGSize(width: 800, height: 1200), sizes = [CGSize?](repeating: tall, count: 7)
        for t in all {
            let p = PagePairs(sizes: sizes, rotation: t)
            #expect(p.sheets.map(\.pages) == [[0], [1, 2], [3, 4], [5, 6]] && p.sheets.allSatisfy { $0.rotation == t }, "turning never changes which pages face each other")
        }
        let s = PagePairs(sizes: sizes, rotation: .right).sheet(with: 4)
        #expect(s.pages == [3, 4] && s.canvas == CGSize(width: 1200, height: 1600))
        #expect(near(s.part(3), CGRect(x: 0, y: 0, width: 1, height: 0.5)) && near(s.part(4), CGRect(x: 0, y: 0.5, width: 1, height: 0.5)))   // the left page is on top
        #expect(near(s.place(CGRect(x: 0, y: 0, width: 0.5, height: 0.1), on: 4), CGRect(x: 0.9, y: 0.5, width: 0.1, height: 0.25)))
        #expect(PagePairs(sizes: sizes, rotation: .over).sheet(with: 3).part(3).minX == 0.5)
    }

    @Test func comicsInTemporaryFoldersAreNotRemembered() throws {
        let d = try #require(UserDefaults(suiteName: "recent-test-\(UUID().uuidString)"))
        var l = RecentList()
        for p in ["/private/tmp/x/copy.cbr", "/Users/me/Downloads/real.cbr", "/tmp/y.cbz"] { l.add(URL(fileURLWithPath: p)) }
        l.save(d, "k"); #expect(RecentList.load(d, "k").items.map(\.path) == ["/Users/me/Downloads/real.cbr"])
    }

    @Test func recordsKeepTurnsAndOldOnesStillOpen() throws {
        var r = ComicRecord(lastKnownName: "a", page: 0, pageName: "p", pageCount: 1, fitMode: .page, zoom: 1, lastRead: .init(timeIntervalSince1970: 0), rotation: .left)
        #expect(try JSONDecoder().decode(ComicRecord.self, from: JSONEncoder().encode(r)) == r)
        r.rotation = nil
        let old = try JSONEncoder().encode(r); #expect(!String(decoding: old, as: UTF8.self).contains("rotation"))
        #expect(try JSONDecoder().decode(ComicRecord.self, from: old) == r)
    }
}
