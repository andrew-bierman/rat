#if os(macOS) && DEBUG
import AppKit
import RatCore
import SwiftUI

/// Captures the production detail view attached to a pre-launched disposable owner.
@MainActor
enum RatOwnerCapture {
    static func run(_ arguments: [String]) {
        guard arguments.count == 5,
              let endpoint = ProcessInfo.processInfo.environment["RAT_OWNER_REX_ENDPOINT"],
              let root = ProcessInfo.processInfo.environment["RAT_OWNER_ROOT"],
              root.hasPrefix("/private/tmp/"), endpoint.hasPrefix("unix:///private/tmp/"),
              let client = Rat.ownerConfiguration(), CGPreflightScreenCaptureAccess() else {
            FileHandle.standardError.write(Data("""
            Usage: Rat render-owner-fixture <owner-directory> <session-id> <block-id> <acp-id> <output-png>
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
                }), let turn = try await client.events(identity), turn.active, !turn.permissions.isEmpty else {
                    throw OwnerError.mismatch
                }
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 830, height: 575),
                                      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                window.title = "Rat · Rex ACP Fixture"
                window.tabbingMode = .disallowed
                window.contentView = NSHostingView(rootView:
                    NavigationStack {
                        OwnerConversationView(client: client, identity: identity, drafts: .init())
                    }
                )
                window.center()
                window.makeKeyAndOrderFront(nil)
                app.activate()
                try await Task.sleep(for: .seconds(1))
                guard window.windowNumber > 0, window.isVisible,
                      let current = try await client.events(identity, turnID: turn.id, cursor: turn.cursor),
                      current.id == turn.id, current.active, !current.permissions.isEmpty else {
                    throw OwnerError.expiredTurn
                }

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
}
#endif
