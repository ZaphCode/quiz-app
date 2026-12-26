import SwiftUI

/// Quiz state machine (port of the web Runner): answers, timers, practice reveals, navigation.
@Observable
final class RunnerModel {
    let session: QuizSession
    private(set) var answers: [String: AnswerState]
    private(set) var revealed: [String: QuestionResult] = [:]
    private(set) var idx = 0
    private(set) var now = Date()
    let startedAt = Date()
    private var enterAt = Date()
    private var done = false
    var confirm: Confirm?
    var onFinish: ((FinishedQuiz) -> Void)?
    /// Practice mode: grades one `open` answer with the AI (set by the view).
    @ObservationIgnored var gradeOpen: ((OpenItem) async throws -> OpenReview?)?
    /// `open` questions being graded right now / last grading error, by key.
    private(set) var grading: Set<String> = []
    private(set) var gradeErrors: [String: String] = [:]
    @ObservationIgnored private var timer: Timer?

    enum Confirm { case finish, quit }

    init(session: QuizSession) {
        self.session = session
        answers = Dictionary(uniqueKeysWithValues: session.questions.map { ($0.key, AnswerState()) })
    }

    var settings: QuizSettings { session.settings }
    var questions: [BankQuestion] { session.questions }
    var perQuestion: Bool { settings.timerMode == .perQuestion }
    var practice: Bool { settings.feedback == .practice }
    var cur: BankQuestion { questions[idx] }
    var curA: AnswerState { answers[cur.key] ?? AnswerState() }
    var isLast: Bool { idx == questions.count - 1 }
    var curRevealed: QuestionResult? { revealed[cur.key] }

    func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func patch(_ key: String, _ f: (inout AnswerState) -> Void) {
        var a = answers[key] ?? AnswerState()
        f(&a)
        answers[key] = a
    }

    /// Adds the time spent on the current question since entering it.
    private func commitTime() {
        let t = Date()
        let a = curA
        if !a.locked || !perQuestion { patch(cur.key) { $0.timeMs += t.timeIntervalSince(enterAt) * 1000 } }
        enterAt = t
    }

    func goTo(_ i: Int) {
        guard i >= 0, i < questions.count, i != idx else { return }
        if perQuestion && i < idx { return }
        commitTime()
        idx = i
    }

    func finish() {
        guard !done else { return }
        done = true
        stopTimer()
        commitTime()
        var results: [String: QuestionResult] = [:]
        for b in questions {
            // Keep the AI verdicts already given in practice mode.
            if b.q.isOpen, let r = revealed[b.key], r.review != nil { results[b.key] = r; continue }
            results[b.key] = Grading.grade(b, answers[b.key])
        }
        confirm = nil
        onFinish?(FinishedQuiz(session: session, answers: answers, results: results, startedAt: startedAt, finishedAt: Date()))
    }

    func check() {
        commitTime()
        patch(cur.key) { $0.locked = true }
        reveal(cur)
    }

    /// Practice mode: shows the result; `open` answers go to the AI.
    private func reveal(_ b: BankQuestion) {
        let r = Grading.grade(b, answers[b.key])
        revealed[b.key] = r
        if r.isPending { regrade(b) }
    }

    func regrade(_ b: BankQuestion) {
        guard let gradeOpen, !grading.contains(b.key), let r = revealed[b.key], r.isPending else { return }
        grading.insert(b.key)
        gradeErrors[b.key] = nil
        let item = OpenItem(b: b, answer: answers[b.key]?.text ?? "")
        Task {
            defer { grading.remove(b.key) }
            do {
                guard let review = try await gradeOpen(item), !done, let cur = revealed[b.key] else { return }
                revealed[b.key] = Grading.apply(review, to: cur)
            } catch {
                gradeErrors[b.key] = error.localizedDescription
            }
        }
    }

    func primary() {
        if practice && curRevealed == nil { return check() }
        if isLast { confirm = .finish; return }
        if perQuestion { patch(cur.key) { $0.locked = true } }
        goTo(idx + 1)
    }

    func select(_ id: String) {
        guard !curA.locked, cur.q.isChoice else { return }
        let sel = curA.selected
        let next = cur.q.type == .single ? [id] : sel.contains(id) ? sel.filter { $0 != id } : sel + [id]
        patch(cur.key) { $0.selected = next }
    }

    func setCode(_ code: String) { patch(cur.key) { $0.code = code } }

    func setText(_ text: String) { patch(cur.key) { $0.text = text } }

    func toggleFlag() {
        guard !perQuestion else { return }
        patch(cur.key) { $0.flagged.toggle() }
    }

    // MARK: Timers

