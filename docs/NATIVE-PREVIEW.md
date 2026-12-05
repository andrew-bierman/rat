# Rat’s macOS sample window

Run these commands from the repository on macOS to build and capture the debug-only sample.

```sh
swift build
preview_dir="$(mktemp -d "${TMPDIR:-/tmp}/rat-preview.XXXXXX")"
.build/debug/Rat render-sample "$preview_dir"
```

The output directory contains `rat-light.png` and `rat-dark.png`. Rat renders a fictional transcript with the same sidebar, transcript, and composer views as the live app. The sample starts without loading the registry or connecting to Rex.

The renderer captures only its sample window and requires existing macOS screen-capture permission. It exits before opening a window if the permission check fails. The renderer is omitted from release builds.
