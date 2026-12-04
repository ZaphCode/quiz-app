import Foundation

struct QuestionStat: Codable, Hashable {
    var seen: Int
    var correct: Int
    var lastCorrect: Bool
    var lastAt: Date
}

typealias Stats = [String: QuestionStat]

struct Attempt: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var file: String?
    var at: Date
    var durationSec: Int
    var correct: Int
    var total: Int
}

/// The last few finished quizzes, complete (answers + AI chat), so their results can be reopened.
struct RecentResult: Codable, Hashable {
    var id: String
    var finished: FinishedQuiz
    var chat: [ChatTurn]
}

/// JSON files in ~/Library/Application Support/QuizApp. Best-effort: failures never block the UI.
enum Storage {
    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("QuizApp", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func read<T: Decodable>(_ name: String, as: T.Type) -> T? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func write<T: Encodable>(_ name: String, _ value: T) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
    }
}

/// Seen/failed tracking, attempts and the last results. Observable so every screen stays in sync.
@Observable
final class HistoryStore {
    private(set) var stats: Stats
    private(set) var attempts: [Attempt]
    private(set) var recent: [RecentResult]

    private static let maxAttempts = 100
    private static let maxRecent = 5

    init() {
        stats = Storage.read("stats.json", as: Stats.self) ?? [:]
        attempts = Storage.read("attempts.json", as: [Attempt].self) ?? []
        recent = Storage.read("recent.json", as: [RecentResult].self) ?? []
    }

    func recent(id: String) -> RecentResult? { recent.first { $0.id == id } }

    /// Every question shown counts as seen; unanswered = failed.
    private func apply(_ f: FinishedQuiz) {
        for b in f.session.questions {
            guard let r = f.results[b.key] else { continue }
            let prev = stats[b.key] ?? QuestionStat(seen: 0, correct: 0, lastCorrect: false, lastAt: .distantPast)
            stats[b.key] = QuestionStat(seen: prev.seen + 1, correct: prev.correct + (r.correct ? 1 : 0),
                                        lastCorrect: r.correct, lastAt: f.finishedAt)
        }
    }

    /// Persists (or re-persists after a manual override) a finished quiz.
    func record(_ f: FinishedQuiz, previous: FinishedQuiz? = nil) {
        if let previous {
            // Re-grade: fix up lastCorrect/correct counters for overridden questions.
            for b in f.session.questions {
                guard let before = previous.results[b.key], let after = f.results[b.key],
                      var s = stats[b.key], before.correct != after.correct else { continue }
                s.correct += after.correct ? 1 : -1
                s.lastCorrect = after.correct
                stats[b.key] = s
            }
        } else {
            apply(f)
        }
        Storage.write("stats.json", stats)

        let s = Grading.summarize(f.session.questions, f.results)
        let attempt = Attempt(id: f.id, title: f.session.title,
                              file: f.session.origin.kind == .file ? f.session.origin.file : nil,
                              at: f.finishedAt, durationSec: f.durationSec,
                              correct: s.total.correct, total: s.total.total)
        attempts = [attempt] + attempts.filter { $0.id != attempt.id }
        attempts = Array(attempts.prefix(Self.maxAttempts))
        Storage.write("attempts.json", attempts)
    }

    /// Inserts or updates a result (keeps its chat unless a new one is given). Newest first.
    func saveRecent(_ f: FinishedQuiz, chat: [ChatTurn]? = nil) {
        let prev = recent.first { $0.id == f.id }
        let entry = RecentResult(id: f.id, finished: f, chat: chat ?? prev?.chat ?? [])
        if prev != nil { recent = recent.map { $0.id == f.id ? entry : $0 } } else { recent.insert(entry, at: 0) }
        recent = Array(recent.prefix(Self.maxRecent))
        Storage.write("recent.json", recent)
    }

    func saveChat(id: String, _ chat: [ChatTurn]) {
        guard let i = recent.firstIndex(where: { $0.id == id }) else { return }
        recent[i].chat = chat
        Storage.write("recent.json", recent)
    }

    func clear() {
        stats = [:]
        attempts = []
        Storage.write("stats.json", stats)
        Storage.write("attempts.json", attempts)
    }
}

/// Small typed wrapper over UserDefaults for Codable values.
enum Prefs {
    static func load<T: Codable>(_ key: String, default value: T) -> T {
        guard let data = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode(T.self, from: data) else { return value }
        return v
    }

    static func save<T: Codable>(_ key: String, _ value: T) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }

    static var settings: QuizSettings {
        get { load("settings", default: QuizSettings()) }
        set { save("settings", newValue) }
    }

    static var filters: QuickFilters {
        get { load("filters", default: QuickFilters()) }
        set { save("filters", newValue) }
    }
}
