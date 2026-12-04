import Foundation

enum Sessions {
    private static func optionOrder(_ questions: [BankQuestion], shuffle doShuffle: Bool) -> [String: [String]] {
        var order: [String: [String]] = [:]
        for b in questions where !b.q.isCodeFix {
            let ids = b.q.optionList.map(\.id)
            order[b.key] = doShuffle ? ids.shuffled() : ids
        }
        return order
    }

    static func bank(_ quiz: LoadedQuiz) -> [BankQuestion] {
        quiz.quiz.questions.map {
            BankQuestion(key: "\(quiz.file)#\($0.id)", file: quiz.file, quizTitle: quiz.quiz.title, q: $0)
        }
    }

    static func fromFile(_ quiz: LoadedQuiz, settings: QuizSettings) -> QuizSession {
        let all = bank(quiz)
        let questions = settings.shuffleQuestions ? all.shuffled() : all
        return QuizSession(title: quiz.quiz.title, origin: .init(kind: .file, file: quiz.file),
                           settings: settings, questions: questions,
                           optionOrder: optionOrder(questions, shuffle: settings.shuffleOptions))
    }

    /// Questions from the bank that match the filters (before limiting by count).
    static func filter(_ bank: [BankQuestion], _ f: QuickFilters, stats: Stats) -> [BankQuestion] {
        bank.filter { b in
            if !f.categories.isEmpty && !f.categories.contains(b.q.category) { return false }
            if !f.tags.isEmpty && !(b.q.tags ?? []).contains(where: f.tags.contains) { return false }
            let s = stats[b.key]
            switch f.pool {
            case .unseen: return s == nil
            case .seen: return s != nil
            case .failed: return s.map { !$0.lastCorrect } ?? false
            case .all: return true
            }
        }
    }

    static func quick(_ bank: [BankQuestion], filters: QuickFilters, settings: QuizSettings, stats: Stats) -> QuizSession {
        let matches = filter(bank, filters, stats: stats)
        // Prefer questions never seen, then the rest; random within each group.
        let unseen = matches.filter { stats[$0.key] == nil }.shuffled()
        let seen = matches.filter { stats[$0.key] != nil }.shuffled()
        let picked = Array((unseen + seen).prefix(max(1, filters.count)))
        let final = settings.shuffleQuestions ? picked.shuffled() : picked
        var cats: [String] = []
        for b in final where !cats.contains(b.q.category) { cats.append(b.q.category) }
        return QuizSession(title: "Quick quiz · \(cats.joined(separator: " + "))",
                           origin: .init(kind: .quick, filters: filters), settings: settings,
                           questions: final, optionOrder: optionOrder(final, shuffle: settings.shuffleOptions))
    }

    /// Effective time limit for a question in per-question mode.
    static func limitSec(_ b: BankQuestion, _ settings: QuizSettings) -> Double {
        b.q.timeLimitSec ?? Double(settings.perQuestionSec)
    }

    /// Same questions again (re-shuffled if the settings say so).
    static func restart(_ s: QuizSession) -> QuizSession {
        var next = s
        next.questions = s.settings.shuffleQuestions ? s.questions.shuffled() : s.questions
        next.optionOrder = optionOrder(next.questions, shuffle: s.settings.shuffleOptions)
        return next
    }

    static func review(title: String, questions: [BankQuestion], settings: QuizSettings) -> QuizSession {
        let qs = settings.shuffleQuestions ? questions.shuffled() : questions
        return QuizSession(title: "Review · \(title)", origin: .init(kind: .review), settings: settings,
                           questions: qs, optionOrder: optionOrder(qs, shuffle: settings.shuffleOptions))
    }
}
