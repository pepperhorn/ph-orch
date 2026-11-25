---
name: orch-fix
description: Implementer fix-round playbook (Claude or Codex) for failing PR checks and merge conflicts on an orch/ branch. Use when the lead resumes you with failing check output, when `gh pr checks` is red, when the PR conflicts with main, or on "fix CI" / "fix merge conflicts".
---

# orch-fix

You're in your own worktree, on `orch/K-<slug>` or its `-rN` replacement. The PR branch on the remote is always `orch/K-<slug>`. Push with `git push <REMOTE> HEAD:orch/K-<slug>`. Touch only files you own. Never push to main, never force-push, and never watch or poll checks.

## Failing checks
1. `gh pr checks <n> --json name,bucket,state,workflow,link` for the current head. Sort the checks by `bucket`: `fail` (and `cancel`) are failures, `pending` are still running, `pass` and `skipping` are fine.
2. Work only on finished failures. For each one, find the **first** actionable error: `gh run view <run-id> --log-failed`, or the check's link for external checks.
3. Reproduce it locally if you can, then make the smallest safe fix. One failure at a time. Run the whole **Verify with** block and commit.
4. If a fix needs something outside your files or your scope, stop and write `Blocked: …` in the return handoff.

## Merge conflicts
1. `git fetch <REMOTE> && git merge --no-ff --no-commit <REMOTE>/<MAIN>`. Merge, don't rebase a pushed branch. Then check the state: "Already up to date" means there's nothing to merge, so say so and hand back. A clean merge leaves `MERGE_HEAD` with no conflicts, so go straight to step 4. Any other error: stop and write `Blocked: …`.
2. List the conflicts: `git diff --name-only --diff-filter=U`. If any conflicted file is outside your files, run `git merge --abort` and write `Blocked: …`.
3. Resolve each file with minimal edits. Keep both sides when that's safe. Otherwise keep the variant that compiles and preserves public behavior. Never hand-edit a lockfile. If the merge touched a lockfile or its manifest (package.json, Cargo.toml, pyproject.toml, go.mod, …) on either side, conflicted or auto-merged, regenerate the lockfile with the package manager and check it with the frozen install (`npm ci`, `pnpm install --frozen-lockfile`, `cargo build --locked`, …). If that lockfile isn't yours, `git merge --abort` and write `Blocked: …`.
4. `git add` each file you resolved and reviewed. Then check that nothing is left: `git ls-files -u` prints nothing, and `git diff --cached --check` reports no conflict markers.
5. Run the whole **Verify with** block. Commit (`git commit --no-edit`) only once it passes.

## Hand back
1. Update the return handoff with the root error or conflicted files, the fixes in order, key resolution choices, and the verify output. Commit it **before** the final push, so the SHA you report contains it.
2. `git push <REMOTE> HEAD:orch/K-<slug>`, then reply on the PR with the same summary.
3. Read `gh pr checks <n>` once for the pushed SHA. Don't wait for pending checks. The lead watches CI. "no checks reported" means `pending` if a workflow or external check runs on pull requests against this base (for GitHub Actions, a `pull_request` or `pull_request_target` trigger whose branch and path filters match this PR), and `no CI` otherwise.

Final message: outcome, the pushed head SHA (`git rev-parse HEAD`), and the check status at that SHA: passed, failed, pending, or no CI.

---
Adapted from `fix-ci` and `fix-merge-conflicts` (c) 2026 Cursor, MIT, via [pstack-claude](https://github.com/michael-denyer/pstack-claude). See `licenses/` in the kit.
