import SwiftUI

/// Renders the Markdown used in prompts, explanations and AI replies: headings, paragraphs,
/// lists, quotes and fenced code blocks, with inline bold/italic/code/links.
struct MarkdownView: View {
    var text: String
    var font: Font = .body

    enum Block: Hashable {
        case heading(Int, String)
        case paragraph(String)
        case code(String, String)
        case bullets([String])
        case numbered([String])
        case quote(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.parse(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(for block: Block) -> some View {
        switch block {
        case .heading(let level, let s):
            Self.inline(s).font(level <= 2 ? .headline : .subheadline.weight(.semibold)).padding(.top, 4)
        case .paragraph(let s):
            Self.inline(s).font(font).fixedSize(horizontal: false, vertical: true)
        case .code(let lang, let content):
            CodeView(code: CodeBlock(language: lang.isEmpty ? "code" : lang, content: content))
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(.secondary)
                        Self.inline(item).font(font).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .numbered(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(i + 1).").foregroundStyle(.secondary).monospacedDigit()
                        Self.inline(item).font(font).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .quote(let s):
            HStack(spacing: 8) {
                Rectangle().fill(.secondary.opacity(0.4)).frame(width: 2)
                Self.inline(s).font(font).foregroundStyle(.secondary)
            }
        }
    }

    /// Inline Markdown with inline code tinted like the web app.
    static func inline(_ s: String) -> Text {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                           failurePolicy: .returnPartiallyParsedIfPossible)
        guard var attr = try? AttributedString(markdown: s, options: opts) else { return Text(s) }
        for run in attr.runs where run.inlinePresentationIntent?.contains(.code) == true {
            attr[run.range].foregroundColor = Color(nsColor: Theme.codeInline)
            attr[run.range].font = .system(.body, design: .monospaced)
        }
        return Text(attr)
    }

    static func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var para: [String] = []
        var list: [String] = []
        var listOrdered = false
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0

        func flushPara() {
            if !para.isEmpty { blocks.append(.paragraph(para.joined(separator: "\n"))) }
            para = []
        }
        func flushList() {
            if !list.isEmpty { blocks.append(listOrdered ? .numbered(list) : .bullets(list)) }
            list = []
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushPara(); flushList()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i]); i += 1
                }
                blocks.append(.code(lang, code.joined(separator: "\n")))
                i += 1
                continue
            }
            if trimmed.isEmpty {
                flushPara(); flushList()
                i += 1
                continue
            }
            if let m = trimmed.firstMatch(of: /^(#{1,6})\s+(.*)$/) {
                flushPara(); flushList()
                blocks.append(.heading(m.1.count, String(m.2)))
            } else if let m = trimmed.firstMatch(of: /^[-*+]\s+(.*)$/) {
                flushPara()
                if listOrdered { flushList() }
                listOrdered = false
                list.append(String(m.1))
            } else if let m = trimmed.firstMatch(of: /^\d+[.)]\s+(.*)$/) {
                flushPara()
                if !listOrdered { flushList() }
                listOrdered = true
                list.append(String(m.1))
            } else if trimmed.hasPrefix(">") {
                flushPara(); flushList()
                blocks.append(.quote(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)))
            } else if !list.isEmpty && line.first?.isWhitespace == true {
                // Continuation of the last list item.
                list[list.count - 1] += " " + trimmed
            } else {
                flushList()
                para.append(line)
            }
            i += 1
        }
        flushPara(); flushList()
        return blocks
    }
}
