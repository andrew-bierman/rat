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

private struct MacApp: App {
    var body: some Scene {
        Window("Rex Conversations", id: "conversations") {
            ConversationPicker(registry: Rat.registry(), rex: Rat.configuration())
                .frame(minWidth: 360, minHeight: 300)
        }
        .handlesExternalEvents(matching: ["pane"])

        WindowGroup("Rat Chat", id: "chat", for: RatCore.Binding.self) { $binding in
            if let binding {
                ConversationView(conversation: Conversation(binding: binding, registry: Rat.registry(),
                                                            rex: Rat.configuration()))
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
    @Environment(\.openWindow) private var openWindow
    @State private var bindings: [RatCore.Binding] = []
    @State private var status: String?

    var body: some View {
        VStack {
            if let status { Text(status).font(.caption).foregroundStyle(.secondary).padding() }
            if bindings.isEmpty {
                ContentUnavailableView("No Rex conversations", systemImage: "terminal",
                                       description: Text("Start Codex in Rex with the Rat hook enabled."))
            } else {
                List(bindings) { binding in
                    Button {
                        openWindow(id: "chat", value: binding)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Codex").font(.headline)
                            Text("\(binding.session) · \(binding.pane)").font(.caption.monospaced())
                            Text(binding.thread).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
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
    @State private var snapshot: TranscriptSnapshot?
    @State private var revision: Date?
    @State private var draft = ""
    @State private var status: String?
    @State private var sending = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if let snapshot {
                            ForEach(snapshot.turns) { turn in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(turn.role == "user" ? "You" : "Codex")
                                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    Text(turn.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(12)
                                .background(turn.role == "user" ? Color.accentColor.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                        Color.clear.frame(height: 1).id("latest")
                    }
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                    .padding(20)
                }
                .onChange(of: snapshot?.turns.count) { _, _ in proxy.scrollTo("latest", anchor: .bottom) }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                HStack(alignment: .bottom) {
                    TextField("Message Codex", text: $draft, axis: .vertical)
                        .lineLimit(2...6).textFieldStyle(.roundedBorder)
                        .disabled(sending)
                    Button("Send", systemImage: "arrow.up") { send() }
                        .disabled(sending || snapshot == nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
        .navigationTitle("Codex · \(conversation.binding.pane)")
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
        let message = draft
        let conversation = conversation
        sending = true
        status = nil
        Task {
            let result = await Task.detached { Result { try conversation.send(message) } }.value
            sending = false
            switch result {
            case .success: draft = ""
            case .failure(let error): status = error.localizedDescription
            }
        }
    }
}
#else
@main enum Rat {
    static func main() { print("Rat requires macOS 14 or later.") }
}
#endif
