import Foundation

/// One `open` answer to grade.
struct OpenItem {
    var b: BankQuestion
    var answer: String
}

extension Prompts {
    /// Grades written answers. Ids are `q1`, `q2`… (positions in `items`) so the reply is easy to map back.
    static func gradeOpen(_ items: [OpenItem]) -> String {
        let questions: [JSONValue] = items.enumerated().map { i, it in
            let q = it.b.q
            var o: [(String, JSONValue)] = [("id", .string("q\(i + 1)")), ("category", .string(q.category))]
            o.append(("prompt", .string(q.prompt)))
            if let code = q.code { o.append(("code", .string(code.content))) }
            if let max = q.maxWords { o.append(("maxWords", .int(max))) }
            o.append(("referenceAnswer", .string(q.sampleAnswer ?? "")))
            if let k = q.keyPoints, !k.isEmpty { o.append(("keyPoints", .strings(k))) }
            o.append(("studentAnswer", .string(it.answer)))
            o.append(("studentWordCount", .int(Words.count(it.answer))))
            return .object(o)
        }
        let data = JSONValue.object([("questions", .array(questions))]).serialized(indent: 1)

        return """
        You are a senior software engineer grading the written part of a technical assessment. The student is a Spanish-speaking developer practicing how to explain code in English, like in real hiring tests (e.g. "Describe what this code does and what it prints, max 60 words").

        Everything you need is in the JSON below: do not use tools, read files or browse.

        # How to grade each answer
        Decide whether the answer would be accepted by a human reviewer in a real assessment.
        - `correct`: technically accurate and it answers everything the prompt asks (e.g. both the purpose AND the output, or both the error AND the fix). It covers the `keyPoints` in any wording. Grammar mistakes do NOT make it incorrect as long as the meaning is clear.
        - `partial`: right direction but it misses something the prompt asks for, is vague, or has a minor technical inaccuracy.
        - `incorrect`: wrong output/behavior, a wrong technical claim, off-topic, or the English is so unclear that the reviewer can't tell what they mean.
        - The `referenceAnswer` is one good answer, not the only one: accept any accurate explanation. Do not require exact values or names the prompt doesn't ask for.
        - If `studentWordCount` exceeds `maxWords`, mention it in `feedback`, but don't fail the answer only for that.
        - `score`: 0–100, consistent with the verdict (correct ≥ 80, partial 40–79, incorrect < 40).

        # Output
        Reply with ONE fenced ```json block and nothing else, with this exact shape:

        ```json
        {
          "reviews": [
            {
              "id": "q1",
              "verdict": "correct | partial | incorrect",
              "score": 85,
              "feedback": "…",
              "english": "…",
              "improved": "…"
            }
          ]
        }
        ```

        - One review per question, same ids.
        - `feedback` (Spanish, Markdown, 1–3 short sentences, use "tú"): what is right, what is missing or wrong technically. Be specific.
        - `english` (Spanish, Markdown): the most important English mistakes as bullets `- "lo que escribí" → "corrección" — por qué` (max 4: grammar, wrong word, unnatural phrasing, missing articles). If the English is fine, a short line saying so.
        - `improved` (English): the student's own answer rewritten so it is correct, clear and natural, keeping their ideas and staying within `maxWords`. If the answer is empty or completely wrong, write a good answer instead.
        - No emojis.

        ```json
        \(data)
        ```

        """
    }
}

extension AIService {
    /// Grades `open` answers in one prompt. Returns reviews keyed by `BankQuestion.key`.
    func gradeOpen(_ items: [OpenItem], model: String? = nil) async throws -> [String: OpenReview] {
        guard !items.isEmpty else { return [:] }
        let model = effective(model ?? AIConfig.model)
        if AppleAI.handles(model) { return try await appleGradeOpen(items) }
        var sessionId: String?
        defer { if let sessionId { close(sessionId) } }
        var next = Prompts.gradeOpen(items)
        var attempt = 0
        while true {
            var out = ""
            try await prompt(next, sessionId: sessionId, model: model, onSession: { sessionId = $0 }) { u in
                if case .text(let t) = u { out += t }
            }
            try Task.checkCancellation()
            switch Self.parseReviews(out, count: items.count) {
            case .success(let byIndex):
                var result: [String: OpenReview] = [:]
                for (i, r) in byIndex { result[items[i].b.key] = r }
                return result
            case .failure(let e):
                if attempt >= 1 { throw ACPError(message: "The agent's grading could not be read: \(e.message)") }
                attempt += 1
                next = "Your reply could not be parsed (\(e.message)). Return ONLY the JSON object with `reviews` for every id, as one fenced ```json block."
            }
        }
    }

    /// Parses `{ reviews: [...] }` into reviews keyed by item index.
    static func parseReviews(_ text: String, count: Int) -> Result<[Int: OpenReview], Validation.ExtractError> {
        let obj: Any
        switch Validation.extractJSON(text) {
        case .success(let v): obj = v
        case .failure(let e): return .failure(e)
        }
        guard let list = (obj as? [String: Any])?["reviews"] as? [[String: Any]] else {
            return .failure(.init(message: "missing `reviews` array"))
        }
        var out: [Int: OpenReview] = [:]
        for r in list {
            guard let id = r["id"] as? String, id.hasPrefix("q"), let n = Int(id.dropFirst()), (1...count).contains(n),
                  let v = (r["verdict"] as? String).flatMap({ OpenReview.Verdict(rawValue: $0.lowercased().trimmingCharacters(in: .whitespaces)) })
            else { continue }
            func str(_ k: String) -> String? {
                (r[k] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            }
            out[n - 1] = OpenReview(verdict: v, score: (r["score"] as? NSNumber)?.intValue,
                                    feedback: str("feedback") ?? "", english: str("english"), improved: str("improved"))
        }
        if out.count < count { return .failure(.init(message: "got \(out.count) of \(count) reviews")) }
        return .success(out)
    }
}
