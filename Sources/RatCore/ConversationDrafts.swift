import Foundation
import Observation

/// In-memory composer state keyed by the same full binding used to validate a send.
@MainActor
@Observable
public final class ConversationDrafts {
    public struct Submission: Sendable {
        public let text: String
        fileprivate let binding: Binding
        fileprivate let revision: UUID
        fileprivate let id: UUID
    }

    private struct Draft {
        let text: String
        let revision = UUID()
    }

    private var drafts: [Binding: Draft] = [:]
    private var inFlight: [Binding: UUID] = [:]

    public init() {}

    public func text(for binding: Binding) -> String {
        drafts[binding]?.text ?? ""
    }

    public func update(_ text: String, for binding: Binding) {
        guard text != self.text(for: binding) else { return }
        drafts[binding] = text.isEmpty ? nil : Draft(text: text)
    }

    public func isSending(for binding: Binding) -> Bool {
        inFlight[binding] != nil
    }

    public func beginSend(for binding: Binding) -> Submission? {
        guard !isSending(for: binding), let draft = drafts[binding],
              !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let submission = Submission(text: draft.text, binding: binding, revision: draft.revision, id: UUID())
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
