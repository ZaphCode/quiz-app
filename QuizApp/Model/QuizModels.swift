import Foundation

// MARK: - Quiz file schema (what agents generate). See quizzes/SCHEMA.md.

struct CodeBlock: Codable, Hashable {
    var language: String
    var content: String
}

struct Option: Codable, Hashable, Identifiable {
    var id: String
    var text: String
}

struct Check: Codable, Hashable {
    enum Kind: String, Codable { case contains, notContains, regex }
    var type: Kind
    var value: String?
    var pattern: String?
    var flags: String?
    var message: String?
}

enum QuestionType: String, Codable, Hashable {
    case single, multiple
    case codeFix = "code-fix"
    /// Written answer in English, graded by the AI agent.
    case open
}

struct Question: Codable, Hashable, Identifiable {
    var id: String
    var type: QuestionType
    var category: String
    var tags: [String]?
    var difficulty: String?
    var prompt: String
    var code: CodeBlock?
    var options: [Option]?
    var answer: [String]?
    var solution: String?
    var checks: [Check]?
    var timeLimitSec: Double?
    var explanation: String?
    /// `open`: model answer (English), facts a correct answer must contain, and the word limit.
    var sampleAnswer: String?
    var keyPoints: [String]?
    var maxWords: Int?

    var isCodeFix: Bool { type == .codeFix }
    var isOpen: Bool { type == .open }
    /// single / multiple: answered by picking options.
    var isChoice: Bool { type == .single || type == .multiple }
    var optionList: [Option] { options ?? [] }
    var answerIds: [String] { answer ?? [] }
    /// The editable starter snippet of a code-fix question.
    var starterCode: String { code?.content ?? "" }
}

struct QuizFile: Codable, Hashable {
    var title: String
    var description: String?
    var source: String?
    var questions: [Question]
}

// MARK: - Runtime

struct LoadedQuiz: Hashable, Identifiable {
    var file: String
    var quiz: QuizFile
    var id: String { file }
}

/// A question resolved against its origin file. key = "\(file)#\(id)"
struct BankQuestion: Codable, Hashable, Identifiable {
    var key: String
    var file: String
    var quizTitle: String
    var q: Question
    var id: String { key }
}

enum TimerMode: String, Codable, CaseIterable { case none, global, perQuestion = "per-question" }
enum FeedbackMode: String, Codable, CaseIterable { case exam, practice }
enum Pool: String, Codable, CaseIterable { case all, unseen, seen, failed }

struct QuizSettings: Codable, Hashable {
    var timerMode: TimerMode = .none
    var globalSec: Int = 30 * 60
    var perQuestionSec: Int = 90
    var feedback: FeedbackMode = .exam
    var shuffleQuestions = false
    var shuffleOptions = false
}

struct QuickFilters: Codable, Hashable {
    var categories: [String] = []
    var tags: [String] = []
    var count = 10
    var pool: Pool = .all
}

struct SessionOrigin: Codable, Hashable {
    enum Kind: String, Codable { case file, quick, review }
    var kind: Kind
    var file: String?
    var filters: QuickFilters?
}

struct QuizSession: Codable, Hashable {
    var title: String
    var origin: SessionOrigin
    var settings: QuizSettings
    var questions: [BankQuestion]
    /// Per-question option order (ids), when shuffled.
    var optionOrder: [String: [String]]
}

struct AnswerState: Codable, Hashable {
    var selected: [String] = []
    var code: String?
    /// `open`: the written answer.
    var text: String?
    var timeMs: Double = 0
    var locked = false
    var flagged = false
}

struct QuestionResult: Codable, Hashable {
    var key: String
    var correct: Bool
    var autoCorrect: Bool
    var overridden: Bool
    var failedChecks: [String]
    var answered: Bool
    /// `open`: answered but not graded by the AI yet (counts as incorrect meanwhile).
    var pendingAI: Bool?
    /// `open`: the AI grader's verdict and feedback.
    var review: OpenReview?

    var isPending: Bool { pendingAI ?? false }
}

/// AI grading of an `open` answer.
struct OpenReview: Codable, Hashable {
    enum Verdict: String, Codable { case correct, partial, incorrect }
    var verdict: Verdict
    /// 0–100.
    var score: Int?
    /// Content feedback (Spanish, Markdown).
    var feedback: String
    /// Notes on the English: grammar, word choice, clarity (Spanish, Markdown).
    var english: String?
    /// The user's answer rewritten in clear, natural English.
    var improved: String?
}

enum Words {
    static func count(_ s: String) -> Int {
        s.split { $0.isWhitespace || $0.isNewline }.count
    }
}

struct FinishedQuiz: Codable, Hashable {
    var session: QuizSession
    var answers: [String: AnswerState]
    var results: [String: QuestionResult]
    var startedAt: Date
    var finishedAt: Date

    /// Same id as the history Attempt.
    var id: String { String(Int(startedAt.timeIntervalSince1970 * 1000)) }
    var durationSec: Int { Int((finishedAt.timeIntervalSince(startedAt)).rounded()) }
}

struct ChatTurn: Codable, Hashable {
    enum Role: String, Codable { case user, assistant }
    var role: Role
    var text: String
}
