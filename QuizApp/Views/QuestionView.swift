import SwiftUI

private let letters = Array("ABCDEFGHIJ")

/// One question: prompt, context code, options or the code editor. With `result` it is shown
/// revealed (correctness, diff and explanation).
struct QuestionView: View {
    var b: BankQuestion
    var index: Int
    var total: Int
    var order: [String]?
    var answer: AnswerState?
    var result: QuestionResult?
    var onSelect: ((String) -> Void)?
    var onCode: ((String) -> Void)?

    @State private var draft = ""
    @State private var loaded = false

    private var q: Question { b.q }
    private var locked: Bool { (answer?.locked ?? false) || result != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            meta
            MarkdownView(text: q.prompt, font: .system(size: 15))
            if let code = q.code, !q.isCodeFix { CodeView(code: code) }
            if q.isCodeFix { codeFix } else { options }
            if let result { verdict(result) }
        }
        .onAppear {
            if !loaded {
                draft = answer?.code ?? q.starterCode
                loaded = true
            }
        }
    }

    private var meta: some View {
        FlowLayout(spacing: 8) {
            Text("\(String(format: "%02d", index + 1))\(Text(String(format: "/%02d", total)).foregroundStyle(.secondary))")
                .font(.system(size: 12, design: .monospaced))
            Tag(text: q.category)
            ForEach(q.tags ?? [], id: \.self) { Tag(text: $0, ghost: true) }
            Text((q.type == .single ? "single choice" : q.type == .multiple ? "select all that apply" : "fix the code")
                + (q.difficulty.map { " · \($0)" } ?? ""))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var options: some View {
        VStack(spacing: 8) {
            ForEach(Array((order ?? q.optionList.map(\.id)).enumerated()), id: \.element) { i, id in
                if let opt = q.optionList.first(where: { $0.id == id }) {
                    OptionRow(
                        letter: i < letters.count ? String(letters[i]) : "?",
                        text: opt.text,
                        multiple: q.type == .multiple,
                        selected: answer?.selected.contains(id) ?? false,
                        isAnswer: q.answerIds.contains(id),
                        revealed: result != nil,
                        locked: locked
                    ) { onSelect?(id) }
                }
            }
        }
    }

    @ViewBuilder private var codeFix: some View {
        if let result {
            VStack(alignment: .leading, spacing: 8) {
                DiffView(before: answer?.code ?? q.starterCode, after: q.solution ?? "",
                         beforeLabel: "your code", afterLabel: "expected", language: q.code?.language ?? "")
                if result.failedChecks.isEmpty {
                    Label("all checks passed", systemImage: "checkmark").foregroundStyle(Theme.ok).font(.callout)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(result.failedChecks.enumerated()), id: \.offset) { _, c in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: "xmark").font(.caption)
                                MarkdownView.inline(c)
                            }
                            .foregroundStyle(Theme.err)
                            .font(.callout)
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .trailing, spacing: 6) {
                CodeEditor(text: Binding(get: { draft }, set: { draft = $0; onCode?($0) }),
                           language: q.code?.language ?? "", editable: !locked)
                    .frame(minHeight: 220, idealHeight: CGFloat(min(40, draft.split(separator: "\n", omittingEmptySubsequences: false).count + 2)) * 17)
                    .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
                if !locked {
                    Button("reset snippet") {
                        draft = q.starterCode
                        onCode?(q.starterCode)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
        }
    }

    private func verdict(_ r: QuestionResult) -> some View {
        let color = r.correct ? Theme.ok : Theme.err
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: r.correct ? "checkmark" : r.answered ? "xmark" : "minus")
                Text(r.correct ? "correct" : r.answered ? "incorrect" : "unanswered")
                if r.overridden { Text("· graded manually").foregroundStyle(.secondary) }
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(color)
            if let e = q.explanation { MarkdownView(text: e) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

private struct OptionRow: View {
    var letter: String
    var text: String
    var multiple: Bool
    var selected: Bool
    var isAnswer: Bool
    var revealed: Bool
    var locked: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        let correct = revealed && isAnswer
        let wrong = revealed && selected && !isAnswer
        let border: Color = correct ? Theme.ok : wrong ? Theme.err : selected ? .accentColor : Theme.border
        let fill: Color = correct ? Theme.ok.opacity(0.1) : wrong ? Theme.err.opacity(0.1)
            : selected ? Color.accentColor.opacity(0.12) : hover && !locked ? Color.secondary.opacity(0.08) : Theme.panel

        Button {
            if !locked { action() }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: multiple ? (selected ? "checkmark.square.fill" : "square") : (selected ? "largecircle.fill.circle" : "circle"))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(letter).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                MarkdownView.inline(text).font(.system(size: 14.5)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if correct { Text("Correct").font(.caption.weight(.semibold)).foregroundStyle(Theme.ok) }
                if wrong { Text("Your answer").font(.caption.weight(.semibold)).foregroundStyle(Theme.err) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(border.opacity(selected || revealed ? 0.8 : 1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
