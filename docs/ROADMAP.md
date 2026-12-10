# Rat go-live roadmap

**Status** — Signed macOS release automation (`.github/workflows/release.yml`), MIT `LICENSE`, and `v0.1.0` (`ced227b`) are on `origin/main` (`ca7899d`). Mac candidate qualification (`rat-ohp5`), standalone `Rat.app` UI E2E verification (`rat-qw8y`, deterministic local ACP v1 fixture on `ca7899d`), and signed archive verification (`rat-t5zm`) have recorded receipts; clean-Mac distribution sign-off (`rat-b258`) and real-inference harness UI checks remain tracked in the queue. The working launch scope is standalone Rat for macOS with Rex-owned ACP sessions.

## Shipped and verified

- `main` (`5ef3564`) contains native chat that starts or reopens a Rex-owned ACP conversation, streams replies, surfaces tool approvals and Stop, and focuses the original Rex block. [Native ACP guide](NATIVE-ACP.md) · [Exact focus and owner resume](https://github.com/andrew-bierman/rat/pull/38)
- Release workflow, MIT `LICENSE`, and `v0.1.0` baseline landed on `origin/main` via [PR #39](https://github.com/andrew-bierman/rat/pull/39) (`c7d8b38`, go-live gates and release handoff), [PR #40](https://github.com/andrew-bierman/rat/pull/40) (`ced227b` / `v0.1.0`, signed and notarized macOS release workflow in `.github/workflows/release.yml`), and [PR #41](https://github.com/andrew-bierman/rat/pull/41) (`5ef3564`, release workflow CI Rex check fix and `LICENSE`).
- Swift warnings-as-errors tests and the packaged hook smoke passed on `86ca1f8`. The Linux setup regression passed in an offline sandbox with stubbed Apple tools. The exact `origin/main` candidate needs a separate native fixture run with its bundled owner. [Swift job](https://github.com/andrew-bierman/rat/actions/runs/47572530936/job/145838391962) · [Release preflight](RELEASE-PREFLIGHT.md)
- Owner fixtures record Codex ACP, Claude, OpenCode and Gemini results with specific versions and isolation. The scope and remaining product-UI and real-inference evidence are tracked by harness. [ACP harness matrix](ACP-HARNESS-MATRIX.md)
- `main` also contains an authenticated HTML pane and an experimental native panel path. The HTML, native panel and legacy Codex presenters have their own qualification gates. [Rex pane options](REX-PANES.md) · [Release gates](AGENT-ADAPTERS.md#release-gates) · [Legacy Codex](LEGACY-CODEX.md)

## Launch queue

The release workflow dry-run (`rat-t5zm`) and Mac candidate build (`rat-ohp5`) can run in parallel off `origin/main` (`5ef3564`+). Standalone Rat Mac UI E2E verification (`rat-qw8y`) consumes the verified Mac candidate build, and clean-Mac Gatekeeper and `v0.1.0` distribution publication (`rat-b258`) gates on both the signed archive verification and UI sign-off.

| Bead | Prerequisites | Owner | Acceptance criteria |
| --- | --- | --- | --- |
| `rat-t5zm` · Release Workflow Dry-Run & Signed macOS Archive Verification | — | Authorized Mac signer / release operator | `.github/workflows/release.yml` and [the release runbook](RELEASING.md) dry-run succeeds with Developer ID signing, notarization, and checksum verification; tests pass, CI green, any workflow/doc PR merged, and release/deploy steps documented or done. |
| `rat-ohp5` · Mac Candidate Build, Hook Smoke & Bundled `OwnerTests.testNativeOwnerLifecycle` Sign-Off | — | Authorized Mac verifier | Candidate SHA pinned off `origin/main`; `scripts/test-setup.sh`, packaged hook smoke, ACP packaging, and non-skipped `OwnerTests.testNativeOwnerLifecycle` pass against the bundled owner; CI green, any fix PR merged, and verification steps documented or done. |
| `rat-qw8y` · Standalone Rat Mac UI E2E Verification | `rat-ohp5` | Authorized Mac UI verifier | Standalone Rat Mac UI E2E checks pass (new conversation, streaming, tool approvals, Stop, Rex focus, exact reopen) with harness and version receipts recorded; tests pass, CI green, any fix PR merged, and release/deploy steps documented or done. |
| `rat-b258` · Clean-Mac Gatekeeper, Extracted Lifecycle & `v0.1.0` Distribution Publication | `rat-t5zm`, `rat-qw8y` | Clean-Mac verifier / release owner | Clean-Mac download checksum, extracted signatures, notarization staple, Gatekeeper, first launch, and extracted `OwnerTests.testNativeOwnerLifecycle` pass; `v0.1.0` release notes and distribution artifacts published and verified; tests pass, CI green, any PR merged, and release/deploy steps documented or done. |

All four launch beads above carry the `gasgrid-auto` label. Use the [release runbook](RELEASING.md) for commands, expected results, and Apple account steps.

**Prior open beads needing reconciliation** (preserved open, not deleted or closed by this roadmap update):
- `rat-7dhs` (Repair and land Release CI + MIT LICENSE) — scope already landed on `origin/main` via [PR #41](https://github.com/andrew-bierman/rat/pull/41) (`5ef3564`); ready to reconcile and close after receipt check.
- `rat-c3e5` (Developer ID signing, notarization, and release archive assembly), `rat-rdo8` (Mac candidate build, hook smoke, and bundled `OwnerTests.testNativeOwnerLifecycle`), `rat-k1gg` (Standalone Rat Mac UI E2E verification), and `rat-zd3m` (Clean-Mac Gatekeeper & extracted lifecycle verification) — earlier `gasgrid-auto` beads that overlap with `rat-t5zm`, `rat-ohp5`, `rat-qw8y`, and `rat-b258` and should be reconciled against the active queue.

## Open PRs reviewed

Direct GitHub inventory (`gh pr list --state open`, `gh issue list --state open`) shows **0 open PRs** and **0 open issues** in `andrew-bierman/rat`.

Historical PRs from the December 7, 2026 inventory are closed/archived:

| PR | Disposition |
| --- | --- |
| [#2](https://github.com/andrew-bierman/rat/pull/2) · RexWeb legacy split | Merged/archived; legacy split tracking remains in `rat-rjl` / `rat-rpuo` if needed. [Disposition](https://github.com/andrew-bierman/rat/pull/2#issuecomment-7468806588) |
| [#3](https://github.com/andrew-bierman/rat/pull/3) · draft Pixel prototype | Closed/archived. A selected Pixel path needs current-base native verification. [Disposition](https://github.com/andrew-bierman/rat/pull/3#issuecomment-7468806596) |
| [#4](https://github.com/andrew-bierman/rat/pull/4) · draft Chromium prototype | Closed/archived. A selected Chromium path needs current-base functional and performance verification. [Disposition](https://github.com/andrew-bierman/rat/pull/4#issuecomment-7468806579) |

Existing bead `rat-rjl` tracks the in-Rex candidate decision and `rat-rpuo` tracks the failed embedded job classification. `rat-235` tracks legacy transcript fixtures and `rat-07v` tracks recovery of earlier transcript work. These become launch dependencies if Andrew adds their corresponding surface to the release scope.

## Roadmap publication

The configured publisher opens the documentation PR off `origin/main`. An explicitly authorized merge owner verifies review and applicable checks for its current head, then records the merged PR with the [release evidence lessons](../AGENTS.md#rat-release-evidence). The app’s release status follows the packaged Mac and distribution receipts in the [release runbook](RELEASING.md).
