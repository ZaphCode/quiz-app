import Foundation

struct DiffLine: Hashable {
    enum Kind { case same, add, del }
    var kind: Kind
    var text: String
}

enum Diff {
    private static func trimEnd(_ s: String) -> Substring {
        var s = Substring(s)
        while let last = s.last, last.isWhitespace { s.removeLast() }
        return s
    }

    /// Minimal line-level LCS diff (snippets are short, O(n·m) is fine).
    static func lines(_ before: String, _ after: String) -> [DiffLine] {
        let a = before.components(separatedBy: "\n")
        let b = after.components(separatedBy: "\n")
        let ta = a.map { trimEnd($0) }, tb = b.map { trimEnd($0) }
        let n = a.count, m = b.count
        var lcs = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    lcs[i][j] = ta[i] == tb[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
                }
            }
        }
        var out: [DiffLine] = []
        var i = 0, j = 0
        while i < n && j < m {
            if ta[i] == tb[j] {
                out.append(.init(kind: .same, text: a[i])); i += 1; j += 1
            } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                out.append(.init(kind: .del, text: a[i])); i += 1
            } else {
                out.append(.init(kind: .add, text: b[j])); j += 1
            }
        }
        while i < n { out.append(.init(kind: .del, text: a[i])); i += 1 }
        while j < m { out.append(.init(kind: .add, text: b[j])); j += 1 }
        return out
    }
}
