import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("historyOpen") private var historyOpen = true
    @State private var confirmClear = false
    @AppStorage("quizFilter") private var filter: QuizFilter = .pending
    @AppStorage("quizCategory") private var category = ""

    var body: some View {
        let library = app.library
        let history = app.history
        let doneFiles = Set(history.attempts.compactMap(\.file))
        let activeCategory = library.categories.contains(category) ? category : ""
        let shown = library.quizzes.filter {
            filter.matches(done: doneFiles.contains($0.file))
                && (activeCategory.isEmpty || $0.quiz.questions.contains { $0.category == activeCategory })
        }
        ScrollView {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        SectionTitle(title: "Quizzes", meta: filter == .all && activeCategory.isEmpty ? "\(library.quizzes.count)" : "\(shown.count) of \(library.quizzes.count)")
                        Spacer()
                        Picker("Filter", selection: $filter) {
                            ForEach(QuizFilter.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        Picker("Category", selection: $category) {
                            Text("All categories").tag("")
                            Divider()
                            ForEach(library.categories, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .help("Filter by category")
                    }

                    if let err = library.loadError {
                        Panel {
                            Text(err).foregroundStyle(Theme.err)
                            Button("Choose another folder…") { library.chooseFolder() }
                        }
                    }

                    ForEach(library.invalid) { inv in InvalidFileRow(inv: inv) }

                    if library.quizzes.isEmpty && library.loadError == nil {
                        Panel {
                            Text("No quizzes yet. Drop JSON files into **\(library.folder?.lastPathComponent ?? "quizzes")/** following `SCHEMA.md`, or generate one with AI.")
                                .foregroundStyle(.secondary)
                        }
                    }

                    if !library.quizzes.isEmpty && shown.isEmpty {
                        Panel {
                            Text(filter == .pending && activeCategory.isEmpty ? "All quizzes completed."
                                 : filter == .done && activeCategory.isEmpty ? "No completed quizzes yet."
                                 : "No quizzes match this filter.")
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(spacing: 8) {
                        ForEach(shown) { quiz in
                            QuizRow(quiz: quiz, last: history.attempts.first { $0.file == quiz.file }) {
                                app.screen = .setup(.file(quiz))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 16) {
                    newQuizPanel
                    historyPanel
                }
                .frame(width: 300)
            }
            .padding(28)
            .frame(maxWidth: 1160)
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) { app.history.clear() }
        } message: {
            Text("Seen/failed tracking will reset.")
        }
    }

    private var newQuizPanel: some View {
        let bank = app.library.bank
        let stats = app.history.stats
        let seen = bank.filter { stats[$0.key] != nil }.count
        let failed = bank.filter { stats[$0.key].map { !$0.lastCorrect } ?? false }.count
        return Panel {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: "New quiz")
                NewQuizButton(icon: "sparkles", title: "Generate with AI", detail: Text("Describe it, the agent writes it")) {
                    app.screen = .create
                }
                NewQuizButton(icon: "shuffle", title: "Quick quiz from bank",
                              detail: Text("\(bank.count) questions · \(seen) seen · \(Text("\(failed) failed").foregroundStyle(failed > 0 ? Theme.err : .secondary))")) {
                    app.screen = .setup(.quick)
                }
                .disabled(bank.isEmpty)
            }
        }
    }

    private var historyPanel: some View {
        let history = app.history
        let recentIds = Set(history.recent.map(\.id))
        return Panel {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button {
                        withAnimation(.snappy(duration: 0.15)) { historyOpen.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: historyOpen ? "chevron.down" : "chevron.right").font(.caption)
                            SectionTitle(title: "History", meta: history.attempts.isEmpty ? nil : "\(history.attempts.count)")
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if historyOpen && !history.attempts.isEmpty {
                        Button("clear") { confirmClear = true }.buttonStyle(.link).font(.caption)
                    }
                }
                if historyOpen {
                    if history.attempts.isEmpty {
                        Text("No attempts yet.").foregroundStyle(.secondary)
                    } else {
                        ForEach(history.attempts.prefix(12)) { a in
                            let canOpen = recentIds.contains(a.id)
                            let hasChat = !(history.recent(id: a.id)?.chat.isEmpty ?? true)
                            HistoryRow(attempt: a, canOpen: canOpen, hasChat: hasChat) { app.openResult(id: a.id) }
                        }
                    }
                }
            }
        }
    }
}

enum QuizFilter: String, CaseIterable, Identifiable {
    case pending, done, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pending: "Pending"
        case .done: "Completed"
        case .all: "All"
        }
    }
    func matches(done: Bool) -> Bool {
        switch self {
        case .pending: !done
        case .done: done
        case .all: true
        }
    }
}

private struct QuizRow: View {
    var quiz: LoadedQuiz
    var last: Attempt?
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        let q = quiz.quiz
        var cats: [String] = []
        for x in q.questions where !cats.contains(x.category) { cats.append(x.category) }
        return Button(action: action) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(q.title).font(.headline)
                    if let d = q.description { Text(d).foregroundStyle(.secondary).lineLimit(2) }
                    FlowLayout {
                        ForEach(cats, id: \.self) { Tag(text: $0) }
                        if let s = q.source { Tag(text: s, ghost: true) }
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("\(q.questions.count) questions").foregroundStyle(.secondary)
                    if let last {
                        Text("last \(Fmt.pct(last.correct, last.total))")
                            .foregroundStyle(Theme.level(ScoreLevel(last.correct, last.total)))
                            .help("Last attempt · \(Fmt.date(last.at))")
                    }
                }
                .font(.callout.monospacedDigit())
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hover ? Color.secondary.opacity(0.08) : Theme.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct InvalidFileRow: View {
    var inv: InvalidFile
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(inv.file).font(.system(.body, design: .monospaced))
                Spacer()
                Tag(text: "invalid", color: Theme.err)
            }
            ForEach(Array(inv.errors.prefix(8).enumerated()), id: \.offset) { _, e in
                Text(e).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if inv.errors.count > 8 { Text("… \(inv.errors.count - 8) more").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.err.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.err.opacity(0.5)))
    }
}

private struct NewQuizButton: View {
    var icon: String
    var title: String
    var detail: Text
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    detail.font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(hover ? Color.secondary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct HistoryRow: View {
    var attempt: Attempt
    var canOpen: Bool
    var hasChat: Bool
    var open: () -> Void
    @State private var hover = false

    var body: some View {
        let a = attempt
        let row = HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title).lineLimit(1)
                Text("\(Fmt.shortDate(a.at)) · \(Fmt.shortDuration(a.durationSec))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Text(Fmt.pct(a.correct, a.total))
                .font(.callout.monospacedDigit())
                .foregroundStyle(Theme.level(ScoreLevel(a.correct, a.total)))
            if hasChat { Image(systemName: "text.bubble").font(.caption).foregroundStyle(.secondary).help("Has AI chat") }
            if canOpen { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).opacity(hover ? 1 : 0.3) }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(hover && canOpen ? Color.secondary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .help("\(a.title)\n\(a.correct)/\(a.total) correct · \(Fmt.duration(a.durationSec)) · \(Fmt.date(a.at))")
        .onHover { hover = $0 }

        if canOpen {
            Button(action: open) { row }.buttonStyle(.plain)
        } else {
            row
        }
    }
}
