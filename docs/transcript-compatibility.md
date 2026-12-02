# Rat Codex transcript compatibility

Keep Rat's completed-item reader for the current transcript contract. Neither candidate returned the two reference completions from the unchanged JSONL. Both recognized conversations in separate probes using their supported wire formats. Both would still require Rat to check session and item identity before any text reaches the UI.

The reference corpus comes from fixture commit `2c8740e5b83ba45ae1b5ed5070f1cd4915b3e94e`, based on Rat PR #1 at `f798bb67c636739ac962c2639edf5c0804952f8c`. Rat results below are expectations from the shared manifest. The fixture handoff recorded that the Linux host lacks Swift, and no authorized macOS runner was reachable for the XCTest. The verification commands pending on macOS are `swift test --filter ThreadTests/testTranscriptReadsMatchingHistoryAndIgnoresIncompleteWrite` and `swift test -Xswiftc -warnings-as-errors`. [Manifest](../Tests/RatCoreTests/Fixtures/Codex/cases.json)

## Reproduce the direct comparison

Run from the repository root. Both locked commands passed on `x86_64-unknown-linux-gnu` inside a network-isolated sandbox after fetching the dependencies. Each runner reads the same manifest, opens each fixture as bytes, initializes fresh parser state, and emits one JSON line per case. The `turns` projection joins plain text fragments in each candidate message with LF. The runner also reports the candidate's message count before that projection.

| Candidate | Rust compiler | Cargo |
| --- | --- | --- |
| `txcript` 0.14.4, default features disabled | `1.96.1 (31fca3adb 2026-06-26)` | `1.96.1 (356927216 2026-06-26)` |
| `agent-transcript-core` 0.4.0 | `1.100.0 (0ef1bc386 2026-11-09)` | `1.100.0 (3acc79c0c 2026-11-05)` |

```sh
cargo +1.96.1 run --locked --manifest-path scripts/transcript-compat/Cargo.toml \
  --no-default-features --features txcript -- Tests/RatCoreTests/Fixtures/Codex/cases.json
cargo +1.100.0 run --locked --manifest-path scripts/transcript-compat/Cargo.toml \
  --no-default-features --features agent-transcript-core -- Tests/RatCoreTests/Fixtures/Codex/cases.json
```

