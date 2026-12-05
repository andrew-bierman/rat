#if os(macOS) && DEBUG
import AppKit
import RatCore
import SwiftUI

/// Captures the production detail view attached to a pre-launched disposable owner.
@MainActor
enum RatOwnerCapture {
    static func run(_ arguments: [String]) {
        let mode = arguments.count == 6 ? arguments[5] : "live"
        guard [5, 6].contains(arguments.count), ["live", "replay", "composer"].contains(mode),
              let endpoint = ProcessInfo.processInfo.environment["RAT_OWNER_REX_ENDPOINT"],
              let root = ProcessInfo.processInfo.environment["RAT_OWNER_ROOT"],
              root.hasPrefix("/private/tmp/"), endpoint.hasPrefix("unix:///private/tmp/"),
              let client = Rat.ownerConfiguration(), CGPreflightScreenCaptureAccess() else {
            FileHandle.standardError.write(Data("""
            Usage: Rat render-owner-fixture <owner-directory> <session-id> <block-id> <acp-id> <output-png> [live|replay|composer]
            Requires an explicit disposable Rex endpoint and owner root and existing screen capture consent.

            """.utf8))
            exit(1)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task {
            do {
                let available = try await client.discover()
                guard let identity = available.first(where: {
                    $0.directory == arguments[0] && $0.location.sessionID == arguments[1] &&
                        $0.location.blockID == arguments[2] && $0.acpSessionID == arguments[3]
                }) else {
                    throw OwnerError.mismatch
                }
                let attachments = OwnerAttachmentDrafts()
                if mode == "composer" {
                    let fixture = URL(fileURLWithPath: root, isDirectory: true)
                    attachments[identity] = try [
                        ("workspace-report.pdf", "Shares path", OwnerAttachmentFile.Mode.reference),
                        ("fixture-notes.md", "Shares text and path", .context),
                        ("fixture-image.png", "Shares image bytes", .image),
                    ].map { name, summary, mode in
                        OwnerPickedAttachment(name: name, summary: summary,
                            value: try OwnerAttachmentFile.load(fixture.appendingPathComponent(name), mode: mode))
                    }
                }
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 760),
                                      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                window.title = "Rat · Rex ACP Fixture"
                window.appearance = NSAppearance(named: .aqua)
                window.tabbingMode = .disallowed
                window.contentView = NSHostingView(rootView:
                    NavigationStack {
                        OwnerConversationView(client: client, identity: identity, drafts: .init(), attachmentDrafts: attachments)
                    }
                )
                window.center()
                window.makeKeyAndOrderFront(nil)
                app.activate()
                FileHandle.standardOutput.write(Data("Fixture window opened\n".utf8))
                if mode != "live" {
                    let history = try await client.replay(identity, cursor: 0)
                    guard history.turns.contains(where: { $0.content?.contains(where: {
                        $0.content?.type == "image"
                    }) == true }) else { throw OwnerError.invalidReply }
                    try await Task.sleep(for: .seconds(2))
                } else {
                    let turn = try await waitForPermission(client: client, identity: identity)
                    try await Task.sleep(for: .seconds(1))
                    guard let current = try await client.events(identity, turnID: turn.id, cursor: turn.cursor),
                          current.id == turn.id, current.active, !current.permissions.isEmpty else {
                        throw OwnerError.expiredTurn
                    }
                }
                guard window.windowNumber > 0, window.isVisible else { throw OwnerError.unavailable }

                let capture = Process()
                capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                capture.arguments = ["-x", "-o", "-a", "-l\(window.windowNumber)", arguments[4]]
                try capture.run()
                capture.waitUntilExit()
                guard capture.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
                window.orderOut(nil)
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        app.run()
    }

    private static func waitForPermission(client: OwnerClient, identity: OwnerIdentity) async throws -> OwnerTurnPage {
        for _ in 0..<40 {
            if let page = try await client.events(identity), page.active, !page.permissions.isEmpty { return page }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw OwnerError.expiredTurn
    }
}
#endif
