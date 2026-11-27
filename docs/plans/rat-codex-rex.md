# Rat first slice

## Product contract

Chat attaches to one normally launched Codex TUI in a local Rex pane. Codex owns the conversation and Rex owns the terminal. A standalone Mac app renders the existing thread, refreshes it when the terminal changes it, and sends into the same pane. Reopening restores the thread from its original transcript. An in-Rex command-palette action opens the app for the focused pane. An embedded renderer, remote adapters, and other harnesses are outside this slice.

## Implementation

1. Add a dependency-free Swift package with a pure Foundation core and a SwiftUI macOS executable. Build an unsigned app bundle with a developer script.
2. Supply an opt-in Codex hook. Use Rex IDs inherited by the terminal and compare Codex’s process with Rex’s foreground ancestry on capture. Record only IDs, the transcript path, and the actual Codex PID in a private directory. Ignore hooks whose local pane cannot be confirmed. A normal hook exit never changes an agent turn.
3. Read only completed transcript lines from a verified local binding. Map user and assistant message payloads, tolerate record types the UI does not use, and avoid duplicate records. Refresh the selected pane on a lightweight interval and preserve selection on reopen.
4. Send from the app through Rex using literal stdin paste and a separate Enter after revalidation. Verify the exact server, pane and active Codex PID and require bracketed paste. No shell command generation from chat input. Do not retry Enter blindly after any transport failure.
5. Add fixtures for parsing, exact binding validation, and CLI sequence. On macOS, compile and run tests. In an owned Rex pane with a disposable Codex session, exercise both input paths and verify the same thread is read back. Report any environment-bound gap separately.

The terminal and transcript are accessed only on the selected local host in the first slice. The UI may display historical messages for a recorded thread, but sending requires the original live agent and a ready composer that the user can inspect via Rex.
