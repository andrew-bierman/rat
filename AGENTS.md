# Rat agent instructions

## Rat release evidence

- Fetch with `git fetch --prune origin main` and verify `git rev-parse HEAD origin/main` in the assigned worktree before editing release docs. Preserve launcher checkout work. Capture the complete candidate SHA in any build receipt.
- Use `gh pr view --json baseRefOid,headRefOid,reviewDecision,statusCheckRollup` and `gh run view <run-id> --json headSha,conclusion,jobs` before acting on CI. An old feature-branch PR and a green `main` run can refer to different revisions. When `gh run view <run-id> --log-failed` reports a missing log, record the failed exact-head job link and the evidence gap. The jobs API can return an empty step list.
- The Linux-safe `scripts/test-setup.sh` exercises setup behavior with stub tools. Run the Mac sequence in [the release runbook](docs/RELEASING.md) for candidate evidence. The packaged hook smoke rebuilds Swift-only Rat, so run it before ACP packaging. Require the named `OwnerTests.testNativeOwnerLifecycle` actual pass with the packaged owner before claiming lifecycle coverage.
- Reconcile launch beads in the Rat rig before creating more. Keep the roadmap publish receipt, candidate build and UI receipts, and final archive receipts tied to their own source revisions and artifact hashes.
