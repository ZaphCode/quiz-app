import Foundation

enum Prompts {
    /// Prompt for the post-quiz feedback. Written for a light model: explicit role, the shape of
    /// the data, a fixed output structure and hard rules. The data goes last, fenced as JSON.
    static func feedback(_ f: FinishedQuiz) -> String {
        let data = ExportResult.json(f, indent: 1)
        let hasCode = f.session.questions.contains { $0.q.isCodeFix }
        let hasOpen = f.session.questions.contains { $0.q.isOpen }
        let wrong = f.session.questions.filter { !(f.results[$0.key]?.correct ?? false) }.count

        let codeData = hasCode
            ? "- En `code-fix`: `originalCode` (snippet con bug o TODO), `yourCode` (lo que escribí), `expectedCode` (una solución de referencia) y `failedChecks` (checks automáticos por regex que fallaron).\n"
            : ""
        let openData = hasOpen
            ? "- En `open` (respuesta escrita en inglés, calificada por otro agente): `yourAnswer` (mi texto), `wordCount`/`maxWords`, `sampleAnswer` (respuesta modelo), `keyPoints`, y la calificación `aiVerdict` (`correct` | `partial` | `incorrect`), `aiFeedback` y `aiEnglishNotes`.\n"
            : ""
        let errores = wrong == 0
            ? "\nUna línea: no hubo errores."
            : """

            Una línea por cada pregunta incorrecta o sin responder (\(wrong) en total):
            **#n · categoría** — el concepto que fallé y la idea clave para recordarlo, en 1–2 frases. Menciona mi respuesta solo si aporta.
            """
        let codigo = hasCode ? """

            ## Código
            Una línea por cada `code-fix`: **#n** — **correcto** | **parcial** | **incorrecto** — por qué, en 1 frase. Juzga si mi código (`yourCode`) resuelve el problema: los checks automáticos son heurísticos, así que puede ser válido aunque difiera de `expectedCode` o falle un check.

            """ : ""
        let redaccion = hasOpen ? """

            ## Redacción en inglés
            2–3 viñetas de una línea con los patrones de error que se repiten en mis respuestas `open` (gramática, vocabulario técnico, estructura) y cómo corregirlos, con un ejemplo corto de frase en inglés. No repitas las notas pregunta por pregunta.

            """ : ""

        return """
        Eres un tutor técnico senior que revisa el resultado de un cuestionario de práctica para entrevistas de trabajo de desarrollo de software. Todo el contexto está en el JSON de abajo: no uses herramientas, no leas archivos ni busques en internet.

        # Datos (JSON)
        - `quiz`: título, categorías, modo (`exam` = sin feedback hasta el final; `practice` = feedback por pregunta), timer y duración total.
        - `score`: aciertos totales y por categoría/tag ("aciertos/total").
        - `questions[]`: `n` (número), `category`, `tags`, `type` (`single` | `multiple` | `code-fix` | `open`), `prompt`, `code` (contexto opcional), `options` (id → texto), `yourAnswer` y `correctAnswer` (ids), `correct`, `timeSec`, `unanswered`.
        \(codeData)\(openData)
        # Tarea
        Responde en **español**, en **Markdown**, de forma **breve**: todo el análisis debe caber en ~250 palabras. Usa exactamente estas secciones, en este orden:

        ## Resumen
        1–2 frases: puntaje y el patrón principal de mis errores.

        ## Errores\(errores)
        \(codigo)\(redaccion)
        ## Qué estudiar
        Máximo 3 viñetas de una línea, priorizadas, cada una con una acción concreta basada en mis errores.

        ## Fortalezas
        Una línea.

        # Reglas
        - No uses emojis.
        - Háblame de tú. Directo y específico; cita el número de pregunta (#n). Sin introducciones ni despedidas.
        - No repitas enunciados ni inventes datos que no estén en el JSON.
        - Menciona el tiempo solo si es claramente relevante.
        - Código inline con moderación: solo para nombres de APIs o fragmentos de código imprescindibles (máximo uno o dos por línea). Nunca para números, puntajes, tiempos, ids de opciones ni términos en general.
        - Al terminar podré hacerte preguntas de seguimiento sobre este quiz: respóndelas igual de breves (salvo que pida más detalle), sin repetir el formato de secciones.

        ```json
        \(data)
        ```

        """
    }

    /// Used when the agent session expired: rebuilds the context in a fresh session so the
    /// follow-up still knows the quiz and what was said.
    static func recovery(_ f: FinishedQuiz, history: [ChatTurn], question: String) -> String {
        let transcript = history
            .map { "### \($0.role == .user ? "Yo" : "Tú")\n\($0.text.trimmingCharacters(in: .whitespacesAndNewlines))" }
            .joined(separator: "\n\n")
        return """
        \(feedback(f))
        # Conversación previa
        Ya me diste el análisis y conversamos esto:

        \(transcript)

        # Nueva pregunta
        No repitas el análisis. Responde solo a esto, breve:

        \(question)
        """
    }
}

// MARK: - Generate

enum GenQuestionType: String, Codable, CaseIterable { case single, multiple, codeFix = "code-fix", open }
enum GenDifficulty: String, Codable, CaseIterable { case easy, medium, hard, mixed }
enum GenStyle: String, Codable, CaseIterable {
    case interview, theory, tricky

    var label: String { rawValue.capitalized }

