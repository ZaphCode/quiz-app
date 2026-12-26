import AppKit
import Foundation
import FoundationModels

struct ModelInfo: Hashable, Identifiable {
    var id: String
    var name: String
}

enum AgentUpdate {
    case text(String)
    case thought
    /// Sent once, when the reply ends.
    case stats(RunStats)
}

struct SessionExpiredError: LocalizedError {
    var errorDescription: String? { "session expired" }
}

/// AI settings (Settings window). Empty strings mean "use the default".
enum AIConfig {
    static let commandKey = "ai.command"
    static let argsKey = "ai.args"
    static let modelKey = "ai.model"
    static let generateModelKey = "ai.generateModel"
    static let thinkingKey = "ai.thinkingLevel"

    static let defaultModel = "gemini-4-hydrogen"
    static let defaultThinking = "medium"

    private static func string(_ key: String) -> String? {
        let v = UserDefaults.standard.string(forKey: key)?.trimmingCharacters(in: .whitespaces) ?? ""
        return v.isEmpty ? nil : v
    }

    static var agentAvailable: Bool {
        command.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false
    }
    /// Without a configured model: the agent's default, or Apple's model when there is no agent.
    static var fallbackModel: String { !agentAvailable && AppleAI.available ? AppleAI.modelId : defaultModel }
    /// Feedback, follow-ups and grading.
    static var model: String { string(modelKey) ?? fallbackModel }
    /// The model for things only the ACP agent does, whatever the user picked for feedback.
    static var agentModel: String { [model, generateModel].first { !AppleAI.handles($0) } ?? defaultModel }
    static var usesAgent: Bool { !AppleAI.handles(model) || !AppleAI.handles(generateModel) }

    /// The model menus used to keep their own choice, which silently overrode Settings.
    static func migratePicks() {
        let d = UserDefaults.standard
        for (old, new) in [("ai.model.feedback", modelKey), ("ai.model.generate", generateModelKey)] {
            if let v = string(old) { d.set(v, forKey: new) }
            d.removeObject(forKey: old)
        }
    }
    static var generateModel: String { string(generateModelKey) ?? model }
    static var thinkingLevel: String { string(thinkingKey) ?? defaultThinking }
    static var arguments: [String] {
        if let a = string(argsKey) { return a.split(separator: " ").map(String.init) }
        // Zed launches its Antigravity binary in ACP mode; a custom command gets no defaults.
        return string(commandKey) == nil && command?.lastPathComponent == "antigravity" ? ["acp", "--process-per-session"] : []
    }

    /// The configured executable, or Zed's Antigravity install (newest version).
    static var command: URL? {
        if let c = string(commandKey) { return URL(fileURLWithPath: (c as NSString).expandingTildeInPath) }
        return zedAntigravity()
    }

    static func zedAntigravity() -> URL? {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Zed/external_agents/registry/antigravity-acp")
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return nil }
        let candidates = names.filter { $0.hasPrefix("v_") && !$0.hasSuffix(".lease") }
            .flatMap { name in
                // Antigravity 1.5.32 renamed the executable; older installs ship the .par.
                ["antigravity", "agy_acp_server.par"].map { root.appendingPathComponent(name).appendingPathComponent($0) }
            }
            .filter { fm.isExecutableFile(atPath: $0.path) }
        func mtime(_ u: URL) -> Date {
            (try? fm.attributesOfItem(atPath: u.deletingLastPathComponent().path)[.modificationDate] as? Date) ?? .distantPast
        }
        return candidates.max { mtime($0) < mtime($1) }
    }
}

/// Runs prompts on the chosen model: Apple's on-device one (see AppleAI) or an ACP agent's.
/// One long-lived ACP agent process; sessions are kept alive for follow-up prompts and
/// closed after 30 minutes idle. Port of quiz-app's server/aiBridge.ts.
@Observable
final class AIService {
    private(set) var agentModels: [ModelInfo] = []
    private(set) var modelsLoading = false
    /// Everything the user can pick: Apple's model plus what the agent offers.
    var models: [ModelInfo] { (AppleAI.available ? [AppleAI.info] : []) + agentModels }
    private(set) var usage: Usage?
    private(set) var usageError: String?
    private(set) var usageLoading = false
    /// Bumped when the config changes so views re-read it.
    private(set) var configVersion = 0

