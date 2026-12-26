import SwiftUI

/// "Generate with AI": describe a quiz, the agent writes, validates (with repair rounds) and
/// saves the pack to the quizzes folder, then its setup opens.
struct CreateView: View {
    @Environment(AppModel.self) private var app

    enum Status { case working, saved, error, cancelled }

    struct Turn: Identifiable {
        let id = UUID()
        var request: String
        var options: GenerateOptions
        var status: Status = .working
        var phase: GenPhase = .generating
        var attempt = 0
        var output = ""
        var issues: [String] = []
        var error = ""
        var pack: GeneratedPack?
        var startedAt = Date()
        var endedAt: Date?
    }

    struct Preset: Codable, Hashable {
        var name: String
        var request: String
        var options: GenerateOptions
    }

    @State private var turns: [Turn] = []
    @State private var draft = ""
    @State private var options = GenerateOptions()
    @State private var presets: [Preset] = Prefs.load("genPresets", default: [])
    @State private var task: Task<Void, Never>?
    @State private var confirmBack = false
    @State private var naming = false
    @State private var presetName = ""
    @AppStorage(AIConfig.generateModelKey) private var pickedModel = ""
    @AppStorage(AIConfig.modelKey) private var feedbackModel = ""
    @FocusState private var focused: Bool

