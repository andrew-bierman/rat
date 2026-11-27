import Foundation

public struct Binding: Codable, Hashable, Identifiable, Sendable {
    public let host: String
    public let session: String
    public let pane: String
    public let thread: String
    public let transcript: String
    public let pid: Int

    public var id: String { "\(host)/\(session)/\(pane)/\(thread)" }

    public init(host: String, session: String, pane: String, thread: String, transcript: String, pid: Int) {
        self.host = host
        self.session = session
        self.pane = pane
        self.thread = thread
        self.transcript = transcript
        self.pid = pid
    }
}

public struct Turn: Codable, Equatable, Identifiable, Sendable {
    public let id: Int
    public let role: String
    public let text: String
}

public struct TranscriptSnapshot: Codable, Equatable, Sendable {
    public let schema: String
    public let thread: String
    public let turns: [Turn]

    public init(thread: String, turns: [Turn]) {
        self.schema = "rat.transcript.v1"
        self.thread = thread
        self.turns = turns
    }
}

public enum RatError: LocalizedError {
    case threadMismatch, paneChanged, unavailablePaste, invalidPrompt, commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .threadMismatch: return "The transcript does not match this Codex thread."
        case .paneChanged: return "This pane is no longer running the bound Codex process."
        case .unavailablePaste: return "The terminal is not ready for chat input. Check the Codex prompt in Rex."
        case .invalidPrompt: return "Enter a message under 8 KB without control characters."
        case .commandFailed(let command): return "Rex could not complete \(command). Check the pane before retrying."
        }
    }
}

public enum Transcript {
    private struct Record: Decodable {
        let type: String
        let payload: Payload
    }

    private struct Payload: Decodable {
        let id: String?
        let type: String?
        let thread_id: String?
        let item: Item?
    }

    private struct Item: Decodable {
        let id: String
        let type: String
        let content: [Content]
    }

    private struct Content: Decodable {
        let text: String?
    }

    public static func snapshot(_ data: Data, thread: String) throws -> TranscriptSnapshot {
        TranscriptSnapshot(thread: thread, turns: try read(data, thread: thread))
    }

    public static func read(_ data: Data, thread: String) throws -> [Turn] {
        let lines = data.split(separator: 10, omittingEmptySubsequences: false).dropLast()
        let decoder = JSONDecoder()
        guard let header = lines.first.flatMap({ try? decoder.decode(Record.self, from: Data($0)) }),
              header.type == "session_meta", header.payload.id == thread else {
            throw RatError.threadMismatch
        }
        var seen = Set<String>()
        return lines.enumerated().compactMap { index, line in
            guard let record = try? decoder.decode(Record.self, from: Data(line)),
                  record.type == "event_msg", record.payload.type == "item_completed",
                  record.payload.thread_id == thread, let item = record.payload.item,
                  ["UserMessage", "AgentMessage"].contains(item.type),
                  seen.insert(item.id).inserted else { return nil }
            let text = item.content.compactMap(\.text).joined(separator: "\n")
            return text.isEmpty ? nil : Turn(id: index, role: item.type == "UserMessage" ? "user" : "assistant", text: text)
        }
    }
}

public struct Registry: Sendable {
    let directory: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        directory = home.appendingPathComponent("Library/Application Support/Rat/Bindings", isDirectory: true)
    }

    public func record(_ binding: Binding) throws {
        let parts = [binding.host, binding.session, binding.pane, binding.thread]
        guard parts.allSatisfy(Self.safeID), binding.transcript.hasPrefix("/") else { throw RatError.threadMismatch }
        let file = bindingFile(binding)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(binding).write(to: file, options: .atomic)
    }

    public func isCurrent(_ binding: Binding) -> Bool {
        guard let data = try? Data(contentsOf: bindingFile(binding)),
              let current = try? JSONDecoder().decode(Binding.self, from: data) else { return false }
        return current == binding
    }

    private func bindingFile(_ binding: Binding) -> URL {
        directory.appendingPathComponent([binding.host, binding.session, binding.pane].joined(separator: "_") + ".json")
    }

    public func list() -> [Binding] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.sorted {
            let key: Set<URLResourceKey> = [.contentModificationDateKey]
            return ((try? $0.resourceValues(forKeys: key).contentModificationDate) ?? .distantPast)
                > ((try? $1.resourceValues(forKeys: key).contentModificationDate) ?? .distantPast)
        }.compactMap { file in
            guard file.pathExtension == "json", let data = try? Data(contentsOf: file),
                  let binding = try? JSONDecoder().decode(Binding.self, from: data) else { return nil }
            return binding
        }
    }

    private static func safeID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9:-]{1,96}$"#, options: .regularExpression) != nil
    }
}
