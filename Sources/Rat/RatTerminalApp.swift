#if os(macOS)
import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import RatCore
import SwiftUI

@MainActor
enum RatTerminalApp {
    static func handle(_ arguments: [String]) -> Bool {
        guard let command = arguments.first else { return false }
        do {
            switch command {
            case "terminal-app-launch", "terminal-app-doctor", "terminal-app-plan":
                let doctor = command == "terminal-app-doctor"
                guard !doctor || arguments.count == 2 else { throw TerminalAppPanelError.usage }
                let request = try TerminalAppPanelRequest(arguments: Array(arguments.dropFirst()) + (doctor ? ["new"] : []))
                let (config, digest) = try TerminalAppPanelConfiguration.load(request.configuration)
                _ = try config.ownerClient()
                let environment = ProcessInfo.processInfo.environment
                guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1,
                      let block = environment["REX_BLOCK"] else { throw TerminalAppPanelError.wrongPane }
                try config.verifyPane(block)
                try config.checkHost(accessibility: AXIsProcessTrusted(), screenCapture: CGPreflightScreenCaptureAccess())
                if doctor {
                    print("Rat terminal-app launcher preflight passed. Native host binding remains unavailable.")
                    return true
                }
                guard command == "terminal-app-plan" else { throw TerminalAppPanelError.unverifiedHostWindow }
                if request.mode == .new { _ = try config.ownerLaunch() }
                guard Bundle.main.bundleURL.pathExtension == "app" else { throw TerminalAppPanelError.appBundle }
                let receipt = try request.hostArguments(appPath: Bundle.main.bundleURL.path, configurationDigest: digest)
                let data = try JSONEncoder().encode(receipt)
                print(String(decoding: data, as: UTF8.self))
            case _ where command.hasPrefix("--rat-terminal-app="):
                guard arguments.count == 1, let data = Data(base64Encoded: String(command.dropFirst("--rat-terminal-app=".count))) else {
                    throw TerminalAppPanelError.usage
                }
                let launch = try JSONDecoder().decode(TerminalAppPanelRequest.Launch.self, from: data)
                runPanel(launch)
            default:
                return false
            }
            return true
        } catch {
            FileHandle.standardError.write(Data("Rat: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    // SwiftUI initializes a fresh App value when main() starts.
    private(set) static var panelLaunch: TerminalAppPanelRequest.Launch?

    private static func runPanel(_ launch: TerminalAppPanelRequest.Launch) {
        panelLaunch = launch
        TerminalAppPanelScene.main()
    }
}

@MainActor
private struct TerminalAppPanelScene: App {
    var body: some Scene {
        Window(RatTerminalApp.panelLaunch?.request.title ?? "Rat Panel", id: "rat-terminal-app") {
            if let launch = RatTerminalApp.panelLaunch {
                TerminalAppPanelContent(launch: launch)
                    .frame(minWidth: 400, minHeight: 320)
            }
        }
        .defaultSize(width: 680, height: 540)
    }
}

@MainActor
private struct TerminalAppPanelContent: View {
    let launch: TerminalAppPanelRequest.Launch
    @State private var drafts = ConversationDraftStore<OwnerIdentity>()
    @State private var attachmentDrafts = OwnerAttachmentDrafts()
    @State private var client: OwnerClient?
    @State private var identity: OwnerIdentity?
    @State private var failure: String?
    @State private var started = false

    var body: some View {
        Group {
            if let client, let identity {
                OwnerConversationView(client: client, identity: identity, drafts: drafts, attachmentDrafts: attachmentDrafts)
            } else if let failure {
                ContentUnavailableView("Couldn’t open ACP conversation", systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else {
                ProgressView("Connecting to Rex…")
            }
        }
        .task {
            guard !started else { return }
            started = true
            do {
                let config = try launch.loadConfiguration()
                let client = try config.ownerClient()
                switch launch.request.mode {
                case .new:
                    identity = try await client.create(config.ownerLaunch())
                case .reopen:
                    identity = try launch.request.mode.identity(in: await client.discover())
                }
                self.client = client
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
#endif
