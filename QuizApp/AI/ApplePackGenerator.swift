import Foundation
import FoundationModels

// The on-device model can't hold SCHEMA.md plus a whole pack in its context, so it only writes the
// content: first a plan (one subtopic per question), then each question in its own session. The app
// builds the JSON: ids, option order, answers and code-fix checks.

@Generable
nonisolated enum PlanDifficulty: String {
    case easy, medium, hard, mixed
}

@Generable
nonisolated struct PackPlan {
    @Guide(description: "Short, specific quiz title in English")
    var title: String
    @Guide(description: "One-line description in English")
    var description: String
    @Guide(description: "Main technology in lowercase kebab-case: go, react, sql, typescript")
    var category: String
    @Guide(description: "Difficulty the request asks for; mixed if it doesn't say")
    var difficulty: PlanDifficulty
    @Guide(description: "Distinct, concrete subtopics, one per question", .maximumCount(30))
    var topics: [String]
}

@Generable
nonisolated struct CodeDraft {
    @Guide(description: "Language id: go, jsx, typescript, sql, python")
    var language: String
    @Guide(description: "The code, without Markdown fences")
    var content: String
}

@Generable
nonisolated struct SingleDraft {
    // Written first so the answer is based on it; not saved in the pack.
    @Guide(description: "One or two true, well-known facts about the subtopic that the question will test")
    var facts: String
    @Guide(description: "The question, in English")
    var prompt: String
    @Guide(description: "Short snippet the question is about, only when it needs one")
    var code: CodeDraft?
    @Guide(description: "The only correct answer, in English, short")
    var correctAnswer: String
    @Guide(description: "Plausible but clearly wrong answers, in English, similar in length to the correct one", .count(3))
    var wrongAnswers: [String]
    @Guide(description: "In Spanish, 2-3 sentences: why the correct answer is right and the others are wrong")
    var explanation: String
}

@Generable
nonisolated struct MultipleDraft {
    // Written first so the answer is based on it; not saved in the pack.
    @Guide(description: "One or two true, well-known facts about the subtopic that the question will test")
    var facts: String
    @Guide(description: "The question, in English, ending with (select all that apply)")
    var prompt: String
    @Guide(description: "Short snippet the question is about, only when it needs one")
    var code: CodeDraft?
    @Guide(description: "Every correct answer, in English, short", .count(2...3))
    var correctAnswers: [String]
    @Guide(description: "Plausible but clearly wrong answers, in English", .count(2...3))
    var wrongAnswers: [String]
    @Guide(description: "In Spanish, 2-3 sentences: why the correct answers are right and the others are wrong")
    var explanation: String
}

@Generable
nonisolated struct CodeFixDraft {
    @Guide(description: "Language id: go, jsx, typescript, sql, python")
    var language: String
    // Correct version first: breaking working code is easier for the model than inventing a bug.
    @Guide(description: "Correct, working snippet of 5-20 lines")
    var fixedCode: String
    @Guide(description: "One realistic bug to introduce in that snippet")
    var bug: String
    @Guide(description: "The same snippet with that bug introduced: at least one line must differ. No comments about the bug")
    var buggyCode: String
    @Guide(description: "In English: what the code should do and what goes wrong, without giving away the fix and without code blocks")
    var prompt: String
    @Guide(description: "In Spanish, 2-3 sentences: what the bug was and why the fix works")
    var explanation: String
}

@Generable
nonisolated struct OpenDraft {
    @Guide(description: "In English: asks to describe what the code does and prints, find an error, or explain a concept")
    var prompt: String
    @Guide(description: "Snippet of at most 15 lines, when the question is about code")
    var code: CodeDraft?
    @Guide(description: "Model answer in natural English, 30-50 words")
    var sampleAnswer: String
    @Guide(description: "Short facts a correct answer must contain, in English", .count(2...4))
    var keyPoints: [String]
}