    @ObservationIgnored private var connection: ACPConnection?
    @ObservationIgnored private var ready: Task<ACPConnection, Error>?
    @ObservationIgnored private var sessions: [String: Entry] = [:]
    @ObservationIgnored private var appleSessions: [String: (session: LanguageModelSession, lastUsed: Date)] = [:]
    @ObservationIgnored private var listeners: [String: (AgentUpdate) -> Void] = [:]
    @ObservationIgnored private var modelsTask: Task<[ModelInfo], Error>?
    @ObservationIgnored private var sweeper: Timer?

    private struct Entry {
        weak var conn: ACPConnection?
        var lastUsed: Date
        var busy: Bool
        var model: String?
    }

    private static let sessionTTL: TimeInterval = 30 * 60
    private let cwd = FileManager.default.temporaryDirectory.appendingPathComponent("quiz-app-ai", isDirectory: true)

    init() {
        AIConfig.migratePicks()
        sweeper = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sweep() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.connection?.terminate() }
        }
    }

    var command: URL? { _ = configVersion; return AIConfig.command }
    var agentAvailable: Bool { _ = configVersion; return AIConfig.agentAvailable }
    /// Any model can run. Use `available(_:)` when the model is known.
    var available: Bool { AppleAI.available || agentAvailable }
    func available(_ model: String) -> Bool { AppleAI.handles(model) ? AppleAI.available : agentAvailable }

    /// What to tell the user when `model` can't run.
    func unavailableReason(_ model: String) -> String {
        AppleAI.handles(model)
            ? "Apple's on-device model can't run: \(AppleAI.status). Pick another model in Settings (⌘,)."
            : "No ACP agent found. Install Google Antigravity from Zed's ACP registry, set the agent command, or pick Apple's on-device model in Settings (⌘,)."
    }

    /// The configured model, unless the agent no longer offers it.
    func effective(_ model: String) -> String {
        if AppleAI.handles(model) || agentModels.isEmpty || agentModels.contains(where: { $0.id == model }) { return model }
        return agentModels.contains { $0.id == AIConfig.defaultModel } ? AIConfig.defaultModel : agentModels[0].id
    }
    var agentName: String? { command?.lastPathComponent }
    var busy: Bool { sessions.values.contains { $0.busy } }

    /// Restarts the agent with the new settings on next use.
    func configChanged() {
        configVersion += 1
        restart()
    }

    func restart() {
        connection?.terminate()
        reset("restart")
        agentModels = []
        modelsTask = nil
        usage = nil
    }

    private func reset(_ reason: String) {
        connection = nil
        ready = nil
        sessions.removeAll()
        listeners.removeAll()
    }

    private func start() async throws -> ACPConnection {
        guard let command else {
            throw ACPError(message: "No ACP agent configured. Install Google Antigravity from Zed's ACP registry, or set the agent command in Settings.")
        }
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        let conn = try ACPConnection(command: command, arguments: AIConfig.arguments, cwd: cwd)
        conn.onUpdate = { [weak self] sid, update in
            guard let listener = self?.listeners[sid] else { return }
            switch update["sessionUpdate"] as? String {
            case "agent_message_chunk":
                if let c = update["content"] as? [String: Any], c["type"] as? String == "text", let t = c["text"] as? String {
                    listener(.text(t))
                }
            case "agent_thought_chunk": listener(.thought)
            default: break
            }
        }
        conn.onExit = { [weak self, weak conn] reason in
            guard let self, self.connection === conn else { return }
            print("[ai] \(reason)")
            self.reset(reason)
        }
        connection = conn
        do {
            _ = try await conn.request("initialize", [
                "protocolVersion": 1,
                "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false],
                "clientInfo": ["name": "quiz-app", "version": "1.0.0"],
            ])
        } catch {
            conn.terminate()
            throw error
        }
        return conn
    }

    private func conn() async throws -> ACPConnection {
        if let ready { return try await ready.value }
        let task = Task { try await self.start() }
        ready = task
        do {
            return try await task.value
        } catch {
            if ready == task { reset("start failed: \(error.localizedDescription)") }
            throw error
        }
    }

    /// Runs a prompt. Without `sessionId` a new session is created; with it, the conversation
    /// continues in that session (follow-ups). Returns the stop reason.
    @discardableResult
    func prompt(
        _ text: String,
        sessionId existing: String? = nil,
        model: String? = nil,
        onSession: ((String) -> Void)? = nil,
        onUpdate: @escaping (AgentUpdate) -> Void
    ) async throws -> String {
        let target = model ?? AIConfig.model
        if AppleAI.handles(target) {
            return try await applePrompt(text, sessionId: existing, onSession: onSession, onUpdate: onUpdate)
        }
        let started = Date.now
        var firstToken: Double?
        let conn = try await conn()
        let sessionId: String

        if let existing {
            guard var s = sessions[existing], s.conn === conn else { throw SessionExpiredError() }
            if s.busy { throw ACPError(message: "This conversation is still answering.") }
            // Model switched mid-conversation: apply it to the same session.
            if let model, model != s.model {
                _ = try await conn.request("session/set_config_option", ["sessionId": existing, "configId": "model", "value": model])
                s.model = model
                sessions[existing] = s
            }
            sessionId = existing
        } else {
            let session = try await conn.request("session/new", ["cwd": cwd.path, "mcpServers": [Any]()])
            guard let sid = session["sessionId"] as? String else { throw ACPError(message: "The agent did not return a session.") }
            sessionId = sid
            let options = session["configOptions"] as? [[String: Any]] ?? []
            func setOption(_ id: String, _ value: String) async throws {
                guard let opt = options.first(where: { $0["id"] as? String == id }),
                      opt["currentValue"] as? String != value else { return }
                _ = try await conn.request("session/set_config_option", ["sessionId": sid, "configId": id, "value": value])
            }
            let m = target
            try await setOption("model", m)
            // Antigravity 1.5.32 renamed `thinking_level`; setOption skips the absent one.
            try await setOption("thought_level", AIConfig.thinkingLevel)
            try await setOption("thinking_level", AIConfig.thinkingLevel)
            sessions[sid] = Entry(conn: conn, lastUsed: .now, busy: false, model: m)
        }
        onSession?(sessionId)

        sessions[sessionId]?.busy = true
        listeners[sessionId] = { u in
            if case .text = u, firstToken == nil { firstToken = Date.now.timeIntervalSince(started) }
            onUpdate(u)
        }
        defer {
            listeners[sessionId] = nil
            sessions[sessionId]?.busy = false
            sessions[sessionId]?.lastUsed = .now
        }
        let result = try await withTaskCancellationHandler {
            try await conn.request("session/prompt", ["sessionId": sessionId, "prompt": [["type": "text", "text": text]]])
        } onCancel: {
            Task { @MainActor in conn.notify("session/cancel", ["sessionId": sessionId]) }
        }
        try Task.checkCancellation()
        onUpdate(.stats(RunStats(seconds: Date.now.timeIntervalSince(started), firstTokenSec: firstToken)))
        return result["stopReason"] as? String ?? "end_turn"
    }

    private func applePrompt(
        _ text: String, sessionId existing: String?, onSession: ((String) -> Void)?, onUpdate: (AgentUpdate) -> Void
    ) async throws -> String {
        let started = Date.now
        let sid = existing ?? "apple-\(UUID().uuidString)"
        let session: LanguageModelSession
        if existing != nil {
            // Also the case when the conversation started on an agent model.
            guard let s = appleSessions[sid] else { throw SessionExpiredError() }
            if s.session.isResponding { throw ACPError(message: "This conversation is still answering.") }
            session = s.session
        } else {
            session = try AppleAI.session(AppleAI.tutor)
        }
        appleSessions[sid] = (session, .now)
        onSession?(sid)
        onUpdate(.thought)

        var stats = RunStats()
        var sent = ""
        let before = session.usage.output.totalTokenCount
        do {
            for try await snapshot in session.streamResponse(to: text, options: GenerationOptions(maximumResponseTokens: 1200)) {
                // Snapshots are cumulative.
                let full = snapshot.content
                guard full.count > sent.count, full.hasPrefix(sent) else { continue }
                if stats.firstTokenSec == nil { stats.firstTokenSec = Date.now.timeIntervalSince(started) }
                onUpdate(.text(String(full.dropFirst(sent.count))))
                sent = full
            }
        } catch where AppleAI.isContextOverflow(error) {
            appleSessions[sid] = nil
            // Long conversation: the caller rebuilds a shorter one.
            if existing != nil && sent.isEmpty { throw SessionExpiredError() }
            throw ACPError(message: "The conversation no longer fits in the on-device model's context (\(AppleAI.model.contextSize) tokens). Regenerate the analysis or pick another model.")
        }
        try Task.checkCancellation()
        appleSessions[sid]?.lastUsed = .now
        stats.seconds = Date.now.timeIntervalSince(started)
        stats.outputTokens = session.usage.output.totalTokenCount - before
        onUpdate(.stats(stats))
        return "end_turn"
    }

    func close(_ sessionId: String) {
        if appleSessions.removeValue(forKey: sessionId) != nil { return }
        guard let s = sessions.removeValue(forKey: sessionId), let conn = s.conn else { return }
        Task { _ = try? await conn.request("session/close", ["sessionId": sessionId]) }
    }

    private func sweep() {
        let now = Date.now
        for (id, s) in sessions where !s.busy && now.timeIntervalSince(s.lastUsed) > Self.sessionTTL {
            close(id)
        }
        for (id, s) in appleSessions where !s.session.isResponding && now.timeIntervalSince(s.lastUsed) > Self.sessionTTL {
            appleSessions[id] = nil
        }
    }

    // MARK: - Models

    /// Models the agent offers (its `model` config option), read from a throwaway session.
    func loadModels() async {
        guard agentAvailable, agentModels.isEmpty else { return }
        modelsLoading = true
        defer { modelsLoading = false }
        if modelsTask == nil {
            modelsTask = Task {
                let conn = try await self.conn()
                let session = try await conn.request("session/new", ["cwd": self.cwd.path, "mcpServers": [Any]()])
                if let sid = session["sessionId"] as? String {
                    Task { _ = try? await conn.request("session/close", ["sessionId": sid]) }
                }
                let opt = (session["configOptions"] as? [[String: Any]])?.first { $0["id"] as? String == "model" }
                let options = opt?["options"] as? [[String: Any]] ?? []
                return options.compactMap { o in
                    (o["value"] as? String).map { ModelInfo(id: $0, name: o["name"] as? String ?? $0) }
                }
            }
        }
        do {
            agentModels = try await modelsTask!.value
        } catch {
            modelsTask = nil
        }
    }

    // MARK: - Usage

    /// Runs the agent's local `/usage` slash command (no model call) and parses it.
    func loadUsage(force: Bool = false) async {
        guard agentAvailable, !usageLoading else { return }
        if !force, let usage, Date.now.timeIntervalSince(usage.fetchedAt) < 60 { return }
        usageLoading = true
        usageError = nil
        defer { usageLoading = false }
        var raw = ""
        var sid: String?
        let work = Task {
            try await self.prompt("/usage", model: AIConfig.agentModel, onSession: { sid = $0 }) { u in
                if case .text(let t) = u { raw += t }
            }
        }
        let timer = Task {
            try await Task.sleep(for: .seconds(30))
            work.cancel()
        }
        do {
            _ = try await work.value
            usage = Usage(groups: UsageParser.parse(raw), raw: raw, fetchedAt: .now)
        } catch {
            usageError = work.isCancelled ? "timed out" : error.localizedDescription
        }
        timer.cancel()
        if let sid { close(sid) }
    }
}
