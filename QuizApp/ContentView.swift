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
            ToolbarItemGroup(placement: .primaryAction) {
                UsageButton()
                Button {
                    app.library.reload()
                } label: {
                    Label("Reload quizzes", systemImage: "arrow.clockwise")
                }
                .help("Reload quizzes (⌘R)")
            }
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
            Button("Choose folder…") { app.library.chooseFolder() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    ContentView().environment(AppModel())
}