/// Turns drafts into schema-valid questions.
enum DraftBuilder {
    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .newlines)
        if t.hasPrefix("```") {
            var lines = t.components(separatedBy: "\n")
            lines.removeFirst()
            if lines.last?.hasPrefix("```") ?? false { lines.removeLast() }
            t = lines.joined(separator: "\n")
        }
        return t
    }

    static func code(_ c: CodeDraft?) -> CodeBlock? {
        guard let c else { return nil }
        let content = clean(c.content)
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let language = c.language.trimmingCharacters(in: .whitespaces).lowercased()
        return CodeBlock(language: language.isEmpty ? "text" : language, content: content)
    }

    /// The model sometimes repeats the snippet, fenced, inside the question. That one is the snippet
    /// the question is really about, so it wins over the `code` field.
    static func split(prompt: String, code draft: CodeDraft?) -> (prompt: String, code: CodeBlock?) {
        guard let m = prompt.firstMatch(of: /```([\w-]*)[^\n]*\n([\s\S]*?)\n?```/) else { return (prompt, code(draft)) }
        let language = m.1.isEmpty ? draft?.language ?? "" : String(m.1)
        let text = prompt.replacingCharacters(in: m.range, with: "")
        return (text, code(CodeDraft(language: language, content: String(m.2))) ?? code(draft))
    }

    /// Shuffled options with ids a, b, c…; nil when two options say the same.
    static func options(correct: [String], wrong: [String]) -> (options: [Option], answer: [String])? {
        let all = (correct.map { ($0, true) } + wrong.map { ($0, false) })
            .map { ($0.0.trimmingCharacters(in: .whitespacesAndNewlines), $0.1) }
        let keys = Set(all.map { $0.0.lowercased() })
        guard keys.count == all.count, !keys.contains(""), !correct.isEmpty else { return nil }
        var options: [Option] = []
        var answer: [String] = []
        for (i, (text, ok)) in all.shuffled().enumerated() {
            let id = String(UnicodeScalar(UInt8(97 + i)))
            options.append(Option(id: id, text: text))
            if ok { answer.append(id) }
        }
        return (options, answer)
    }

    /// Whitespace-tolerant checks from what changed between the snippets. More reliable than
    /// asking a small model for regexes; the user can still override the grade by hand.
    static func checks(buggy: String, fixed: String) -> [Check] {
        func lines(_ s: String) -> [String] {
            s.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { l in l.contains { $0.isLetter || $0.isNumber } && !l.hasPrefix("//") && !l.hasPrefix("#") && !l.hasPrefix("--") }
        }
        let before = lines(buggy), after = lines(fixed)
        let added = after.filter { !before.contains($0) }
        if !added.isEmpty {
            return added.prefix(3).map { line in
                let pattern = line.split(whereSeparator: \.isWhitespace)
                    .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "\\s+")
                return Check(type: .regex, pattern: pattern, message: "Se esperaba algo como `\(line)`")
            }
        }
        return before.filter { !after.contains($0) }.prefix(3).map {
            Check(type: .notContains, value: $0, message: "Esta línea sobra: `\($0)`")
        }
    }
}

extension AIService {
    private static let writer = """
    You are an expert technical interviewer who writes practice questions for software developers.
    Only use facts you are certain of. The question must be unambiguous and self-contained. Never reveal the answer in the question.
    Put snippets in the code field, never in the question text. Explanations never mention options by position or letter.
    Questions, answers and code are in English. Explanations are in Spanish.
    """

    /// Used when no style is picked: open-ended scenarios are where the small model gets facts wrong.
    private static let plainStyle = "direct: test one concrete, well-documented behavior (what happens, what it prints, which statement is true). No business scenarios and no matters of opinion."

