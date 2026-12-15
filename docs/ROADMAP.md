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
| `rat-e3gim-release` · Publish the next qualified standalone arm64 Rat release | `rat-e3gim-opencode` and matching bundled owner and signed archive proof | Record the approved version, release notes, peeled tag SHA, exact release workflow run, and verified archive digest. Record clean-Mac signature, staple, Gatekeeper, launch, and a passing extracted owner lifecycle test. Merge the release-prep or receipt PR with applicable CI green. The authorized release owner publishes and verifies the private GitHub asset pair. |
| `rat-e3gim-installer` · Promote the next signed Rat archive through the arm64 installer | `rat-e3gim-release` and access to a clean Apple silicon macOS 14 account | Advance the release URL, digest, fixture, and install instructions together. Pass installer tests on Linux and macOS and the Installer workflow on the PR head. Record fresh install, first launch, changed and identical upgrades, rollback, and uninstall. Merge with applicable CI green and verify the main installer path resolves the published asset. Keep the macOS 14 proof pending if a suitable host is unavailable. |

The v0.1.0 receipts cover the earlier signing (`rat-t5zm`), bundled lifecycle (`rat-ohp5`), deterministic UI (`rat-qw8y`), and distribution (`rat-b258`) scopes at the revisions documented above. The next release needs matching evidence for its own candidate and archive.

Hosted inference and additional harnesses have their own qualification requirements. The HTML, native panel, and legacy Codex presenters have separate release gates. [ACP harness matrix](ACP-HARNESS-MATRIX.md) · [Rex pane options](REX-PANES.md) · [Release gates](AGENT-ADAPTERS.md#release-gates) · [Legacy Codex](LEGACY-CODEX.md)

## Roadmap publication

GitHub showed zero open Rat issues, milestones, and pull requests at the December 15, 2026 review. The previous RexWeb and browser prototype PRs remain archived. [RexWeb #2](https://github.com/andrew-bierman/rat/pull/2) · [Pixel #3](https://github.com/andrew-bierman/rat/pull/3) · [Chromium #4](https://github.com/andrew-bierman/rat/pull/4)

The configured publisher opens the roadmap PR. The authorized merge owner verifies review and applicable checks for its current head and records the merged PR. [Release evidence lessons](../AGENTS.md#rat-release-evidence)
