import AppKit
import SwiftUI

/// Lightweight regex highlighter: comments, strings, numbers, keywords, types and calls.
/// Good enough for short interview snippets in any C-like / scripting language.
enum Highlighter {
    private static let keywords: Set<String> = [
        // shared / C-like
        "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "goto",
        "try", "catch", "finally", "throw", "throws", "new", "delete", "this", "self", "super", "null", "nil",
        "true", "false", "void", "static", "const", "let", "var", "class", "struct", "enum", "interface",
        "extends", "implements", "public", "private", "protected", "internal", "import", "export", "from",
        "package", "func", "function", "async", "await", "yield", "typeof", "instanceof", "in", "of", "as",
        "is", "type", "namespace", "abstract", "readonly", "declare", "keyof", "infer", "satisfies", "undefined",
        // go
        "go", "chan", "select", "defer", "range", "map", "fallthrough", "make", "len", "cap", "append",
        // swift / kotlin / rust
        "guard", "protocol", "extension", "where", "inout", "some", "any", "actor", "mutating", "override",
        "final", "open", "init", "deinit", "fun", "val", "when", "object", "fn", "impl", "trait", "mut",
        "pub", "use", "mod", "match", "loop", "move", "ref",
        // python / ruby
        "def", "elif", "lambda", "pass", "with", "not", "and", "or", "None", "True", "False", "raise",
        "except", "global", "nonlocal", "end", "module", "require",
        // sql
        "SELECT", "FROM", "WHERE", "JOIN", "LEFT", "RIGHT", "INNER", "OUTER", "ON", "GROUP", "BY", "ORDER",
        "HAVING", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE", "INDEX", "AND",
        "OR", "NOT", "NULL", "AS", "DISTINCT", "LIMIT", "OFFSET", "UNION", "ALL", "EXISTS", "IN", "IS",
        "COUNT", "SUM", "AVG", "MIN", "MAX", "WITH", "CASE", "WHEN", "THEN", "ELSE", "END", "PRIMARY", "KEY",
    ]

    private static func regex(for lang: String) -> NSRegularExpression {
        let l = lang.lowercased()
        let hashComments = ["py", "python", "sh", "bash", "shell", "zsh", "yaml", "yml", "ruby", "rb"].contains(l)
        let sqlComments = l == "sql"
        var comment = #"//[^\n]*|/\*[\s\S]*?\*/"#
        if hashComments { comment = #"#[^\n]*"# }
        if sqlComments { comment = #"--[^\n]*|/\*[\s\S]*?\*/"# }
        let pattern = "(?<comment>\(comment))"
            + #"|(?<string>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`)"#
            + #"|(?<number>\b\d[\d_]*(?:\.\d+)?\b)"#
            + #"|(?<ident>[A-Za-z_$][\w$]*)(?<call>\s*\()?"#
        return try! NSRegularExpression(pattern: pattern)
    }

    private static var cache: [String: NSRegularExpression] = [:]

    /// Colored ranges for `code` (in NSString units).
    static func spans(_ code: String, language: String) -> [(NSRange, NSColor)] {
        let key = language.lowercased()
        let re = cache[key] ?? regex(for: key)
        cache[key] = re
        let ns = code as NSString
        var out: [(NSRange, NSColor)] = []
        for m in re.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
            if m.range(withName: "comment").location != NSNotFound {
                out.append((m.range, Theme.Syntax.comment))
            } else if m.range(withName: "string").location != NSNotFound {
                out.append((m.range, Theme.Syntax.string))
            } else if m.range(withName: "number").location != NSNotFound {
                out.append((m.range, Theme.Syntax.number))
            } else {
                let r = m.range(withName: "ident")
                guard r.location != NSNotFound else { continue }
                let word = ns.substring(with: r)
                if keywords.contains(word) || (key == "sql" && keywords.contains(word.uppercased())) {
                    out.append((r, Theme.Syntax.keyword))
                } else if m.range(withName: "call").location != NSNotFound {
                    out.append((r, Theme.Syntax.function))
                } else if word.first?.isUppercase == true {
                    out.append((r, Theme.Syntax.type))
                }
            }
        }
        return out
    }

    static func attributed(_ code: String, language: String) -> AttributedString {
        let s = NSMutableAttributedString(string: code, attributes: [.font: Theme.monoFont, .foregroundColor: Theme.Syntax.plain])
        for (r, c) in spans(code, language: language) { s.addAttribute(.foregroundColor, value: c, range: r) }
        return AttributedString(s)
    }
}

/// Read-only highlighted snippet with a language header.
struct CodeView: View {
    var code: CodeBlock

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(code.language)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            Divider()
            ScrollView(.horizontal) {
                Text(Highlighter.attributed(code.content, language: code.language))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(12)
            }
        }
        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
    }
}

/// Editable code (code-fix). An NSTextView with every "smart" substitution off, so quotes and
/// dashes stay as typed, re-highlighted on each change.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var language: String
    var editable = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.font = Theme.monoFont
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.textContainerInset = NSSize(width: 8, height: 10)
        tv.backgroundColor = .clear
        tv.drawsBackground = false
        scroll.drawsBackground = false
        // No wrapping: code keeps its lines; scroll horizontally instead.
        tv.isHorizontallyResizable = true
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scroll.hasHorizontalScroller = true
        tv.string = text
        tv.isEditable = editable
        context.coordinator.highlight(tv)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        let tv = scroll.documentView as! NSTextView
        tv.isEditable = editable
        if tv.string != text {
            tv.string = text
            context.coordinator.highlight(tv)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        init(_ p: CodeEditor) { parent = p }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text = tv.string
            highlight(tv)
        }

        func highlight(_ tv: NSTextView) {
            guard let storage = tv.textStorage else { return }
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes([.font: Theme.monoFont, .foregroundColor: Theme.Syntax.plain], range: full)
            for (r, c) in Highlighter.spans(tv.string, language: parent.language) {
                storage.addAttribute(.foregroundColor, value: c, range: r)
            }
            storage.endEditing()
        }
    }
}

/// Line diff between the user's code and the expected solution.
struct DiffView: View {
    var before: String
    var after: String
    var beforeLabel: String
    var afterLabel: String
    var language: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("− \(beforeLabel)").foregroundStyle(Theme.err)
                Text("+ \(afterLabel)").foregroundStyle(Theme.ok)
            }
            .font(.system(size: 11, design: .monospaced))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(Diff.lines(before, after).enumerated()), id: \.offset) { _, l in
                        HStack(spacing: 8) {
                            Text(l.kind == .add ? "+" : l.kind == .del ? "−" : " ")
                                .foregroundStyle(l.kind == .add ? Theme.ok : l.kind == .del ? Theme.err : .secondary)
                            Text(Highlighter.attributed(l.text.isEmpty ? " " : l.text, language: language))
                        }
                        .font(Font(Theme.monoFont))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(l.kind == .add ? Theme.ok.opacity(0.12) : l.kind == .del ? Theme.err.opacity(0.12) : .clear)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.vertical, 8)
                .textSelection(.enabled)
            }
        }
        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
    }
}
