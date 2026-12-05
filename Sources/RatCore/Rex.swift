import Foundation

public struct Rex: Sendable {
    public typealias Command = @Sendable ([String], Data?) throws -> Data
    let command: Command

    public init(command: @escaping Command) { self.command = command }

    public init(executable: URL) {
        self.init { arguments, input in
            try Self.run(executable, arguments: ["--autostart=false", "--timeout", "3s"] + arguments, input: input)
        }
    }

    public static func resolveExecutable(environment: [String: String], home: URL) -> URL {
        if let override = environment["RAT_REX"] { return URL(fileURLWithPath: override) }
        let pathDirectories = (environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }
            .map { URL(fileURLWithPath: String($0), isDirectory: true) }
        let standardDirectories = [
            home.appendingPathComponent(".local/bin", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/bin", isDirectory: true),
        ]
        return (pathDirectories + standardDirectories).map { $0.appendingPathComponent("rex") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
            ?? URL(fileURLWithPath: "/usr/local/bin/rex")
    }

    public func hostID() throws -> String {
        struct Server: Decodable { let host_id: String }
        return try JSONDecoder().decode(Server.self, from: command(["whoami", "--json"], nil)).host_id
    }

    public func foregroundCodex(session: String, pane: String) throws -> Int {
        struct ProcessInfo: Decodable {
            struct Entry: Decodable { let name: String; let pid: Int }
            let foreground: Entry?
        }
        let output = try command(["block", "call", "-s", session, "-b", pane, "process"], nil)
        let status = try JSONDecoder().decode(ProcessInfo.self, from: output)
        guard let entry = status.foreground, entry.name == "codex", entry.pid > 0 else { throw RatError.paneChanged }
        return entry.pid
    }

    public func send(_ text: String, to binding: Binding, isCurrent: () -> Bool) throws {
        guard text.utf8.count <= 8192, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !text.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t"
              }) else { throw RatError.invalidPrompt }
        try validate(binding)
        let scope = ["-s", binding.session, "-b", binding.pane]
        struct Mode: Decodable { let number: Int; let set: Bool }
        struct TerminalModes: Decodable { let modes: [Mode] }
        let output = try command(["block", "call"] + scope + ["modes"], nil)
        let modes = try JSONDecoder().decode(TerminalModes.self, from: output).modes
        guard modes.contains(where: { $0.number == 2004 && $0.set }) else { throw RatError.unavailablePaste }

        guard isCurrent() else { throw RatError.threadMismatch }
        let envelope: [String: Any] = [
            "session_id": binding.session, "block_id": binding.pane,
            "event": ["type": "paste", "payload": ["text": text]],
        ]
        _ = try command(["api", "call", "block.event", "-"], JSONSerialization.data(withJSONObject: envelope))
        try validate(binding)
        guard isCurrent() else { throw RatError.threadMismatch }
        _ = try command(["send-key"] + scope + ["enter"], nil)
    }

    public func focus(_ binding: Binding) throws {
        guard try hostID() == binding.host else { throw RatError.paneChanged }
        _ = try command(["focus", "-s", binding.session, binding.pane], nil)
    }

    public func validate(_ binding: Binding) throws {
        guard try hostID() == binding.host,
              try foregroundCodex(session: binding.session, pane: binding.pane) == binding.pid else {
            throw RatError.paneChanged
        }
    }

    public static func run(_ executable: URL, arguments: [String], input: Data? = nil,
                           environment inheritedEnvironment: [String: String] = ProcessInfo.processInfo.environment) throws -> Data {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = inheritedEnvironment
        environment.removeValue(forKey: "REX_SERVER")
        environment.removeValue(forKey: "REX_HOST")
        environment.removeValue(forKey: "REX_SESSION")
        environment.removeValue(forKey: "REX_BLOCK")
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let inputPipe = input.map { _ in Pipe() }
        if let inputPipe { process.standardInput = inputPipe }
        try process.run()
        if let inputPipe, let input {
            try inputPipe.fileHandleForWriting.write(contentsOf: input)
            try inputPipe.fileHandleForWriting.close()
        }
        let result = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            // Do not expose input, IDs, paths, or stderr in the UI.
            let operation = arguments.first(where: { !$0.hasPrefix("-") && $0 != "3s" }) ?? "operation"
            throw RatError.commandFailed(operation)
        }
        return result
    }
}