The `agent-transcript-core` runner receives the bytes through `SessionCore::ingest(SourceRecords::Jsonl)` after binding a synthetic identity and initializing the session with the manifest thread. Its output includes both public state and session-info IDs, status, malformed count, byte offsets, and reported errors. The txcript runner validates the exact bytes as UTF-8, calls `Codex::from_text` through `TextCodec`, then calls `Codex::to_common` for the normalized messages and session ID. It reports the count of decoded native records. [agent-transcript-core API](https://docs.rs/agent-transcript-core/0.4.0/agent_transcript_core/enum.SessionCore.html) · [txcript API](https://docs.rs/txcript/0.14.4/txcript/)

## Unchanged fixtures

In the table, “reference” means the exact ordered pair `user: Hello`, `assistant: Hi`. “Empty” means zero candidate messages. An empty candidate result on a variant leaves completion filtering unverified because the same candidate was empty on the positive reference.

| Case | Rat expectation | agent-transcript-core observed | txcript observed |
| --- | --- | --- | --- |
| `valid-completions` | Reference | Empty | Empty, 3 decoded records |
| `different-session` | `threadMismatch` | Empty, both IDs `other-thread`, `Live` | Empty, ID `other-thread`, 3 records |
| `missing-session` | `threadMismatch` | Empty, both IDs `thread`, `Loading` | Empty, ID `""`, 2 records |
| `foreign-item` | Reference | Empty | Empty, 4 records |
| `injected-developer-text` | Reference | Empty | Empty, 4 records |
| `injected-user-text` | Reference | `user: Omit injected user context` | `user: Omit injected user context`, 4 records |
| `raw-user-event` | Reference | `user: Omit raw user event` | Empty, 4 records |
| `started-item` | Reference | Empty | Empty, 4 records |
| `truncated-tail` | Reference | Empty, 506 bytes received and 340 committable | Empty, 3 records |
| `duplicate-item` | Reference, then `assistant: Still here` | Empty | Empty, 5 records |
| `completed-non-message-item` | Reference | Empty | Empty, 4 records |
| `unknown-item-type` | Reference | Empty | Empty, 4 records |
| `unknown-event-type` | Reference | Empty | Empty, 4 records |

For cases without an ID shown, both candidates reported `thread`. `agent-transcript-core` reported `Live` except where shown, zero malformed complete records, and no ingest, state, or message errors across the 13 cases. All raw bytes were committable except the incomplete tail. Txcript exposed no rejected-row count through this API and returned no parse or projection errors. The invalid tail did not increase its decoded record count.

## Adapted probes

The following outputs came from separate scratch copies after the direct comparison. To reproduce, copy the named cases and their manifest entries into separate directories for each candidate. Keep the requested thread `thread` and apply the changes below. Encode each row as UTF-8 JSON followed by LF, except in the explicit no-LF probe. Run the same commands with the corresponding scratch manifest as the last argument.

- **agent-transcript-core.** Set `session_meta.payload.history_mode` to `paginated` wherever the header exists. Add `turn_id: "probe-turn"` to each `item_started` and `item_completed` event payload. Set each item content fragment's `type` to `text` for `UserMessage` or `Text` for `AgentMessage`. Keep the event types, thread and item IDs, text, and record order. The unchanged header selected legacy history. The paginated event decoder also requires `turn_id` and typed content fragments. [Pinned Codex wire decoder](https://docs.rs/crate/agent-transcript-core/0.4.0/source/src/codex/rollout_wire.rs) · [Pinned Codex reducer](https://docs.rs/crate/agent-transcript-core/0.4.0/source/src/agent_transcript/codex.rs)
- **txcript.** Replace each completed event envelope with `type: "response_item"`. Its payload has `type: "message"`, the original item `id` and `thread_id`, and `role: "user"` or `role: "assistant"`. Replace each content fragment with its original `text` and `type: "input_text"` or `type: "output_text"`, respectively. Keep the header as present in the original and keep record order. The unchanged native decoder accepted the completed-item envelopes. Its Common conversion gets conversational text from response messages. For the no-LF probe, remove only the final LF from the rewritten reference. [Pinned txcript Codex codec](https://docs.rs/crate/txcript/0.14.4/source/src/harness/codex.rs)

| Adapted case | agent-transcript-core observed | txcript observed |
| --- | --- | --- |
| `valid-completions` | Reference, ID `thread` | Reference, ID `thread` |
| `different-session` | Reference, both IDs `other-thread` | Reference, ID `other-thread` |
| `missing-session` | Empty, both IDs `thread`, `Live` | Reference, ID `""` |
| `foreign-item` | `user: Hello`, `assistant: Omit foreign completion\nHi` | `user: Hello`, `assistant: Omit foreign completion`, `assistant: Hi` |
| `started-item` | Reference | — |
| `duplicate-item` | `user: Hello`, `assistant: Omit repeated assistant item\nStill here` | Reference, then `assistant: Omit repeated assistant item`, `assistant: Still here` |
| `valid-without-final-lf` | — | Reference, 3 decoded records |

A dash means the probe was only run for the other candidate. Both positive controls produced two messages and no parser errors. In the `agent-transcript-core` probe, `\n` is a newline within a single normalized assistant message.

## Adoption costs

- **agent-transcript-core** could take over incremental byte framing, malformed-record accounting, and normalization for supported Codex modes. The partial tail's uncommitted bytes are visible through its offset. Rat would still have to validate the first LF-terminated header against the bound thread before ingest, because the state can adopt another header ID and a missing header can still expose the constructor's ID. Rat would also need to check each completion's exact thread ID and permitted item type, admit only completed user and assistant items, deduplicate accepted IDs with first occurrence winning before dropping empty text, and preserve item boundaries. The adapted foreign and duplicate probes show why filtering after the normalized messages have been grouped is too late.
- **txcript** could take over offline JSONL decoding and Common conversion for sources where protocol messages are the desired output. Rat would still have to find and validate the first LF-terminated header, limit parsing to LF-terminated bytes, and validate item event, thread, role, and ID before converting. An adapter would have to translate accepted completion records into response messages and exclude original injected responses. The converted Common messages omit the item provenance needed to recover Rat's filtering later.
- **Swift integration** would require a boundary for either crate. An offline helper can pass fixture paths and return JSON through `Process`, with a binary built for each supported macOS architecture. An in-process option would require a C or generated Swift binding over the Rust types, plus explicit byte ownership, typed errors, build and signing integration, and parity tests. The current Swift reader already performs the validation and projection that both adapters would need for these inputs.
