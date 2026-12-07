import Foundation

struct ScoreLine: Codable, Hashable {
    var correct = 0
    var total = 0
    var ratio: Double { total == 0 ? 0 : Double(correct) / Double(total) }
}

struct Summary {
    var total = ScoreLine()
    /// Insertion-ordered (first appearance in the session).
    var byCategory: [(String, ScoreLine)] = []
    var byTag: [(String, ScoreLine)] = []
}

enum Grading {
    /// JS-style regex flags mapped to NSRegularExpression (i, m, s; g/u/y are no-ops here).
    static func makeRegex(_ pattern: String, flags: String?) -> NSRegularExpression? {
        var opts: NSRegularExpression.Options = []
        for f in flags ?? "" {
            switch f {
            case "i": opts.insert(.caseInsensitive)
            case "m": opts.insert(.anchorsMatchLines)
            case "s": opts.insert(.dotMatchesLineSeparators)
            default: break
            }
        }
        return try? NSRegularExpression(pattern: pattern, options: opts)
    }

    static func runCheck(_ code: String, _ c: Check) -> Bool {
        switch c.type {
        case .contains: return code.contains(c.value ?? "")
        case .notContains: return !code.contains(c.value ?? "")
        case .regex:
            guard let re = makeRegex(c.pattern ?? "", flags: c.flags) else { return false }
            return re.firstMatch(in: code, range: NSRange(code.startIndex..., in: code)) != nil
        }
    }

    static func describe(_ c: Check) -> String {
        if let m = c.message { return m }
        switch c.type {
        case .contains: return "debe contener `\(c.value ?? "")`"
        case .notContains: return "no debe contener `\(c.value ?? "")`"
        case .regex: return "debe coincidir con /\(c.pattern ?? "")/\(c.flags ?? "")"
        }
    }

    static func grade(_ b: BankQuestion, _ a: AnswerState?) -> QuestionResult {
        let q = b.q
        if q.isCodeFix {
            let code = a?.code ?? q.starterCode
            let failed = (q.checks ?? []).filter { !runCheck(code, $0) }.map { describe($0) }
            let ok = failed.isEmpty
            return QuestionResult(key: b.key, correct: ok, autoCorrect: ok, overridden: false,
                                  failedChecks: failed, answered: code != q.starterCode)
        }
        if q.isOpen {
            let answered = !(a?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return QuestionResult(key: b.key, correct: false, autoCorrect: false, overridden: false,
                                  failedChecks: [], answered: answered, pendingAI: answered)
        }
        let selected = a?.selected ?? []
        let ok = Set(selected) == Set(q.answerIds) && selected.count == q.answerIds.count
        return QuestionResult(key: b.key, correct: ok, autoCorrect: ok, overridden: false,
                              failedChecks: [], answered: !selected.isEmpty)
    }

    static func summarize(_ questions: [BankQuestion], _ results: [String: QuestionResult]) -> Summary {
        var s = Summary()
        func bump(_ list: inout [(String, ScoreLine)], _ k: String, _ ok: Bool) {
            if let i = list.firstIndex(where: { $0.0 == k }) {
                list[i].1.total += 1
                if ok { list[i].1.correct += 1 }
            } else {
                list.append((k, ScoreLine(correct: ok ? 1 : 0, total: 1)))
            }
        }
        for b in questions {
            let ok = results[b.key]?.correct ?? false
            s.total.total += 1
            if ok { s.total.correct += 1 }
            bump(&s.byCategory, b.q.category, ok)
            for t in b.q.tags ?? [] { bump(&s.byTag, t, ok) }
        }
        return s
    }

    /// Applies the AI's verdict to an `open` result. Only `correct` counts as correct; a manual
    /// override made before the review arrived is dropped.
    static func apply(_ review: OpenReview, to r: QuestionResult) -> QuestionResult {
        var next = r
        next.review = review
        next.pendingAI = nil
        next.correct = review.verdict == .correct
        next.autoCorrect = next.correct
        next.overridden = false
        return next
    }
}