    var globalLeftMs: Double { Double(settings.globalSec) * 1000 - now.timeIntervalSince(startedAt) * 1000 }
    var qLimitMs: Double { Sessions.limitSec(cur, settings) * 1000 }
    var qLeftMs: Double { qLimitMs - curA.timeMs - (curA.locked ? 0 : now.timeIntervalSince(enterAt) * 1000) }
    var elapsedMs: Double { now.timeIntervalSince(startedAt) * 1000 }

    private func tick() {
        guard !done else { return }
        let t = Date()
        now = t
        if settings.timerMode == .global && t.timeIntervalSince(startedAt) >= Double(settings.globalSec) { return finish() }
        if perQuestion && !curA.locked && curA.timeMs + t.timeIntervalSince(enterAt) * 1000 >= qLimitMs {
            commitTime()
            patch(cur.key) { $0.locked = true }
            if practice {
                reveal(cur)
            } else if isLast {
                finish()
            } else {
                goTo(idx + 1)
            }
        }
    }

    // MARK: Counts

    func isAnswered(_ b: BankQuestion) -> Bool {
        let a = answers[b.key] ?? AnswerState()
        if b.q.isOpen { return !(a.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return b.q.isCodeFix ? (a.code != nil && a.code != b.q.starterCode) : !a.selected.isEmpty
    }

    var answeredCount: Int { questions.filter(isAnswered).count }
    var flaggedCount: Int { questions.filter { answers[$0.key]?.flagged ?? false }.count }
}

struct RunnerView: View {
    @Environment(AppModel.self) private var app
    @State private var model: RunnerModel

    init(session: QuizSession) {
        _model = State(initialValue: RunnerModel(session: session))
    }

    var body: some View {
        @Bindable var app = app
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        QuestionView(b: model.cur, index: model.idx, total: model.questions.count,
                                     order: model.session.optionOrder[model.cur.key], answer: model.curA,
                                     result: model.curRevealed, grading: model.grading.contains(model.cur.key),
                                     gradeError: model.gradeErrors[model.cur.key],
                                     onSelect: model.select, onCode: model.setCode, onText: model.setText,
                                     onRegrade: { model.regrade(model.cur) })
                            .id(model.cur.key)
                        actions
                    }
                    .padding(28)
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity)
                }
                Divider()
                statusBar
            }
        }
        .onAppear {
            model.onFinish = { app.finish($0) }
            if app.ai.available(AIConfig.model) {
                let ai = app.ai
                model.gradeOpen = { item in try await ai.gradeOpen([item])[item.b.key] }
            }
            model.startTimer()
        }
        .onDisappear { model.stopTimer() }
        .onKeyDown(handleKey)
        .alert(model.confirm == .finish ? "Submit quiz?" : "Quit quiz?", isPresented: Binding(
            get: { model.confirm != nil }, set: { if !$0 { model.confirm = nil } }
        )) {
            Button("Cancel", role: .cancel) { model.confirm = nil }
            if model.confirm == .finish {
                Button("Submit") { model.finish() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Quit", role: .destructive) { app.home() }.keyboardShortcut(.defaultAction)
            }
        } message: {
            if model.confirm == .finish {
                let un = model.questions.count - model.answeredCount
                let fl = model.flaggedCount
                Text((un > 0 ? "\(un) unanswered question\(un > 1 ? "s" : "")." : "All questions answered.")
                    + (fl > 0 ? " \(fl) flagged." : ""))
            } else {
                Text("Progress will be lost and nothing is saved to history.")
            }
        }
        .onChange(of: app.confirmQuit) { _, v in
            if v {
                model.confirm = .quit
                app.confirmQuit = false
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("QUESTIONS").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("\(model.answeredCount)/\(model.questions.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(model.questions.enumerated()), id: \.element.key) { i, b in
                            navItem(i, b).id(b.key)
                        }
                    }
                    .padding(.horizontal, 6)
                }
                .onChange(of: model.idx) { _, _ in withAnimation { proxy.scrollTo(model.cur.key) } }
            }
            Divider()
            VStack(spacing: 6) {
                Button("Quit") { model.confirm = .quit }
                    .frame(maxWidth: .infinity)
                Button {
                    model.confirm = .finish
                } label: {
                    HStack(spacing: 6) { Text("Submit"); KeyHint(key: "⌘↵") }.frame(maxWidth: .infinity)
                }
            }
            .controlSize(.small)
            .padding(10)
        }
        .frame(width: 200)
        .background(.background.secondary)
    }

    private func navItem(_ i: Int, _ b: BankQuestion) -> some View {
        let a = model.answers[b.key] ?? AnswerState()
        let r = model.revealed[b.key]
        let current = i == model.idx
        let dot: Color = r.map { $0.isPending ? Theme.warn : $0.correct ? Theme.ok : Theme.err }
            ?? (model.isAnswered(b) ? .accentColor : a.locked ? Theme.warn : .secondary.opacity(0.35))
        return Button {
            model.goTo(i)
        } label: {
            HStack(spacing: 8) {
                Circle().fill(dot).frame(width: 7, height: 7)
                Text(String(format: "%02d", i + 1)).font(.system(size: 12, design: .monospaced))
                Text(b.q.category).font(.callout).lineLimit(1).foregroundStyle(current ? .primary : .secondary)
                Spacer(minLength: 0)
                if a.flagged { Image(systemName: "flag.fill").font(.system(size: 10)).foregroundStyle(Theme.warn) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(current ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.perQuestion && !current)
    }

    private var actions: some View {
        HStack {
            if !model.perQuestion {
                Button {
                    model.goTo(model.idx - 1)
                } label: {
                    Label("Prev", systemImage: "arrow.left")
                }
                .disabled(model.idx == 0)
                Button {
                    model.toggleFlag()
                } label: {
                    HStack(spacing: 6) {
                        Label(model.curA.flagged ? "Flagged" : "Flag", systemImage: model.curA.flagged ? "flag.fill" : "flag")
                        KeyHint(key: "F")
                    }
                }
                .foregroundStyle(model.curA.flagged ? Theme.warn : .primary)
            }
            Spacer()
            Button {
                model.primary()
            } label: {
                HStack(spacing: 6) {
                    Text(model.practice && model.curRevealed == nil ? "Check" : model.isLast ? "Finish" : "Next")
                    KeyHint(key: "↵")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var statusBar: some View {
        let s = model.settings
        return HStack(spacing: 14) {
            Text("Q \(model.idx + 1)/\(model.questions.count)").font(.system(size: 12, design: .monospaced))
            Text(s.feedback == .exam ? "Exam" : "Practice").foregroundStyle(.secondary)
            if model.flaggedCount > 0 {
                Label("\(model.flaggedCount)", systemImage: "flag.fill").foregroundStyle(Theme.warn)
            }
            Spacer()
            switch s.timerMode {
            case .global:
                let left = model.globalLeftMs
                Label(Fmt.clock(left), systemImage: "clock")
                    .foregroundStyle(left < 60_000 ? Theme.err : left < 300_000 ? Theme.warn : .primary)
            case .perQuestion:
                let left = model.qLeftMs
                Label(Fmt.clock(model.curA.locked ? 0 : left), systemImage: "clock")
                    .foregroundStyle(model.curA.locked ? .secondary : left < 10_000 ? Theme.err : left < 30_000 ? Theme.warn : .primary)
            case .none:
                Text(Fmt.clock(model.elapsedMs)).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                KeyHint(key: "1–9"); Text("select")
                KeyHint(key: "↵"); Text("next")
                if !model.perQuestion { KeyHint(key: "←→"); Text("move") }
                KeyHint(key: "⌘↵"); Text("submit")
            }
            .foregroundStyle(.secondary)
        }
        .font(.system(size: 12).monospacedDigit())
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.background.secondary)
    }

    /// Keyboard: 1–9 select · ↵ next/check · ←→ move · F flag · ⌘↵ submit · Esc quit (asks).
    private func handleKey(_ e: NSEvent) -> Bool {
        if Keys.blocked(e) { return false }
        let cmd = e.modifierFlags.contains(.command)
        let isReturn = e.keyCode == Keys.returnKey || e.keyCode == Keys.enterKey
        if cmd && isReturn {
            if model.confirm == .finish { model.finish() } else { model.confirm = .finish }
            return true
        }
        if model.confirm != nil { return false }
        if Keys.editingText {
            // Esc leaves the code editor so the next Esc can quit.
            if e.keyCode == Keys.escape { NSApp.keyWindow?.makeFirstResponder(nil); return true }
            return false
        }
        if e.keyCode == Keys.escape { model.confirm = .quit; return true }
        if cmd || e.modifierFlags.contains(.option) || e.modifierFlags.contains(.control) { return false }

        if let ch = e.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n), model.cur.q.isChoice {
            let order = model.session.optionOrder[model.cur.key] ?? model.cur.q.optionList.map(\.id)
            if n - 1 < order.count { model.select(order[n - 1]) }
            return true
        }
        switch e.keyCode {
        case Keys.returnKey, Keys.enterKey: model.primary(); return true
        case Keys.right: model.goTo(model.idx + 1); return true
        case Keys.left: model.goTo(model.idx - 1); return true
        default: break
        }
        if e.charactersIgnoringModifiers?.lowercased() == "f" && !model.perQuestion { model.toggleFlag(); return true }
        return false
    }
}
