# Interactive Rat chat in Rex

This opt-in macOS presenter uses an ordinary Rex pane for the transcript, composer,
streamed reply, permission choices and Stop. The Rust ACP owner stays in a
separate Rex block in the same session. KittyBrowser's existing read-only
presenter is still available. The interactive pane has no browser, HTTP server,
app permissions, or dependencies beyond Python 3.9+, Rex, the Rat owner and an
ACP executable you choose.

## Start or reopen

In a local Rex block with the project as its working directory, start a new chat
with one command. Use a fresh, short absolute state path, the absolute paths to
Rat's owner and your ACP executable, and any arguments that executable needs.

```sh
python3 /path/to/rat/experiments/kittybrowser/rex_chat.py new /private/tmp/rat-chat /path/to/rat-rex-owner /path/to/acp-agent
```

Rex returns a dedicated owner block and the launcher's original block becomes
the chat pane. Existing local owners can be opened with:

```sh
python3 /path/to/rat/experiments/kittybrowser/rex_chat.py open /private/tmp/rat-chat
```

Type a prompt and press **F7** to send. Pasted newlines do not submit a draft. For a permission, press the displayed
**F1–F6** key beside the exact option you intend to select. **Tab** pages through
additional choices. **F8** sends Stop for the current turn, and **Page Up**
and **Page Down** scroll the transcript. **F10** exits the chat. The owner
continues in its own block.

If the owner exits, the launcher-created owner block remains open. Explicitly
type `resume` in that block, then reopen the chat with the same state path. Rust
verifies the original Rex location and recovers the saved ACP identity. This
requires the original Rex block to survive and the agent to support recovery.
Opening an existing chat never creates another session or starts another agent.

## Boundaries and failure behavior

The pane pins the private directory and Unix socket instance, operating-system
peer, exact Rex endpoint/host/session/block, and ACP ID. It checks those again
before each submit, permission response and Stop. Owner replacement closes
the write path for the existing view. Close and reopen after an intentional
owner resume. Permission actions require a still-offered option for the displayed
turn. A duplicate key press never reissues a sent control. Submission sends one
request and clears the draft. After an unconfirmed submission, the pane asks you
to inspect replay before reopening to send. Stop remains pending until the owner
reports cancellation.

Tool approval choices and text are shown. General questions and tool output are
outside the owner's current event contract. Provider strings are printed as
text with terminal control characters replaced. The pane scrolls an
owner-supplied transcript and caps any individual IPC reply at 8 MiB.

The viewer uses the [Rex terminal launch surface](https://www.superlogical.com/rex/docs/reference/cli)
and Rat's [local owner contract](../../rust/rat-core/README.md), which drives
[ACP prompt turns](https://agentclientprotocol.com/protocol/v1/prompt-turn).
The pinned [KittyBrowser control](https://github.com/graiz/KittyBrowser/blob/7c68d695ed57308c29190c6218ed390422e4f515/src/control.rs)
follows the active browser document. It remains useful for the read-only viewer.
The terminal UI keeps the interactive controls inside the Rex pane without
routing them through a browser document.

## Run the isolated test

```sh
RAT_TEST_OWNER=/absolute/path/to/rat-rex-owner PYTHONDONTWRITEBYTECODE=1 \
  python3 -m unittest discover -s experiments/kittybrowser -v
```

The test creates its own Unix-only Rex server, HOME, working directory and
two ACP state directories, then drives the actual pane keys. It covers New,
streaming, Allow, Reject, Stop, duplicate sends, cross-session refusal,
two-session transcript isolation and exact Resume. Set `RAT_TEST_MEDIA` to an
existing output directory to save scoped terminal HTML snapshots.
