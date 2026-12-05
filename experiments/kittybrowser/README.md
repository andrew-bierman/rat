# Rat in KittyBrowser

This opt-in presenter shows completed turns from a running local Rat ACP owner in Rex. The browser gets a static page with escaped text. Rat asks the owner only for discovery and replay. Closing the view leaves the owner running.

## Open and refresh

Bring Python 3.9+, an installed Chrome executable, and a verified KittyBrowser **v0.3.0** binary. Use the release archive for your platform and compare its SHA-256 against the publisher's digest before extracting it. The launcher does not install dependencies. [KittyBrowser v0.3.0 release](https://github.com/graiz/KittyBrowser/releases/tag/v0.3.0)

From a **separate terminal block in the owner's Rex session**, run this command with your absolute paths. `VIEW` must be a short path that does not exist. `STATE` is the existing owner's state directory.

```sh
python3 /absolute/rat/experiments/kittybrowser/presenter.py open \
  "$VIEW" "$OWNER" "$STATE" "$KB" "$CHROME"
```

The presenter checks the Rex endpoint, host and session ID before loading the page. It creates a private view directory that holds the browser HOME, profile, and named control socket. KittyBrowser uses its inherited Chrome debugging pipe. The launcher leaves TCP debugging disabled.

After a turn completes, run the command printed by the launcher from another block in that same Rex session:

```sh
python3 /absolute/rat/experiments/kittybrowser/presenter.py refresh "$VIEW"
```

Refresh checks the same owner binding again, replaces the local snapshot, and asks only the named view to load it. It reads completed turns from the beginning and refreshes the page as a whole. If the owner is busy, wait for the turn to finish before retrying. For long journals, refreshing takes longer and resets scroll position.

Quit KittyBrowser with **Ctrl+Q**. On normal exit the launcher removes the view directory and profile. After a forced termination, delete the stale private view directory once its browser has stopped, or use a fresh path. Reopen with the same `STATE` to see the same conversation. The launcher never creates or resumes an owner.

## Scope

KittyBrowser takes care of Chrome and Kitty graphics. Compared with the Pixel experiment, this path uses an installed Chrome and a pinned KittyBrowser binary, and removes the need to package patched Electron, a preload, or a Rat renderer host. The browser view is deliberately read-only. The separate terminal command below sends one confirmed prompt without exposing the owner to the page.

## Send a prompt from Rex on macOS

Open the view with this version of the launcher. From another terminal block in
the same Rex session, run the command printed at launch:

```sh
python3 /absolute/rat/experiments/kittybrowser/presenter.py prompt "$VIEW"
```

Type one line, then enter **y** to send. A blank line, declining confirmation,
or interrupting the draft cancels. After a confirmed turn, run `refresh` to see it
in the browser. A lost or unconfirmed response is never retried by the command.
Check replay before sending anything else.

The command verifies the view, owner's state directory and socket instance,
connected process, exact Rex location and ACP session before sending. If the
owner restarts or the socket changes, reopen the view before composing again.
This uses the owner's documented Unix request protocol directly so the terminal
can verify the connected process on the actual submission socket.

KittyBrowser remains a completed-turn viewer. The terminal asks for one prompt.
Live approval choices, agent questions and Stop remain outside this command.
This experiment also makes no changes to the separate native Rat UI. Use a
presenter that exposes live owner controls for turns that require them.
The standalone [Rex Lua script API](https://www.superlogical.com/rex/docs/reference/lua#custom-ui)
does not provide a palette text prompt, so this command needs no Rex action or
configuration change.
