#if os(macOS)
import Foundation

public struct OwnerTurnPage: Decodable, Sendable {
    public let id: String
    public let active: Bool
    public let stopping: Bool
    public let stopReason: String?
    public let error: String?
    public let cursor: Int
    public let dropped: Bool
    public let permissions: [OwnerPermission]
    let events: [Event]

    enum CodingKeys: String, CodingKey {
        case id, active, stopping, error, cursor, dropped, permissions, events
        case stopReason = "stop_reason"
    }

    enum Event: Decodable, Sendable {
        case text(String)
        case rich(OwnerContentEntry)
        case tool(id: String, title: String?, status: String?)
        case unknown

        private enum Keys: String, CodingKey {
            case kind, text, title, status, block
            case toolID = "tool_call_id"
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            switch try values.decode(String.self, forKey: .kind) {
            case "assistant_text":
                self = .text(try values.decode(String.self, forKey: .text))
            case "rich_content":
                self = .rich(try values.decode(OwnerContentEntry.self, forKey: .block))
            case "tool_call", "tool_call_update":
                self = .tool(id: try values.decode(String.self, forKey: .toolID),
                             title: try values.decodeIfPresent(String.self, forKey: .title),
                             status: try values.decodeIfPresent(String.self, forKey: .status))
            default:
                self = .unknown
            }
        }
    }
}

public struct OwnerPermission: Decodable, Identifiable, Sendable {
    public struct Option: Decodable, Identifiable, Sendable {
        public let id: String
        public let name: String
        public let kind: String

        private enum CodingKeys: String, CodingKey { case id = "optionId"; case name, kind }
    }

    public struct Tool: Decodable, Sendable {
        public let toolCallId: String
        public let title: String?
    }

    public let id: UInt64
    public let toolCall: Tool
    public let options: [Option]

    private enum CodingKeys: String, CodingKey {
        case id = "permission_id"
        case toolCall = "tool_call"
        case options
    }
}

/// The visible tail of the owner's current turn. Durable messages come from replay.
public struct OwnerLiveTurn: Sendable {
    public struct Tool: Identifiable, Sendable {
        public let id: String
        public fileprivate(set) var title: String?
        public fileprivate(set) var status: String?
    }

    public private(set) var page: OwnerTurnPage?
    public private(set) var text = ""
    private var content: [OwnerContentEntry] = []
    public private(set) var tools: [Tool] = []
    public private(set) var truncated = false
    public private(set) var updatesDropped = false

    public init() {}

    public mutating func apply(_ next: OwnerTurnPage?) {
        if next?.id != page?.id || next?.dropped == true {
            text = ""
            content = []
            tools = []
            updatesDropped = next?.dropped == true
            truncated = updatesDropped
        }
        page = next
        guard let next else { return }
        for event in next.events {
            switch event {
            case .text(let chunk):
                content.append(.text(chunk))
                text += chunk
                if text.utf8.count > 32 * 1024 {
                    let tail = text.utf8.suffix(32 * 1024).drop(while: { $0 & 0xc0 == 0x80 })
                    text = String(decoding: tail, as: UTF8.self)
                    truncated = true
                }
            case .rich(let entry):
                content.append(entry)
            case .tool(let id, let title, let status):
                if let index = tools.firstIndex(where: { $0.id == id }) {
                    if let title { tools[index].title = title }
                    if let status { tools[index].status = status }
                } else {
                    if tools.count == 32 { tools.removeFirst() }
                    tools.append(Tool(id: id, title: title, status: status))
                }
            case .unknown:
                break
            }
        }
    }

    public var streamingMessage: Turn? {
        guard !content.isEmpty else { return nil }
        return Turn(id: Int.max, role: "assistant", text: text, content: content)
    }
}
#endif
