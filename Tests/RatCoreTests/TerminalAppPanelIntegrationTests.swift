#if os(macOS)
import Foundation
import XCTest
@testable import RatCore

final class TerminalAppPanelIntegrationTests: XCTestCase {
    func testTwoLiveOwnersReopenIndependentlyEvenWithTheSameACPIdentifier() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let ownerBinary = environment["RAT_TEST_OWNER"] else {
            throw XCTSkip("Set RAT_TEST_OWNER to exercise the live two-owner fixture.")
        }
        let python = environment["RAT_TEST_PYTHON"] ?? "/usr/bin/python3"
        let files = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("ratnp-\(UUID().uuidString.prefix(8))")
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }

        let endpoint = "unix://\(root.path)/rex.sock"
        let rex = Rex.resolveExecutable(environment: environment, home: files.homeDirectoryForCurrentUser)
        guard ownerBinary.hasPrefix("/"), files.isExecutableFile(atPath: ownerBinary) else {
            XCTFail("RAT_TEST_OWNER must be an absolute executable path.")
            return
        }
        let config = root.appendingPathComponent("init.lua")
        try Data().write(to: config)
        let supervisor = root.appendingPathComponent("owner-fixture")
        try Data("""
        #!/bin/sh
        "$RAT_NATIVE_FIXTURE_OWNER" "$@" &
        child=$!
        trap 'kill -TERM "$child" 2>/dev/null || :; wait "$child" 2>/dev/null || :; exit 0' HUP INT TERM
        while [ ! -f "$1/restart-native-fixture" ]; do
          kill -0 "$child" 2>/dev/null || { wait "$child"; exit $?; }
          sleep 0.05
        done
        kill -TERM "$child" || exit 1
        wait "$child" || :
        exec "$RAT_NATIVE_FIXTURE_OWNER" "$1" resume

        """.utf8).write(to: supervisor)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supervisor.path)
        let server = Process()
        server.executableURL = rex
        server.arguments = ["--autostart=false", "server", "run", "--listen", endpoint, "--socket-mode", "0600",
                            "--state-dir", root.appendingPathComponent("state").path, "--restore=false",
                            "--config", config.path, "--no-fs"]
        server.environment = ["HOME": root.path, "TMPDIR": root.path, "PATH": "/usr/bin:/bin",
                              "RAT_NATIVE_FIXTURE_OWNER": ownerBinary]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        let stopped = DispatchSemaphore(value: 0)
        server.terminationHandler = { _ in stopped.signal() }
        try server.run()
        let socket = root.appendingPathComponent("rex.sock").path
        defer { Self.stop(server, completion: stopped, socket: socket) }

        for _ in 0..<60 {
            if files.fileExists(atPath: socket) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        struct ServerIdentity: Decodable {
            let endpoint: String
            let pid: Int32
            let session_count: Int
        }
        let scoped = ["--autostart=false", "--timeout", "3s", "-S", endpoint]
        let identity = try JSONDecoder().decode(ServerIdentity.self, from: Rex.run(rex, arguments: scoped + ["whoami", "--json"]))
        XCTAssertEqual(identity.endpoint, endpoint)
        XCTAssertEqual(identity.pid, server.processIdentifier)
        XCTAssertEqual(identity.session_count, 0)
        guard identity.endpoint == endpoint, identity.pid == server.processIdentifier, identity.session_count == 0 else {
            return
        }

        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("rust/rat-core/tests/fixtures/acp_agent.py")
        let owners = root.appendingPathComponent("owners")
        let new = try OwnerClient(rex: rex, endpoint: endpoint, root: owners)
        let reopening = try OwnerClient(rex: rex, endpoint: endpoint, root: owners)
        let leftAudit = root.appendingPathComponent("left-audit")
        let rightAudit = root.appendingPathComponent("right-audit")
        func launch(_ audit: URL) throws -> OwnerLaunch {
            try OwnerLaunch(owner: supervisor.path, agent: [python, "-I", "-S", fixture.path, audit.path, "lifecycle", root.path],
                            cwd: root.path)
        }
        let left = try await new.create(launch(leftAudit))
        let right = try await new.create(launch(rightAudit))
        XCTAssertNotEqual(left.location, right.location)
        XCTAssertNotEqual(left.name, right.name)
        XCTAssertEqual(left.acpSessionID, right.acpSessionID)

        let openOwners = try await reopening.discover()
        XCTAssertEqual(Set(openOwners), [left, right])
        func reopen(_ owner: OwnerIdentity) throws -> OwnerIdentity {
            try TerminalAppPanelRequest.Mode.reopen(owner: owner.name, session: owner.location.sessionID,
                                                    block: owner.location.blockID, acp: owner.acpSessionID)
                .identity(in: openOwners)
        }
        XCTAssertEqual(try reopen(left), left)
        XCTAssertEqual(try reopen(right), right)
        XCTAssertThrowsError(try TerminalAppPanelRequest.Mode.reopen(owner: left.name, session: left.location.sessionID,
                                                                     block: right.location.blockID, acp: left.acpSessionID)
            .identity(in: openOwners))

        _ = try await new.submit("left first", to: left)
        _ = try await new.submit("right first", to: right)
        _ = try await reopening.submit("left reopened", to: reopen(left))
        _ = try await reopening.submit("right reopened", to: reopen(right))

        let leftReplay = try await reopening.replay(reopen(left), cursor: 0)
        let rightReplay = try await reopening.replay(reopen(right), cursor: 0)
        XCTAssertEqual(leftReplay.turns.map(\.text), ["left first", "reply left first", "left reopened", "reply left reopened"])
        XCTAssertEqual(rightReplay.turns.map(\.text), ["right first", "reply right first", "right reopened", "reply right reopened"])

        // Restart only the left owner inside its original Rex block. A new wire
        // agent must resume the durable ACP ID, while the right owner stays live.
        let restart = URL(fileURLWithPath: left.directory).appendingPathComponent("restart-native-fixture")
        try Data().write(to: restart)
        var resumedOwners: [OwnerIdentity] = []
        for _ in 0..<80 {
            let audit = try String(contentsOf: leftAudit, encoding: .utf8)
            if audit.contains("session/resume:\(left.acpSessionID)"),
               let current = try? await reopening.discover(), Set(current) == [left, right] {
                resumedOwners = current
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(Set(resumedOwners), [left, right])
        let leftAfterRestart = try TerminalAppPanelRequest.Mode.reopen(
            owner: left.name, session: left.location.sessionID, block: left.location.blockID, acp: left.acpSessionID
        ).identity(in: resumedOwners)
        let restored = try await reopening.replay(leftAfterRestart, cursor: 0)
        XCTAssertEqual(restored.turns.map(\.text), leftReplay.turns.map(\.text))
        _ = try await reopening.submit("left resumed", to: leftAfterRestart)
        let after = try await reopening.replay(leftAfterRestart, cursor: 2)
        XCTAssertEqual(after.turns.map(\.text), ["left resumed", "reply left resumed"])

        let leftLines = try String(contentsOf: leftAudit, encoding: .utf8).split(separator: "\n")
        let rightLines = try String(contentsOf: rightAudit, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(leftLines.filter { $0 == "session/new" }.count, 1)
        XCTAssertEqual(leftLines.filter { $0.hasPrefix("spawn:") }.count, 2)
        XCTAssertEqual(leftLines.filter { $0.hasPrefix("session/resume:") }, ["session/resume:saved-acp-session"])
        XCTAssertEqual(leftLines.filter { $0.hasPrefix("session/prompt:") }, [
            "session/prompt:saved-acp-session:left first",
            "session/prompt:saved-acp-session:left reopened",
            "session/prompt:saved-acp-session:left resumed",
        ])
        XCTAssertEqual(rightLines.filter { $0 == "session/new" }.count, 1)
        XCTAssertEqual(rightLines.filter { $0.hasPrefix("spawn:") }.count, 1)
        XCTAssertFalse(rightLines.contains { $0.hasPrefix("session/resume:") })
        XCTAssertEqual(rightLines.filter { $0.hasPrefix("session/prompt:") }, [
            "session/prompt:saved-acp-session:right first", "session/prompt:saved-acp-session:right reopened",
        ])
    }

    private static func stop(_ server: Process, completion: DispatchSemaphore, socket: String) {
        if server.isRunning { server.terminate() }
        if completion.wait(timeout: .now() + 5) == .timedOut {
            // Foundation's synchronous wait can stall on an XCTest executor
            // even after Rex has closed its disposable listener.
            XCTAssertFalse(FileManager.default.fileExists(atPath: socket),
                           "The disposable Rex listener did not shut down.")
        }
    }
}
#endif
