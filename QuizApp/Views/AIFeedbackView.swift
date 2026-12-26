import AppKit
import SwiftUI

/// Post-quiz AI feedback plus follow-up chat in the same agent session.
struct AIFeedbackView: View {
    @Environment(AppModel.self) private var app
    var finished: FinishedQuiz
    /// A saved conversation (reopened result): shown as-is, no automatic analysis.
    var initialChat: [ChatTurn]?
    var onFollowUp: () -> Void

    enum Phase { case idle, starting, thinking, writing, done, error, stopped }

    @AppStorage("ai.auto") private var auto = true
    @AppStorage(AIConfig.modelKey) private var pickedModel = ""
    @State private var phase: Phase = .idle
    @State private var turns: [ChatTurn] = []
    @State private var draft = ""
    @State private var error = ""
    @State private var stats: RunStats?
    @State private var copied: Int?
    @State private var task: Task<Void, Never>?
    @State private var sessionId: String?
    @State private var started = false
    @State private var token = UUID()
    /// Auto-analysis waits until the AI has graded the `open` answers.
    @State private var waitingForGrades = false

    private var ai: AIService { app.ai }
    private var busy: Bool { [.starting, .thinking, .writing].contains(phase) }
    private var model: String { _ = pickedModel; return ai.effective(AIConfig.model) }
    private var available: Bool { ai.available(model) }

    var body: some View {
        Panel(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                head
                if !available {
                    Text("\(ai.unavailableReason(model)) Meanwhile, use Copy and paste the result into your agent.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if waitingForGrades {
                    Text("Waiting for the written answers to be graded…").font(.callout).foregroundStyle(.secondary)
                }
                if !turns.isEmpty { thread }
                if phase == .error { Text(error).font(.callout).foregroundStyle(Theme.err).textSelection(.enabled) }
                if hasFeedback && available { composer }
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            if let initialChat, !initialChat.isEmpty {
                turns = initialChat
                phase = .done
            } else if available && auto {
                if app.isGrading(finished.id) { waitingForGrades = true } else { analyze() }
            }
            Task { await ai.loadModels() }
        }
        .onChange(of: app.isGrading(finished.id)) { _, grading in
            if !grading && waitingForGrades {
                waitingForGrades = false
                analyze()
            }
        }
        .onDisappear { task?.cancel() }
    }

    private var hasFeedback: Bool { !(turns.first?.text.isEmpty ?? true) }

    private var head: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(busy ? Color.accentColor : phase == .error ? Theme.err : available ? Theme.ok : .secondary)
                .frame(width: 7, height: 7)
            Text("AI feedback").font(.headline)
            ModelPicker(model: model, models: ai.models) { pickedModel = $0 }.disabled(busy)
            Text(phase == .done ? stats?.label ?? "" : phaseLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .help("Speed of the last reply")
            Spacer()
            Toggle("Auto", isOn: $auto)
                .toggleStyle(.checkbox)
                .help("Run automatically when a quiz ends")
            if busy {
                Button("Stop") { stop() }.controlSize(.small)
            } else {
                Button(turns.isEmpty ? "Analyze" : "Regenerate") { analyze() }
                    .controlSize(.small)
                    .disabled(!available)
                    .help("Start over with a fresh analysis")
            }
        }
    }

    private var thread: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(turns.enumerated()), id: \.offset) { i, t in
                if t.role == .user {
                    Text(t.text)
                        .textSelection(.enabled)
                        .padding(10)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if t.text.isEmpty {
                            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(phaseLabel).foregroundStyle(.secondary) }
                        } else {
                            MarkdownView(text: t.text)
                        }
                        if !t.text.isEmpty && !(busy && i == turns.count - 1) {
                            Button(copied == i ? "Copied" : "Copy") { copy(i) }
                                .buttonStyle(.borderless)
                                .font(.caption)
                        }
                    }
                }
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask a follow-up… e.g. explain #3 with an example", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .onSubmit(ask)
                .disabled(busy)
                .padding(10)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
            Button {
                ask()
            } label: {
                Image(systemName: "arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Send (↵)")
        }
    }

    private var phaseLabel: String {
        switch phase {
        case .starting: "connecting…"
        case .thinking: "thinking…"
        case .writing: "writing…"
        case .stopped: "stopped"
        case .error: "failed"
        default: ""
        }
    }

    private func analyze() {
        waitingForGrades = false
        send(history: [], question: nil)
    }

    private func ask() {
        let q = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        draft = ""
        onFollowUp()
        send(history: turns, question: q)
    }

    private func stop() {
        token = UUID()
        task?.cancel()
        settle(.stopped)
    }

    /// Streams one assistant turn. `history` is the conversation before this turn.
    private func send(history: [ChatTurn], question: String?) {
        task?.cancel()
        turns = (question.map { history + [ChatTurn(role: .user, text: $0)] } ?? []) + [ChatTurn(role: .assistant, text: "")]
        error = ""
        stats = nil
        phase = question == nil ? .starting : .thinking
        let model = self.model
        let finished = self.finished
        let token = UUID()
        self.token = token

        task = Task {
            let onUpdate: (AgentUpdate) -> Void = { u in
                guard self.token == token, !turns.isEmpty else { return }
                switch u {
                case .text(let c):
                    phase = .writing
                    turns[turns.count - 1].text += c
                case .thought:
                    if phase != .writing { phase = .thinking }
                case .stats(let s): stats = s
                }
            }
            do {
                if let question {
                    do {
                        // A restored chat has no live session: rebuild the context right away.
                        guard let sid = sessionId else { throw SessionExpiredError() }
                        try await ai.prompt(ai.followUpPrompt(finished, model: model, question: question), sessionId: sid, model: model, onUpdate: onUpdate)
                    } catch is SessionExpiredError {
                        // Session gone (agent restarted / idle): rebuild the context in a new one.
                        let prompt = await ai.feedbackPrompt(finished, model: model, history: history, question: question)
                        try await ai.prompt(prompt, model: model,
                                            onSession: { sessionId = $0 }, onUpdate: onUpdate)
                    }
                } else {
                    sessionId = nil
                    phase = .starting
                    try await ai.prompt(await ai.feedbackPrompt(finished, model: model), model: model,
                                        onSession: { sessionId = $0; phase = .thinking }, onUpdate: onUpdate)
                }
                guard self.token == token else { return }
                settle(.done)
            } catch {
                guard self.token == token else { return }
                if Task.isCancelled { return settle(.stopped) }
                self.error = error.localizedDescription
                settle(.error)
            }
        }
    }

    private func settle(_ p: Phase) {
        // Drop the empty assistant bubble on failure.
        if let last = turns.last, last.role == .assistant, last.text.isEmpty { turns.removeLast() }
        phase = p
        app.history.saveChat(id: finished.id, turns.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }

    private func copy(_ i: Int) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(turns[i].text, forType: .string)
        copied = i
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copied == i { copied = nil } }
    }
}

