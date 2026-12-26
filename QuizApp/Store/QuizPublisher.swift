import Foundation
import Observation

/// Commits and pushes the changes of the quizzes folder. The folder belongs to the PWA's repo, where a push to `main`
/// deploys the web app, so nothing outside the folder is ever included.
@Observable
final class QuizPublisher {
    nonisolated struct Change: Hashable, Identifiable, Sendable {
        enum Kind: String, Sendable { case added = "New", edited = "Edited", deleted = "Deleted" }
        var file: String
        var kind: Kind
        var id: String { file }
    }

    nonisolated struct Status: Equatable, Sendable {
        var changes: [Change] = []
        /// Quiz commits that a previous attempt could not push.
        var unpushed = 0
        var pending: Int { max(changes.count, unpushed) }
    }

    /// `nil`: the folder is not in a Git repo with a remote, so there is nowhere to publish.
    private(set) var status: Status?
    private(set) var publishing = false
    private(set) var error: String?
    private(set) var published = false

    func refresh(_ folder: URL?) async {
        guard !publishing else { return }
        guard let folder else { status = nil; return }
        let next = await Task.detached { try? QuizRepo(folder: folder).status() }.value
        if !publishing { status = next }
    }

    func publish(_ folder: URL) async {
        guard !publishing else { return }
        publishing = true
        error = nil
        published = false
        let result = await Task.detached { Result { try QuizRepo(folder: folder).publish() } }.value
        publishing = false
        switch result {
        case .success: published = true
        case .failure(let e): error = e.localizedDescription
        }
        await refresh(folder)
    }

    /// Forgets the last result, when the popover opens again.
    func clearResult() {
        error = nil
        published = false
    }
}

nonisolated struct PublishError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// The Git repo around the quizzes folder. Every call blocks: use it off the main thread.
nonisolated struct QuizRepo {
    private static let branch = "main"
    private static let upstream = "origin/main"
    /// The PWA's pre-commit hook raises the version in this file, so it goes along with each commit.
    private static let versionFile = "package.json"

    let folder: URL
    let root: URL
    /// The folder inside the repo, e.g. "quizzes/". Empty when it is the root.
    let prefix: String

    init(folder: URL) throws {
        self.folder = folder
        let lines = try Self.git(["rev-parse", "--show-toplevel", "--show-prefix"], in: folder)
            .split(separator: "\n", omittingEmptySubsequences: false)
        root = URL(fileURLWithPath: String(lines[0]), isDirectory: true)
        prefix = lines.count > 1 ? String(lines[1]) : ""
        _ = try git("remote", "get-url", "origin")
    }

    func status() throws -> QuizPublisher.Status {
        let log = try? git("rev-list", "--count", "\(Self.upstream)..HEAD", "--", folder.path)
        return .init(changes: try changes(), unpushed: log.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0)
    }

    private func changes() throws -> [QuizPublisher.Change] {
        // Each entry is "XY path", where XY are the staged and unstaged states.
        try list("status", "--porcelain", "-z", "--no-renames", "--untracked-files=all", "--", folder.path).map { entry in
            let state = entry.prefix(2)
            let path = String(entry.dropFirst(3))
            return .init(file: path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path,
                         kind: state.contains("D") ? .deleted : state.contains("?") || state.contains("A") ? .added : .edited)
        }
    }

    func publish() throws {
        let current = try git("rev-parse", "--abbrev-ref", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        guard current == Self.branch else {
            throw PublishError(message: "The repo is on the branch \(current). Switch it to \(Self.branch) to publish.")
        }
        // Checked before touching anything: other work in the repo must not be published by accident.
        let others = try list("diff", "--cached", "--name-only", "-z").filter { !$0.hasPrefix(prefix) }
            + list("diff", "--name-only", "-z", "--", Self.versionFile)
        guard others.isEmpty else {
            throw PublishError(message: "The repo has other changes ready to commit: \(Self.names(others)). Commit or undo them first.")
        }

        try git("fetch", "--quiet", "origin", Self.branch)
        let counts = try git("rev-list", "--left-right", "--count", "\(Self.upstream)...HEAD").split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        let (behind, ahead) = (counts.first ?? 0, counts.last ?? 0)
        if behind > 0 && ahead > 0 {
            throw PublishError(message: "This Mac and GitHub have different commits. Run git pull in \(root.lastPathComponent), then try again.")
        }
        if behind > 0 { try git("merge", "--quiet", "--ff-only", Self.upstream) }
        if ahead > 0 {
            let waiting = try list("diff", "--name-only", "-z", "\(Self.upstream)..HEAD").filter { !$0.hasPrefix(prefix) && $0 != Self.versionFile }
            guard waiting.isEmpty else {
                throw PublishError(message: "The repo has commits that are not on GitHub and change more than quizzes: \(Self.names(waiting)). Push them first.")
            }
        }

        let changes = try changes()
        if !changes.isEmpty {
            try git("add", "--all", "--", folder.path)
            try git("commit", "--quiet", "-m", Self.message(changes))
        }
        try git("push", "--quiet", "origin", Self.branch)
    }

    static func message(_ changes: [QuizPublisher.Change]) -> String {
        guard changes.count == 1, let c = changes.first else { return "Update \(changes.count) quiz files" }
        let verb = switch c.kind { case .added: "Add"; case .edited: "Update"; case .deleted: "Remove" }
        return "\(verb) quiz \(c.file)"
    }

    private static func names(_ files: [String]) -> String {
        let unique = Array(Set(files)).sorted()
        return unique.prefix(3).joined(separator: ", ") + (unique.count > 3 ? " and \(unique.count - 3) more" : "")
    }

    private func list(_ args: String...) throws -> [String] {
        try Self.git(args, in: root).split(separator: "\0").map(String.init)
    }

    @discardableResult
    private func git(_ args: String...) throws -> String { try Self.git(args, in: root) }

    private static func git(_ args: [String], in dir: URL) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        // Gives up when the connection stalls instead of waiting forever.
        p.arguments = ["-c", "http.lowSpeedLimit=100", "-c", "http.lowSpeedTime=20"] + args
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        // Apps get a short PATH, and the repo's commit hook needs node.
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        p.environment = env
        // Errors go to a file: with two pipes, one could fill up while the other is read.
        let errors = FileManager.default.temporaryDirectory.appendingPathComponent("quizapp-git-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: errors.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errors) }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = try FileHandle(forWritingTo: errors)
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let text = ((try? String(contentsOf: errors, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            throw PublishError(message: text.isEmpty ? "git \(args[0]) failed" : String(text.suffix(400)))
        }
        return String(decoding: data, as: UTF8.self)
    }
}
