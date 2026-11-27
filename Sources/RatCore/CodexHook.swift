import Foundation

public enum CodexHook {
    private struct Event: Decodable {
        let session_id: String
        let transcript_path: String?
        let hook_event_name: String
    }

    public static func collect(
        _ data: Data, environment: [String: String], rex: Rex, registry: Registry,
        processIsAncestor: (Int) -> Bool
    ) throws {
        let event = try JSONDecoder().decode(Event.self, from: data)
        guard ["SessionStart", "UserPromptSubmit"].contains(event.hook_event_name),
              let session = environment["REX_SESSION"], session.hasPrefix("session:"),
              let pane = environment["REX_BLOCK"], pane.hasPrefix("block:"),
              let transcript = event.transcript_path, transcript.hasPrefix("/") else { return }
        let pid = try rex.foregroundCodex(session: session, pane: pane)
        guard processIsAncestor(pid) else { return }
        try registry.record(Binding(host: rex.hostID(), session: session, pane: pane,
                                    thread: event.session_id, transcript: transcript, pid: pid))
    }
}
