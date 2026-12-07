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
    /// `open`: the AI is grading this answer / the last grading error.
    var grading = false
    var gradeError: String?
    var onSelect: ((String) -> Void)?
    var onCode: ((String) -> Void)?
    var onText: ((String) -> Void)?
    /// `open`: retry the AI grading (nil = not offered).
    var onRegrade: (() -> Void)?

    @State private var draft = ""
    @State private var text = ""
    @State private var loaded = false

    private var q: Question { b.q }
    private var locked: Bool { (answer?.locked ?? false) || result != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            meta
            MarkdownView(text: q.prompt, font: .system(size: 15))
            if let code = q.code, !q.isCodeFix { CodeView(code: code) }
            if q.isCodeFix { codeFix } else if q.isOpen { openAnswer } else { options }
            if let result { verdict(result) }
        }
        .onAppear {
            if !loaded {
                draft = answer?.code ?? q.starterCode
                text = answer?.text ?? ""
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
            Text(typeLabel
                + (q.difficulty.map { " · \($0)" } ?? ""))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var typeLabel: String {
        switch q.type {
        case .single: "single choice"
        case .multiple: "select all that apply"
        case .codeFix: "fix the code"
        case .open: "written answer" + (q.maxWords.map { " · max \($0) words" } ?? "")
        }
    }

    // MARK: Open

    @ViewBuilder private var openAnswer: some View {
        if result != nil || locked {
            VStack(alignment: .leading, spacing: 6) {
                Text("YOUR ANSWER").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(text.isEmpty ? "(no answer)" : text)
                    .font(.system(size: 14.5))
                    .foregroundStyle(text.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
                wordCount
            }
        } else {
            VStack(alignment: .trailing, spacing: 6) {
                TextEditor(text: Binding(get: { text }, set: { text = $0; onText?($0) }))
                    .font(.system(size: 14.5))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 150, idealHeight: 180)
                    .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Write your answer in English…")
                                .font(.system(size: 14.5))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border))
                wordCount
            }
        }
    }

    private var wordCount: some View {
        let n = Words.count(text)
        let over = q.maxWords.map { n > $0 } ?? false
        return Text(q.maxWords.map { "\(n)/\($0) words" } ?? "\(n) words")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(over ? Theme.err : .secondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private func openReview(_ r: QuestionResult) -> some View {
        if let rev = r.review {
            if !rev.feedback.isEmpty { MarkdownView(text: rev.feedback) }
            if let e = rev.english {
                VStack(alignment: .leading, spacing: 4) {
                    Label("English", systemImage: "character.bubble").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    MarkdownView(text: e)
                }
            }
            if let improved = rev.improved { quoteBlock("Improved version", improved) }
        } else if r.isPending {
            if grading {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Grading with AI…").foregroundStyle(.secondary) }
            } else {
                HStack(spacing: 8) {
                    Text(gradeError.map { "AI grading failed: \($0)" } ?? "Not graded yet.")
                        .font(.callout)
                        .foregroundStyle(gradeError == nil ? Color.secondary : Theme.err)
                        .textSelection(.enabled)
                    if let onRegrade { Button("Grade with AI", action: onRegrade).controlSize(.small) }
                }
            }
        }
        if let sample = q.sampleAnswer { quoteBlock("Sample answer", sample) }
        if let points = q.keyPoints, !points.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("Key points").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(points, id: \.self) { p in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").foregroundStyle(.secondary)
                        MarkdownView.inline(p).font(.callout)
                    }
                }
            }
        }
    }

    private func quoteBlock(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(body)
                .font(.system(size: 14))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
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
        let partial = !r.correct && !r.overridden && r.review?.verdict == .partial
        let color = r.isPending ? Theme.warn : r.correct ? Theme.ok : partial ? Theme.warn : Theme.err
        let icon = r.isPending ? "hourglass" : r.correct ? "checkmark" : partial ? "circle.lefthalf.filled" : r.answered ? "xmark" : "minus"
        let label = r.isPending ? "pending AI grading" : r.correct ? "correct" : partial ? "partial" : r.answered ? "incorrect" : "unanswered"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(label)
                if let score = r.review?.score, !r.overridden { Text("· \(score)/100").foregroundStyle(.secondary) }
                if r.overridden { Text("· graded manually").foregroundStyle(.secondary) }
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(color)
            if q.isOpen { openReview(r) }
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
