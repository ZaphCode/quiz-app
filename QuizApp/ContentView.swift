import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Group {
            switch app.screen {
            case .home:
                if app.library.folder == nil { FolderOnboarding() } else { HomeView() }
            case .create:
                CreateView()
            case .setup(let target):
                SetupView(target: target).id(target)
            case .run(let session, let runId):
                RunnerView(session: session).id(runId)
            case .results(let finished, let chat):
                ResultsView(finished: finished, initialChat: chat).id(finished.id)
            }
        }
        .frame(minWidth: 820, minHeight: 560)
        .navigationTitle(app.title)
        .navigationSubtitle(app.subtitle)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    app.goHome()
                } label: {
                    Label("Home", systemImage: "house")
                }
                .help("Home")
                .disabled(app.screen == .home)
            }
            if app.screen == .home {
                ToolbarItemGroup(placement: .primaryAction) {
                    #if DEBUG
                    RebuildButton()
                    #endif
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Open QuizApp in Zed", systemImage: "chevron.left.forwardslash.chevron.right") {
                            openInZed(Repo.root)
                        }
                        Button("Open quizzes folder in Zed", systemImage: "chevron.left.forwardslash.chevron.right") {
                            if let folder = app.library.folder { openInZed(folder) }
                        }
                        .disabled(app.library.folder == nil)
                        Divider()
                        Button("Show quizzes folder in Finder", systemImage: "folder") {
                            app.library.revealInFinder()
                        }
                        .disabled(app.library.folder == nil)
                    } label: {
                        Label("Open in Zed", systemImage: "folder")
                    }
                    .menuIndicator(.hidden)
                    .help("Open in Zed")
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                UsageButton()
                if app.screen == .home { PublishButton() }
                Button {
                    app.library.reload()
                } label: {
                    Label("Reload quizzes", systemImage: "arrow.clockwise")
                }
                .help("Reload quizzes (⌘R)")
            }
        }
        // Files edited elsewhere do not always trigger a reload, so it also looks when the app comes to the front.
        .task(id: app.library.reloads) { await app.publisher.refresh(app.library.folder) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await app.publisher.refresh(app.library.folder) }
        }
        // Esc = back on setup / results (create and the runner handle it themselves).
        .onKeyDown { e in
            guard e.keyCode == Keys.escape, !Keys.blocked(e), !Keys.editingText else { return false }
            switch app.screen {
            case .setup, .results:
                app.home()
                return true
            default:
                return false
            }
        }
    }
}

/// The QuizApp repo (fallback when the source path is not on this machine).
private enum Repo {
    static let root: URL = {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // QuizApp (sources)
            .deletingLastPathComponent() // repo root
        return FileManager.default.fileExists(atPath: source.path)
            ? source : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Development/swift/QuizApp")
    }()
}

private func openInZed(_ folder: URL) {
    guard let zed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.zed.Zed") else {
        NSSound.beep()
        return
    }
    NSWorkspace.shared.open([folder], withApplicationAt: zed, configuration: NSWorkspace.OpenConfiguration())
}

#if DEBUG
/// Debug only: rebuilds the app from source with xcodebuild, replaces this bundle and relaunches.
struct RebuildButton: View {
    @State private var building = false
    @State private var error: String?

    var body: some View {
        Button {
            building = true
            Task {
                let result = await Rebuilder.run()
                building = false
                if let result { error = result }
            }
        } label: {
            if building { ProgressView().controlSize(.small) } else { Label("Rebuild", systemImage: "hammer") }
        }
        .disabled(building)
        .help("Rebuild from source and relaunch")
        .alert("Build failed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: {
            Text(error ?? "")
        }
    }
}

private enum Rebuilder {
    static let project = Repo.root

    /// Returns an error message, or nil on success (the app relaunches and quits).
    static func run() async -> String? {
        await Task.detached { () -> String? in
            func sh(_ args: [String]) -> (Int32, String) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                p.arguments = args
                p.currentDirectoryURL = project
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = pipe
                do { try p.run() } catch { return (-1, error.localizedDescription) }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                return (p.terminationStatus, String(decoding: data, as: UTF8.self))
            }
            let base = ["xcodebuild", "-project", "QuizApp.xcodeproj", "-scheme", "QuizApp", "-destination", "platform=macOS"]
            let (code, out) = sh(base + ["build"])
            guard code == 0 else {
                let errs = out.split(separator: "\n").filter { $0.contains("error:") }.prefix(5)
                return errs.isEmpty ? String(out.suffix(600)) : errs.joined(separator: "\n")
            }
            let (_, settings) = sh(base + ["-showBuildSettings"])
            var dir = ""
            for line in settings.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("BUILT_PRODUCTS_DIR = ") { dir = String(t.dropFirst("BUILT_PRODUCTS_DIR = ".count)) }
            }
            let built = URL(fileURLWithPath: dir).appendingPathComponent("QuizApp.app")
            let current = Bundle.main.bundleURL
            if built.standardizedFileURL != current.standardizedFileURL {
                let (c, o) = sh(["ditto", built.path, current.path])
                guard c == 0 else { return "Copy failed: \(o)" }
            }
            let (c, o) = sh(["open", "-n", current.path])
            guard c == 0 else { return "Relaunch failed: \(o)" }
            await MainActor.run { NSApp.terminate(nil) }
            return nil
        }.value
    }
}
#endif

/// First launch: no quizzes folder yet.
struct FolderOnboarding: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.questionmark")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Choose your quizzes folder").font(.title2.weight(.semibold))
            Text("QuizApp loads every `*.json` pack in that folder and reloads when files change.\nYou can change it later in Settings (⌘,).")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            HStack {
                if Library.projectFolder != nil {
                    Button("Use the PWA's quizzes/") { app.library.useProjectFolder() }
                        .buttonStyle(.borderedProminent)
                }
                Button("Choose folder…") { app.library.chooseFolder() }
            }
            .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    ContentView().environment(AppModel())
}
