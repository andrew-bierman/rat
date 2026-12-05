#if os(macOS)
import AppKit
import RatCore
import SwiftUI

struct OwnerRichContentView: View {
    let turn: Turn

    private var entries: [OwnerContentEntry] {
        OwnerContentEntry.displayGroups(turn.content ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if turn.content == nil || turn.role == "user", !turn.text.isEmpty {
                RatMarkdown(text: turn.text).equatable()
            }
            let entries = entries
            ForEach(entries.indices, id: \.self) { index in
                entry(entries[index])
            }
        }
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            guard OwnerMarkdown.permitsLink(url) else { return .discarded }
            return .systemAction
        })
    }

    @ViewBuilder
    private func entry(_ entry: OwnerContentEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let label = label(entry) {
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            if let notice = entry.notice {
                Text(notice).foregroundStyle(.secondary)
            } else if let content = entry.content {
                block(content)
            } else if let tool = entry.toolContent {
                switch tool.type {
                case "diff":
                    resource("File changes", detail: tool.path)
                    if let before = tool.oldText { RatCodeBlock(language: "Before", text: before) }
                    if let after = tool.newText { RatCodeBlock(language: "After", text: after) }
                case "terminal":
                    resource("Terminal preview unavailable", detail: tool.terminalId)
                default:
                    resource("Tool content preview unavailable", detail: tool.type)
                }
            }
        }
    }

    private func label(_ entry: OwnerContentEntry) -> String? {
        switch entry.source {
        case "tool": return entry.toolCallID.map { "Tool · \($0)" } ?? "Tool"
        case "thought": return "Agent thought"
        case "user_echo": return "Agent-reported user content"
        default: return nil
        }
    }

    @ViewBuilder
    private func block(_ content: OwnerContent) -> some View {
        switch content.type {
        case "text":
            RatMarkdown(text: content.text ?? "").equatable()
        case "image":
            RatInlineImage(
                data: content.data ?? "", mimeType: content.mimeType ?? "", uri: content.uri
            )
        case "resource_link":
            resource(content.title ?? content.name ?? "File reference", detail: content.uri)
            if let description = content.description { Text(description) }
            if let size = content.size, size >= 0 {
                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                    .font(.caption).foregroundStyle(.secondary)
            }
        case "resource":
            if let value = content.resource {
                resource(value.text == nil ? "Embedded binary resource" : "Embedded file", detail: value.uri)
                if let text = value.text {
                    RatCodeBlock(language: value.mimeType ?? "", text: text)
                } else if let bytes = value.blob, let type = value.mimeType, ["image/png", "image/jpeg"].contains(type) {
                    RatInlineImage(data: bytes, mimeType: type, uri: nil)
                } else if let mime = value.mimeType {
                    Text(mime).font(.caption).foregroundStyle(.secondary)
                }
            }
        case "audio":
            resource("Audio playback unavailable", detail: content.mimeType)
        default:
            resource("Content preview unavailable", detail: content.type)
        }
    }

    private func resource(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: "doc")
                .font(.callout.weight(.medium))
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct RatMarkdown: View, Equatable {
    let text: String

    private struct Section {
        let tableID: Int?
        var blocks: [OwnerMarkdown.Block]
    }

    private var sections: [Section] {
        var sections: [Section] = []
        for block in OwnerMarkdown.blocks(text) {
            let table = block.components.first { component in
                if case .table = component.kind { return true }
                return false
            }?.identity
            if let table, let last = sections.indices.last, sections[last].tableID == table {
                sections[last].blocks.append(block)
            } else {
                sections.append(Section(tableID: table, blocks: [block]))
            }
        }
        return sections
    }

    private func inline(_ attributed: AttributedString) -> Text {
        var text = attributed
        for run in text.runs where run.inlinePresentationIntent?.contains(.code) == true {
            text[run.range].font = .system(.body, design: .monospaced)
        }
        return Text(text)
    }

    @ViewBuilder
    private func block(_ block: OwnerMarkdown.Block) -> some View {
        switch block.components.first?.kind {
        case .header(let level):
            inline(block.text).font(level < 3 ? .title3.bold() : .headline)
                .accessibilityAddTraits(.isHeader)
        case .codeBlock(let language):
            let code = String(block.text.characters)
            RatCodeBlock(language: language ?? "", text: code.last == "\n" ? String(code.dropLast()) : code)
        case .thematicBreak:
            Divider()
        default:
            paragraph(block)
        }
    }

    private func paragraph(_ block: OwnerMarkdown.Block) -> some View {
        let lists = block.components.enumerated().compactMap { index, component -> String? in
            guard case .listItem(let ordinal) = component.kind, index + 1 < block.components.count else { return nil }
            if case .orderedList = block.components[index + 1].kind { return "\(ordinal)." }
            return "•"
        }
        let quoted = block.components.contains { if case .blockQuote = $0.kind { return true }; return false }
        return HStack(alignment: .firstTextBaseline, spacing: 7) {
            if quoted {
                Rectangle().fill(.secondary.opacity(0.4)).frame(width: 2)
                    .accessibilityHidden(true)
            }
            if let marker = lists.first { Text(marker).foregroundStyle(.secondary) }
            inline(block.text).lineSpacing(4)
        }
        .padding(.leading, CGFloat(max(0, lists.count - 1)) * 14)
    }

    private func table(_ blocks: [OwnerMarkdown.Block]) -> some View {
        var rows: [[OwnerMarkdown.Block]] = []
        var rowID: Int?
        for block in blocks {
            let row = block.components.first { component in
                switch component.kind {
                case .tableHeaderRow, .tableRow: return true
                default: return false
                }
            }?.identity
            if row != rowID || rows.isEmpty {
                rows.append([])
                rowID = row
            }
            rows[rows.count - 1].append(block)
        }
        return ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { column in
                            inline(rows[row][column].text)
                                .fontWeight(row == 0 ? .semibold : .regular)
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    var body: some View {
        let sections = sections
        VStack(alignment: .leading, spacing: 8) {
            ForEach(sections.indices, id: \.self) { index in
                let section = sections[index]
                if section.tableID != nil {
                    table(section.blocks)
                } else if let first = section.blocks.first {
                    block(first)
                }
            }
        }
    }

}

private struct RatInlineImage: View {
    let data: String
    let mimeType: String
    let uri: String?
    @State private var preview: CGImage?
    @State private var loaded = false

    private struct Payload: Equatable {
        let data: String
        let format: String
    }

    var body: some View {
        let payload = Payload(data: data, format: mimeType)
        VStack(alignment: .leading, spacing: 4) {
            if let preview {
                Image(preview, scale: 1, label: Text("Attached image"))
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 420, maxHeight: 280)
                    .clipShape(.rect(cornerRadius: 8))
            } else if loaded {
                Label("Image preview unavailable", systemImage: "photo")
            } else {
                ProgressView("Decoding image…")
            }
            if let detail = uri ?? (loaded && preview == nil ? mimeType : nil) {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: payload) {
            preview = nil
            loaded = false
            let decoded = await Task.detached(priority: .utility) {
                OwnerInlineImage.decode(base64: payload.data, mimeType: payload.format)
            }.value
            guard !Task.isCancelled else { return }
            preview = decoded
            loaded = true
        }
    }
}

struct RatCodeBlock: View {
    let language: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if !language.isEmpty { Text(language).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Copy code", systemImage: "document.on.document") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Copy code")
            }
            ScrollView(.horizontal) {
                Text(verbatim: text)
                    .font(.system(.callout, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(10)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 8))
    }
}
#endif
