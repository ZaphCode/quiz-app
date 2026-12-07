import Foundation

/// Compact, agent-friendly snapshot of a finished quiz with the user's answers.
enum ExportResult {
    static func build(_ f: FinishedQuiz) -> JSONValue {
        let session = f.session
        let s = Grading.summarize(session.questions, f.results)
        let settings = session.settings
        func ratio(_ l: ScoreLine) -> JSONValue { .string("\(l.correct)/\(l.total)") }

        var cats: [String] = []
        for b in session.questions where !cats.contains(b.q.category) { cats.append(b.q.category) }

        let timer: JSONValue = switch settings.timerMode {
        case .global: .object([("mode", .string("global")), ("limitSec", .int(settings.globalSec))])
        case .perQuestion: .object([("mode", .string("per-question")), ("defaultLimitSec", .int(settings.perQuestionSec))])
        case .none: .object([("mode", .string("none"))])
        }

        let source = session.origin.kind == .file ? (session.origin.file ?? "") : "\(session.origin.kind.rawValue)-quiz"
        let quiz: JSONValue = .object([
            ("title", .string(session.title)),
            ("source", .string(source)),
            ("categories", .strings(cats)),
            ("feedback", .string(settings.feedback.rawValue)),
            ("timer", timer),
            ("date", .string(Fmt.iso(f.startedAt))),
            ("durationSec", .int(f.durationSec)),
        ])

        var score: [(String, JSONValue)] = [
            ("correct", .int(s.total.correct)),
            ("total", .int(s.total.total)),
            ("percent", .int(s.total.total == 0 ? 0 : Int((s.total.ratio * 100).rounded()))),
            ("byCategory", .object(s.byCategory.map { ($0.0, ratio($0.1)) })),
        ]
        if !s.byTag.isEmpty { score.append(("byTag", .object(s.byTag.map { ($0.0, ratio($0.1)) }))) }

        let questions: [JSONValue] = session.questions.enumerated().map { i, b in
            let q = b.q
            let a = f.answers[b.key]
            let r = f.results[b.key]
            var o: [(String, JSONValue)] = [("n", .int(i + 1)), ("category", .string(q.category))]
            if let tags = q.tags, !tags.isEmpty { o.append(("tags", .strings(tags))) }
            o.append(("type", .string(q.type.rawValue)))
            o.append(("prompt", .string(q.prompt)))
            if let code = q.code, !q.isCodeFix { o.append(("code", .string(code.content))) }
            o.append(("correct", .bool(r?.correct ?? false)))
            o.append(("timeSec", .int(Int(((a?.timeMs ?? 0) / 1000).rounded()))))
            if q.isCodeFix {
                o.append(("language", .string(q.code?.language ?? "")))
                o.append(("originalCode", .string(q.starterCode)))
                o.append(("yourCode", .string(a?.code ?? q.starterCode)))
                o.append(("expectedCode", .string(q.solution ?? "")))
                if let r, !r.answered { o.append(("unanswered", .bool(true))) }
                if let r, !r.failedChecks.isEmpty { o.append(("failedChecks", .strings(r.failedChecks))) }
                if r?.overridden == true { o.append(("gradedManually", .bool(true))) }
            } else if q.isOpen {
                let text = a?.text ?? ""
                o.append(("yourAnswer", .string(text)))
                o.append(("wordCount", .int(Words.count(text))))
                if let m = q.maxWords { o.append(("maxWords", .int(m))) }
                o.append(("sampleAnswer", .string(q.sampleAnswer ?? "")))
                if let k = q.keyPoints, !k.isEmpty { o.append(("keyPoints", .strings(k))) }
                if let r, !r.answered { o.append(("unanswered", .bool(true))) }
                if r?.isPending == true { o.append(("pendingAIGrade", .bool(true))) }
                if let rev = r?.review {
                    o.append(("aiVerdict", .string(rev.verdict.rawValue)))
                    if let sc = rev.score { o.append(("aiScore", .int(sc))) }
                    if !rev.feedback.isEmpty { o.append(("aiFeedback", .string(rev.feedback))) }
                    if let e = rev.english { o.append(("aiEnglishNotes", .string(e))) }
                }
                if r?.overridden == true { o.append(("gradedManually", .bool(true))) }
            } else {
                o.append(("options", .object(q.optionList.map { ($0.id, .string($0.text)) })))
                o.append(("yourAnswer", .strings(a?.selected ?? [])))
                o.append(("correctAnswer", .strings(q.answerIds)))
                if let r, !r.answered { o.append(("unanswered", .bool(true))) }
            }
            return .object(o)
        }

        return .object([("quiz", quiz), ("score", .object(score)), ("questions", .array(questions))])
    }

    static func json(_ f: FinishedQuiz, indent: Int = 2) -> String { build(f).serialized(indent: indent) }

    static func suggestedFileName(_ f: FinishedQuiz) -> String {
        let slug = Validation.slugify(f.session.title)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-ddHHmm"
        df.timeZone = TimeZone(identifier: "UTC")
        return "result-\(slug)-\(df.string(from: f.startedAt)).json"
    }
}
