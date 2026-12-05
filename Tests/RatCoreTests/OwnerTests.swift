#if os(macOS)
import Foundation
import XCTest
@testable import RatCore

final class OwnerTests: XCTestCase {
    func testOwnerEndpointMustBeAnAbsoluteUnixSocketURL() {
        XCTAssertTrue(OwnerClient.isLocalEndpoint("unix:///private/tmp/rex.sock"))
        for endpoint in ["tcp://127.0.0.1:1234", "unix://remote/tmp/rex.sock",
                         "unix:relative", "unix:///tmp/rex.sock?host=remote"] {
            XCTAssertFalse(OwnerClient.isLocalEndpoint(endpoint), endpoint)
        }
    }

    func testNativeOwnerLifecycle() async throws {
        let env = ProcessInfo.processInfo.environment
        let binary = try XCTUnwrapOrSkip(env["RAT_TEST_OWNER"])
        let rex = Rex.resolveExecutable(environment: env, home: FileManager.default.homeDirectoryForCurrentUser)
        let root = URL(fileURLWithPath: "/private/tmp")
            .appendingPathComponent("rats-\(UUID().uuidString.prefix(8))")
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }

        let endpoint = "unix://\(root.path)/rex.sock"
        let config = root.appendingPathComponent("init.lua")
        try Data().write(to: config)
        let server = Process()
        server.executableURL = rex
        server.arguments = ["server", "run", "--listen", endpoint, "--state-dir", root.appendingPathComponent("rex").path,
                            "--restore=false", "--config", config.path, "--no-fs"]
        server.environment = ["PATH": "/usr/bin:/bin", "HOME": root.path, "TMPDIR": root.path]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try server.run()
        defer {
            if server.isRunning { server.terminate() }
            server.waitUntilExit()
        }
        for _ in 0..<100 {
            if files.fileExists(atPath: root.appendingPathComponent("rex.sock").path) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let owners = root.appendingPathComponent("owners")
        let cwd = root.path
        let audit = root.appendingPathComponent("audit")
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("rust/rat-core/tests/fixtures/acp_agent.py")
        let python = env["RAT_TEST_PYTHON"] ?? "/usr/bin/python3"
        let client = try OwnerClient(rex: rex, endpoint: endpoint, root: owners)
        let launch = try OwnerLaunch(owner: binary, agent: [python, "-I", "-S", fixture.path,
                                                           audit.path, "lifecycle", cwd], cwd: cwd)
        let first = try await client.create(launch)
        let all = try await client.discover()
        XCTAssertEqual(all, [first])
        let empty = try await client.replay(first, cursor: 0)
        XCTAssertEqual(empty.cursor, 0)
        let cursor = try await client.submit("one", to: first)
        XCTAssertEqual(cursor, 1)

        // A new presenter attaches to the same identity with no second ACP process.
        let presenter = try OwnerClient(rex: rex, endpoint: endpoint, root: owners)
        let replay = try await presenter.replay(first, cursor: 0)
        XCTAssertEqual(replay.cursor, 1)
        XCTAssertEqual(replay.turns.map(\.text), ["one", "reply one"])
        let tail = try await presenter.replay(first, cursor: 1)
        XCTAssertTrue(tail.turns.isEmpty)
        try await presenter.focus(first)
        let scopedRex = ["--autostart=false", "--timeout", "3s", "-S", endpoint]
        let inspected = try Rex.run(rex, arguments: scopedRex + [
            "session", "inspect", first.location.sessionID, "--json",
        ])
        let state = try JSONDecoder().decode(RexSession.self, from: inspected)
        XCTAssertEqual(state.windows.first(where: { $0.window_id == state.active_window_id })?.focused_block_id,
                       first.location.blockID)

        let alias = owners.appendingPathComponent("alias")
        try files.createSymbolicLink(at: alias, withDestinationURL: URL(fileURLWithPath: first.directory))
        let discoveredWithAlias = try await presenter.discover()
        XCTAssertEqual(discoveredWithAlias, [first])

        for wrong in [
            OwnerIdentity(directory: alias.path, location: first.location, acpSessionID: first.acpSessionID),
            OwnerIdentity(directory: first.directory, location: first.location, acpSessionID: "wrong-acp"),
            OwnerIdentity(directory: first.directory,
                          location: OwnerLocation(endpoint: "unix:///tmp/other.sock", hostID: first.location.hostID,
                                                  sessionID: first.location.sessionID, blockID: first.location.blockID),
                          acpSessionID: first.acpSessionID),
            OwnerIdentity(directory: first.directory,
                          location: OwnerLocation(endpoint: endpoint, hostID: first.location.hostID,
                                                  sessionID: first.location.sessionID, blockID: "block:other"),
                          acpSessionID: first.acpSessionID)
        ] {
            do {
                _ = try await presenter.submit("wrong", to: wrong)
                XCTFail("Accepted a different owner identity")
            } catch {}
        }
        let approvalSubmission = Task { try await client.submit("permission fixture", to: first) }
        let approval = try await waitForPermission(presenter, first)
        var live = OwnerLiveTurn()
        live.apply(approval)
        XCTAssertEqual(live.text, "before permission; ")
        XCTAssertEqual(live.tools.first?.title, "Inspect fixture file")
        XCTAssertEqual(live.tools.first?.status, "pending")
        let permission = try XCTUnwrap(approval.permissions.first)
        XCTAssertEqual(approval.permissions.count, 1)
        XCTAssertEqual(permission.options.map(\.id), ["allow-fixture", "reject-fixture"])
        XCTAssertFalse(try String(contentsOf: audit, encoding: .utf8).contains("permission:live:selected"))
        // This crosses the former Swift socket deadline while the owner waits for a choice.
        try await Task.sleep(for: .seconds(16))
        let waiting = try await presenter.events(first, turnID: approval.id, cursor: approval.cursor)
        XCTAssertEqual(waiting?.permissions.first?.id, permission.id)
        live.apply(waiting)
        XCTAssertEqual(live.text, "before permission; ")
        try await presenter.select(permission.options[0], permission: permission, turnID: approval.id, for: first)
        let approvedCursor = try await approvalSubmission.value
        XCTAssertEqual(approvedCursor, 2)
        live.apply(try await presenter.events(first, turnID: approval.id, cursor: approval.cursor))
        XCTAssertEqual(live.text, "before permission; after permission")
        XCTAssertEqual(live.tools.first?.status, "completed")

        let cancelledSubmission = Task { try await client.submit("stop fixture", to: first) }
        let stopping = try await waitForPermission(presenter, first)
        live.apply(try await presenter.events(first, turnID: approval.id, cursor: approval.cursor))
        XCTAssertEqual(live.page?.id, stopping.id)
        XCTAssertEqual(live.text, "before permission; ")
        try await presenter.stop(turnID: stopping.id, for: first)
        let queued = try await presenter.events(first, turnID: stopping.id, cursor: stopping.cursor)
        XCTAssertEqual(queued?.active, true)
        XCTAssertEqual(queued?.stopping, true)
        XCTAssertNil(queued?.stopReason)
        XCTAssertEqual(queued?.permissions.count, 0)
        try Data().write(to: root.appendingPathComponent("confirm-stop"))
        do {
            _ = try await cancelledSubmission.value
            XCTFail("Cancellation returned a normal submission receipt")
        } catch OwnerError.cancelled {}
        let confirmed = try await presenter.events(first, turnID: stopping.id, cursor: stopping.cursor)
        XCTAssertEqual(confirmed?.stopReason, "cancelled")
        XCTAssertEqual(confirmed?.active, false)
        let cancelledReplay = try await presenter.replay(first, cursor: approvedCursor)
        XCTAssertEqual(cancelledReplay.turns.map(\.text), ["stop fixture", "before permission; "])

        _ = try Rex.run(rex, arguments: scopedRex + ["block", "close", "-s", first.location.sessionID,
                                                    first.location.blockID])
        do {
            _ = try await presenter.replay(first, cursor: cursor)
            XCTFail("Resumed after the original block closed")
        } catch {}
        do {
            _ = try await presenter.submit("after closing", to: first)
            XCTFail("Sent after the original block closed")
        } catch {}
        XCTAssertEqual(try String(contentsOf: audit, encoding: .utf8), """
        spawn:lifecycle
        initialize:1
        session/new
        session/prompt:saved-acp-session:one
        session/prompt:saved-acp-session:permission fixture
        permission:foreign:cancelled
        permission:live:selected:allow-fixture
        session/prompt:saved-acp-session:stop fixture
        permission:foreign:cancelled
        session/cancel:saved-acp-session
        permission:live:cancelled

        """)

        let richAudit = root.appendingPathComponent("rich-audit")
        let richLaunch = try OwnerLaunch(owner: binary, agent: [python, "-I", "-S", fixture.path,
                                                               richAudit.path, "rich-both", cwd], cwd: cwd)
        let rich = try await client.create(richLaunch)
        let capabilities = try await client.promptCapabilities(for: rich)
        XCTAssertEqual(capabilities?.image, true)
        XCTAssertEqual(capabilities?.embeddedContext, true)
        XCTAssertEqual(capabilities?.resourceLink, true)
        XCTAssertEqual(capabilities?.audio, false)
        _ = try await client.submit("Prepare fixture files", to: rich)
        let seed = try await client.replay(rich, cursor: 0)
        let seedImage = try XCTUnwrap(seed.turns.last?.content?.first(where: { $0.content?.type == "image" })?.content)
        let png = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(seedImage.data)))
        let imageURL = root.appendingPathComponent("chosen image.png")
        let textURL = root.appendingPathComponent("chosen note.md")
        try png.write(to: imageURL)
        try Data("A selected **Markdown** file".utf8).write(to: textURL)
        let selected = try [
            OwnerAttachmentFile.load(textURL, mode: .reference),
            OwnerAttachmentFile.load(textURL, mode: .context),
            OwnerAttachmentFile.load(imageURL, mode: .image),
        ]
        let richCursor = try await client.submit("", attachments: selected, to: rich)
        XCTAssertEqual(richCursor, 2)
        let restored = try await presenter.replay(rich, cursor: 0)
        XCTAssertEqual(restored.cursor, 2)
        XCTAssertEqual(restored.turns[2].content?.compactMap { $0.content?.type }, ["resource_link", "resource", "image"])
        XCTAssertEqual(restored.turns[2].content?[1].content?.resource?.text, "A selected **Markdown** file")
        XCTAssertEqual(restored.turns[2].content?[2].content?.data, seedImage.data)
        XCTAssertEqual(restored.turns[3].content?.compactMap { $0.content?.type },
                       ["text", "text", "image", "resource_link", "resource", "text"])
    }

    private func waitForPermission(_ client: OwnerClient, _ identity: OwnerIdentity) async throws -> OwnerTurnPage {
        for _ in 0..<40 {
            if let turn = try await client.events(identity), turn.active, !turn.permissions.isEmpty { return turn }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw OwnerError.unavailable
    }

    func testLiveTailBoundsAndDropsOldTurnData() throws {
        let chunk = String(repeating: "🌿", count: 10_000)
        let event = ["kind": "assistant_text", "text": chunk]
        func page(_ id: String, dropped: Bool, events: [[String: String]]) throws -> OwnerTurnPage {
            let data = try JSONSerialization.data(withJSONObject: [
                "id": id, "active": true, "stopping": false, "cursor": events.count,
                "dropped": dropped, "events": events, "permissions": [],
            ])
            return try JSONDecoder().decode(OwnerTurnPage.self, from: data)
        }
        var turn = OwnerLiveTurn()
        turn.apply(try page("first", dropped: false, events: [event]))
        XCTAssertTrue(turn.truncated)
        XCTAssertEqual(turn.text.utf8.count, 32 * 1024)
        XCTAssertFalse(turn.text.contains("�"))
        turn.apply(try page("first", dropped: true, events: [["kind": "assistant_text", "text": "latest"]]))
        XCTAssertTrue(turn.truncated)
        XCTAssertEqual(turn.text, "latest")
        turn.apply(try page("next", dropped: false, events: []))
        XCTAssertFalse(turn.truncated)
        XCTAssertTrue(turn.text.isEmpty)
    }

    private struct RexSession: Decodable {
        struct Window: Decodable {
            let window_id: String
            let focused_block_id: String?
        }
        let active_window_id: String
        let windows: [Window]
    }

    private func XCTUnwrapOrSkip(_ value: String?) throws -> String {
        guard let value else { throw XCTSkip("Set RAT_TEST_OWNER to run the disposable native Rex ACP fixture.") }
        return value
    }
}
#endif
