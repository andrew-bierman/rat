#if os(macOS)
import Foundation
import XCTest
@testable import RatCore

final class TerminalAppPanelTests: XCTestCase {
    func testReopenRequiresAllFourIdentityFieldsAndRejectsAmbiguity() throws {
        let location = try JSONDecoder().decode(OwnerLocation.self, from: Data("""
        {"endpoint":"unix:///private/tmp/rex.sock","host_id":"host","session_id":"session:1","block_id":"block:2"}
        """.utf8))
        let owner = OwnerIdentity(directory: "/private/tmp/owners/owner", location: location, acpSessionID: "acp:3")
        let arguments = ["/private/tmp/Rat Host/config.json", "reopen", "owner", "session:1", "block:2", "acp:3"]
        let request = try TerminalAppPanelRequest(arguments: arguments)
        XCTAssertEqual(try request.mode.identity(in: [owner]), owner)
        XCTAssertThrowsError(try request.mode.identity(in: []))
        XCTAssertThrowsError(try request.mode.identity(in: [owner, owner]))
        for index in 2..<arguments.count {
            var substituted = arguments
            substituted[index] += "-other"
            let changed = try TerminalAppPanelRequest(arguments: substituted)
            XCTAssertThrowsError(try changed.mode.identity(in: [owner]))
        }
        XCTAssertThrowsError(try TerminalAppPanelRequest(arguments: Array(arguments.dropLast())))
    }

    func testHostReceivesOneFlagForTheExactWindowAndRequest() throws {
        let request = try TerminalAppPanelRequest(arguments: ["/private/tmp/Rat Host/config.json", "new"])
        let digest = Data([77])
        let args = try request.hostArguments(appPath: "/private/tmp/Rat Host/Rat.app", configurationDigest: digest)
        XCTAssertEqual(Array(args.dropLast()), ["open", "--new-instance", "--window", request.title,
                                               "/private/tmp/Rat Host/Rat.app", "--"])
        let value = try XCTUnwrap(args.last)
        XCTAssertTrue(value.hasPrefix("--rat-terminal-app="))
        let payload = try XCTUnwrap(Data(base64Encoded: String(value.dropFirst("--rat-terminal-app=".count))))
        let launch = try JSONDecoder().decode(TerminalAppPanelRequest.Launch.self, from: payload)
        XCTAssertEqual(launch.request, request)
        XCTAssertEqual(launch.configurationDigest, digest)
        XCTAssertThrowsError(try TerminalAppPanelRequest(arguments: ["relative.json", "new"]))
        XCTAssertThrowsError(try TerminalAppPanelRequest(arguments: ["/private/tmp/config.json", "new", "surplus"]))
    }

    func testTwoReopenPlansHaveDistinctTitlesAndRetainIndependentOwners() throws {
        let path = "/private/tmp/rat-panel.json"
        let one = try TerminalAppPanelRequest(arguments: [path, "reopen", "one", "session:1", "block:1", "first"])
        let two = try TerminalAppPanelRequest(arguments: [path, "reopen", "two", "session:2", "block:2", "second"])
        XCTAssertNotEqual(one.title, two.title)
        XCTAssertEqual(one.mode, .reopen(owner: "one", session: "session:1", block: "block:1", acp: "first"))
        XCTAssertEqual(two.mode, .reopen(owner: "two", session: "session:2", block: "block:2", acp: "second"))
    }

    func testLaunchRejectsAnEditedConfigurationBeforeAttaching() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let initial = """
        {"terminalApp":"/usr/bin/true","rex":"/usr/bin/true","endpoint":"unix:///private/tmp/one.sock",
        "ownerRoot":"/private/tmp/owners"}
        """
        try Data(initial.utf8).write(to: path)
        let request = try TerminalAppPanelRequest(arguments: [path.path, "new"])
        let launch = TerminalAppPanelRequest.Launch(request: request, configurationDigest:
            try TerminalAppPanelConfiguration.load(path.path).digest)
        XCTAssertEqual(try launch.loadConfiguration().endpoint, "unix:///private/tmp/one.sock")
        try Data(initial.replacingOccurrences(of: "one.sock", with: "two.sock").utf8).write(to: path)
        XCTAssertThrowsError(try launch.loadConfiguration()) {
            XCTAssertEqual($0 as? TerminalAppPanelError, .changedConfiguration)
        }
    }

    func testDoctorFailsWithDistinctPermissionOrExecutableErrors() throws {
        let config = try decode(host: "/usr/bin/true", endpoint: "unix:///private/tmp/rex.sock")
        XCTAssertThrowsError(try config.checkHost(accessibility: false, screenCapture: true)) {
            XCTAssertEqual($0 as? TerminalAppPanelError, .accessibility)
        }
        XCTAssertThrowsError(try config.checkHost(accessibility: true, screenCapture: false)) {
            XCTAssertEqual($0 as? TerminalAppPanelError, .screenCapture)
        }
        XCTAssertNoThrow(try config.checkHost(accessibility: true, screenCapture: true))
        let missing = try decode(host: "terminal-app", endpoint: "unix:///private/tmp/rex.sock")
        XCTAssertThrowsError(try missing.checkHost(accessibility: true, screenCapture: true)) {
            XCTAssertEqual($0 as? TerminalAppPanelError, .hostExecutable)
        }
    }

    func testConfigRequiresARealLocalRexExecutableAndNewLaunchArguments() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let rex = root.appendingPathComponent("rex")
        try FileManager.default.createSymbolicLink(at: rex, withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
        XCTAssertNoThrow(try decode(host: "/usr/bin/true", endpoint: "unix:///private/tmp/rex.sock", rex: rex.path).ownerClient())
        let invalid = try decode(host: "/usr/bin/true", endpoint: "ssh://remote", rex: rex.path)
        XCTAssertThrowsError(try invalid.ownerClient())
        XCTAssertThrowsError(try invalid.ownerLaunch())
        XCTAssertThrowsError(try TerminalAppPanelConfiguration.load("relative.json"))
    }

    private func decode(host: String, endpoint: String, rex: String = "/usr/bin/true") throws -> TerminalAppPanelConfiguration {
        try JSONDecoder().decode(TerminalAppPanelConfiguration.self, from: Data("""
        {"terminalApp":"\(host)","rex":"\(rex)","endpoint":"\(endpoint)","ownerRoot":"/private/tmp/owners"}
        """.utf8))
    }
}
#endif
