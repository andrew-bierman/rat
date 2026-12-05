#if os(macOS)
import RatCore
import SwiftUI

struct ConversationRow<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    var subtitle: String? = nil
    var detailHelp: String? = nil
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
                                if let subtitle = row.subtitle {
                                    Text(subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .lineLimit(1)
                            .padding(.vertical, 3)
                        } icon: {
                            Image(systemName: "bubble.left")
                        }
                        .tag(row.id)
                        .help(row.detailHelp ?? row.subtitle ?? row.title)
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
    var activity: AnyView?
    var permissionID: UInt64?
    var stop: (() -> Void)?
    var stopDisabled = false
    var send: (() -> Void)?
    var rich = false
    var hasAttachments = false
    var composerAccessory: AnyView?
    var attachmentList: AnyView?

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(turns ?? []) { turn in
                            message(for: turn)
                        }
                        if let streaming { message(for: streaming) }
                        activity
                        Color.clear.frame(height: 1).id("latest")
                    }
                    .frame(maxWidth: 620)
                    .padding(.horizontal, 28)
                    .padding(.top, 24)
                    .padding(.bottom, activity == nil ? 24 : 0)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(activity == nil ? nil : .bottom)
                .onChange(of: turns?.count) { _, _ in proxy.scrollTo("latest", anchor: .bottom) }
                .onChange(of: permissionID) { _, id in
                    if id != nil { proxy.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: streaming) { _, message in
                    if message != nil { proxy.scrollTo("latest", anchor: .bottom) }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                if let status {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                attachmentList
                HStack(alignment: .bottom, spacing: 8) {
                    composerAccessory
                    TextField("Message", text: $draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...6)
                        .disabled(send == nil)
                    if let stop {
                        Button("Stop", systemImage: "stop.fill", action: stop)
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Stop response")
                            .disabled(stopDisabled)
                    } else {
                        Button("Send", systemImage: "arrow.up") { send?() }
                            .buttonStyle(.borderedProminent)
                            .disabled(send == nil || sending || turns == nil ||
                                      (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hasAttachments))
                    }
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
        let text = Group {
            if rich {
                OwnerRichContentView(turn: turn)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(isUser ? "You" : assistantName)
            } else {
                Text(turn.text)
                    .font(.body)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .accessibilityLabel(isUser ? Text("You: \(turn.text)") : Text("\(assistantName): \(turn.text)"))
            }
        }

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