    private var ai: AIService { app.ai }
    private var last: Turn? { turns.last }
    private var busy: Bool { last?.status == .working }
    private var model: String { _ = (pickedModel, feedbackModel); return ai.effective(AIConfig.generateModel) }
    private var available: Bool { ai.available(model) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    ForEach(turns) { t in
                        VStack(alignment: .trailing, spacing: 8) {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(t.request).textSelection(.enabled)
                                if !t.options.summary.isEmpty {
                                    Text(t.options.summary).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(10)
                            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                            TurnCard(turn: t, canRetry: !busy && t.id == last?.id,
                                     onOpen: { app.openSetup(file: $0) },
                                     onRetry: { submit(t.request) },
                                     onCancel: { task?.cancel() })
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    if !busy && last?.status != .saved {
                        composer
                        HStack(spacing: 12) {
                            HStack(spacing: 4) { KeyHint(key: "↵"); Text("generate") }
                            HStack(spacing: 4) { KeyHint(key: "⇧↵"); Text("new line") }
                            HStack(spacing: 4) { KeyHint(key: "esc"); Text("back") }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    if !available {
                        Text(ai.unavailableReason(model))
                            .foregroundStyle(.secondary)
                    }
                    if turns.isEmpty && !presets.isEmpty { presetList }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(28)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: last?.output.count) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
        }
        .onAppear {
            focused = true
            Task { await ai.loadModels() }
        }
        .onDisappear { task?.cancel() }
        .onKeyDown { e in
            guard e.keyCode == Keys.escape, !Keys.blocked(e) else { return false }
            if Keys.editingText && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Esc with a draft only leaves the field, so it isn't lost by accident.
                NSApp.keyWindow?.makeFirstResponder(nil)
                return true
            }
            back()
            return true
        }
        .confirmationDialog("Stop generating and go back?", isPresented: $confirmBack) {
            Button("Stop and go back", role: .destructive) {
                task?.cancel()
                app.home()
            }
        }
        .alert("Save preset", isPresented: $naming) {
            TextField("Preset name", text: $presetName)
            Button("Save") { savePreset() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                back()
            } label: {
                Label("Back", systemImage: "arrow.left")
            }
            .buttonStyle(.borderless)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("New quiz").font(.title.weight(.semibold))
                    Text("Describe what you want to practice: topic, number of questions, difficulty… The options are optional.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !turns.isEmpty && !busy {
                    Button {
                        reset()
                    } label: {
                        Label("Start over", systemImage: "plus")
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Describe the quiz you want…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(2...10)
                .focused($focused)
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) {
                        NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                    } else {
                        submit(draft)
                    }
                    return .handled
                }
                .disabled(!available)
            HStack(spacing: 6) {
                OptionMenu(label: "Questions", value: options.count.map(String.init), clear: { options.count = nil }) {
                    ForEach([5, 10, 15, 20, 30], id: \.self) { n in Button("\(n)") { options.count = n } }
                }
                OptionMenu(label: "Difficulty", value: options.difficulty?.rawValue, clear: { options.difficulty = nil }) {
                    ForEach(GenDifficulty.allCases, id: \.self) { d in Button(d.rawValue) { options.difficulty = d } }
                }
                OptionMenu(label: "Style", value: options.style?.label, clear: { options.style = nil }) {
                    ForEach(GenStyle.allCases, id: \.self) { s in
                        Button { options.style = s } label: { Text(s.label); Text(s.hint) }
                    }
                }
                OptionMenu(label: "Types", value: options.types.flatMap { $0.isEmpty ? nil : $0.map(\.rawValue).joined(separator: ", ") },
                           clear: { options.types = nil }) {
                    ForEach(GenQuestionType.allCases, id: \.self) { t in
                        Toggle(t.rawValue, isOn: Binding(
                            get: { options.types?.contains(t) ?? false },
                            set: { on in
                                var cur = options.types ?? []
                                if on { cur.append(t) } else { cur.removeAll { $0 == t } }
                                options.types = cur.isEmpty ? nil : cur
                            }))
                    }
                }
                OptionMenu(label: "Category", value: options.category, clear: { options.category = nil }) {
                    ForEach(app.library.categories, id: \.self) { c in Button(c) { options.category = c } }
                }
                Spacer()
                ModelPicker(model: model, models: ai.models) { pickedModel = $0 }
                if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        presetName = String(draft.prefix(32))
                        naming = true
                    } label: {
                        Image(systemName: "bookmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Save as preset")
                }
                Button {
                    submit(draft)
                } label: {
                    Image(systemName: "arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!available || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Generate (↵)")
            }
        }
        .padding(12)
        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
    }

    private var presetList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PRESETS").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(presets, id: \.name) { p in
                HStack {
                    Button {
                        draft = p.request
                        options = p.options
                        focused = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "bookmark").font(.caption).foregroundStyle(.secondary)
                            Text(p.name).fontWeight(.medium)
                            Text(p.options.summary.isEmpty ? p.request : p.options.summary)
                                .foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        presets.removeAll { $0.name == p.name }
                        Prefs.save("genPresets", presets)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Delete preset \(p.name)")
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func back() {
        if busy { confirmBack = true } else { app.home() }
    }

    private func reset() {
        task?.cancel()
        turns = []
        draft = ""
        focused = true
    }

    private func savePreset() {
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        presets = presets.filter { $0.name != name } + [Preset(name: name, request: draft, options: options)]
        Prefs.save("genPresets", presets)
    }

    private func index(_ id: UUID) -> Int? { turns.firstIndex { $0.id == id } }

    private func submit(_ text: String) {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, !busy, available else { return }
        let turn = Turn(request: request, options: options)
        turns.append(turn)
        draft = ""
        let model = self.model
        task = Task {
            do {
                let pack = try await ai.generatePack(
                    request: request, options: turn.options, model: model, library: app.library,
                    onPhase: { phase, attempt in
                        guard let i = index(turn.id) else { return }
                        turns[i].phase = phase
                        turns[i].attempt = attempt
                        if phase == .repairing { turns[i].output = "" }
                    },
                    onChunk: { c in if let i = index(turn.id) { turns[i].output += c } },
                    onIssues: { issues, _ in if let i = index(turn.id) { turns[i].issues = issues } }
                )
                guard let i = index(turn.id) else { return }
                turns[i].status = .saved
                turns[i].pack = pack
                turns[i].endedAt = .now
                // Done: go straight to the new quiz's setup.
                try? await Task.sleep(for: .milliseconds(700))
                if case .create = app.screen { app.openSetup(file: pack.file) }
            } catch {
                guard let i = index(turn.id) else { return }
                turns[i].endedAt = .now
                if Task.isCancelled {
                    turns[i].status = .cancelled
                } else {
                    turns[i].status = .error
                    turns[i].error = error.localizedDescription
                }
            }
        }
    }
}

/// An optional generation option: shows its label when unset, the value (with ×) when set.
private struct OptionMenu<Items: View>: View {
    var label: String
    var value: String?
    var clear: () -> Void
    @ViewBuilder var items: Items

    var body: some View {
        HStack(spacing: 2) {
            Menu {
                items
            } label: {
                HStack(spacing: 4) {
                    Text(label).foregroundStyle(.secondary)
                    if let value { Text(value).foregroundStyle(Color.accentColor) }
                }
                .font(.caption)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            if value != nil {
                Button(action: clear) { Image(systemName: "xmark").font(.system(size: 9)) }
                    .buttonStyle(.borderless)
                    .help("Clear \(label)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(value != nil ? Color.accentColor.opacity(0.1) : Color.secondary.opacity(0.08), in: Capsule())
    }
}

private struct TurnCard: View {
    var turn: CreateView.Turn
    var canRetry: Bool
    var onOpen: (String) -> Void
    var onRetry: () -> Void
    var onCancel: () -> Void

    private static func countQuestions(_ s: String) -> Int {
        s.matches(of: /"type"\s*:\s*"(single|multiple|code-fix|open)"/).count
    }

    private var expected: Int {
        if let c = turn.options.count { return c }
        return GenerateOptions.count(in: turn.request) ?? 0
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let elapsed = Int((turn.endedAt ?? ctx.date).timeIntervalSince(turn.startedAt))
            content(elapsed: elapsed)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(border))
        }
    }

    private var border: Color {
        switch turn.status {
        case .saved: Theme.ok.opacity(0.6)
        case .error: Theme.err.opacity(0.6)
        default: Theme.border
        }
    }

    @ViewBuilder private func content(elapsed: Int) -> some View {
        switch turn.status {
        case .saved:
            if let pack = turn.pack {
                VStack(alignment: .leading, spacing: 8) {
                    Label(pack.title, systemImage: "checkmark").font(.headline).foregroundStyle(Theme.ok)
                    Text("created \(pack.file) · \(pack.count) questions · \(elapsed)s"
                        + (pack.repairs > 0 ? " · \(pack.repairs) repair round\(pack.repairs > 1 ? "s" : "")" : "")
                        + (pack.skipped > 0 ? " · \(pack.skipped) skipped" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if let s = pack.stats, s.outputTokens != nil {
                        Text(s.label).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button {
                            onOpen(pack.file)
                        } label: {
                            Label("Open quiz", systemImage: "arrow.right")
                        }
                        .buttonStyle(.borderedProminent)
                        Text("Opening setup…").foregroundStyle(.secondary)
                    }
                }
            }
        case .error, .cancelled:
            VStack(alignment: .leading, spacing: 8) {
                Label(turn.status == .error ? "Generation failed" : "Cancelled",
                      systemImage: turn.status == .error ? "xmark" : "minus")
                    .foregroundStyle(turn.status == .error ? Theme.err : .secondary)
                if !turn.error.isEmpty {
                    Text(turn.error).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }
                if canRetry { Button("Retry", action: onRetry).controlSize(.small) }
            }
        case .working:
            let n = Self.countQuestions(turn.output)
            let label = turn.phase == .repairing || turn.attempt > 0
                ? "Fixing validation errors (round \(turn.attempt))…"
                : turn.output.isEmpty ? "Thinking…" : "Writing questions… \(n)\(expected > 0 ? "/\(expected)" : "")"
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(label)
                    Spacer()
                    Text("\(elapsed)s").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Button("Cancel", role: .cancel, action: onCancel).controlSize(.small)
                }
                if expected > 0 && !turn.output.isEmpty {
                    ProgressBar(value: Double(n) / Double(expected))
                }
                if !turn.issues.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(turn.issues.prefix(5).enumerated()), id: \.offset) { _, e in
                            Text(e).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.warn)
                        }
                    }
                }
                if !turn.output.isEmpty {
                    Text(String(turn.output.suffix(420)))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 6))
                }
            }
        }
    }
}
