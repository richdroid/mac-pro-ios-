import Foundation

// How alike two people's listening is, worked out on the phone from both top-artist lists (Last.fm retired its
// tasteometer; function-audit power 7). Cosine similarity over the artists either has, plays log-scaled so one obsession
// doesn't decide it; named in the tasteometer's own words.
enum TasteMatch {
    static func score(_ a: [(String, Int)], _ b: [(String, Int)]) -> Double {
        func vec(_ l: [(String, Int)]) -> [String: Double] {
            var v: [String: Double] = [:]
            for (n, p) in l where p > 0 { v[n.lowercased(), default: 0] += log(1 + Double(p)) }
            return v
        }
        let x = vec(a), y = vec(b)
        let dot = x.reduce(0.0) { $0 + $1.value * (y[$1.key] ?? 0) }
        let nx = sqrt(x.values.reduce(0) { $0 + $1 * $1 }), ny = sqrt(y.values.reduce(0) { $0 + $1 * $1 })
        guard nx > 0, ny > 0 else { return 0 }
        return dot / (nx * ny)
    }
    static func word(_ s: Double) -> String {
        switch s {
        case 0.6...: return "super"
        case 0.45..<0.6: return "very high"
        case 0.3..<0.45: return "high"
        case 0.15..<0.3: return "medium"
        case 0.05..<0.15: return "low"
        default: return "very low"
        }
    }
    // The artists both play, by the smaller share of each one's listening, most shared first.
    static func shared(_ a: [(String, Int)], _ b: [(String, Int)], limit: Int = 10) -> [String] {
        let ta = Double(max(1, a.reduce(0) { $0 + $1.1 })), tb = Double(max(1, b.reduce(0) { $0 + $1.1 }))
        var bm: [String: Int] = [:]; for (n, p) in b { bm[n.lowercased()] = p }
        return a.compactMap { n, p -> (String, Double)? in
            guard let q = bm[n.lowercased()] else { return nil }
            return (n, min(Double(p) / ta, Double(q) / tb))
        }
        .sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }
}
