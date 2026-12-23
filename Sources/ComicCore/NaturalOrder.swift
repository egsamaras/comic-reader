import Foundation

/// Orders names the way a person would: "page 2" before "page 10", ignoring case,
/// and folder by folder so nested chapters stay together.
public enum NaturalOrder {
    public static func precedes(_ a: String, _ b: String) -> Bool { compare(a, b) == .orderedAscending }

    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let pa = a.split(separator: "/"), pb = b.split(separator: "/")
        for (x, y) in zip(pa, pb) {
            let r = compareComponent(Array(x.lowercased().unicodeScalars), Array(y.lowercased().unicodeScalars))
            if r != .orderedSame { return r }
        }
        if pa.count != pb.count { return pa.count < pb.count ? .orderedAscending : .orderedDescending }
        // Equal apart from case or leading zeros: fall back to a stable order.
        return a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending)
    }

    private static func isDigit(_ s: Unicode.Scalar) -> Bool { s.value >= 48 && s.value <= 57 }

    private static func compareComponent(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> ComparisonResult {
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if isDigit(a[i]), isDigit(b[j]) {
                var ei = i, ej = j
                while ei < a.count, isDigit(a[ei]) { ei += 1 }
                while ej < b.count, isDigit(b[ej]) { ej += 1 }
                // Compare as numbers of any length: drop leading zeros, then longer wins.
                let da = a[i..<ei].drop { $0 == "0" }, db = b[j..<ej].drop { $0 == "0" }
                if da.count != db.count { return da.count < db.count ? .orderedAscending : .orderedDescending }
                for (x, y) in zip(da, db) where x != y { return x < y ? .orderedAscending : .orderedDescending }
                i = ei; j = ej
            } else {
                if a[i] != b[j] { return a[i] < b[j] ? .orderedAscending : .orderedDescending }
                i += 1; j += 1
            }
        }
        if i == a.count, j == b.count { return .orderedSame }
        return i == a.count ? .orderedAscending : .orderedDescending
    }
}