    var hint: String {
        switch self {
        case .interview: "Realistic scenarios, like real assessments"
        case .theory: "Concepts and how things work"
        case .tricky: "Predict the output, gotchas, edge cases"
        }
    }

    var instruction: String {
        switch self {
        case .interview:
            "like real technical-assessment platforms (HackerRank, BairesDev, Turing): realistic scenarios (\"A team needs X… which approach fits?\"), practical decisions, trade-offs and debugging."
        case .theory: "concept checks: definitions, how things work under the hood, guarantees and differences between APIs."
        case .tricky:
            "gotchas: predict the output of short snippets, subtle bugs, edge cases and common misconceptions. Most questions should include a `code` snippet."
        }
    }
}

extension GenDifficulty {
    var instruction: String {
        switch self {
        case .easy: "all `easy` (junior level)"
        case .medium: "all `medium` (mid level)"
        case .hard: "all `hard` (senior level: deep internals, edge cases, trade-offs)"
        case .mixed: "mixed: roughly 30% easy, 50% medium, 20% hard"
        }
    }
}

/// Optional presets. Anything left unset is decided from the free-text request.
struct GenerateOptions: Codable, Hashable {
    var category: String?
    var count: Int?
    var difficulty: GenDifficulty?
    var types: [GenQuestionType]?
    var style: GenStyle?

    /// The number of questions a free-text request asks for ("5 preguntas de Go").
    static func count(in request: String) -> Int? {
        request.firstMatch(of: /(?i)\b(\d{1,2})\s*(?:questions|preguntas|q)\b/).flatMap { Int($0.1) }
    }

    /// e.g. "10 q · go · hard".
    var summary: String {
        [
            count.map { "\($0) q" },
            category,
            difficulty?.rawValue,
            style?.label.lowercased(),
            types.flatMap { $0.isEmpty ? nil : $0.map(\.rawValue).joined(separator: " + ") },
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

extension Prompts {
    static let openRule = "`open` questions practice written technical English, like real assessments (\"Describe what this code does and what it prints\", \"Identify the error and suggest a correction\", \"Explain the difference between X and Y\"). Usually give a short `code` snippet (≤ 20 lines). Set `maxWords` (40–100), a `sampleAnswer` in natural English within that limit, 2–4 `keyPoints`, and `timeLimitSec` (180–300). Don't write the word limit in the prompt."

    static func generate(request: String, options o: GenerateOptions, existingCategories: [String], schemaGuide: String) -> String {
        var lines: [String] = []
        func fromRequest(_ what: String, _ fallback: String) -> String {
            "\(what): take it from the request if it says so; otherwise \(fallback)."
        }
        lines.append(o.count.map { "Exactly \($0) questions." } ?? fromRequest("Number of questions", "use 10"))
        if let c = o.category {
            lines.append("Category: `\(c)` for every question (unless the request clearly spans several technologies).")
        } else {
            let existing = existingCategories.map { "`\($0)`" }.joined(separator: ", ")
            lines.append("Category: pick the right lowercase kebab-case category per question. Reuse one of these existing categories when it fits: \(existing.isEmpty ? "(none yet)" : existing).")
        }
        lines.append((o.difficulty.map { "Difficulty: \($0.instruction)." } ?? fromRequest("Difficulty", GenDifficulty.mixed.instruction))
            + " Set `difficulty` on every question.")
        if let types = o.types, !types.isEmpty {
            if types.count == 1 {
                lines.append("Every question must be of type `\(types[0].rawValue)`.")
                if types[0] == .open { lines.append(openRule) }
            } else {
                lines.append("Use only these types: \(types.map { "`\($0.rawValue)`" }.joined(separator: ", "))."
                    + (types.contains(.codeFix) ? " Make about 20% of them `code-fix`." : ""))
                if types.contains(.open) { lines.append(openRule) }
            }
        } else {
            lines.append(fromRequest("Question types", "mix `single` and `multiple`, and when the topic involves writing code make about 20% `code-fix`"))
        }
        lines.append(o.style.map { "Style: \($0.instruction)" } ?? fromRequest("Style", "make them \(GenStyle.interview.instruction)"))

        let req = request.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        You are an expert technical interviewer who writes high-quality practice quizzes for software developers.

        You cannot write files and must not use any tools. Your whole reply must be ONE fenced ```json block containing a single quiz pack. No text before or after it.

        # Request
        \(req.isEmpty ? "(no extra details: choose a well-rounded set of topics)" : req)

        # Constraints
        \(lines.map { "- \($0)" }.joined(separator: "\n"))
        - `source`: "generated". Give the pack a short, specific `title` and a one-line `description`.
        - Add 1–3 useful `tags` per question.
        - Every question needs an `explanation` in Spanish (2–4 sentences: why the answer is right and why the tempting distractors are wrong).
        - Accuracy matters more than anything: only use facts you are certain of for current, stable versions. Avoid trivia, deprecated APIs and ambiguous wording. Exactly one defensible correct answer for `single`.
        - Vary which option id is correct; don't always put it in the same position.
        - `code-fix`: keep snippets short (≤ 25 lines), make the bug realistic, and write tolerant regex checks (`\\\\s*`, alternatives with `|`). The `solution` must pass every check and the original `code` must fail at least one. Set `timeLimitSec` (120–300).

        # Schema and rules
        Follow this guide exactly (ignore its instructions about saving files or running commands):

        \(schemaGuide)

        """
    }
}
