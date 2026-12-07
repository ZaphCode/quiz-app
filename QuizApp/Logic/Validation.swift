import Foundation

/// Ports quiz-app's validate.ts / audit.ts. Error strings are kept identical so the agent's
/// repair prompts read the same.
enum Validation {
    private static func isStr(_ v: Any?) -> Bool {
        guard let s = v as? String else { return false }
        return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func isNumber(_ v: Any?) -> Bool {
        guard let n = v as? NSNumber else { return false }
        return CFGetTypeID(n) != CFBooleanGetTypeID()
    }

    /// Human-readable errors. Empty list = valid.
    static func validate(_ data: Any) -> [String] {
        var errs: [String] = []
        guard let root = data as? [String: Any] else { return ["root must be an object"] }
        if !isStr(root["title"]) { errs.append("title: required string") }
        guard let questions = root["questions"] as? [Any], !questions.isEmpty else {
            errs.append("questions: required non-empty array")
            return errs
        }

        var ids = Set<String>()
        for (i, raw) in questions.enumerated() {
            let q = raw as? [String: Any]
            let idSuffix = (q.flatMap { isStr($0["id"]) ? " (\($0["id"] as! String))" : nil }) ?? ""
            func at(_ m: String) { errs.append("questions[\(i)]\(idSuffix): \(m)") }
            guard let q else { at("must be an object"); continue }

            if !isStr(q["id"]) { at("id: required string") }
            else if let id = q["id"] as? String {
                if ids.contains(id) { at("id: duplicated \"\(id)\"") } else { ids.insert(id) }
            }

            if !isStr(q["category"]) { at("category: required string") }
            if let tags = q["tags"], !((tags as? [Any])?.allSatisfy({ isStr($0) }) ?? false) { at("tags: must be string[]") }
            if let d = q["difficulty"], !["easy", "medium", "hard"].contains(d as? String ?? "") {
                at("difficulty: easy | medium | hard")
            }
            if !isStr(q["prompt"]) { at("prompt: required string") }
            if let e = q["explanation"], !(e is String) { at("explanation: must be string") }
            if let t = q["timeLimitSec"], !(isNumber(t) && (t as! NSNumber).doubleValue > 0) {
                at("timeLimitSec: positive number")
            }

            func codeOk(_ c: Any?) -> Bool {
                guard let c = c as? [String: Any] else { return false }
                return isStr(c["language"]) && c["content"] is String
            }
            if let c = q["code"], !codeOk(c) { at("code: { language, content }") }

            let type = q["type"] as? String
            if type == "single" || type == "multiple" {
                guard let options = q["options"] as? [Any], options.count >= 2 else { at("options: at least 2"); continue }
                var optIds = Set<String>()
                for (j, o) in options.enumerated() {
                    guard let o = o as? [String: Any], isStr(o["id"]), o["text"] is String else {
                        at("options[\(j)]: { id, text }"); continue
                    }
                    let oid = o["id"] as! String
                    if optIds.contains(oid) { at("options[\(j)]: duplicated id \"\(oid)\"") } else { optIds.insert(oid) }
                }
                guard let answer = q["answer"] as? [Any], !answer.isEmpty else { at("answer: non-empty string[]"); continue }
                for a in answer where !optIds.contains(a as? String ?? "\u{0}") {
                    at("answer: \"\(a)\" is not an option id")
                }
                if type == "single" && answer.count != 1 { at("answer: single needs exactly 1 id") }
            } else if type == "code-fix" {
                if !codeOk(q["code"]) { at("code: required { language, content } (the editable snippet)") }
                if !(q["solution"] is String) { at("solution: required string") }
                guard let checks = q["checks"] as? [Any], !checks.isEmpty else { at("checks: non-empty array"); continue }
                for (j, c) in checks.enumerated() {
                    guard let c = c as? [String: Any] else { at("checks[\(j)]: object"); continue }
                    let ct = c["type"] as? String
                    if ct == "contains" || ct == "notContains" {
                        if !isStr(c["value"]) { at("checks[\(j)]: value required") }
                    } else if ct == "regex" {
                        if !isStr(c["pattern"]) { at("checks[\(j)]: pattern required") }
                        else if Grading.makeRegex(c["pattern"] as! String, flags: c["flags"] as? String) == nil {
                            at("checks[\(j)]: invalid regex")
                        }
                    } else {
                        at("checks[\(j)]: type must be contains | notContains | regex")
                    }
                }
            } else if type == "open" {
                if !isStr(q["sampleAnswer"]) { at("sampleAnswer: required string (a model answer in English)") }
                if let k = q["keyPoints"], !((k as? [Any])?.allSatisfy({ isStr($0) }) ?? false) { at("keyPoints: must be string[]") }
                if let m = q["maxWords"], !(isNumber(m) && (m as! NSNumber).doubleValue >= 1
                    && (m as! NSNumber).doubleValue == (m as! NSNumber).doubleValue.rounded()) {
                    at("maxWords: positive integer")
                }
            } else {
                at("type: single | multiple | code-fix | open")
            }
        }
        return errs
    }

    /// Schema validation plus code-fix sanity (the solution passes every check, the starter
    /// snippet fails at least one).
    static func audit(_ data: Any) -> [String] {
        var errors = validate(data)
        if !errors.isEmpty { return errors }
        guard let quiz = try? decode(data) else { return ["could not decode the pack"] }
        for q in quiz.questions where q.isOpen {
            if let max = q.maxWords, let sample = q.sampleAnswer, Words.count(sample) > max {
                errors.append("questions (\(q.id)): sampleAnswer has \(Words.count(sample)) words, over maxWords (\(max)). Shorten it or raise maxWords.")
            }
        }
        for q in quiz.questions where q.isCodeFix {
            let checks = q.checks ?? []
            for c in checks where !Grading.runCheck(q.solution ?? "", c) {
                errors.append("questions (\(q.id)): solution fails check \(describeJSON(c)). Fix the check or the solution.")
            }
            if checks.allSatisfy({ Grading.runCheck(q.starterCode, $0) }) {
                errors.append("questions (\(q.id)): the starter code already passes every check, so it would be graded correct untouched. Add a check the starter fails.")
            }
        }
        return errors
    }

    static func decode(_ data: Any) throws -> QuizFile {
        let json = try JSONSerialization.data(withJSONObject: data)
        return try JSONDecoder().decode(QuizFile.self, from: json)
    }

    private static func describeJSON(_ c: Check) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? enc.encode(c)).flatMap { String(data: $0, encoding: .utf8) } ?? "\(c)"
    }

    // MARK: - Agent output helpers

    /// Pulls a JSON object out of a model reply (fenced ```json block, or the outermost braces).
    static func extractJSON(_ text: String) -> Result<Any, ExtractError> {
        var candidates: [String] = []
        let fence = try! NSRegularExpression(pattern: "```(?:json)?\\s*\\n([\\s\\S]*?)\\n```")
        let ns = text as NSString
        let fences = fence.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range(at: 1)) }
        candidates.append(contentsOf: fences.sorted { $0.count > $1.count })
        if let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last {
            candidates.append(String(text[first...last]))
        }
        if candidates.isEmpty { return .failure(ExtractError(message: "No JSON object found in the reply.")) }
        var lastError = ""
        for c in candidates {
            do {
                return .success(try JSONSerialization.jsonObject(with: Data(c.utf8), options: [.fragmentsAllowed]))
            } catch {
                lastError = error.localizedDescription
            }
        }
        return .failure(ExtractError(message: "The reply is not valid JSON: \(lastError)"))
    }

    struct ExtractError: Error { var message: String }

    static func slugify(_ s: String) -> String {
        let folded = s.lowercased().folding(options: .diacriticInsensitive, locale: .init(identifier: "en_US"))
        var out = ""
        var dash = false
        for ch in folded.unicodeScalars {
            if ("a"..."z").contains(ch) || ("0"..."9").contains(ch) {
                out.unicodeScalars.append(ch)
                dash = false
            } else if !dash {
                out.append("-")
                dash = true
            }
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        out = String(out.prefix(60))
        return out.isEmpty ? "quiz" : out
    }

    /// Sent back to the agent when its pack fails validation.
    static func repairPrompt(_ errors: [String]) -> String {
        """
        The pack you returned failed validation:

        \(errors.prefix(30).map { "- \($0)" }.joined(separator: "\n"))

        Fix every error and return the COMPLETE corrected pack again as ONE fenced ```json block. No prose.
        """
    }
}
