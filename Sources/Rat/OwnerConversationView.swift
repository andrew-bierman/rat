#if os(macOS)
import RatCore
import SwiftUI

@MainActor
struct OwnerConversationView: View {
    let client: OwnerClient
    let identity: OwnerIdentity
    let drafts: ConversationDraftStore<OwnerIdentity>
    @State private var turns: [Turn]?
    @State private var cursor = 0
    @State private var connected = false
    @State private var loading = false
    @State private var connectionStatus: String?
    @State private var actionStatus: String?

    private var content: ConversationContent {
        let sendAction: (() -> Void)? = connected ? { self.send() } : nil
        let submitting = drafts.isSending(for: identity)
        let status = submitting ? "Waiting for the agent…" : actionStatus ?? connectionStatus
        return ConversationContent(
            turns: turns,
            draft: SwiftUI.Binding(
                get: { drafts.text(for: identity) },
                set: { drafts.update($0, for: identity) }
            ),
            status: status ?? (turns == nil ? "Connecting to Rex…" : nil),
            sending: submitting || loading,
            assistantName: "Agent",
            send: sendAction
        )
    }

    var body: some View {
        content
            .navigationTitle("ACP Conversation")
            .navigationSubtitle(identity.location.blockID)
            .task {
                while !Task.isCancelled {
                    await reload()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            .toolbar {
                ToolbarItemGroup {
                    if !connected {
                        Button("Resume", systemImage: "arrow.clockwise") { Task { await reload() } }
                            .disabled(loading)
                    }
                    Button("Open Terminal", systemImage: "terminal", action: focusOwner)
                        .disabled(drafts.isSending(for: identity))
                }
            }
    }

    private func focusOwner() {
        Task {
            do {
                try await client.focus(identity)
                actionStatus = nil
                Rat.showRex()
            } catch {
                actionStatus = error.localizedDescription
            }
        }
    }

    private func reload() async {
        guard !loading, !drafts.isSending(for: identity) else { return }
        loading = true
        defer { loading = false }
        do {
            let page = try await client.replay(identity, cursor: cursor)
            guard !Task.isCancelled else { return }
            turns = (turns ?? []) + page.turns
            cursor = page.cursor
            connected = true
            connectionStatus = nil
        } catch {
            guard !Task.isCancelled else { return }
            connected = false
            connectionStatus = error.localizedDescription
        }
    }

    private func send() {
        guard connected, !loading, let submission = drafts.beginSend(for: identity) else { return }
        actionStatus = nil
        Task {
            do {
                _ = try await client.submit(submission.text, to: identity)
                drafts.finishSend(submission, succeeded: true)
            } catch {
                drafts.finishSend(submission, succeeded: false)
                connected = false
                if let error = error as? OwnerError, case .invalidPrompt = error {
                    actionStatus = error.localizedDescription
                } else {
                    actionStatus = "Send could not be confirmed. Check the conversation before trying again."
                }
            }
            await reload()
        }
    }
}
#endif