/// Compact model selector. Shows the effective model; lists Apple's model and what the agent offers.
struct ModelPicker: View {
    var model: String
    var models: [ModelInfo]
    var onChange: (String) -> Void

    var body: some View {
        Menu {
            ForEach(models) { m in
                Button {
                    onChange(m.id)
                } label: {
                    if m.id == model { Label(m.name, systemImage: "checkmark") } else { Text(m.name) }
                }
            }
        } label: {
            Text(models.first { $0.id == model }?.name ?? model).font(.system(size: 11, design: .monospaced))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(models.isEmpty)
        .help("Model")
    }
}

/// Toolbar indicator of the agent's remaining quota (Antigravity `/usage`).
struct UsageButton: View {
    @Environment(AppModel.self) private var app
    @State private var open = false
    @AppStorage(AIConfig.modelKey) private var feedbackModel = ""
    @AppStorage(AIConfig.generateModelKey) private var generateModel = ""
    /// Apple's model has no quota.
    private var usesAgent: Bool { _ = (feedbackModel, generateModel); return AIConfig.usesAgent }

    var body: some View {
        let ai = app.ai
        if ai.agentAvailable && usesAgent {
            let main = ai.usage?.group(for: AIConfig.agentModel)
            let pct = main?.lowestRemaining
            Button {
                open.toggle()
                if open { Task { await ai.loadUsage() } }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "gauge.with.dots.needle.50percent")
                        .foregroundStyle(Theme.remaining(pct))
                    Text(ai.usageLoading && ai.usage == nil ? "…" : pct.map { "\(Int($0))%" } ?? (ai.usageError != nil ? "!" : "—"))
                        .font(.system(size: 11, design: .monospaced))
                }
            }
            .help("Agent quota remaining")
            .popover(isPresented: $open, arrowEdge: .bottom) { UsagePopover(main: main) }
            .task { await ai.loadUsage() }
        }
    }
}

private struct UsagePopover: View {
    @Environment(AppModel.self) private var app
    var main: UsageGroup?

    var body: some View {
        let ai = app.ai
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Agent usage").font(.headline)
                Spacer()
                Button(ai.usageLoading ? "loading…" : "refresh") { Task { await ai.loadUsage(force: true) } }
                    .buttonStyle(.link)
                    .disabled(ai.usageLoading)
            }
            Text("\(ai.agentName ?? "") · \(AIConfig.agentModel)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            if let e = ai.usageError { Text(e).font(.caption).foregroundStyle(Theme.err) }
            if let usage = ai.usage {
                ForEach(usage.groups, id: \.name) { g in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(g.name).fontWeight(.medium)
                            if g == main { Tag(text: "in use", ghost: true) }
                        }
                        ForEach(g.limits, id: \.label) { l in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(l.label).font(.caption)
                                    Spacer()
                                    Text("\(Int(l.remaining))% left").font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Theme.remaining(l.remaining))
                                }
                                ProgressBar(value: l.remaining / 100, color: Theme.remaining(l.remaining))
                                if let r = l.resets { Text("resets \(r)").font(.caption2).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    .padding(8)
                    .background(g == main ? Color.accentColor.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
                if usage.groups.isEmpty {
                    Text(usage.raw.isEmpty ? "No usage data." : usage.raw).font(.system(size: 11, design: .monospaced))
                }
                Text("updated \(usage.fetchedAt.formatted(date: .omitted, time: .standard))").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}
