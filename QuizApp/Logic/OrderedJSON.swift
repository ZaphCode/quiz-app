import Foundation

/// A JSON tree that keeps key order, serialized like JS `JSON.stringify(value, null, indent)`.
indirect enum JSONValue {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([(String, JSONValue)])

    static func int(_ i: Int) -> JSONValue { .number(Double(i)) }
    static func strings(_ s: [String]) -> JSONValue { .array(s.map(JSONValue.string)) }

    func serialized(indent: Int = 2) -> String {
        var out = ""
        write(into: &out, level: 0, indent: indent)
        return out
    }

    private func write(into out: inout String, level: Int, indent: Int) {
        let pad = String(repeating: " ", count: indent * (level + 1))
        let closePad = String(repeating: " ", count: indent * level)
        switch self {
        case .string(let s): out += Self.quote(s)
        case .number(let n):
            out += n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case .bool(let b): out += b ? "true" : "false"
        case .null: out += "null"
        case .array(let items):
            if items.isEmpty { out += "[]"; return }
            out += "[\n"
            for (i, v) in items.enumerated() {
                out += pad
                v.write(into: &out, level: level + 1, indent: indent)
                out += i < items.count - 1 ? ",\n" : "\n"
            }
            out += closePad + "]"
        case .object(let pairs):
            if pairs.isEmpty { out += "{}"; return }
            out += "{\n"
            for (i, (k, v)) in pairs.enumerated() {
                out += pad + Self.quote(k) + ": "
                v.write(into: &out, level: level + 1, indent: indent)
                out += i < pairs.count - 1 ? ",\n" : "\n"
            }
            out += closePad + "}"
        }
    }

    private static func quote(_ s: String) -> String {
        var r = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": r += "\\\""
            case "\\": r += "\\\\"
            case "\n": r += "\\n"
            case "\r": r += "\\r"
            case "\t": r += "\\t"
            case "\u{08}": r += "\\b"
            case "\u{0C}": r += "\\f"
            default:
                if u.value < 0x20 { r += String(format: "\\u%04x", u.value) } else { r.unicodeScalars.append(u) }
            }
        }
        return r + "\""
    }
}

extension QuizFile {
    /// The pack as written to disk, with keys in the order SCHEMA.md documents.
    func orderedJSON(schema: String? = "quiz.schema.json") -> JSONValue {
        var root: [(String, JSONValue)] = []
        if let schema { root.append(("$schema", .string(schema))) }
        root.append(("title", .string(title)))
        if let description { root.append(("description", .string(description))) }
        if let source { root.append(("source", .string(source))) }
        root.append(("questions", .array(questions.map(\.orderedJSON))))
        return .object(root)
    }
}

extension Question {
    var orderedJSON: JSONValue {
        var o: [(String, JSONValue)] = [("id", .string(id)), ("type", .string(type.rawValue)), ("category", .string(category))]
        if let tags { o.append(("tags", .strings(tags))) }
        if let difficulty { o.append(("difficulty", .string(difficulty))) }
        o.append(("prompt", .string(prompt)))
        if let code { o.append(("code", .object([("language", .string(code.language)), ("content", .string(code.content))]))) }
        if let options {
            o.append(("options", .array(options.map { .object([("id", .string($0.id)), ("text", .string($0.text))]) })))
        }
        if let answer { o.append(("answer", .strings(answer))) }
        if let solution { o.append(("solution", .string(solution))) }
        if let checks {
            o.append(("checks", .array(checks.map { c in
                var p: [(String, JSONValue)] = [("type", .string(c.type.rawValue))]
                if let v = c.value { p.append(("value", .string(v))) }
                if let v = c.pattern { p.append(("pattern", .string(v))) }
                if let v = c.flags { p.append(("flags", .string(v))) }
                if let v = c.message { p.append(("message", .string(v))) }
                return .object(p)
            })))
        }
        if let maxWords { o.append(("maxWords", .int(maxWords))) }
        if let sampleAnswer { o.append(("sampleAnswer", .string(sampleAnswer))) }
        if let keyPoints { o.append(("keyPoints", .strings(keyPoints))) }
        if let timeLimitSec { o.append(("timeLimitSec", .number(timeLimitSec))) }
        if let explanation { o.append(("explanation", .string(explanation))) }
        return .object(o)
    }
}
