#if os(macOS)
import RatCore
import SwiftUI

struct ConversationRow<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    let subtitle: String
}

struct ConversationSplit<ID: Hashable, Detail: View>: View {
    let rows: [ConversationRow<ID>]
    @SwiftUI.Binding var selection: ID?
    var status: String?
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("Conversations") {
                    ForEach(rows) { row in
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.title)
                                Text(row.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            .padding(.vertical, 3)
                        } icon: {
                            Image(systemName: "bubble.left")
                        }
                        .tag(row.id)
                        .help(row.subtitle)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 224, max: 320)
            .overlay {
                if rows.isEmpty {
                    ContentUnavailableView("No Rex Conversations", systemImage: "terminal",
                                           description: Text("Start a new conversation or open a supported conversation in Rex."))
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let status {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
        } detail: {
            detail()
        }
    }
}

struct ConversationContent: View {
    let turns: [Turn]?
    @SwiftUI.Binding var draft: String
    var status: String?
    var sending = false
    var assistantName = "Agent"
    var streaming: Turn?
    var send: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(turns ?? []) { turn in
                            message(for: turn)
                        }
                        if let streaming { message(for: streaming) }
                        Color.clear.frame(height: 1).id("latest")
                    }
                    .frame(maxWidth: 620)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: turns?.count) { _, _ in proxy.scrollTo("latest", anchor: .bottom) }
                .onChange(of: streaming?.text) { _, text in
                    if text != nil { proxy.scrollTo("latest", anchor: .bottom) }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if let status {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("Message", text: $draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...6)
                        .disabled(send == nil)
                    Button("Send", systemImage: "arrow.up") { send?() }
                        .buttonStyle(.borderedProminent)
                        .disabled(send == nil || sending || turns == nil ||
                                  draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 28)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func message(for turn: Turn) -> some View {
        let isUser = turn.role == "user"
        let text = Text(turn.text)
            .font(.body)
            .lineSpacing(4)
            .textSelection(.enabled)
            .accessibilityLabel(isUser ? Text("You: \(turn.text)") : Text("\(assistantName): \(turn.text)"))

        if isUser {
            HStack(spacing: 0) {
                Spacer(minLength: 36)
                text
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                    .frame(maxWidth: 408, alignment: .trailing)
            }
        } else {
            text
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
