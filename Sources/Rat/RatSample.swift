#if os(macOS) && DEBUG
import AppKit
import RatCore
import SwiftUI

@MainActor
struct RatSample: View {
    @State private var selection: String? = "garden"

    private let rows = [
        ConversationRow(id: "garden", title: "Window garden", subtitle: "Sample conversation"),
        ConversationRow(id: "map", title: "Trail map", subtitle: "Sample conversation"),
        ConversationRow(id: "reading", title: "Reading list", subtitle: "Sample conversation"),
    ]

    var body: some View {
        ConversationSplit(rows: rows, selection: $selection) {
            ConversationContent(turns: selection == "garden" ? Self.garden : [], draft: .constant(""))
                .safeAreaInset(edge: .top, spacing: 0) {
                    // Allow for the system toolbar when this view is hosted in the capture window.
                    Color.clear.frame(height: 44).accessibilityHidden(true)
                }
                .navigationTitle(rows.first { $0.id == selection }?.title ?? "Rat")
        }
    }

    private static let garden = try! JSONDecoder().decode([Turn].self, from: Data("""
    [
      {"id":1,"role":"user","text":"I’d like to grow herbs on a narrow kitchen windowsill. It gets morning sun. What should I start with?"},
      {"id":2,"role":"assistant","text":"Start with chives, parsley, and mint. They can all do well with morning sun, and you can harvest a little at a time as you cook.\\n\\nUse three small pots with drainage holes and a tray beneath them. Give mint its own pot so it has room to spread."},
      {"id":3,"role":"user","text":"How can I tell when they need water?"},
      {"id":4,"role":"assistant","text":"Press a finger into the top inch of soil. If it feels dry, water until a little runs into the tray, then empty the tray. Check the pots every few days to get a feel for how quickly they dry out."}
    ]
    """.utf8))

    static func capture(arguments: [String]) throws {
        guard arguments.count == 1 else {
            throw NSError(domain: "RatSample", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Usage: Rat render-sample <output-directory>"])
        }
        guard CGPreflightScreenCaptureAccess() else {
            throw CocoaError(.fileWriteNoPermission)
        }

        let directory = URL(fileURLWithPath: arguments[0], isDirectory: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()

        let frame = NSRect(x: 0, y: 0, width: 1032, height: 560)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Rat Sample"
        window.tabbingMode = .disallowed
        window.center()
        defer { window.orderOut(nil) }

        for (name, appearance) in [
            ("light", NSAppearance.Name.aqua),
            ("dark", NSAppearance.Name.darkAqua),
        ] {
            window.appearance = NSAppearance(named: appearance)
            window.contentView = NSHostingView(rootView: RatSample())
            window.makeKeyAndOrderFront(nil)
            app.activate()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
            guard window.windowNumber > 0, window.isVisible else {
                throw CocoaError(.fileWriteUnknown)
            }

            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-a", "-l\(window.windowNumber)",
                                 directory.appendingPathComponent("rat-\(name).png").path]
            try capture.run()
            capture.waitUntilExit()
            guard capture.terminationStatus == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
    }
}
#endif
