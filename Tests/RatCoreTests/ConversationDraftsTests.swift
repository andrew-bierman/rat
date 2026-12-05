import XCTest
@testable import RatCore

final class ConversationDraftsTests: XCTestCase {
    private let first = Binding(host: "host", session: "session:one", pane: "block:one",
                                thread: "first", transcript: "/first.jsonl", pid: 123)
    private let second = Binding(host: "host", session: "session:one", pane: "block:one",
                                 thread: "second", transcript: "/second.jsonl", pid: 123)
    private let restarted = Binding(host: "host", session: "session:one", pane: "block:one",
                                    thread: "first", transcript: "/first.jsonl", pid: 456)

    @MainActor
    func testSwitchingThreadsPreservesIndependentDraftsByFullBinding() async {
        let drafts = ConversationDrafts()

        drafts.update("First draft", for: first)
        XCTAssertEqual(drafts.text(for: second), "")
        XCTAssertEqual(drafts.text(for: restarted), "")
        drafts.update("Second draft", for: second)
        drafts.update("Restarted draft", for: restarted)

        XCTAssertEqual(drafts.text(for: first), "First draft")
        XCTAssertEqual(drafts.text(for: second), "Second draft")
        XCTAssertEqual(drafts.text(for: restarted), "Restarted draft")
    }

    @MainActor
    func testSuccessfulSendClearsOnlyItsCurrentDraft() async throws {
        let drafts = ConversationDrafts()
        drafts.update("  Original message  ", for: first)
        let submitted = try XCTUnwrap(drafts.beginSend(for: first))
        drafts.update("Other thread", for: second)

        XCTAssertEqual(submitted.text, "  Original message  ")
        XCTAssertTrue(drafts.isSending(for: first))
        XCTAssertFalse(drafts.isSending(for: second))
        XCTAssertNil(drafts.beginSend(for: first))

        drafts.finishSend(submitted, succeeded: true)

        XCTAssertEqual(drafts.text(for: first), "")
        XCTAssertEqual(drafts.text(for: second), "Other thread")
        XCTAssertFalse(drafts.isSending(for: first))
    }

    @MainActor
    func testEditingWhileSendingPreservesTheNewDraftEvenIfTextIsRestored() async throws {
        let drafts = ConversationDrafts()
        drafts.update("Original message", for: first)
        let submitted = try XCTUnwrap(drafts.beginSend(for: first))

        drafts.update("Different message", for: first)
        drafts.update("Original message", for: first)
        drafts.finishSend(submitted, succeeded: true)

        XCTAssertEqual(drafts.text(for: first), "Original message")
        XCTAssertFalse(drafts.isSending(for: first))
    }

    @MainActor
    func testFailedSendRetainsDraftAndOldCompletionCannotClearRetry() async throws {
        let drafts = ConversationDrafts()
        drafts.update("Try again", for: first)
        let failed = try XCTUnwrap(drafts.beginSend(for: first))

        drafts.finishSend(failed, succeeded: false)
        XCTAssertEqual(drafts.text(for: first), "Try again")
        let retry = try XCTUnwrap(drafts.beginSend(for: first))

        drafts.finishSend(failed, succeeded: true)
        XCTAssertEqual(drafts.text(for: first), "Try again")
        XCTAssertTrue(drafts.isSending(for: first))

        drafts.finishSend(retry, succeeded: true)
        XCTAssertEqual(drafts.text(for: first), "")
    }
}
