import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var app
    var target: SetupTarget

    @State private var settings: QuizSettings
    @State private var filters: QuickFilters
    @State private var showTags: Bool

    init(target: SetupTarget) {
        self.target = target
        var s = Prefs.settings
        if case .quick = target { s.shuffleQuestions = true } // quick quizzes are random by nature
        _settings = State(initialValue: s)
        let f = Prefs.filters
        _filters = State(initialValue: f)
        _showTags = State(initialValue: !f.tags.isEmpty)
    }

    private var library: Library { app.library }

    /// Only categories/tags that still exist in the bank.
    private var effective: QuickFilters {
        var f = filters
        f.categories = f.categories.filter(library.categories.contains)
        f.tags = f.tags.filter(library.tags.contains)
        return f
    }

    private var matching: [BankQuestion] {
        if case .quick = target { return Sessions.filter(library.bank, effective, stats: app.history.stats) }
        return []
    }

    private var questionCount: Int {
        switch target {
        case .file(let q): q.quiz.questions.count
        case .quick: min(effective.count, matching.count)
        }
    }

    private var estimate: String {
        switch settings.timerMode {
        case .global: "\(settings.globalSec / 60) min total"
        case .perQuestion: "≈ \(Int((Double(questionCount * settings.perQuestionSec) / 60).rounded())) min max"
        case .none: "untimed"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if case .quick = target { quickPanel }
                timerPanel
                modePanel
                HStack {
                    Text("\(questionCount) questions · \(estimate)").foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        start()
                    } label: {
                        HStack(spacing: 6) { Text("Start"); KeyHint(key: "↵") }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(questionCount == 0)
                }
            }
            .padding(28)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                app.home()
            } label: {
                Label("Back", systemImage: "arrow.left")
            }
            .buttonStyle(.borderless)
            .help("Back (esc)")
            switch target {
            case .file(let q):
                Text(q.quiz.title).font(.title.weight(.semibold))
                if let d = q.quiz.description { Text(d).foregroundStyle(.secondary) }
            case .quick:
                Text("Quick quiz").font(.title.weight(.semibold))
                Text("Mix questions from every pack. Pick categories, tags and which ones to include.").foregroundStyle(.secondary)
            }
        }
    }

    private var quickPanel: some View {
        let validCats = effective.categories
        var catCounts: [String: Int] = [:]
        for b in library.bank { catCounts[b.q.category, default: 0] += 1 }
        let tagPool = Array(Set(library.bank.filter { validCats.isEmpty || validCats.contains($0.q.category) }
            .flatMap { $0.q.tags ?? [] })).sorted()

        return Panel {
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle(title: "Questions")
                Field(label: "Categories", hint: validCats.isEmpty ? "none selected = all" : "\(validCats.count) selected") {
                    ChipSelect(all: library.categories, selected: $filters.categories, counts: catCounts)
                }
                if !tagPool.isEmpty {
                    Field(label: "Tags", hint: nil, accessory: AnyView(
                        Button(showTags ? "hide" : "show \(tagPool.count)") { showTags.toggle() }.buttonStyle(.link).font(.caption)
                    )) {
                        if showTags { ChipSelect(all: tagPool, selected: $filters.tags) }
                    }
                }
                Field(label: "Pool", hint: "based on your history") {
                    Picker("", selection: $filters.pool) {
                        Text("All").tag(Pool.all)
                        Text("Unseen").tag(Pool.unseen)
                        Text("Seen").tag(Pool.seen)
                        Text("Failed last time").tag(Pool.failed)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Field(label: "Number of questions", hint: "\(matching.count) available") {
                    Stepper(value: $filters.count, in: 1...max(1, max(matching.count, filters.count))) {
                        TextField("", value: $filters.count, format: .number)
                            .frame(width: 60)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }
        }
    }

    private var timerPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle(title: "Timer")
                Field(label: "Mode") {
                    Picker("", selection: $settings.timerMode) {
                        Text("None").tag(TimerMode.none)
                        Text("Whole quiz").tag(TimerMode.global)
                        Text("Per question").tag(TimerMode.perQuestion)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if settings.timerMode == .global {
                    Field(label: "Minutes") {
                        Stepper(value: Binding(get: { settings.globalSec / 60 }, set: { settings.globalSec = max(1, $0) * 60 }), in: 1...600) {
                            TextField("", value: Binding(get: { settings.globalSec / 60 }, set: { settings.globalSec = max(1, $0) * 60 }), format: .number)
                                .frame(width: 60)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }
                if settings.timerMode == .perQuestion {
                    Field(label: "Seconds per question", hint: "questions with their own limit override this · no going back") {
                        Stepper(value: $settings.perQuestionSec, in: 5...3600, step: 15) {
                            TextField("", value: $settings.perQuestionSec, format: .number)
                                .frame(width: 60)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }
            }
        }
    }

    private var modePanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle(title: "Mode")
                Field(label: "Feedback", hint: settings.feedback == .exam ? "answers revealed at the end" : "check each answer as you go") {
                    Picker("", selection: $settings.feedback) {
                        Text("Exam").tag(FeedbackMode.exam)
                        Text("Practice").tag(FeedbackMode.practice)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                HStack(spacing: 20) {
                    Toggle("Shuffle questions", isOn: $settings.shuffleQuestions)
                    Toggle("Shuffle options", isOn: $settings.shuffleOptions)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
    }

    private func start() {
        guard questionCount > 0 else { return }
        Prefs.settings = settings
        switch target {
        case .file(let q):
            app.start(Sessions.fromFile(q, settings: settings))
        case .quick:
            var f = effective
            f.count = max(1, f.count)
            Prefs.filters = f
            app.start(Sessions.quick(library.bank, filters: f, settings: settings, stats: app.history.stats))
        }
    }
}

struct Field<Content: View>: View {
    var label: String
    var hint: String?
    var accessory: AnyView?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label).fontWeight(.medium)
                if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
                if let accessory { accessory }
            }
            content
        }
    }
}
