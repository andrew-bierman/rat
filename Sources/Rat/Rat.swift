#if os(macOS)
import AppKit
import Darwin
import RatCore
import SwiftUI

@main
@MainActor
enum Rat {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "bind-codex" {
            // Observational hook. Never interfere with an agent turn.
            try? CodexHook.collect(FileHandle.standardInput.readDataToEndOfFile(),
                                   environment: ProcessInfo.processInfo.environment,
                                   rex: configuration(), registry: registry(),
                                   processIsAncestor: isAncestor)
            return
        }
        if CommandLine.arguments.dropFirst().first == "send" {
            let arguments = Array(CommandLine.arguments.dropFirst(2))
            guard arguments.count == 1,
                  let binding = registry().list().first(where: { $0.thread == arguments[0] }) else { exit(2) }
            do {
                try Conversation(binding: binding, registry: registry(), rex: configuration())
                    .send(String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self))
            } catch { exit(1) }
            return
        }
        #if DEBUG
        if CommandLine.arguments.dropFirst().first == "render-sample" {
            do {
                try RatSample.capture(arguments: Array(CommandLine.arguments.dropFirst(2)))
            } catch {
                FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                exit(1)
            }
            return
        }
        #endif
        Self.launch()
    }

    static func launch() { MacApp.main() }

    static func registry() -> Registry {
        let home = ProcessInfo.processInfo.environment["RAT_STATE_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        return Registry(directory: home.appendingPathComponent("Library/Application Support/Rat/Bindings", isDirectory: true))
    }

    static func configuration() -> Rex {
        Rex(executable: Rex.resolveExecutable(environment: ProcessInfo.processInfo.environment,
                                              home: FileManager.default.homeDirectoryForCurrentUser))
    }

    private static func isAncestor(_ pid: Int) -> Bool {
        let ps = URL(fileURLWithPath: "/bin/ps")
        var current = Int(getppid())
        for _ in 0..<12 {
            if current == pid { return true }
            guard current > 1, let output = try? Rex.run(ps, arguments: ["-o", "ppid=", "-p", String(current)]),
                  let next = Int(String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
                  next != current else { return false }
            current = next
        }
        return false
    }
}

@MainActor
private struct MacApp: App {
    @State private var drafts = ConversationDrafts()

    var body: some Scene {
        Window("Rex Conversations", id: "conversations") {
            ConversationPicker(registry: Rat.registry(), rex: Rat.configuration(), drafts: drafts)
                .frame(minWidth: 680, minHeight: 420)
        }
        .defaultSize(width: 1032, height: 660)
        .handlesExternalEvents(matching: ["pane"])

        WindowGroup("Rat Chat", id: "chat", for: RatCore.Binding.self) { $binding in
            if let binding {
                ConversationView(
                    conversation: Conversation(binding: binding, registry: Rat.registry(), rex: Rat.configuration()),
                    drafts: drafts
                )
                .id(binding)
                .frame(minWidth: 500, minHeight: 400)
            } else {
                ContentUnavailableView("Choose a Rex conversation", systemImage: "terminal")
            }
        }
        .commandsRemoved()
    }
}

@MainActor
private struct ConversationPicker: View {
    let registry: Registry
    let rex: Rex
    let drafts: ConversationDrafts
    @Environment(\.openWindow) private var openWindow
    @State private var bindings: [RatCore.Binding] = []
    @State private var status: String?

    @State private var selection: RatCore.Binding?

    var body: some View {
        ConversationSplit(rows: bindings.map { binding in
            ConversationRow(
                id: binding,
                title: "Codex",
                subtitle: "\(binding.session) · \(binding.pane)"
            )
        }, selection: $selection, status: status) {
            if let selection {
                ConversationView(
                    conversation: Conversation(binding: selection, registry: registry, rex: rex),
                    drafts: drafts
                )
                .id(selection)
            } else {
                ContentUnavailableView("Select a Conversation", systemImage: "bubble.left.and.bubble.right")
            }
        }
        .task {
            while !Task.isCancelled {
                let available = await Task.detached(priority: .utility) { registry.list() }.value
                guard !Task.isCancelled else { return }
                bindings = available
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .handlesExternalEvents(preferring: ["pane"], allowing: ["pane"])
        .onOpenURL { url in
            Task {
                let result = await Task.detached(priority: .userInitiated) {
                    Result { try registry.resolve(PaneLink(url: url), host: rex.hostID()) }
                }.value
                switch result {
                case .success(let binding):
                    status = nil
                    openWindow(id: "chat", value: binding)
                case .failure:
                    status = "No bound Codex conversation for this Rex pane."
                }
            }
        }
    }
}

@MainActor
private struct ConversationView: View {
    let conversation: Conversation
    let drafts: ConversationDrafts
    @State private var snapshot: TranscriptSnapshot?
    @State private var revision: Date?
    @State private var status: String?

    var body: some View {
        let binding = conversation.binding
        ConversationContent(
            turns: snapshot?.turns,
            draft: SwiftUI.Binding(
                get: { drafts.text(for: binding) },
                set: { drafts.update($0, for: binding) }
            ),
            status: status,
            sending: drafts.isSending(for: binding),
            send: send
        )
        .navigationTitle("Codex")
        .navigationSubtitle(conversation.binding.pane)
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .toolbar {
            Button("Open Terminal", systemImage: "terminal") {
                let conversation = conversation
                Task {
                    let result = await Task.detached { Result { try conversation.focusTerminal() } }.value
                    switch result {
                    case .success:
                        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.superlogical.rex") {
                            NSWorkspace.shared.openApplication(at: app, configuration: .init(), completionHandler: nil)
                        }
                    case .failure(let error):
                        status = error.localizedDescription
                    }
                }
            }
        }
    }

    private func reload() async {
        let conversation = conversation
        let previous = revision
        let result = await Task.detached(priority: .utility) {
            Result { try conversation.snapshot(after: previous) }
        }.value
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let update):
            if let update {
                snapshot = update.snapshot
                revision = update.modified
            }
        case .failure:
            snapshot = nil
            revision = nil
        }
    }

    private func send() {
        let conversation = conversation
        guard let submission = drafts.beginSend(for: conversation.binding) else { return }
        status = nil
        Task {
            let result = await Task.detached {
                Result { try conversation.send(submission.text) }
            }.value
            switch result {
            case .success:
                drafts.finishSend(submission, succeeded: true)
            case .failure(let error):
                drafts.finishSend(submission, succeeded: false)
                status = error.localizedDescription
            }
        }
    }
}
#else
@main enum Rat {
    static func main() { print("Rat requires macOS 14 or later.") }
}
#endif
