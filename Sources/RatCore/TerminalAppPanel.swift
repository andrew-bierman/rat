#if os(macOS)
import CryptoKit
import Foundation

/// The opt-in native presenter's configuration. The standard Rat launcher does not read it.
public struct TerminalAppPanelConfiguration: Decodable {
    public let terminalApp: String
    public let rex: String
    public let endpoint: String
    public let ownerRoot: String
    public let ownerBinary: String?
    public let agent: [String]?
    public let workingDirectory: String?

    public static func load(_ path: String) throws -> (configuration: Self, digest: Data) {
        guard path.hasPrefix("/") else { throw TerminalAppPanelError.configuration }
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            return (try JSONDecoder().decode(Self.self, from: data), Data(SHA256.hash(data: data)))
        } catch {
            throw TerminalAppPanelError.configuration
        }
    }

    public func ownerClient() throws -> OwnerClient {
        guard rex.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: rex),
              ownerRoot.hasPrefix("/") else { throw TerminalAppPanelError.configuration }
        return try OwnerClient(rex: URL(fileURLWithPath: rex), endpoint: endpoint,
                               root: URL(fileURLWithPath: ownerRoot, isDirectory: true))
    }

    public func verifyPane(_ block: String) throws {
        struct Location: Decodable { let endpoint: String }
        struct Block: Decodable {
            struct Entry: Decodable { let block_id: String }
            let block: Entry
        }
        guard block.hasPrefix("block:") else { throw TerminalAppPanelError.wrongPane }
        let executable = URL(fileURLWithPath: rex)
        let scope = ["--autostart=false", "--timeout", "3s", "-S", endpoint]
        let environment = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path, "PATH": "/usr/bin:/bin"]
        do {
            let server = try Rex.run(executable, arguments: scope + ["whoami", "--json"], environment: environment)
            guard try JSONDecoder().decode(Location.self, from: server).endpoint == endpoint else {
                throw TerminalAppPanelError.wrongPane
            }
            let data = try Rex.run(executable, arguments: scope + ["block", "inspect", "-s", block, block, "--json"],
                                   environment: environment)
            guard try JSONDecoder().decode(Block.self, from: data).block.block_id == block else {
                throw TerminalAppPanelError.wrongPane
            }
        } catch {
            throw TerminalAppPanelError.wrongPane
        }
    }

    public func ownerLaunch() throws -> OwnerLaunch {
        guard let ownerBinary, let agent, let workingDirectory else { throw TerminalAppPanelError.configuration }
        return try OwnerLaunch(owner: ownerBinary, agent: agent, cwd: workingDirectory)
    }

    public func checkHost(accessibility: Bool, screenCapture: Bool) throws {
        guard terminalApp.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: terminalApp) else {
            throw TerminalAppPanelError.hostExecutable
        }
        guard accessibility else { throw TerminalAppPanelError.accessibility }
        guard screenCapture else { throw TerminalAppPanelError.screenCapture }
    }
}

public enum TerminalAppPanelError: LocalizedError {
    case configuration, changedConfiguration, usage, hostExecutable, accessibility, screenCapture, wrongPane, appRunning, appBundle, execFailed

    public var errorDescription: String? {
        switch self {
        case .configuration: return "Check the absolute paths and local Rex endpoint in the terminal-app panel configuration."
        case .changedConfiguration: return "The terminal-app configuration changed during launch. Open the panel again."
        case .usage: return "Use terminal-app-launch CONFIG new or terminal-app-launch CONFIG reopen OWNER SESSION BLOCK ACP."
        case .hostExecutable: return "Configure the absolute path to the terminal-app executable."
        case .accessibility: return "Accessibility preflight failed for the launcher in this Rex pane."
        case .screenCapture: return "Screen Recording preflight failed for the launcher in this Rex pane."
        case .wrongPane: return "Run the terminal-app launcher inside a pane on the configured local Rex server."
        case .appRunning: return "Quit the existing Rat app before opening a terminal-app panel."
        case .appBundle: return "Run the terminal-app launcher from the Rat.app bundle."
        case .execFailed: return "Could not start the configured terminal-app executable."
        }
    }
}

public struct TerminalAppPanelRequest: Codable, Equatable, Sendable {
    public enum Mode: Codable, Equatable, Sendable {
        case new
        case reopen(owner: String, session: String, block: String, acp: String)

        public func identity(in owners: [OwnerIdentity]) throws -> OwnerIdentity {
            guard case let .reopen(owner, session, block, acp) = self else { throw TerminalAppPanelError.usage }
            let matches = owners.filter {
                $0.name == owner && $0.location.sessionID == session && $0.location.blockID == block
                    && $0.acpSessionID == acp
            }
            guard matches.count == 1, let identity = matches.first else { throw OwnerError.mismatch }
            return identity
        }
    }

    public let configuration: String
    public let token: UUID
    public let mode: Mode
    public var title: String { "Rat Panel " + token.uuidString }

    public init(arguments: [String], token: UUID = UUID()) throws {
        guard arguments.count >= 2, arguments[0].hasPrefix("/") else { throw TerminalAppPanelError.usage }
        switch (arguments[1], arguments.count) {
        case ("new", 2):
            mode = .new
        case ("reopen", 6):
            guard arguments.dropFirst(2).allSatisfy({ !$0.isEmpty && !$0.utf8.contains(0) }) else {
                throw TerminalAppPanelError.usage
            }
            mode = .reopen(owner: arguments[2], session: arguments[3], block: arguments[4], acp: arguments[5])
        default:
            throw TerminalAppPanelError.usage
        }
        configuration = arguments[0]
        self.token = token
    }

    public struct Launch: Codable, Equatable, Sendable {
        public let request: TerminalAppPanelRequest
        public let configurationDigest: Data

        public func loadConfiguration() throws -> TerminalAppPanelConfiguration {
            let snapshot = try TerminalAppPanelConfiguration.load(request.configuration)
            guard snapshot.digest == configurationDigest else { throw TerminalAppPanelError.changedConfiguration }
            return snapshot.configuration
        }
    }

    public func hostArguments(appPath: String, configurationDigest: Data) throws -> [String] {
        let launch = Launch(request: self, configurationDigest: configurationDigest)
        let encoded = try JSONEncoder().encode(launch).base64EncodedString()
        // A single flag avoids terminal-app interpreting absolute arguments as document URLs.
        return ["open", "--window", title, "--keep-running", appPath, "--", "--rat-terminal-app=" + encoded]
    }
}
#endif
