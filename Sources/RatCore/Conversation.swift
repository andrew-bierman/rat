import Foundation

public struct PaneLink: Equatable, Sendable {
    public let session: String
    public let pane: String

    public init(url: URL) throws {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "rat", components.host == "pane", components.path.isEmpty,
              components.port == nil, components.user == nil, components.password == nil,
              components.fragment == nil, let items = components.queryItems, items.count == 2,
              let session = items.first(where: { $0.name == "session" })?.value, !session.isEmpty,
              let pane = items.first(where: { $0.name == "id" })?.value, !pane.isEmpty else {
            throw RatError.paneChanged
        }
        self.session = session
        self.pane = pane
    }
}

public struct TranscriptSnapshot: Codable, Equatable, Sendable {
    public let schema: String

    public let thread: String
    public let turns: [Turn]

    init(thread: String, turns: [Turn]) {
        self.schema = "rat.transcript.v1"
        self.thread = thread
        self.turns = turns
    }
}

public struct Conversation: Sendable {
    public let binding: Binding
    private let registry: Registry
    private let rex: Rex

    public init(binding: Binding, registry: Registry, rex: Rex) {
        self.binding = binding
        self.registry = registry
        self.rex = rex
    }

    public func snapshot(after previous: Date? = nil) throws -> (modified: Date?, snapshot: TranscriptSnapshot)? {
        let url = URL(fileURLWithPath: binding.transcript)
        let modified = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let modified, modified == previous { return nil }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let turns = try Transcript.read(data, thread: binding.thread)
        return (modified, TranscriptSnapshot(thread: binding.thread, turns: turns))
    }

    public func send(_ message: String) throws {
        try rex.send(message, to: binding, isCurrent: { registry.isCurrent(binding) })
    }

    public func focusTerminal() throws {
        try rex.focus(binding)
    }
}
