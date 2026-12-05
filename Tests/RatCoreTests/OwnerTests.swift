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

        """)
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
