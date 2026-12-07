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
        if let operation = CommandLine.arguments.dropFirst().first,
           ["pane", "bridge", "transcript"].contains(operation) {
            let arguments = Array(CommandLine.arguments.dropFirst(2))
            guard arguments.count == 2 else {
                fputs("Usage: Rat \(operation) <Rex session ID> <Codex pane ID>\n", stderr)
                exit(2)
            }
            do {
                if operation == "pane" {
                    try EmbeddedPane.open(session: arguments[0], pane: arguments[1])
                } else {
                    let bridge = try ConversationBridge(session: arguments[0], pane: arguments[1],
                                                        registry: registry(), rex: configuration())
                    if operation == "bridge" { try bridge.serve() }
                    else { try bridge.export() }
                }
            } catch {
                fputs("Rat: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
            return
        }
        if CommandLine.arguments.dropFirst().first == "send" {
            let arguments = Array(CommandLine.arguments.dropFirst(2))
            guard arguments.count == 1,
                  let binding = registry().list().first(where: { $0.thread == arguments[0] }) else { exit(2) }
            do {
                try configuration().send(String(decoding: FileHandle.standardInput.readDataToEndOfFile(),
                                                as: UTF8.self), to: binding, isCurrent: { registry().isCurrent(binding) })
            } catch { exit(1) }
            return
        }
        Self.launch()
    }

    static func launch() { MacApp.main() }

    static func registry() -> Registry {
        let home = ProcessInfo.processInfo.environment["RAT_STATE_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        return Registry(home: home)
    }

    static func configuration() -> Rex {
        let settings = Bundle.main.url(forResource: "rex-path", withExtension: "txt")
        let bundled = settings.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let configured = ProcessInfo.processInfo.environment["RAT_REX"]
            ?? bundled?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "/usr/local/bin/rex"
        return Rex(executable: URL(fileURLWithPath: configured))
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
        WindowGroup("Rat") {
            ConversationView(rex: Rat.configuration())
                .frame(minWidth: 700, minHeight: 450)
        }
    }
}

@MainActor
private struct ConversationView: View {
    let rex: Rex
    let registry = Rat.registry()
    @AppStorage("selectedBinding") private var selected = ""
    @State private var bindings: [RatCore.Binding] = []
    @State private var turns: [Turn] = []
    @State private var loaded = ""
    @State private var lastModified: Date?
    @State private var draft = ""
    @State private var status: String?
    @State private var sending = false
    @State private var pendingPane: String?

    private var current: RatCore.Binding? { bindings.first { $0.id == selected } }

    var body: some View {
        NavigationSplitView {
            List(bindings, selection: SwiftUI.Binding<String?>(
                get: { selected.isEmpty ? nil : selected },
                set: { selected = $0 ?? "" }
            )) { binding in
                VStack(alignment: .leading, spacing: 4) {
                    Text("Codex").font(.headline)
                    Text(binding.thread.prefix(12)).font(.caption.monospaced())
                }
                .tag(binding.id)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 215)
            .navigationTitle("Rex threads")
        } detail: {
            if let current {
                conversation(current)
            } else {
                ContentUnavailableView("No Rex threads", systemImage: "terminal",
                                       description: Text("Install the Rat hook, then start Codex in Rex."))
            }
        }
        .task {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onOpenURL { url in
            guard url.scheme == "rat", url.host == "pane",
                  let pane = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "id" })?.value else { return }
            pendingPane = pane
            selectPending()
        }
    }

    private func conversation(_ binding: RatCore.Binding) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if loaded == binding.id {
                            ForEach(turns) { turn in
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
                .onChange(of: turns.count) { _, _ in proxy.scrollTo("latest", anchor: .bottom) }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                HStack(alignment: .bottom) {
                    TextField("Message Codex", text: $draft, axis: .vertical)
                        .lineLimit(2...6).textFieldStyle(.roundedBorder)
                        .disabled(sending)
                    Button("Send", systemImage: "arrow.up") { send(to: binding) }
                        .disabled(sending || loaded != binding.id || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding()
        }
        .navigationTitle("Codex in Rex")
        .toolbar {
            Button("Open Terminal", systemImage: "terminal") {
                let rex = rex
                Task {
                    let result = await Task.detached { Result { try rex.focus(binding) } }.value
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

    private func selectPending() {
        if let pendingPane, let match = bindings.first(where: { $0.pane == pendingPane }) {
            selected = match.id
            self.pendingPane = nil
        }
    }

    private func reload() async {
        let registry = registry
        let available = await Task.detached(priority: .utility) { registry.list() }.value
        bindings = available
        selectPending()
        if !available.contains(where: { $0.id == selected }) { selected = available.first?.id ?? "" }
        guard let binding = current else { return }
        let previous = loaded == binding.id ? lastModified : nil
        let result = await Task.detached(priority: .utility) {
            Result { () -> (Date?, TranscriptSnapshot)? in
                let url = URL(fileURLWithPath: binding.transcript)
                let modified = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                if let modified, modified == previous { return nil }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                return (modified, try Transcript.snapshot(data, thread: binding.thread))
            }
        }.value
        guard selected == binding.id else { return }
        switch result {
        case .success(let snapshot):
            if let (modified, current) = snapshot {
                if turns != current.turns { turns = current.turns }
                lastModified = modified
                loaded = binding.id
            }
        case .failure:
            loaded = ""
            lastModified = nil
            turns = []
        }
    }

    private func send(to binding: RatCore.Binding) {
        let message = draft
        let rex = rex
        let registry = registry
        sending = true
        status = nil
        Task {
            let result = await Task.detached { Result { try rex.send(message, to: binding, isCurrent: { registry.isCurrent(binding) }) } }.value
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
