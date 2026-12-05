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

KittyBrowser takes care of Chrome and Kitty graphics. Compared with the Pixel experiment, this path uses an installed Chrome and a pinned KittyBrowser binary, and removes the need to package patched Electron, a preload, or a Rat renderer host. The view is deliberately read-only. The smallest interactive follow-up is an explicit Rat action in Rex that sends one user-confirmed prompt to the same pinned owner through its existing private IPC. Keep that action in the trusted launcher or Rex UI so the static page never receives generic browser control or write access to the owner.