    func appleGeneratePack(
        request: String,
        options o: GenerateOptions,
        library: Library,
        onPhase: (GenPhase, Int) -> Void,
        onChunk: (String) -> Void,
        onIssues: ([String], Int) -> Void
    ) async throws -> GeneratedPack {
        let start = Date.now
        var stats = RunStats()
        var retries = 0
        let count = min(max(o.count ?? GenerateOptions.count(in: request) ?? 10, 1), 30)

        onPhase(.thinking, 0)
        let planned = try await Self.appleRetry { _ in
            try await AppleAI.session("You plan practice quizzes for software developers.").respond(to: """
            Plan a quiz with exactly \(count) questions, with \(count) distinct subtopics.
            \(o.category.map { "Category: \($0)." } ?? "Existing categories, reuse one if it fits: \(library.categories.prefix(20).joined(separator: ", ")).")

            Request: \(request)
            """, generating: PackPlan.self, options: GenerationOptions(maximumResponseTokens: 1500))
        }
        stats.add(planned.usage)
        let plan = planned.content
        let category = o.category ?? Validation.slugify(plan.category)
        let topics = plan.topics.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let types = Self.typeSequence(o.types, count: count)
        let difficulties = Self.difficulties(o.difficulty ?? GenDifficulty(rawValue: plan.difficulty.rawValue) ?? .mixed, count: count)

        onPhase(.generating, 0)
        var questions: [Question] = []
        var issues: [String] = []
        for i in 0..<count {
            let topic = topics.isEmpty ? request : topics[i % topics.count]
            var failure = ""
            for attempt in 0..<3 {
                try Task.checkCancellation()
                do {
                    let (draft, usage) = try await appleQuestion(
                        type: types[i], topic: topic, request: request, difficulty: difficulties[i],
                        style: o.style, avoid: questions.suffix(6).map(\.prompt))
                    stats.add(usage)
                    guard var q = draft else { failure = "the draft was not usable"; retries += 1; continue }
                    q.id = "q\(questions.count + 1)"
                    q.category = category
                    q.difficulty = difficulties[i].rawValue
                    q.tags = [Validation.slugify(topic)]
                    if questions.contains(where: { $0.prompt == q.prompt && $0.code == q.code }) {
                        failure = "repeated question"; retries += 1; continue
                    }
                    let json = QuizFile(title: plan.title, questions: [q]).orderedJSON().serialized()
                    let errors = Validation.audit(try JSONSerialization.jsonObject(with: Data(json.utf8)))
                    if let e = errors.first { failure = e; retries += 1; continue }
                    questions.append(q)
                    onChunk(json + "\n")
                    failure = ""
                    break
                } catch where AppleAI.isRetryable(error) {
                    try Task.checkCancellation()
                    failure = error.localizedDescription
                    if attempt < 2 { retries += 1 }
                }
            }
            if !failure.isEmpty {
                issues.append("Skipped question \(i + 1) (\(topic)): \(failure)")
                onIssues(issues, 0)
            }
        }
        guard !questions.isEmpty else {
            throw ACPError(message: "The on-device model could not write any valid question:\n" + issues.prefix(6).joined(separator: "\n"))
        }
        let title = plan.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let pack = QuizFile(title: title.isEmpty ? "On-device quiz" : title, description: plan.description,
                            source: "generated", questions: questions)
        let file = try library.save(pack: pack)
        stats.seconds = Date.now.timeIntervalSince(start)
        return GeneratedPack(file: file, title: pack.title, count: questions.count, repairs: retries, skipped: issues.count, stats: stats)
    }

    /// Same defaults as the agent prompt: mostly `single` and `multiple`; about 20% `code-fix`
    /// when it is picked along with others.
    static func typeSequence(_ picked: [GenQuestionType]?, count: Int) -> [GenQuestionType] {
        let types = picked.flatMap { $0.isEmpty ? nil : $0 } ?? [.single, .single, .multiple]
        let others = types.filter { $0 != .codeFix }
        guard types.contains(.codeFix), !others.isEmpty else { return (0..<count).map { types[$0 % types.count] } }
        var n = 0
        return (0..<count).map { i in
            if i % 5 == 2 { return .codeFix }
            defer { n += 1 }
            return others[n % others.count]
        }
    }

