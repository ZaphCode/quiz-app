import SwiftUI

/// Uploads the quizzes that were created, edited or deleted here, so the web app gets them.
struct PublishButton: View {
    @Environment(AppModel.self) private var app
    @State private var open = false

    var body: some View {
        let publisher = app.publisher
        if let status = publisher.status {
            Button {
                publisher.clearResult()
                open.toggle()
            } label: {
                if publisher.publishing {
                    ProgressView().controlSize(.small)
                } else if status.pending > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "icloud.and.arrow.up")
                        Text("\(status.pending)").font(.system(size: 11, design: .monospaced))
                    }
                } else {
                    Label("Publish quizzes", systemImage: "checkmark.icloud")
                }
            }
            .help(status.pending > 0 ? "Publish quizzes: \(status.pending) to upload" : "Every quiz is published")
            .accessibilityLabel(status.pending > 0 ? "Publish quizzes, \(status.pending) to upload" : "Every quiz is published")
            .popover(isPresented: $open, arrowEdge: .bottom) { PublishPopover(status: status) }
        }
    }
}

private struct PublishPopover: View {
    @Environment(AppModel.self) private var app
    var status: QuizPublisher.Status

    var body: some View {
        let publisher = app.publisher
        let broken = Set(app.library.invalid.map(\.file)).intersection(status.changes.filter { $0.kind != .deleted }.map(\.file)).sorted()
        VStack(alignment: .leading, spacing: 10) {
            Text("Publish quizzes").font(.headline)
            if status.pending == 0 {
                Text(publisher.published ? "Published. The web app will offer the update in a minute or two." : "Every quiz is already on GitHub.")
                    .foregroundStyle(.secondary)
            } else {
                Text(status.changes.isEmpty ? "Saved on this Mac, but not uploaded yet." : "These files will be uploaded to GitHub and to the web app.")
                    .foregroundStyle(.secondary)
                if !status.changes.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(status.changes) { c in
                                HStack(spacing: 8) {
                                    Text(c.kind.rawValue)
                                        .font(.caption)
                                        .foregroundStyle(c.kind == .deleted ? Theme.err : .secondary)
                                        .frame(width: 48, alignment: .leading)
                                    Text(c.file).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 220)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !broken.isEmpty {
                Text("Fix these first, the web app can't load them: \(broken.joined(separator: ", "))").font(.caption).foregroundStyle(Theme.err)
            }
            if let e = publisher.error {
                Text(e).font(.caption).foregroundStyle(Theme.err).textSelection(.enabled)
            }
            if status.pending > 0 {
                HStack {
                    Spacer()
                    if publisher.publishing { ProgressView().controlSize(.small) }
                    Button(publisher.publishing ? "Publishing…" : "Publish") {
                        if let folder = app.library.folder { Task { await publisher.publish(folder) } }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(publisher.publishing || !broken.isEmpty)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(width: 340)
    }
}
