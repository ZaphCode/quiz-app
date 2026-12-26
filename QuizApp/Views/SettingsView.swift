import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "folder") }
            AISettings().tabItem { Label("AI", systemImage: "sparkles") }
        }
        .frame(width: 560)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let lib = app.library
        Form {
            Section {
                LabeledContent("Quizzes folder") {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(lib.folder.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Not set")
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                        HStack {
                            Button("Show in Finder") { lib.revealInFinder() }.disabled(lib.folder == nil)
                            if Library.projectFolder != nil && !lib.isProjectFolder {
                                Button("Use project folder") { lib.useProjectFolder() }
                                    .help("quizzes/ in the quizzes-pwa repo, shared with the web app")
                            }
                            Button("Choose…") { lib.chooseFolder() }
                        }
                    }
                }
            } footer: {
                Text("Defaults to `quizzes/` in the quizzes-pwa repo, shared with the web app: publish your changes from the home screen. Every `*.json` in this folder is loaded (except `*.schema.json`) and reloads when files change. Generated quizzes are saved here too. If the folder has a `SCHEMA.md`, the AI generator uses it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Packs") { Text("\(lib.quizzes.count) valid · \(lib.invalid.count) invalid · \(lib.bank.count) questions") }
                LabeledContent("Version") { Text(AppVersion.label).font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
                LabeledContent("History") {
                    Button("Show data folder") { NSWorkspace.shared.activateFileViewerSelecting([Storage.dir]) }
                }
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}

private struct AISettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage(AIConfig.commandKey) private var command = ""
    @AppStorage(AIConfig.argsKey) private var args = ""
    @AppStorage(AIConfig.modelKey) private var model = ""
    @AppStorage(AIConfig.generateModelKey) private var generateModel = ""
    @AppStorage(AIConfig.thinkingKey) private var thinking = ""

    var body: some View {
        let ai = app.ai
        Form {
            Section {
                modelField("Feedback and grading", $model, placeholder: name(AIConfig.fallbackModel))
                modelField("Create quizzes", $generateModel, placeholder: "same as feedback")
                if ai.modelsLoading {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Loading the agent's models…").foregroundStyle(.secondary) }
                }
            } header: {
                Text("Models")
            } footer: {
                Text("The model menus in the quiz creator and in the feedback change these same settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Status") {
                    Text(AppleAI.status).foregroundStyle(AppleAI.available ? Theme.ok : Theme.err)
                }
            } header: {
                Text("Apple on-device model")
            } footer: {
                Text("Apple Intelligence's local model (Foundation Models). Private, offline and without quota, but much smaller than the agent's models: it writes quizzes one question at a time, so check its answers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField("Agent command", text: $command, prompt: Text(AIConfig.zedAntigravity()?.lastPathComponent ?? "path to an ACP agent"))
                TextField("Arguments", text: $args, prompt: Text("none"))
                Picker("Thinking level", selection: $thinking) {
                    Text("Default (\(AIConfig.defaultThinking))").tag("")
                    ForEach(["low", "medium", "high", "xhigh"], id: \.self) { Text($0).tag($0) }
                }
                LabeledContent("Status") {
                    if let c = ai.command {
                        Text(ai.agentAvailable ? "found · \(c.lastPathComponent)" : "not executable: \(c.path)")
                            .foregroundStyle(ai.agentAvailable ? Theme.ok : Theme.err)
                    } else {
                        Text("no agent found").foregroundStyle(Theme.err)
                    }
                }
                Button("Restart agent") { ai.restart() }.disabled(!ai.agentAvailable)
            } header: {
                Text("ACP agent")
            } footer: {
                Text("Leave the command empty to use Google Antigravity from Zed's ACP registry (auto-detected, same as Zed). Any ACP agent works (Gemini CLI, Claude, …). It runs with no file or terminal access and every tool request is rejected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
        .onChange(of: command) { _, _ in ai.configChanged() }
        .onChange(of: args) { _, _ in ai.configChanged() }
        .task { await ai.loadModels() }
    }

    private func name(_ id: String) -> String { app.ai.models.first { $0.id == id }?.name ?? id }

    private func modelField(_ title: String, _ value: Binding<String>, placeholder: String) -> some View {
        let models = app.ai.models
        return Picker(title, selection: value) {
            Text("Default (\(placeholder))").tag("")
            ForEach(models) { Text($0.name).tag($0.id) }
            if !value.wrappedValue.isEmpty && !models.contains(where: { $0.id == value.wrappedValue }) {
                Text(value.wrappedValue).tag(value.wrappedValue)
            }
        }
    }
}
