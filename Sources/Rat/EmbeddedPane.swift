#if os(macOS)
import Foundation
import RatCore

enum EmbeddedPane {
    enum Failure: LocalizedError {
        case noRexWeb, missingResources, helperFailed
        var errorDescription: String? {
            switch self {
            case .noRexWeb: return "Install RexWeb before opening an embedded Rat pane."
            case .missingResources: return "Build Rat.app with scripts/build-app.sh before opening a pane."
            case .helperFailed: return "Rat's embedded pane could not start."
            }
        }
    }

    static func open(session: String, pane: String) throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("Applications/RexWeb.app/Contents/Resources/rexweb-pane"),
            URL(fileURLWithPath: "/Applications/RexWeb.app/Contents/Resources/rexweb-pane"),
        ]
        guard let paneProgram = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw Failure.noRexWeb
        }
        guard let script = Bundle.main.url(forResource: "pane", withExtension: "py"),
              let executable = Bundle.main.executableURL else { throw Failure.missingResources }
        let process = Process()
        let python = [ProcessInfo.processInfo.environment["RAT_PYTHON"],
                      "/Library/Developer/CommandLineTools/usr/bin/python3", "/usr/bin/python3"]
            .compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = [script.path, executable.path, paneProgram.path, session, pane]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.helperFailed }
    }
}

struct ConversationBridge {
    private enum Failure: LocalizedError {
        case noBinding
        var errorDescription: String? { "Start a bound Codex conversation in the selected Rex pane first." }
    }

    private struct Request: Decodable {
        let operation: String
        let text: String?
    }

    private struct Response: Encodable {
        let schema = "rat.bridge.v1"
        var ready: Bool? = nil
        var snapshot: TranscriptSnapshot? = nil
        var sent: Bool? = nil
        var error: String? = nil
    }

    let binding: Binding
    let registry: Registry
    let rex: Rex

    init(session: String, pane: String, registry: Registry, rex: Rex) throws {
        let host = try rex.hostID()
        guard let binding = registry.list().first(where: { $0.host == host && $0.session == session && $0.pane == pane }) else {
            throw Failure.noBinding
        }
        self.binding = binding
        self.registry = registry
        self.rex = rex
    }

    func export() throws {
        try write(snapshot())
    }

    func serve() throws {
        try rex.validate(binding)
        try write(Response(ready: true))
        while let line = readLine() {
            guard let request = try? JSONDecoder().decode(Request.self, from: Data(line.utf8)) else {
                try write(Response(error: "bad_request"))
                continue
            }
            let response: Response
            do {
                switch request.operation {
                case "read":
                    response = try Response(snapshot: snapshot())
                case "send":
                    guard let text = request.text else { throw RatError.invalidPrompt }
                    try rex.send(text, to: binding, isCurrent: { registry.isCurrent(binding) })
                    response = Response(sent: true)
                default:
                    response = Response(error: "bad_request")
                }
            } catch RatError.threadMismatch {
                response = Response(error: "thread_changed")
            } catch RatError.invalidPrompt {
                response = Response(error: "bad_request")
            } catch {
                response = Response(error: "unavailable")
            }
            try write(response)
        }
    }

    private func snapshot() throws -> TranscriptSnapshot {
        guard registry.isCurrent(binding) else { throw RatError.threadMismatch }
        let data = try Data(contentsOf: URL(fileURLWithPath: binding.transcript), options: .mappedIfSafe)
        return try Transcript.snapshot(data, thread: binding.thread)
    }

    private func write(_ value: some Encodable) throws {
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(value) + Data([10]))
    }
}
#endif
