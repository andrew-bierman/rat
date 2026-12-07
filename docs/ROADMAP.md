# Rat go-live roadmap

**Status** — Mac qualification and distribution are pending. The working launch scope is standalone Rat for macOS with Rex-owned ACP sessions. The proposed code baseline is [`86ca1f8`](https://github.com/andrew-bierman/rat/commit/86ca1f855ca9b58cdfd2cf4b01d4015605e27b38). Andrew’s 8 AM Mountain Time checkpoint has no calendar date.

## Shipped and verified

- `main` contains native chat that starts or reopens a Rex-owned ACP conversation, streams replies, surfaces tool approvals and Stop, and focuses the original Rex block. [Native ACP guide](NATIVE-ACP.md) · [Exact focus and owner resume](https://github.com/andrew-bierman/rat/pull/38)
- Swift warnings-as-errors tests and the packaged hook smoke passed on `86ca1f8`. The Linux setup regression passed in an offline sandbox with stubbed Apple tools. The exact package needs a separate native fixture run with its bundled owner. [Swift job](https://github.com/andrew-bierman/rat/actions/runs/47572530936/job/145838391962) · [Release preflight](RELEASE-PREFLIGHT.md)
- Owner fixtures record Codex ACP, Claude, OpenCode and Gemini results with specific versions and isolation. The scope and remaining product-UI and real-inference evidence are tracked by harness. [ACP harness matrix](ACP-HARNESS-MATRIX.md)
- `main` also contains an authenticated HTML pane and an experimental native panel path. The HTML, native panel and legacy Codex presenters have their own qualification gates. [Rex pane options](REX-PANES.md) · [Release gates](AGENT-ADAPTERS.md#release-gates) · [Legacy Codex](LEGACY-CODEX.md)

## Launch queue

The channel decision and initial Mac package can proceed in parallel. The product UI uses that package. Signing follows the channel and UI gates, then the clean-Mac verification uses the final signed artifact.

| Bead | Prerequisites | Owner and completion evidence |
| --- | --- | --- |
| `rat-o7zu` | — | Andrew confirms the channel, approved architectures, distribution destination, and authorized signer or uploader. Developer ID is the working route. |
| `rat-oy5u` | — | Authorized Mac verifier pins the source and runs setup, hook smoke, ACP packaging, and the non-skipped lifecycle test against the bundled owner. Return versions, architectures, signatures and hashes. |
| `rat-51le` | `rat-oy5u` | Authorized Mac UI verifier records the harness and version, new conversation, streaming, approvals, Stop, focus and exact reopen in standalone Rat. |
| `rat-elpo` | `rat-o7zu`, `rat-51le` | Authorized Mac signer returns a verified signed build for each architecture, Apple acceptance and staple, and the final checksummed distribution ZIP with notices. |
| `rat-8ibw` | `rat-elpo` | Clean-Mac verifier confirms download checksum, extracted signatures, staple, Gatekeeper, first launch and the native lifecycle fixture against the extracted owner. Return receipts to Andrew for distribution approval. |

Use the [release runbook](RELEASING.md) for commands, expected results, and Apple account steps. All five launch beads use `gasgrid-auto`. The first two await their owner handoffs. The others follow the dependencies above.

## Open PRs reviewed

The December 7, 2026 UTC inventory found no open GitHub issues or milestones and three open PRs. Each PR targets an older feature branch, has failed macOS checks, and awaits review approval. GitHub returned no job steps and the job logs could not be retrieved. The private dispositions record each head and next action.

| PR | Disposition |
| --- | --- |
| [#2](https://github.com/andrew-bierman/rat/pull/2) · RexWeb legacy split | Andrew or the in-Rex owner can confirm whether a legacy split remains needed and close the proposal if its scope is covered by current panes. [Disposition](https://github.com/andrew-bierman/rat/pull/2#issuecomment-7468806588) |
| [#3](https://github.com/andrew-bierman/rat/pull/3) · draft Pixel prototype | Preserve the experiment if retiring the draft. A selected Pixel path needs current-base native verification. [Disposition](https://github.com/andrew-bierman/rat/pull/3#issuecomment-7468806596) |
| [#4](https://github.com/andrew-bierman/rat/pull/4) · draft Chromium prototype | Preserve the draft’s history measurements. A selected Chromium path needs current-base functional and performance verification. [Disposition](https://github.com/andrew-bierman/rat/pull/4#issuecomment-7468806579) |

Existing bead `rat-rjl` tracks the in-Rex candidate decision and `rat-rpuo` tracks the failed embedded job classification. `rat-235` tracks legacy transcript fixtures and `rat-07v` tracks recovery of earlier transcript work. These become launch dependencies if Andrew adds their corresponding surface to the release scope.

## Roadmap publication

The configured publisher opens the private documentation PR. An explicitly authorized merge owner verifies review and applicable checks for its current head, then records the merged PR on `rat-kkj4` with the [release evidence lessons](../AGENTS.md#rat-release-evidence). The app’s release status follows the packaged Mac and distribution receipts in the [release runbook](RELEASING.md).
