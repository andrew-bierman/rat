#if os(macOS)
import Foundation
import Observation

public struct OwnerPromptCapabilities: Codable, Equatable, Sendable {
    public let image: Bool
    public let embeddedContext: Bool
    public let resourceLink: Bool
    public let audio: Bool
}

public enum OwnerAttachment: Encodable, Equatable, Sendable {
    case fileReference(uri: String, name: String, size: UInt64)
    case embeddedText(uri: String, text: String)
    case image(data: String, mimeType: String)

    private enum Key: String, CodingKey { case type, uri, name, size, text, data, mimeType }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        switch self {
        case let .fileReference(uri, name, size):
            try values.encode("resource_link", forKey: .type)
            try values.encode(uri, forKey: .uri)
            try values.encode(name, forKey: .name)
            try values.encode(size, forKey: .size)
        case let .embeddedText(uri, text):
            try values.encode("resource", forKey: .type)
            try values.encode(uri, forKey: .uri)
            try values.encode(text, forKey: .text)
        case let .image(data, mimeType):
            try values.encode("image", forKey: .type)
            try values.encode(data, forKey: .data)
            try values.encode(mimeType, forKey: .mimeType)
        }
    }
}

public struct OwnerContent: Codable, Equatable, Sendable {
    public struct Resource: Codable, Equatable, Sendable {
        public let uri: String
        public let mimeType: String?
        public let text: String?
        public let blob: String?
    }

    public let type: String
    public var text: String? = nil
    public var data: String? = nil
    public var mimeType: String? = nil
    public var uri: String? = nil
    public var name: String? = nil
    public var title: String? = nil
    public var description: String? = nil
    public var size: Int? = nil
    public var resource: Resource? = nil
}

public struct OwnerContentEntry: Codable, Equatable, Sendable {
    public struct ToolContent: Codable, Equatable, Sendable {
        public let type: String
        public let path: String?
        public let oldText: String?
        public let newText: String?
        public let terminalId: String?
    }

    public let source: String
    public var content: OwnerContent? = nil
    public var notice: String? = nil
    public var toolCallID: String? = nil
    public var toolContent: ToolContent? = nil

    enum CodingKeys: String, CodingKey {
        case source, content, notice
        case toolCallID = "tool_call_id"
        case toolContent = "tool_content"
    }

    static func text(_ text: String) -> Self {
        Self(source: "assistant", content: OwnerContent(type: "text", text: text))
    }

    public static func displayGroups(_ entries: [Self]) -> [Self] {
        var groups: [Self] = []
        for entry in entries {
            if entry.content?.type == "text", let text = entry.content?.text,
               let last = groups.indices.last, groups[last].content?.type == "text",
               groups[last].source == entry.source, entry.source != "tool" {
                groups[last].content?.text?.append(text)
            } else {
                groups.append(entry)
            }
        }
        return groups
    }
}
public struct OwnerPickedAttachment: Identifiable {
    public let id = UUID()
    public let name: String
    public let summary: String
    public let value: OwnerAttachment

    public init(name: String, summary: String, value: OwnerAttachment) {
        self.name = name
        self.summary = summary
        self.value = value
    }
}

@MainActor
@Observable
public final class OwnerAttachmentDrafts {
    private var picks: [OwnerIdentity: [OwnerPickedAttachment]] = [:]

    public init() {}

    public subscript(identity: OwnerIdentity) -> [OwnerPickedAttachment] {
        get { picks[identity] ?? [] }
        set { picks[identity] = newValue.isEmpty ? nil : newValue }
    }
}
#endif
