import Foundation

/// Parsed output of Antigravity's `/usage` command.
struct UsageLimit: Hashable {
    var label: String // "Weekly", "Five Hour"
    var remaining: Double // percent
    var resets: String?
}

struct UsageGroup: Hashable {
    var name: String
    var models: [String]
    var limits: [UsageLimit]
}

struct Usage {
    var groups: [UsageGroup]
    var raw: String
    var fetchedAt: Date

    private static func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The group that contains the model id (e.g. "gemini-4-hydrogen" → "Gemini 4 Hydrogen").
    func group(for model: String?) -> UsageGroup? {
        guard let model else { return groups.first }
        let m = Self.norm(model)
        // Newer agents list no models, only group names ("Claude and GPT models").
        let family = Self.norm(String(model.prefix { $0 != "-" }))
        return groups.first { g in g.models.contains { m.hasPrefix(Self.norm($0)) || Self.norm($0).hasPrefix(m) } }
            ?? groups.first { Self.norm($0.name).contains(family) }
            ?? groups.first
    }
}

extension UsageGroup {
    var lowestRemaining: Double? { limits.map(\.remaining).min() }
}

enum UsageParser {
    private static let groupRe = try! NSRegularExpression(pattern: #"^-\s+\*\*(.+?)\*\*\s*$"#)
    private static let modelsRe = try! NSRegularExpression(pattern: #"Models within this group:\s*(.+?)\)?\*?\s*$"#)
    private static let limitRe = try! NSRegularExpression(
        pattern: #"^\s*-\s+(?:\*\*)?(.+?) Limit Remaining:(?:\*\*)?\s*(\d+(?:\.\d+)?)%(?:\s*remaining)?(?:\s*\(resets (.+?)\))?"#)

    private static func groups(_ re: NSRegularExpression, _ s: String) -> [String?]? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }

    static func parse(_ md: String) -> [UsageGroup] {
        var out: [UsageGroup] = []
        for line in md.components(separatedBy: "\n") {
            if let g = groups(groupRe, line), let name = g[0] {
                out.append(UsageGroup(name: name.trimmingCharacters(in: .whitespaces), models: [], limits: []))
                continue
            }
            guard !out.isEmpty else { continue }
            if let g = groups(modelsRe, line), let list = g[0] {
                let cleaned = list.trimmingCharacters(in: CharacterSet(charactersIn: ")*"))
                out[out.count - 1].models = cleaned.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                continue
            }
            if let g = groups(limitRe, line), let label = g[0], let pct = g[1].flatMap(Double.init) {
                out[out.count - 1].limits.append(UsageLimit(label: label.trimmingCharacters(in: .whitespaces), remaining: pct, resets: g[2]))
            }
        }
        return out.filter { !$0.limits.isEmpty }
    }
}