    static func difficulties(_ d: GenDifficulty, count: Int) -> [GenDifficulty] {
        guard d == .mixed else { return Array(repeating: d, count: count) }
        let cycle: [GenDifficulty] = [.easy, .medium, .medium, .hard, .medium, .easy, .medium, .hard, .medium, .easy]
        return (0..<count).map { cycle[$0 % cycle.count] }
    }

    /// Writes one question. The question is nil when the draft can't become a valid one.
    private func appleQuestion(
        type: GenQuestionType, topic: String, request: String, difficulty: GenDifficulty, style: GenStyle?, avoid: [String]
    ) async throws -> (Question?, LanguageModelSession.Usage) {
        let kind = switch type {
        case .single: "a multiple-choice question with exactly one correct answer"
        case .multiple: "a question with several correct answers"
        case .codeFix: "a code-fix exercise: a short snippet with one bug that the student must repair"
        case .open: "a question the student answers in writing, in English"
        }
        var prompt = """
        Write \(kind).
        Subtopic: \(topic)
        Difficulty: \(difficulty.rawValue)
        Style: \(style?.instruction ?? Self.plainStyle)
        It belongs to a quiz requested like this: \(request)
        """
        if !avoid.isEmpty {
            prompt += "\n\nAlready asked, write something different:\n" + avoid.map { "- \($0.prefix(120))" }.joined(separator: "\n")
        }
        let session = try AppleAI.session(Self.writer)
        let options = GenerationOptions(maximumResponseTokens: 1500)
        func question(_ t: QuestionType, _ prompt: String, _ code: CodeDraft?) -> Question {
            let (text, block) = DraftBuilder.split(prompt: prompt, code: code)
            return Question(id: "q", type: t, category: "general", prompt: text.trimmingCharacters(in: .whitespacesAndNewlines), code: block)
        }

        switch type {
        case .single:
            let r = try await session.respond(to: prompt, generating: SingleDraft.self, options: options)
            let d = r.content
            guard let opts = DraftBuilder.options(correct: [d.correctAnswer], wrong: d.wrongAnswers) else { return (nil, r.usage) }
            var q = question(.single, d.prompt, d.code)
            (q.options, q.answer) = (opts.options, opts.answer)
            q.explanation = d.explanation
            return (q, r.usage)
        case .multiple:
            let r = try await session.respond(to: prompt, generating: MultipleDraft.self, options: options)
            let d = r.content
            guard let opts = DraftBuilder.options(correct: d.correctAnswers, wrong: d.wrongAnswers) else { return (nil, r.usage) }
            var q = question(.multiple, d.prompt, d.code)
            (q.options, q.answer) = (opts.options, opts.answer)
            q.explanation = d.explanation
            return (q, r.usage)
        case .codeFix:
            let r = try await session.respond(to: prompt, generating: CodeFixDraft.self, options: options)
            let d = r.content
            let buggy = DraftBuilder.clean(d.buggyCode), fixed = DraftBuilder.clean(d.fixedCode)
            let checks = DraftBuilder.checks(buggy: buggy, fixed: fixed)
            guard !checks.isEmpty else { return (nil, r.usage) }
            var q = question(.codeFix, d.prompt, nil)
            q.code = DraftBuilder.code(CodeDraft(language: d.language, content: buggy))
            q.solution = fixed
            q.checks = checks
            q.timeLimitSec = 240
            q.explanation = d.explanation
            return (q, r.usage)
        case .open:
            let r = try await session.respond(to: prompt, generating: OpenDraft.self, options: options)
            let d = r.content
            var q = question(.open, d.prompt, d.code)
            q.sampleAnswer = d.sampleAnswer
            q.keyPoints = d.keyPoints
            q.maxWords = max(60, (Words.count(d.sampleAnswer) + 9) / 10 * 10)
            q.timeLimitSec = 240
            return (q, r.usage)
        }
    }
}
