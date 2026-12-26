import AppKit
import Foundation

struct InvalidFile: Hashable, Identifiable {
    var file: String
    var errors: [String]
    var id: String { file }
}

/// Every `*.json` pack in the configured folder, reloaded automatically when the folder changes.
@Observable
final class Library {
    static let folderKey = "quizzesFolder"

    private(set) var folder: URL?
    private(set) var quizzes: [LoadedQuiz] = []
    private(set) var invalid: [InvalidFile] = []
    private(set) var bank: [BankQuestion] = []
    private(set) var categories: [String] = []
    private(set) var tags: [String] = []
    private(set) var loadError: String?
    /// Grows with each reload, for whoever follows the files on disk.
    private(set) var reloads = 0

    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var pendingReload: DispatchWorkItem?

    /// `quizzes/` in the PWA's repo, when it is on this Mac. Both apps use it: it is the only copy of the quizzes.
    static let projectFolder: URL? = {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Development/react/quizzes-pwa/quizzes", isDirectory: true)
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue ? url : nil
    }()

    /// Folders the app used before the quizzes moved to the PWA's repo: switched to `projectFolder`.
    private static let legacyFolders = ["dev-technical-practice/quizzes", "swift/QuizApp/quizzes"]

    init() {
        if let path = UserDefaults.standard.string(forKey: Self.folderKey), !path.isEmpty {
            folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        let legacy = folder.map { f in Self.legacyFolders.contains { f.standardizedFileURL.path.hasSuffix($0) } } ?? false
        if folder == nil || legacy, let project = Self.projectFolder {
            folder = project
            UserDefaults.standard.set(project.path, forKey: Self.folderKey)
        }
        reload()
    }

    var isProjectFolder: Bool {
        guard let folder, let project = Self.projectFolder else { return false }
        return folder.standardizedFileURL == project.standardizedFileURL
    }

    func useProjectFolder() {
        if let project = Self.projectFolder { setFolder(project) }
    }

    func setFolder(_ url: URL) {
        folder = url
        UserDefaults.standard.set(url.path, forKey: Self.folderKey)
        reload()
    }

    /// Lets the user pick the folder. Returns true when one was chosen.
    @discardableResult
    func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use folder"
        panel.message = "Choose the folder with your quiz JSON files"
        if let folder { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        setFolder(url)
        return true
    }

    func revealInFinder() {
        guard let folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    func quiz(file: String) -> LoadedQuiz? { quizzes.first { $0.file == file } }

    func reload() {
        defer { watch(); reloads += 1 }
        guard let folder else {
            quizzes = []; invalid = []; rebuild(); loadError = nil
            return
        }
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else {
            quizzes = []; invalid = []; rebuild()
            loadError = "Can't read \(folder.path)"
            return
        }
        loadError = nil
        var loaded: [LoadedQuiz] = []
        var bad: [InvalidFile] = []
        // `*.schema.json` is the formal schema that lives next to the packs, not a pack.
        for name in names.sorted() where name.hasSuffix(".json") && !name.hasSuffix(".schema.json") {
            let url = folder.appendingPathComponent(name)
            do {
                let data = try Data(contentsOf: url)
                let obj = try JSONSerialization.jsonObject(with: data)
                let errors = Validation.validate(obj)
                if !errors.isEmpty { bad.append(.init(file: name, errors: errors)); continue }
                loaded.append(LoadedQuiz(file: name, quiz: try Validation.decode(obj)))
            } catch {
                bad.append(.init(file: name, errors: ["invalid JSON: \(error.localizedDescription)"]))
            }
        }
        quizzes = loaded
        invalid = bad
        rebuild()
    }

    private func rebuild() {
        bank = quizzes.flatMap { Sessions.bank($0) }
        categories = Array(Set(bank.map(\.q.category))).sorted()
        tags = Array(Set(bank.flatMap { $0.q.tags ?? [] })).sorted()
    }

    /// Watches the folder itself: adding, removing or atomically saving a file triggers a reload.
    private func watch() {
        watcher?.cancel()
        watcher = nil
        guard let folder else { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in self?.scheduleReload() }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    private func scheduleReload() {
        pendingReload?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.reload() }
        pendingReload = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    /// Writes a generated pack without overwriting an existing file. Returns the file name.
    func save(pack: QuizFile) throws -> String {
        guard let folder else { throw LibraryError.noFolder }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = Validation.slugify(pack.title)
        var file = "\(base).json"
        var i = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path) {
            file = "\(base)-\(i).json"; i += 1
        }
        let text = pack.orderedJSON().serialized() + "\n"
        try text.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
        reload()
        return file
    }

    enum LibraryError: LocalizedError {
        case noFolder
        var errorDescription: String? { "No quizzes folder configured. Choose one in Settings." }
    }
}
