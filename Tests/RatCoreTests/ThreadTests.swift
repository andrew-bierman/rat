import Foundation
import XCTest
@testable import RatCore

final class ThreadTests: XCTestCase {
    private let binding = Binding(host: "host", session: "session:one", pane: "block:one",
                                  thread: "thread", transcript: "/thread.jsonl", pid: 123)

    func testTranscriptReadsMatchingHistoryAndIgnoresIncompleteWrite() throws {
        let manifestURL = try XCTUnwrap(Bundle.module.url(forResource: "cases", withExtension: "json",
                                                          subdirectory: "Codex"))
        let cases = try JSONDecoder().decode([TranscriptCase].self, from: Data(contentsOf: manifestURL))
        XCTAssertEqual(cases.count, 13)

        for fixture in cases {
            let fixtureURL = manifestURL.deletingLastPathComponent().appendingPathComponent(fixture.fixture)
            let data = try Data(contentsOf: fixtureURL)

            if fixture.name == "truncated-tail" {
                let partialRecord = #"{"type":"event_msg","payload":{"type":"item_completed","thread_id":"thread","#
                    + #""item":{"id":"partial","type":"AgentMessage","content":[{"text":"Omit truncated completion"#
                let suffix = Data(("\n" + partialRecord).utf8)
                XCTAssertEqual(data.suffix(suffix.count), suffix, fixture.name)
                XCTAssertNotEqual(data.last, 0x0A, fixture.name)
            }

            switch (fixture.turns, fixture.error) {
            case let (expectedTurns?, nil):
                XCTAssertEqual(
                    try Transcript.read(data, thread: fixture.thread).map {
                        TranscriptCase.ExpectedTurn(role: $0.role, text: $0.text)
                    },
                    expectedTurns,
                    fixture.name
                )
            case (nil, .threadMismatch?):
                XCTAssertThrowsError(try Transcript.read(data, thread: fixture.thread), fixture.name) { error in
                    guard case .threadMismatch? = error as? RatError else {
                        return XCTFail("\(fixture.name) expected RatError.threadMismatch, got \(error)")
                    }
                }
            default:
                XCTFail("\(fixture.name) must specify exactly one expected result")
            }
        }
    }

    func testRegistryRejectsPriorThreadInSamePaneAndProcess() throws {
        let home = try fixtureHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let registry = Registry(home: home)
        try registry.record(binding)
        XCTAssertTrue(registry.isCurrent(binding))
        let new = Binding(host: binding.host, session: binding.session, pane: binding.pane,
                          thread: "new", transcript: "/new.jsonl", pid: binding.pid)
        try registry.record(new)
        XCTAssertFalse(registry.isCurrent(binding))
        XCTAssertEqual(registry.list(), [new])
    }

    func testSendUsesPasteThenEnterAndRevalidatesBeforeEnter() throws {
        let fixture = Recorder()
        let rex = Rex { try fixture.run($0, $1) }
        try rex.send("one\ntwo", to: binding, isCurrent: { true })
        XCTAssertEqual(fixture.calls, ["whoami", "process", "modes", "paste", "whoami", "process", "enter"])
        XCTAssertEqual(fixture.pastedText, "one\ntwo")

        let stale = Recorder()
        let staleRex = Rex { try stale.run($0, $1) }
        XCTAssertThrowsError(try staleRex.send("test", to: binding, isCurrent: { stale.calls.count < 6 }))
        XCTAssertFalse(stale.calls.contains("enter"))
    }

    func testHookChecksProcessAncestryBeforeBinding() throws {
        let home = try fixtureHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let registry = Registry(home: home)
        let fixture = Recorder()
        let rex = Rex { try fixture.run($0, $1) }
        let data = Data(#"{"session_id":"thread","transcript_path":"/thread.jsonl","hook_event_name":"SessionStart"}"#.utf8)
        let environment = ["REX_SESSION": "session:one", "REX_BLOCK": "block:one"]
        try CodexHook.collect(data, environment: environment, rex: rex, registry: registry,
                              processIsAncestor: { _ in false })
        XCTAssertTrue(registry.list().isEmpty)
        try CodexHook.collect(data, environment: environment, rex: rex, registry: registry,
                              processIsAncestor: { $0 == 123 })
        XCTAssertEqual(registry.list(), [binding])
    }

    private func fixtureHome() throws -> URL {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/rat/tests")
        let path = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        return path
    }
}

private struct TranscriptCase: Decodable {
    struct ExpectedTurn: Decodable, Equatable {
        let role: String
        let text: String
    }

    enum ExpectedError: String, Decodable {
        case threadMismatch
    }

    let name: String
    let fixture: String
    let thread: String
    let turns: [ExpectedTurn]?
    let error: ExpectedError?
}

private final class Recorder: @unchecked Sendable {
    var calls: [String] = []
    var pastedText: String?

    func run(_ arguments: [String], _ input: Data?) throws -> Data {
        let operation = arguments.first == "whoami" ? "whoami" : arguments.last ?? ""
        switch operation {
        case "whoami":
            calls.append(operation)
            return Data(#"{"host_id":"host"}"#.utf8)
        case "process":
            calls.append(operation)
            return Data(#"{"foreground":{"name":"codex","pid":123}}"#.utf8)
        case "modes":
            calls.append(operation)
            return Data(#"{"modes":[{"name":"bracketed_paste","number":2004,"set":true}]}"#.utf8)
        case "-":
            calls.append("paste")
            let body = try XCTUnwrap(input)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let event = json["event"] as? [String: Any]
            let payload = event?["payload"] as? [String: String]
            pastedText = payload?["text"]
            return Data()
        case "enter":
            calls.append(operation)
            return Data()
        default:
            XCTFail("Unexpected operation \(arguments)")
            return Data()
        }
    }
}
