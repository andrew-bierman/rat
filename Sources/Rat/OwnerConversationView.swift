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

    private var permission: OwnerPermission? {
        guard connected, !stopping, active else { return nil }
        return page?.permissions.first
    }

    private var status: String? {
        if let connectionStatus { return connectionStatus }
        if let actionStatus { return actionStatus }
        if page?.stopReason == "cancelled", !drafts.isSending(for: identity) { return "Stopped." }
        if stopping { return "Waiting for the agent to stop…" }
        if let permission, !pendingPermissions.contains(permission.id) { return nil }
        if active || drafts.isSending(for: identity) { return "Waiting for the agent…" }
        return historyStatus ?? (turns == nil ? "Connecting to Rex…" : nil)
    }

    private var content: ConversationContent {
        let sendAction: (() -> Void)? = connected && !unsupported ? { self.send() } : nil
        let activePage = active ? page : nil
        let stopAction: (() -> Void)? = activePage.map { page in { self.stop(turnID: page.id) } }
        return ConversationContent(
            turns: turns,
            draft: SwiftUI.Binding(
                get: { drafts.text(for: identity) },
                set: { drafts.update($0, for: identity) }
            ),
            status: status,
            sending: active || loadingHistory || historyNeeded || drafts.isSending(for: identity),
            streaming: active ? live.streamingMessage : nil,
            activity: activePage.map { AnyView(activity(for: $0)) },
            permissionID: permission?.id,
            stop: stopAction,
            stopDisabled: !connected || stopping,
            send: sendAction
        )
    }

    var body: some View {
        content
            .navigationTitle("ACP Conversation")
            .task {
                while !Task.isCancelled {
                    await refresh()
                    try? await Task.sleep(for: active || drafts.isSending(for: identity) ? .milliseconds(350) : .seconds(1))
                }
            }
            .toolbar {
                Button("Open in Rex", systemImage: "terminal", action: focusOwner)
                    .help("Rex session \(identity.location.sessionID), block \(identity.location.blockID)")
            }
    }

    private func activity(for page: OwnerTurnPage) -> some View {
        let permission = permission
        return VStack(alignment: .leading, spacing: 10) {
            if live.truncated {
                Text("Showing the latest live text.")
            }
            ForEach(live.tools.filter { $0.id != permission?.toolCall.toolCallId }) { tool in
                LabeledContent(tool.title ?? "Tool", value: tool.status?.replacingOccurrences(of: "_", with: " ") ?? "")
                    .lineLimit(2)
            }
            if let permission {
                approvalCard(permission, turnID: page.id)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private func approvalCard(_ permission: OwnerPermission, turnID: String) -> some View {
        let title = permission.toolCall.title ?? "Tool access"
        let options = permission.options.filter { !isAllow($0) } + permission.options.filter(isAllow)
        return VStack(alignment: .leading, spacing: 10) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Permission requested")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(title)
                }
            } icon: {
                Image(systemName: "hand.raised").accessibilityHidden(true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    approvalButtons(options, permission: permission, title: title, turnID: turnID)
                }
                VStack(alignment: .trailing, spacing: 6) {
                    approvalButtons(options, permission: permission, title: title, turnID: turnID)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .disabled(pendingPermissions.contains(permission.id))
        }
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func isAllow(_ option: OwnerPermission.Option) -> Bool {
        option.kind == "allow_once" || option.kind == "allow_always"
    }

    private func approvalButtons(_ options: [OwnerPermission.Option], permission: OwnerPermission,
                                 title: String, turnID: String) -> some View {
        ForEach(options) { option in
            let button = Button(option.name) { select(option, permission: permission, turnID: turnID) }
                .accessibilityLabel("\(option.name) for \(title)")
            if isAllow(option) {
                button.buttonStyle(.borderedProminent)
            } else {
                button.buttonStyle(.bordered)
            }
        }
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
