import Foundation
import ComicCore
import ComicFixtures

// Developer tool: make test comics, and check real ones without the interface. Never writes to a comic.
final class Tally: @unchecked Sendable {
    let lock = NSLock(); var pages = 0, bytes = 0, failures: [String] = []
}

func verify(_ paths: [String]) -> Bool {
    let start = Date(), tally = Tally()
    var jobs: [(Comic, Int)] = []
    for path in paths {
        do {
            let c = try Comic(url: URL(fileURLWithPath: path))
            jobs += c.pages.indices.map { (c, $0) }
        } catch { tally.failures.append("\((path as NSString).lastPathComponent): \(error.localizedDescription)") }
    }
    let all = jobs
    DispatchQueue.concurrentPerform(iterations: all.count) { i in
        let (c, n) = all[i]
        autoreleasepool {
            do { try c.verify(page: n); tally.lock.withLock { tally.pages += 1; tally.bytes += c.pages[n].byteCount } }
            catch { tally.lock.withLock { tally.failures.append("\(c.title) page \(n + 1) (\(c.pages[n].name)): \(error.localizedDescription)") } }
        }
    }
    print("\(paths.count) comics, \(tally.pages) pages, \(tally.bytes / 1_000_000) MB verified in \(String(format: "%.1f", -start.timeIntervalSinceNow)) s, \(tally.failures.count) failures")
    tally.failures.forEach { print("  FAILED", $0) }
    return tally.failures.isEmpty
}

/// Reads a comic front to back as the app would, reporting how long each page keeps the reader waiting.
func read(_ path: String, pause: Double, width: Double, mode: FitMode) throws {
    let opened = Date()
    let comic = try Comic(url: URL(fileURLWithPath: path))
    print("\(comic.title): \(comic.pages.count) pages, \(comic.access), opened in \(Int(-opened.timeIntervalSinceNow * 1000)) ms")
    let loader = PageLoader(comic: comic) { _ in }
    let display = PageLoader.Display(viewSize: CGSize(width: width, height: width * 0.6), backing: 2, mode: mode, zoom: 1)
    var waits: [Double] = [], worst = 0
    for n in comic.pages.indices {
        let t = Date()
        loader.focus(on: n, forward: true, display: display)
        while loader.page(n) == nil, !loader.hasFailed(n) { usleep(500) }
        waits.append(-t.timeIntervalSinceNow * 1000)
        if waits[n] > waits[worst] || n == 1 { worst = n }
        usleep(UInt32(pause * 1_000_000))
    }
    let after = waits.dropFirst().sorted(), u = loader.usage
    var r = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
    print(String(format: "  first page %.0f ms; then median %.1f ms, 95%% %.1f ms, worst %.0f ms (page %d)", waits[0], after[after.count / 2], after[after.count * 95 / 100], after.last!, worst + 1))
    print("  decoded pages peak \(u.peakDecodedBytes >> 20) MB, packed \(u.packedBytes >> 20) MB, whole process peak \(r.ri_lifetime_max_phys_footprint >> 20) MB")
}

/// Lists the pages wider than tall, and with `check` compares every quickly read size with the one from the whole file.
func sizes(_ paths: [String], check: Bool) throws {
    for path in paths {
        let c = try Comic(url: URL(fileURLWithPath: path)), t = Date(), s = c.pageSizes(), ms = Int(-t.timeIntervalSinceNow * 1000)
        let wide = s.indices.filter { s[$0].map { $0.width > $0.height } ?? false }
        let odd = s.indices.filter { s[$0] == nil }
        var line = "\(ms) ms\t\(c.pages.count) pages\t\(c.access)\twide \(wide)\t" + (odd.isEmpty ? "" : "unreadable \(odd)\t")
        if check {
            let tally = Tally()
            DispatchQueue.concurrentPerform(iterations: c.pages.count) { i in autoreleasepool {
                if (try? c.source(ofPage: i))?.size != s[i] { tally.lock.withLock { tally.failures.append("\(i)") } }
            } }
            line += "different \(tally.failures.count)\t"
        }
        print(line + c.title.prefix(40))
    }
}

