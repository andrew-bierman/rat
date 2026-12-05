# Native ACP conversations in Rat

Rat can present a conversation hosted by the reviewed `rat-rex-owner` binary in a local Rex terminal. In **Rex Conversations**, choose an ACP conversation to resume reading and sending from the same owner. **Open Terminal** focuses its Rex block. ACP conversations need no Codex hook or manual binding.

Rat discovers live owners in direct child directories of its private owner root. It checks the owner directory, Rex Unix endpoint, host, session, block, and ACP session ID before replaying or sending. If the owner goes away while a conversation is open, Rat keeps the messages it has loaded available to read. **Resume** retries that identity. Closing Rat leaves the Rex owner running.

If an owner has exited, restarting it in the original Rex block is the [Rust owner's recovery flow](../rust/rat-core/README.md). Rat attaches to running owners. If Rex has removed the original block, the saved identity is unavailable.

## Configure New Conversation

Run `./scripts/setup.sh --with-acp` to package the owner in the local development app. Then run `./scripts/launch-acp.sh -- /absolute/path/to/trusted-acp-agent ARG` with your chosen ACP executable and its arguments. The launcher passes the packaged owner path, a JSON argument array, and the current working directory to Rat.

For manual launches, the same settings are available as environment variables.

| Variable | Value |
| --- | --- |
| `RAT_OWNER_BINARY` | Absolute path to the reviewed `rat-rex-owner` executable |
| `RAT_ACP_COMMAND` | JSON array of arguments, starting with an absolute path to a trusted ACP agent executable |
| `RAT_ACP_CWD` | Absolute path to the working directory for the new conversation |
| `RAT_REX` | Optional absolute path to the local `rex` CLI |
| `RAT_OWNER_ROOT` | Optional absolute private owner root. Defaults to `~/Library/Application Support/Rat/Owners`. Use a short path if the home path runs up against the Unix socket length limit. |
| `RAT_OWNER_REX_ENDPOINT` | Optional Unix socket URL for a specific local Rex server. Defaults to the standard Rex socket in the user's Application Support directory. |

Click **New Conversation** or press **Command-N**. Rat launches the configured owner in a new native Rex session and selects it once the owner reports the exact session and block Rex returned. Rex starts the owner, and the Rust owner starts the ACP agent. The launch passes argument strings directly. Keep credentials out of the arguments because the Rust owner saves them in its local launch configuration. The agent uses the Rex server's environment, with the selected Rex CLI directory and system directories on its PATH.

The Codex sidebar, hook, and pane links continue to work. The ACP view shows completed turns. Live updates, tool and permission interactions, Stop, and questions are outside this SwiftUI slice. The Rust owner’s interaction protocol is tracked separately. If a send cannot be confirmed, check the replayed conversation before submitting again.

## Disposable native Rex test

Package the owner as above, then run the Swift suite with a local Rex CLI and Python 3 available.

```sh
RAT_TEST_OWNER="$PWD/dist/Rat.app/Contents/MacOS/rat-rex-owner" \
RAT_TEST_PYTHON="$(command -v python3)" \
swift test -Xswiftc -warnings-as-errors
```

The test starts a disposable Rex server on a private Unix socket with an empty config and temporary home. It uses the reviewed Rust owner and the deterministic ACP fixture. Its audit checks that New and a second presenter use one agent, and that substituted or closed identities never receive a prompt. Without `RAT_TEST_OWNER`, the native fixture is skipped and the other Swift tests run as usual.
