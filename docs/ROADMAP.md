# Rat go-live roadmap

The signed Apple silicon release [v0.1.0](https://github.com/andrew-bierman/rat/releases/tag/v0.1.0) is live in the private GitHub distribution channel. The next slice qualifies one real OpenCode inference path in standalone Rat, publishes the approved signed arm64 build, and promotes that exact archive through the installer.

## Shipped and verified

- The annotated `v0.1.0` tag resolves to `214b951b5b8017f8dd5c86927434ce31245652d0`. The release contains `Rat.zip` and its checksum file. The signed archive passed staple and Gatekeeper checks, first launch, and the native owner lifecycle test with the extracted owner. [Release workflow](https://github.com/andrew-bierman/rat/actions/runs/48460046148/job/148857829199) · [Release receipts](RELEASING.md#candidate-and-evidence)
- A separate standalone UI candidate (`ca7899d1d4a6cb7562ba3f10f98808f67fb8a250`) passed the six documented flows with a deterministic ACP fixture. [Standalone UI receipt](ACP-HARNESS-MATRIX.md#standalone-ratapp-ui-e2e-receipt)
- [PR #47](https://github.com/andrew-bierman/rat/pull/47) added the installer and install guide. The published archive passed clean-account first launch through the command-line installer on macOS 15.8.3. The README lists macOS 14 as the support floor. [Clean-account job](https://github.com/andrew-bierman/rat/actions/runs/49482050744/job/152327677966) · [Installer receipts](RELEASING.md#installer-release-checks)
- The December 14 preflight found OpenCode 2.4.2 on both inspected Macs and no compatible local model. It ended before Rat launched. [Local inference preflight](ACP-HARNESS-MATRIX.md#standalone-local-inference-preflight-2026-12-14)

## Launch queue

The Rat rig already has three open `gasgrid-auto` beads for this slice. Publication depends on OpenCode qualification. Installer promotion depends on publication. Use the [release runbook](RELEASING.md) for candidate, archive, and installer commands.

| Bead | Prerequisite | Acceptance criteria |
| --- | --- | --- |
| `rat-e3gim-opencode` · Qualify real OpenCode inference in standalone Rat | Authorized arm64 Mac and a compatible local model with streaming and tool support | Pin the app and bundled owner hashes, OpenCode and model versions, and negotiated ACP capabilities. In a disposable Rex session, verify a genuine streamed reply, approve and reject a harmless tool call, Stop and follow-up, focus the originating Rex block, and reopen the exact session with prior context. Merge the receipt or fix PR with targeted checks and applicable CI green. |
| `rat-e3gim-release` · Publish the next qualified standalone arm64 Rat release | `rat-e3gim-opencode` and approval of the candidate and bundled owner | The authorized release owner pushes the approved tag. The [Release workflow](../.github/workflows/release.yml) builds and publishes `Rat.zip` and `Rat.zip.sha256` to private GitHub. Record the version, release notes, peeled tag SHA, workflow run, and published ZIP digest. Before installer promotion, match the downloaded ZIP to that digest and record signature, staple, Gatekeeper, first launch, and the extracted owner lifecycle test on a clean Mac. Merge the release-prep or receipt PR with applicable CI green. |
| `rat-e3gim-installer` · Promote the next signed Rat archive through the arm64 installer | `rat-e3gim-release` and access to a clean Apple silicon macOS 14 account | Advance the release URL, digest, fixture, and install instructions together. Pass installer tests on Linux and macOS and the Installer workflow on the PR head. Record fresh install, first launch, changed and identical upgrades, rollback, and uninstall. Merge with applicable CI green and verify the main installer path resolves the published asset. Keep the macOS 14 proof pending if a suitable host is unavailable. |

The receipts above record signing (`rat-t5zm`), bundled lifecycle (`rat-ohp5`), and deterministic UI (`rat-qw8y`) at their documented revisions. The v0.1.0 distribution evidence covers the archive checks, launch on the verification Mac, and clean-account CLI installation. A direct download and first launch from Finder with quarantine intact remains pending under the existing clean-Mac distribution gate `rat-b258`. The next release needs matching evidence for its own candidate and archive. [Clean-Mac archive verification](RELEASING.md#4-verify-the-final-archive-on-a-clean-mac)

This slice qualifies standalone OpenCode. Hosted inference and exact restore with a second real harness remain separate qualification work for broader support. The HTML, native panel, and legacy Codex presenters have separate release gates. [ACP harness matrix](ACP-HARNESS-MATRIX.md) · [Rex pane options](REX-PANES.md) · [Release gates](AGENT-ADAPTERS.md#release-gates) · [Legacy Codex](LEGACY-CODEX.md)

## Roadmap publication

GitHub showed zero open Rat issues, milestones, and pull requests at the December 15, 2026 review. The previous RexWeb and browser prototype PRs remain archived. [RexWeb #2](https://github.com/andrew-bierman/rat/pull/2) · [Pixel #3](https://github.com/andrew-bierman/rat/pull/3) · [Chromium #4](https://github.com/andrew-bierman/rat/pull/4)

The roadmap merge and queue handoff is pending. When the publisher records the canonical roadmap PR URL, the run operator confirms the Rat maintainer authorized to merge and the Rat queue owner, copies this run's candidate dispositions into the PR description, and routes the URL to both owners. The merge owner verifies approval and applicable CI on the current PR head, then records the merged PR URL, merge SHA, and a permalink to the release evidence lesson in the PR. After merge, the queue owner rechecks the candidates and records the new bead IDs and dispatch evidence or the remaining shortfall in the same PR. [Release evidence lessons](../AGENTS.md#rat-release-evidence)