func fixtures(into path: String) throws {
    let dir = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    func write(_ name: String, _ d: Data) throws { try d.write(to: dir.appendingPathComponent(name)); print("  ", name, d.count / 1024, "KB") }
    let awkward = Fixtures.awkward()
    try write("Test 01 awkward.cbz", Fixtures.zip(awkward))
    try write("Test 02 awkward rar4.cbr", Fixtures.rar4(awkward))
    try write("Test 03 awkward rar5.cbr", Fixtures.rar5(awkward))
    try Fixtures.sevenZip(awkward.filter { !$0.name.hasPrefix(".") }, to: dir.appendingPathComponent("Test 04 awkward.cb7"))
    try write("Test 05 really a zip.cbr", Fixtures.zip(awkward))
    try write("Test 10 500 pages.cbz", Fixtures.zip(Fixtures.parallelPages(500) { .init("p\($0).jpg", Fixtures.page($0, width: 1000, height: 1500)) }, deflate: false))
    try write("Test 11 large 300 MB.cbz", Fixtures.zip(Fixtures.parallelPages(18) { .init("p\($0).jpg", Fixtures.page($0, width: $0 % 9 == 0 ? 7950 : 3975, height: 6113, noisy: true)) }, deflate: false))
    try write("Test 12 large scans.pdf", Fixtures.pdf(Fixtures.parallelPages(60) { .init("", Fixtures.page($0, width: 2000, height: 3075, noisy: true)) }.map(\.data), points: Array(repeating: CGSize(width: 480, height: 738), count: 60)))
    try Data("not a comic".utf8).write(to: dir.appendingPathComponent("Test 06 decoy.pdf"))
    try Fixtures.folder(awkward, at: dir.appendingPathComponent("Test folder"))
}

let args = Array(CommandLine.arguments.dropFirst())
do {
    switch args.first {
    case "fixtures" where args.count == 2: try fixtures(into: args[1])
    case "sizes" where args.count > 1: try sizes(args.dropFirst().filter { $0 != "check" }, check: args.contains("check"))
    case "verify" where args.count > 1: exit(verify(Array(args.dropFirst())) ? 0 : 1)
    case "read" where args.count > 1: try read(args[1], pause: args.count > 2 ? Double(args[2])! : 0.5, width: 1440, mode: args.count > 3 ? FitMode(rawValue: args[3])! : .page)
    case "panels" where args.count > 1: try panels(args[1], method: args.count > 2 ? args[2] : "gutter", output: args.count > 3 ? args[3] : nil, models: "Models")
    case "panel-set" where args.count == 4: try makeSet(args[1], seed: Int(args[2])!, each: Int(args[3])!)
    case "panel-pages" where args.count == 3: try pullPages(args[1], into: args[2])
    case "panel-raw" where args.count > 1: try rawBoxes(Array(args.dropFirst()), models: "Models")
    case "panel-count" where args.count == 3: try countPanels(args[1], into: args[2], models: "Models")
    case "panel-pick" where args.count > 3: try pickPages(Int(args[1])!, seed: Int(args[2])!, to: args[3], excluding: Array(args.dropFirst(4)))
    case "panel-scan" where args.count > 4: try scan(args[1], every: Int(args[2])!, from: Int(args[3])!, comics: Array(args.dropFirst(4)), models: "Models")
    case "panel-keep" where args.count > 4: try keepPages(args[1], every: Int(args[2])!, from: Int(args[3])!, comics: Array(args.dropFirst(4)), models: "Models")
    case "panel-again" where args.count > 3: try lookAgain(args[1], into: args[2], comparedWith: args.count > 4 ? args[4] : nil, results: args[3])
    case "panel-gaps" where args.count > 2: try tryGaps(Array(args.dropFirst(2)), into: args[1])
    case "panel-comic" where args.count == 2: try comicPanels(args[1], models: "Models")
    case "panel-close" where args.count > 2: try closeUps(Array(args.dropFirst(2)), into: args[1], models: "Models")
    case "panel-bench" where args.count > 1: try bench(args[1], models: "Models", debug: args.count > 2 ? args[2] : nil, only: Set(args.dropFirst(3)))
    default: print("usage: comictool panels <image> [gutter|rfdetr] [debug.png] | panel-set <folder> <seed> <pages per layout> | panel-pages <list.json> <folder> | panel-bench <folder> [debug folder] [page...] | panel-comic <comic> | panel-scan <folder> <every> <from> <comic>... | panel-keep <folder> <every> <from> <comic>... | panel-again <kept folder> <out folder> <results.json> [earlier results.json] | panel-gaps <out folder> <scan folder>... | panel-close <out folder> <scan folder>... | fixtures <folder> | verify <comic>... | sizes [check] <comic>... | read <comic> [seconds per page] [page|height|width|actual]")
    }
} catch { print("error:", error.localizedDescription); exit(1) }
