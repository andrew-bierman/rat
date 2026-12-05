import Foundation
import Observation

/// In-memory composer state keyed by the same full binding used to validate a send.
@MainActor
@Observable
public final class ConversationDraftStore<Identity: Hashable & Sendable> {
    public struct Submission: Sendable {
        public let text: String
        fileprivate let binding: Identity
        fileprivate let revision: UUID?
        fileprivate let id: UUID
    }

    private struct Draft {
        let text: String
        let revision = UUID()
    }

    private var drafts: [Identity: Draft] = [:]
    private var inFlight: [Identity: UUID] = [:]

    public init() {}

    public func text(for binding: Identity) -> String {
        drafts[binding]?.text ?? ""
    }

    public func update(_ text: String, for binding: Identity) {
        guard text != self.text(for: binding) else { return }
        drafts[binding] = text.isEmpty ? nil : Draft(text: text)
    }

    public func isSending(for binding: Identity) -> Bool {
        inFlight[binding] != nil
    }

    public func beginSend(for binding: Identity, allowsEmpty: Bool = false) -> Submission? {
        let draft = drafts[binding]
        let text = draft?.text ?? ""
        guard !isSending(for: binding),
              allowsEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let submission = Submission(text: text, binding: binding, revision: draft?.revision, id: UUID())
        inFlight[binding] = submission.id
        return submission
    }

    public func finishSend(_ submission: Submission, succeeded: Bool) {
        let binding = submission.binding
        guard inFlight[binding] == submission.id else { return }
        inFlight[binding] = nil
        if succeeded, drafts[binding]?.revision == submission.revision {
            drafts[binding] = nil
        }
    }
}

public typealias ConversationDrafts = ConversationDraftStore<Binding>
