import Foundation

/// Bundled copy of quizzes/SCHEMA.md (quizzes-pwa repo); keep them in sync. The generator prefers the SCHEMA.md in the configured
/// quizzes folder when there is one, so edits there apply without rebuilding the app.
enum SchemaGuide {
    static func text(folder: URL?) -> String {
        if let folder, let s = try? String(contentsOf: folder.appendingPathComponent("SCHEMA.md"), encoding: .utf8), !s.isEmpty {
            return s
        }
        return bundled
    }

    static let bundled = #"""
# Quiz pack schema

Guide for any agent generating questions for **QuizApp** (the native macOS app).

**Where:** save the file in `quizzes/<kebab-name>.json` at the root of the quizzes-pwa repo, the only copy of the quizzes, shared by QuizApp and the web app. QuizApp reloads it automatically; the web app gets it once it is published (the cloud button on QuizApp's home screen, or a push to `main`).
**Formal schema:** [`quiz.schema.json`](./quiz.schema.json). The app also validates every file on load and shows the errors on its home screen.

## Rules

- A file contains **only questions**: no timers, order or mode. The app configures those.
- `prompt` and `options[].text` go in **English**. `explanation` goes in **Spanish**.
- `prompt`, `options[].text` and `explanation` accept **Markdown**: `inline code`, **bold**, lists and fenced blocks (```` ```tsx ````).
- `id` is unique **within the file** (`q1`, `q2`… or descriptive slugs). Do not change ids of existing questions: the user's history depends on them.
- `category`: lowercase kebab-case, one per question (`react`, `react-native`, `nextjs`, `go`, `typescript`, `sql`, `algorithms`…). Reuse existing categories when they apply.
- `tags`: optional, free-form, for fine-grained filtering (`hooks`, `ssr`, `concurrency`).
- `code`: optional read-only snippet that gives context to the question. Prefer this over a fenced block inside `prompt` for the main snippet.
- Distractors should be plausible. Avoid "All of the above" unless the original exam had it.

## Root

```json
{
  "$schema": "quiz.schema.json",
  "title": "React hooks deep dive",
  "description": "Optional short description",
  "source": "generated",
  "questions": []
}
```

`source`: `"generated"` for agent-generated questions, or the name of the real exam (`"BairesDev React assessment"`).

## Question types

### `single`: one correct option (radio)

```json
{
  "id": "use-effect-empty-deps",
  "type": "single",
  "category": "react",
  "tags": ["hooks", "effects"],
  "difficulty": "easy",
  "prompt": "What happens when you pass `[]` as the dependency array?",
  "code": { "language": "jsx", "content": "useEffect(() => {\n  const id = setInterval(tick, 1000);\n  return () => clearInterval(id);\n}, []);" },
  "options": [
    { "id": "a", "text": "Runs after every render" },
    { "id": "b", "text": "Runs once after mount; cleanup runs on unmount" },
    { "id": "c", "text": "Runs only on unmount" }
  ],
  "answer": ["b"],
  "explanation": "Con `[]` el efecto corre **una vez** tras el montaje y el cleanup al desmontar."
}
```

### `multiple`: one or more correct options (checkbox, all-or-nothing)

Same as `single`, but `answer` contains every correct id. State it in the prompt ("Select all that apply").

```json
{
  "id": "proptypes-uses",
  "type": "multiple",
  "category": "react",
  "prompt": "`PropTypes` can be used for: (select all that apply)",
  "options": [
    { "id": "a", "text": "Typechecking" },
    { "id": "b", "text": "Defining default values" },
    { "id": "c", "text": "Validation" }
  ],
  "answer": ["a", "c"],
  "explanation": "..."
}
```

### `code-fix`: repair or complete a short snippet

- `code` is the **editable** starting snippet (buggy, or with `// TODO`).
- `solution` is the expected code. It is shown in a diff at the end.
- `checks` grade the answer automatically. All checks must pass. Each one runs against the user's code:
  - `{ "type": "contains", "value": "..." }`: the code must contain the literal text.
  - `{ "type": "notContains", "value": "..." }`: it must not contain it.
  - `{ "type": "regex", "pattern": "...", "flags": "m" }`: it must match the regex (JS syntax; escape `\` as `\\` in JSON).
  - `message` (optional): what the user sees when the check fails, in Spanish.
- Write checks that are **tolerant of whitespace and naming**: prefer regex with `\\s*` over exact strings. The code is never executed, and the user can override the grade by hand.
- Keep snippets short (≤ 40 lines). Consider `timeLimitSec` (e.g. 180–300), which is used only when the user plays with a per-question timer.

```json
{
  "id": "defer-eval",
  "type": "code-fix",
  "category": "go",
  "tags": ["defer", "closures"],
  "prompt": "The log always prints `0`. Fix it so it prints the final length of `result`.",
  "code": { "language": "go", "content": "func f(nums []int) []int {\n\tresult := []int{}\n\tdefer fmt.Println(len(result))\n\tfor _, n := range nums {\n\t\tresult = append(result, n)\n\t}\n\treturn result\n}" },
  "solution": "func f(nums []int) []int {\n\tresult := []int{}\n\tdefer func() { fmt.Println(len(result)) }()\n\tfor _, n := range nums {\n\t\tresult = append(result, n)\n\t}\n\treturn result\n}",
  "checks": [
    { "type": "regex", "pattern": "defer\\s+func\\s*\\(\\s*\\)\\s*\\{", "message": "Usa una closure en el defer" },
    { "type": "notContains", "value": "defer fmt.Println(len(result))", "message": "Los argumentos del defer se evalúan al declararse" }
  ],
  "timeLimitSec": 180,
  "explanation": "Los argumentos de `defer` se evalúan inmediatamente; una closure difiere la evaluación."
}
```

### `open`: written answer, graded by AI

Practice for written technical assessments: the user explains code or a concept **in English**, in their own words, within a word limit. There is no fixed correct text: when the quiz ends (or on **Check** in practice mode) an AI agent grades every answer against `sampleAnswer` and `keyPoints`, decides correct / partial / incorrect, and gives feedback on the content and on the English.

- `prompt`: the full question, including what to explain ("Describe the purpose of the code and what it prints."). Do not write the word limit in the prompt: use `maxWords`.
- `code`: optional read-only snippet (the usual case: "what does this code do / what is the output / find the error").
- `sampleAnswer` (**required**): a model answer in natural English, within `maxWords`. The user sees it after grading.
- `keyPoints` (recommended): 2–4 short facts a correct answer must contain (`"Prints 30"`, `"Slices are zero-indexed"`). Wording does not matter, only the idea.
- `maxWords` (recommended): word limit shown while writing (40–100 is typical). Going over is pointed out but does not fail the answer.
- `explanation` (Spanish) is optional here: the AI feedback covers it.
- Consider `timeLimitSec` (e.g. 180–300) for the per-question timer.

```json
{
  "id": "slice-index-output",
  "type": "open",
  "category": "go",
  "tags": ["slices", "output"],
  "difficulty": "easy",
  "prompt": "What will be the output of the following Go code when executed? Describe the purpose of the code and what is printed to the console.",
  "code": { "language": "go", "content": "package main\n\nimport \"fmt\"\n\nfunc main() {\n\tvar numbers = []int{10, 20, 30, 40, 50}\n\tfmt.Println(numbers[2])\n}" },
  "maxWords": 60,
  "sampleAnswer": "The program declares a slice of five integers and prints the element at index 2. Since Go slices are zero-indexed, index 2 is the third element, so the program prints 30 followed by a newline.",
  "keyPoints": ["Declares a slice of ints", "Accesses index 2 (zero-based, the third element)", "Prints 30"]
}
```

## Prompt template for asking an agent

> Generate a quiz pack of N questions about <topic> following `quizzes/SCHEMA.md`. Mix `single`, `multiple` and, if it applies, `code-fix` or `open`. Save it in `quizzes/<name>.json`. Check that every `code-fix` solution passes its checks and the starter snippet fails at least one (QuizApp shows any schema errors on its home screen).
"""#
}
