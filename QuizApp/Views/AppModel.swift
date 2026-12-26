import Foundation

enum SetupTarget: Hashable {
    case file(LoadedQuiz)
    case quick
}

enum Screen: Equatable {
    case home
    case create
    case setup(SetupTarget)
    case run(QuizSession, runId: UUID)
    case results(FinishedQuiz, chat: [ChatTurn]?)
}

/// App-wide state: the current screen plus the shared stores.
@Observable
final class AppModel {
    var screen: Screen = .home
    let library = Library()
    let publisher = QuizPublisher()
    let history = HistoryStore()
    let ai = AIService()
    /// Set by the runner so the titlebar "home" can ask before quitting a quiz.
    var confirmQuit = false
    /// Finished quizzes (ids) whose `open` answers the AI is grading right now.
    private(set) var grading: Set<String> = []
    /// Last grading error per finished quiz id.
    private(set) var gradeErrors: [String: String] = [:]

    var isRunning: Bool { if case .run = screen { true } else { false } }

    func home() { screen = .home }

    /// Titlebar home: asks first while a quiz is running.
    func goHome() {
        if isRunning { confirmQuit = true } else { home() }
    }

    func start(_ session: QuizSession) { screen = .run(session, runId: UUID()) }

    func finish(_ f: FinishedQuiz) {
        history.record(f)
        history.saveRecent(f, chat: [])
        screen = .results(f, chat: nil)
        gradeOpen(f)
    }

    func isGrading(_ id: String) -> Bool { grading.contains(id) }

    /// The latest version of a finished quiz (on screen, or saved in recent results).
    private func current(_ id: String) -> FinishedQuiz? {
        if case .results(let f, _) = screen, f.id == id { return f }
        return history.recent(id: id)?.finished
    }

    /// Sends every `open` answer still pending to the AI, then saves the verdicts (history included).
    func gradeOpen(_ f: FinishedQuiz) {
        let pending = f.session.questions.filter { f.results[$0.key]?.isPending ?? false }
        guard !pending.isEmpty, ai.available(AIConfig.model), !grading.contains(f.id) else { return }
        grading.insert(f.id)
        gradeErrors[f.id] = nil
        let items = pending.map { OpenItem(b: $0, answer: f.answers[$0.key]?.text ?? "") }
        Task {
            defer { grading.remove(f.id) }
            do {
                let reviews = try await ai.gradeOpen(items)
                guard let before = current(f.id) else { return }
                var next = before
                for (key, review) in reviews {
                    guard let r = next.results[key], r.isPending else { continue }
                    next.results[key] = Grading.apply(review, to: r)
                }
                update(next, previous: before)
            } catch {
                gradeErrors[f.id] = error.localizedDescription
            }
        }
    }

    /// A manual override on the results screen.
    func update(_ next: FinishedQuiz, previous: FinishedQuiz) {
        history.record(next, previous: previous)
        history.saveRecent(next)
        if case .results(let shown, let chat) = screen, shown.id == next.id { screen = .results(next, chat: chat) }
    }

    func openResult(id: String) {
        guard let r = history.recent(id: id) else { return }
        screen = .results(r.finished, chat: r.chat)
    }

    func openSetup(file: String) {
        library.reload()
        if let quiz = library.quiz(file: file) { screen = .setup(.file(quiz)) }
    }

    /// Breadcrumbs for the window title.
    var title: String {
        switch screen {
        case .home: "Quiz"
        case .create: "New quiz"
        case .setup(.file(let q)): q.quiz.title
        case .setup(.quick): "Quick quiz"
        case .run(let s, _): s.title
        case .results(let f, _): f.session.title
        }
    }

    var subtitle: String {
        switch screen {
        case .home: [library.folder.map { ($0.path as NSString).abbreviatingWithTildeInPath }, AppVersion.label]
            .compactMap { $0 }.joined(separator: " · ")
        case .create: "generate with AI"
        case .setup(.file(let q)): "\(q.file) · setup"
        case .setup(.quick): "setup"
        case .run: "in progress"
        case .results: "results"
        }
    }
}

/// Version from the build settings (MARKETING_VERSION / CURRENT_PROJECT_VERSION). See CLAUDE.md.
enum AppVersion {
    static var short: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }
    /// e.g. "v1.1.0 (2)".
    static var label: String { "v\(short) (\(build))" }
}
