# Rat Chromium presenter

This opt-in adapter attaches a dedicated Chromium view to an already running local Rat ACP binding. The exact owner contract is private PR #13 at `e771c56f43ba79b8ba2549e496686b1b3facf223`. An operator supplies the existing owner binary and its absolute state directory. The host confirms its own block with `rex whoami` against the inherited local endpoint, with autostart disabled. It requires the owner and presenter to share the endpoint, host ID and session ID, with distinct block IDs. The directory identifies the existing chat for every presenter.

The host invokes only `rat-rex-owner DIRECTORY request`, using the owner's private Unix socket client. It discovers the version 1 binding and checks the pinned Rex location and ACP ID before each replay. The sandboxed page sees only the Rex session ID and completed turns. It starts its own cursor at zero on each load and advances it after rendering. Refresh asks for later turns. The page has one IPC method, no network access, and displays replies as text. The owner serves discover and replay as separate requests, so the state directory must remain dedicated to that binding for the life of the view. The CLI capture is bounded to 16 MiB per reply.

## Opt-in host integration

Package `host.cjs`, `preload.cjs`, `index.html`, `chat.js`, and `chat.css` together in the user-installed renderer. There is no frontend build step. Keep the matching Rust owner binary a separate prerequisite. The host must run in its own block in the known Rex session, with a fresh in-memory browser partition and remote debugging disabled. Create a dedicated Electron WebContents with the exported preferences before mounting:

```js
const { mount, webPreferences } = require("./host.cjs");
const preferences = { ...webPreferences, partition: "rat-panel" };
// Pass preferences to the renderer host when it creates its empty view.
await mount(contents, { owner: absoluteOwnerBinary, directory: absoluteStateDirectory });
```

The stock Pixel 0.3.4 CLI enables a loopback Chromium debugger and the standalone Pixel root opens a guest socket. Neither is suitable for this contract. Pixel's existing terminal-stream mode omits the standalone guest socket. A host that already provides that stream can use Pixel's WebView with an explicit preload and a nonpersistent partition, and supply its WebContents to this adapter. Launch its Electron runtime without Pixel's stock debugger bootstrap. Such a Rex host integration is still to be verified. The adapter is currently source-only.

PR #4 demonstrated Pixel/Kitty painting in an isolated Rex session with synthetic data. This adapter reuses the renderer-host seam and visual treatment. The prior loopback launcher, capability URL, Codex routing, and browser bundle are unnecessary for completed-turn replay. A KittyBrowser port would need to eliminate the host IPC bridge or supply a verified listener-free host to justify changing renderers. This work retains the tested Pixel direction without introducing that dependency.

## Verification

Run `node --test experiments/chromium/host.test.cjs` from the repository root. The test uses synthetic CLI executables and tests the host against a WebContents double. Wire framing and real Rex owner behavior belong to #13. This adapter provides no submit channel. The owner contract has no fixture-only submit authorization.

A live check still needs a disposable Kitty-capable Rex session and a listener-free Chromium host. Verify that the renderer's actual block shares the owner's Rex endpoint, host and session, that private IPC gives it the same ACP journal as another presenter, that Kitty frames appear, and that closing and reopening the renderer replays from zero without starting another ACP agent. Confirm that the host opens no additional listeners and uses a disposable browser profile.
