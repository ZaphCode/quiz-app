import Foundation

struct GeneratedPack: Hashable {
    var file: String
    var title: String
    var count: Int
    var repairs: Int
    /// Questions the on-device model could not write.
    var skipped = 0
    var stats: RunStats?
}

enum GenPhase { case generating, thinking, repairing }

extension AIService {
    private static let maxRepairs = 2

    /// Asks the agent for a pack, validates it (schema + code-fix checks), feeds errors back for
    /// up to `maxRepairs` rounds in the same session, then writes it to the quizzes folder.
    func generatePack(
        request: String,
        options: GenerateOptions,
        model: String,
        library: Library,
        onPhase: @escaping (GenPhase, Int) -> Void,
        onChunk: @escaping (String) -> Void,
        onIssues: @escaping ([String], Int) -> Void
    ) async throws -> GeneratedPack {
        if AppleAI.handles(model) {
            return try await appleGeneratePack(request: request, options: options, library: library,
                                               onPhase: onPhase, onChunk: onChunk, onIssues: onIssues)
        }
        let prompt = Prompts.generate(request: request, options: options, existingCategories: library.categories,
                                      schemaGuide: SchemaGuide.text(folder: library.folder))
        let start = Date.now
        var sessionId: String?
        defer { if let sessionId { close(sessionId) } } // one-shot: only needed for the repair rounds
        var next = prompt
        var attempt = 0
        while true {
            onPhase(attempt == 0 ? .generating : .repairing, attempt)
            var out = ""
            let currentAttempt = attempt
            try await self.prompt(next, sessionId: sessionId, model: model,
                                  onSession: { sessionId = $0 }) { u in
                switch u {
                case .text(let t):
                    out += t
                    onChunk(t)
                case .thought: onPhase(.thinking, currentAttempt)
                case .stats: break
                }
            }
            try Task.checkCancellation()

            let errors: [String]
            var parsed: Any?
            switch Validation.extractJSON(out) {
            case .success(let v):
                parsed = v
                errors = Validation.audit(v)
            case .failure(let e):
                errors = [e.message]
            }

            if errors.isEmpty, let parsed {
                var pack = try Validation.decode(parsed)
                if pack.source == nil { pack.source = "generated" }
                let file = try library.save(pack: pack)
                return GeneratedPack(file: file, title: pack.title, count: pack.questions.count, repairs: attempt,
                                     stats: RunStats(seconds: Date.now.timeIntervalSince(start)))
            }
            if attempt >= Self.maxRepairs {
                throw ACPError(message: "The agent could not produce a valid pack after \(Self.maxRepairs) repairs:\n"
                    + errors.prefix(6).joined(separator: "\n"))
            }
            attempt += 1
            onIssues(Array(errors.prefix(10)), attempt)
            next = Validation.repairPrompt(errors)
        }
    }
}
