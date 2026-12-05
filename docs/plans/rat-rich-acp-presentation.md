# Rat rich ACP presentation

## Contract

Use the pinned Rust SDK 5.6.1 and schema 1.22.0 over ACP v1. Keep the existing Rex owner as the single session and journal writer. Preserve text submit, events, replay fields, and old journals. New clients discover prompt capabilities and may submit explicit file references, embedded UTF-8 context, or PNG and JPEG attachments. Reject invalid or unsupported attachments before starting a journal transaction. Keep filesystem and terminal RPCs disabled.

The standalone SwiftUI view owns the picker and native renderer. File references disclose the selected path. Embedding shares selected bytes. An agent-provided URI is display data. Markdown links require a user click and an HTTP(S) destination. Image decoding uses supplied bytes and a pixel limit.

## Implementation and verification

1. Extend owner discovery, submit, live events, and replay additively. Preserve ordered ACP blocks and typed tool content under explicit bounds. Verify old text transactions and exact restore.
2. Add explicit native attachment actions and native rendering for Markdown, code, images, and resources. Exercise denied capabilities and malformed inputs with synthetic fixtures.
3. Run Rust and Swift checks and exercise production SwiftUI against a disposable Rex server and fake ACP agents. Capture the production window and report any missing gate. Review the diff independently before any private PR.

The isolated Rex panel consumes the additive owner protocol. It owns its UI and attachment behavior. This change owns only Rust and standalone SwiftUI.

## Owner interface for the Rex panel

Discovery keeps version 1 and adds `prompt_capabilities` with `resourceLink`, `embeddedContext`, `image`, and `audio`. These report the owner’s usable modes for the connected agent. Rat does not offer audio capture or playback. The owner sends explicit text and resource links on ACP v1. It sends images and embedded text only after the agent advertises `image` or `embeddedContext`. Protocol v2 is outside this owner’s negotiation. [Initialization](https://agentclientprotocol.com/protocol/v1/initialization) · [Prompt turn](https://agentclientprotocol.com/protocol/v1/prompt-turn) · [Content](https://agentclientprotocol.com/protocol/v1/content)

The existing `submit` accepts an optional `attachments` array after `text`. Entries have the following shapes.

```json
{"type":"resource_link","uri":"file:///project/note.md","name":"note.md","size":120}
{"type":"resource","uri":"file:///project/note.md","text":"Selected UTF-8 text"}
{"type":"image","mimeType":"image/png","data":"<base64>"}
```

The composer allows up to eight attachments in a 2 MiB owner request. File references are local regular text or PDF files up to 16 MiB. Embedded text is limited to 64 KiB. Prompt images are PNG or JPEG up to 1 MiB and 4,096 pixels per side. File references share a path. The agent’s view of that path may change after the user selects it. For image validation the owner uses the pinned `image` crate with only PNG and JPEG enabled (MIT OR Apache-2.0).

Legacy `replay` returns its original response. Send `rich: true` to receive an optional `turns[].content` field with `prompt` attachments and ordered `reply` entries. An optional `limit` requests up to 32 turns per response. Continue at the returned cursor while `more` is true. Legacy journal entries omit `content`. During live observation, `assistant_text` remains available, and `rich_content.block` carries additional entries. Each entry includes its `source` and ACP block or tool content. The owner uses explicit notices when storage or display limits are reached. [Session notification schema](https://agentclientprotocol.com/protocol/v1/schema#sessionnotification) · [Tool calls](https://agentclientprotocol.com/protocol/v1/tool-calls)

Typed journal data extends the UTF-8 reply field with a reserved byte that cannot occur in legacy text. The reply and typed data share the same record terminator. Dedicated text and auxiliary-content budgets keep oversized tool output from consuming the answer’s allocation. Regression tests cover both properties.
