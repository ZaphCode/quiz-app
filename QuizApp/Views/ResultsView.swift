import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ResultsView: View {
    @Environment(AppModel.self) private var app
    var finished: FinishedQuiz
    var initialChat: [ChatTurn]?

    enum Filter: String, CaseIterable { case wrong, correct, all }
    @State private var filter: Filter = .wrong
    @State private var copied = false
    @AppStorage("reviewOpen") private var reviewOpen = true

    var body: some View {
        let session = finished.session
        let s = Grading.summarize(session.questions, finished.results)
        let wrong = session.questions.filter { !(finished.results[$0.key]?.correct ?? false) }

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(wrong: wrong)
                scoreCard(s)
                gradingBanner
                AIFeedbackView(finished: finished, initialChat: initialChat) { reviewOpen = false }
                review(session)
            }
            .padding(28)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .onAppear { filter = s.total.correct == s.total.total ? .all : .wrong }
    }

    private func header(wrong: [BankQuestion]) -> some View {
        let session = finished.session
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                app.home()
            } label: {
                Label("Back", systemImage: "arrow.left")
            }
            .buttonStyle(.borderless)
            .help("Back (esc)")
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.title).font(.title.weight(.semibold))
                    Text("Results · \(Fmt.date(finished.finishedAt))").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Retry") { app.start(Sessions.restart(session)) }
                Button("Review \(wrong.count) wrong") {
                    app.start(Sessions.review(title: session.title, questions: wrong, settings: session.settings))
                }
                .buttonStyle(.borderedProminent)
                .disabled(wrong.isEmpty)
            }
        }
    }

    private func scoreCard(_ s: Summary) -> some View {
        Panel(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 32) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Fmt.pct(s.total.correct, s.total.total))
                            .font(.system(size: 48, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.level(ScoreLevel(s.total.correct, s.total.total)))
                        Text("\(s.total.correct)/\(s.total.total) correct · \(Fmt.duration(finished.durationSec))")
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(s.byCategory, id: \.0) { cat, l in
                            HStack(spacing: 10) {
                                Text(cat).font(.system(size: 12, design: .monospaced)).frame(width: 130, alignment: .leading).lineLimit(1)
                                ProgressBar(value: l.ratio, color: Theme.level(ScoreLevel(l.correct, l.total)))
                                Text("\(l.correct)/\(l.total)").font(.system(size: 12, design: .monospaced)).frame(width: 40, alignment: .trailing)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                HStack(spacing: 8) {
                    Text("Result as JSON, to share with an agent:").font(.caption).foregroundStyle(.secondary)
                    Button(copied ? "Copied" : "Copy") { copy() }.controlSize(.small)
                    Button("Save…") { save() }.controlSize(.small)
                }
            }
        }
    }

    /// State of the AI grading of `open` answers (only while some are pending).
    @ViewBuilder private var gradingBanner: some View {
        let pending = finished.session.questions.filter { finished.results[$0.key]?.isPending ?? false }.count
        if pending > 0 {
            Panel(padding: 14) {
                HStack(spacing: 10) {
                    if app.isGrading(finished.id) {
                        ProgressView().controlSize(.small)
                        Text("Grading \(pending) written answer\(pending == 1 ? "" : "s") with AI…")
                    } else {
                        Image(systemName: "hourglass").foregroundStyle(Theme.warn)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(pending) written answer\(pending == 1 ? " is" : "s are") not graded yet (counted as incorrect).")
                            if let e = app.gradeErrors[finished.id] {
                                Text(e).font(.caption).foregroundStyle(Theme.err).textSelection(.enabled)
                            } else if !app.ai.available(AIConfig.model) {
                                Text("The AI model is not available: grade them by hand below, or pick another one in Settings.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if app.ai.available(AIConfig.model) { Button("Grade with AI") { app.gradeOpen(finished) } }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @ViewBuilder private func review(_ session: QuizSession) -> some View {
        HStack {
            Button {
                withAnimation(.snappy(duration: 0.15)) { reviewOpen.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: reviewOpen ? "chevron.down" : "chevron.right").font(.caption)
                    SectionTitle(title: "Review", meta: "\(session.questions.count) questions")
                }
            }
            .buttonStyle(.plain)
            Spacer()
            if reviewOpen {
                Picker("", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
            }
        }
        if reviewOpen {
            let shown = session.questions.enumerated().filter { _, b in
                filter == .all || (filter == .wrong) != (finished.results[b.key]?.correct ?? false)
            }
            if shown.isEmpty {
                Text("Nothing here.").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding()
            }
            ForEach(shown, id: \.element.key) { i, b in
                Panel(padding: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        QuestionView(b: b, index: i, total: session.questions.count, order: session.optionOrder[b.key],
                                     answer: finished.answers[b.key], result: finished.results[b.key],
                                     grading: app.isGrading(finished.id), gradeError: app.gradeErrors[finished.id],
                                     onRegrade: app.ai.available(AIConfig.model) ? { app.gradeOpen(finished) } : nil)
                        if b.q.isCodeFix || b.q.isOpen, let r = finished.results[b.key],
                           !(r.isPending && app.isGrading(finished.id)) {
                            HStack {
                                Text(r.isPending ? "Not graded yet:" : b.q.isOpen ? "Graded by AI. Your call:" : "Checks are heuristic. Your call:")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("Mark as \(r.correct ? "incorrect" : "correct")") { override(b.key) }.controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }

    private func override(_ key: String) {
        guard let r = finished.results[key] else { return }
        var next = finished
        var flipped = r
        flipped.correct = !r.correct
        flipped.overridden = flipped.correct != r.autoCorrect
        flipped.pendingAI = nil // graded by hand: the AI no longer needs to
        next.results[key] = flipped
        app.update(next, previous: finished)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ExportResult.json(finished), forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = ExportResult.suggestedFileName(finished)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? ExportResult.json(finished).write(to: url, atomically: true, encoding: .utf8)
    }
}
