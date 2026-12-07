# Rat chat inside Rex

RexWeb overlays a WebKit view on an ordinary Rex pane. Use its installed pane program to open Rat next to a local Codex TUI. Pin the embedded frontend to the selected thread. Keep the existing app, palette deep link, Codex hooks, and Rex transport.

The embedded pane owns one short-lived loopback listener. Its Python standard-library HTTP adapter serves a small HTML timeline and composer. One long-lived Rat process handles normalized snapshots and sends through the existing RatCore binding checks. The SwiftUI app and web pane use one versioned transcript contract. Require a per-pane random capability for data and writes, enforce the exact loopback host and send origin, and expose no arbitrary transcript or terminal target. Closing the new pane ends the service without touching Codex.

Validate the HTTP and binding fixtures, compile the macOS app, check the Lua action against a scratch configuration, and exercise the listener against an isolated binding. Report live overlay verification separately if RexWeb or an agent-owned desktop is unavailable.
