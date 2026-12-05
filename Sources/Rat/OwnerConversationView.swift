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
    @State private var live = OwnerLiveTurn()
    @State private var connected = false
    @State private var unsupported = false
    @State private var loadingHistory = false
    @State private var historyNeeded = true
    @State private var pendingPermissions: Set<UInt64> = []
    @State private var requestedStop = false
    @State private var connectionStatus: String?
    @State private var actionStatus: String?
    @State private var historyStatus: String?

    private var page: OwnerTurnPage? { live.page }
    private var active: Bool { page?.active == true }
    private var stopping: Bool { active && (requestedStop || page?.stopping == true) }

    private var status: String? {
        if let connectionStatus { return connectionStatus }
        if let actionStatus { return actionStatus }
        if page?.stopReason == "cancelled", !drafts.isSending(for: identity) { return "Stopped." }
        if stopping { return "Waiting for the agent to stop…" }
        if active, page?.permissions.contains(where: { !pendingPermissions.contains($0.id) }) == true {
            return "Choose a permission option."
        }
        if active || drafts.isSending(for: identity) { return "Waiting for the agent…" }
        return historyStatus ?? (turns == nil ? "Connecting to Rex…" : nil)
    }

    private var content: ConversationContent {
        let sendAction: (() -> Void)? = connected && !unsupported ? { self.send() } : nil
        return ConversationContent(
            turns: turns,
            draft: SwiftUI.Binding(
                get: { drafts.text(for: identity) },
                set: { drafts.update($0, for: identity) }
            ),
            status: status,
            sending: active || loadingHistory || historyNeeded || drafts.isSending(for: identity),
            streaming: active ? live.streamingMessage : nil,
            send: sendAction
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            content
            if let page, page.active {
                interactions(page)
            }
        }
        .navigationTitle("ACP Conversation")
        .navigationSubtitle(identity.location.blockID)
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: active || drafts.isSending(for: identity) ? .milliseconds(350) : .seconds(1))
            }
        }
        .toolbar {
            Button("Open Terminal", systemImage: "terminal", action: focusOwner)
        }
    }

    private func interactions(_ page: OwnerTurnPage) -> some View {
        ViewThatFits(in: .vertical) {
            interactionControls(page).fixedSize(horizontal: false, vertical: true)
            ScrollView { interactionControls(page) }
        }
        .frame(maxHeight: 205)
        .background(.bar)
    }

    private func interactionControls(_ page: OwnerTurnPage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if live.truncated {
                Text("Showing the latest live text.").foregroundStyle(.secondary)
            }
            ForEach(live.tools) { tool in
                LabeledContent(tool.title ?? "Tool", value: tool.status?.replacingOccurrences(of: "_", with: " ") ?? "")
                    .lineLimit(2)
            }
            if connected && !stopping {
                ForEach(page.permissions) { permission in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(permission.toolCall.title ?? "Tool permission").fontWeight(.semibold)
                        ForEach(permission.options) { option in
                            Button(option.name) { select(option, permission: permission, turnID: page.id) }
                                .disabled(pendingPermissions.contains(permission.id))
                        }
                    }
                }
            }
            Button("Stop", systemImage: "stop") { stop(turnID: page.id) }
                .disabled(!connected || stopping)
        }
        .font(.callout)
        .padding(12)
        .frame(maxWidth: 620, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private func focusOwner() {
        Task {
            do {
                try await client.focus(identity)
                Rat.showRex()
            } catch {
                actionStatus = error.localizedDescription
            }
        }
    }

    private func refresh() async {
        do {
            let previous = page
            let next = try await client.events(identity, turnID: previous?.id, cursor: previous?.cursor ?? 0)
            guard !Task.isCancelled else { return }
            if previous?.id != next?.id {
                pendingPermissions = []
                requestedStop = false
                historyNeeded = true
            }
            if previous?.active == true && next?.active != true { historyNeeded = true }
            live.apply(next)
            unsupported = false
            connected = true
            connectionStatus = nil
        } catch OwnerError.interactionsUnavailable {
            guard !Task.isCancelled else { return }
            live.apply(nil)
            unsupported = true
            connected = true
            connectionStatus = OwnerError.interactionsUnavailable.localizedDescription
        } catch {
            guard !Task.isCancelled else { return }
            connected = false
            connectionStatus = error.localizedDescription
            return
        }

        if historyNeeded, !loadingHistory, !active, !drafts.isSending(for: identity) {
            loadingHistory = true
            historyNeeded = false
            Task { await refreshHistory() }
        }
    }

    private func refreshHistory() async {
        defer { loadingHistory = false }
        do {
            let replay = try await client.replay(identity, cursor: cursor)
            if turns == nil || !replay.turns.isEmpty { turns = (turns ?? []) + replay.turns }
            cursor = replay.cursor
            historyStatus = nil
        } catch {
            historyNeeded = true
            historyStatus = error.localizedDescription
        }
    }

    private func send() {
        guard connected, !unsupported, !active, !loadingHistory, !historyNeeded, turns != nil,
              let submission = drafts.beginSend(for: identity) else { return }
        actionStatus = nil
        Task {
            let sent: Bool
            do {
                _ = try await client.submit(submission.text, to: identity)
                sent = true
            } catch OwnerError.cancelled {
                // The owner writes the cancelled turn before reporting this outcome.
                sent = true
            } catch OwnerError.invalidPrompt {
                actionStatus = OwnerError.invalidPrompt.localizedDescription
                sent = false
            } catch {
                actionStatus = "Send could not be confirmed. Check the conversation before trying again."
                sent = false
            }
            drafts.finishSend(submission, succeeded: sent)
            historyNeeded = true
        }
    }

    private func select(_ option: OwnerPermission.Option, permission: OwnerPermission, turnID: String) {
        guard connected, active, !stopping, page?.id == turnID,
              page?.permissions.contains(where: { $0.id == permission.id }) == true,
              pendingPermissions.insert(permission.id).inserted else { return }
        Task {
            do {
                try await client.select(option, permission: permission, turnID: turnID, for: identity)
            } catch {
                if page?.id == turnID {
                    actionStatus = "Permission selection could not be confirmed. Check the original Rex pane."
                }
            }
        }
    }

    private func stop(turnID: String) {
        guard connected, active, !stopping, page?.id == turnID else { return }
        requestedStop = true
        actionStatus = nil
        Task {
            do {
                try await client.stop(turnID: turnID, for: identity)
            } catch {
                if page?.id == turnID, active {
                    actionStatus = "Stop could not be confirmed. Check the original Rex pane."
                }
            }
        }
    }
}
#endif
