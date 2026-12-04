//
//  QuizAppApp.swift
//  QuizApp
//
//  Created by Omar Armando Urquidez Castro on 03/12/26.
//

import SwiftUI

@main
struct QuizAppApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        Window("Quiz", id: "main") {
            ContentView()
                .environment(app)
        }
        .defaultSize(width: 1100, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Generate Quiz with AI…") { app.screen = .create }
                    .keyboardShortcut("n")
                    .disabled(app.isRunning)
                Button("Quick Quiz from Bank…") { app.screen = .setup(.quick) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(app.isRunning || app.library.bank.isEmpty)
                Divider()
                Button("Choose Quizzes Folder…") { app.library.chooseFolder() }
                    .keyboardShortcut("o")
                Button("Show Quizzes Folder in Finder") { app.library.revealInFinder() }
                    .disabled(app.library.folder == nil)
                Button("Reload Quizzes") { app.library.reload() }
                    .keyboardShortcut("r")
            }
        }

        Settings {
            SettingsView()
                .environment(app)
        }
    }
}
