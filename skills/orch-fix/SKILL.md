---
name: orch-fix
description: Implementer fix-round playbook (Claude or Codex) for failing PR checks and merge conflicts on an orch/ branch. Use when the lead resumes you with failing check output, when `gh pr checks` is red, when the PR conflicts with main, or on "fix CI" / "fix merge conflicts".
---

# orch-fix

You're in your own worktree, on `orch/K-<slug>` or its `-rN` replacement. The PR branch on the remote is always `orch/K-<slug>`. Push with `git push <REMOTE> HEAD:orch/K-<slug>`. Touch only files you own. Never push to main, never force-push, and never watch or poll checks.

## Failing checks
1. `gh pr checks <n> --json name,bucket,state,workflow,link` for the current head. Sort the checks by `bucket`: `fail` (and `cancel`) are failures, `pending` are still running, `pass` and `skipping` are fine.
2. Work only on finished failures. For each one, find the **first** actionable error: `gh run view <run-id> --log-failed`, or the check's link for external checks.
3. Reproduce it locally if you can, then make the smallest safe fix. One failure at a time. Run the candidate **Verify with** checks and commit.
4. If a fix needs something outside your files or your scope, stop and write `Blocked: …` in the return handoff.

## Merge conflicts
1. `git fetch <REMOTE> && git merge --no-ff --no-commit <REMOTE>/<MAIN>`. Merge, don't rebase a pushed branch. "Already up to date" means there's nothing to merge, so say so and hand back. A clean merge leaves `MERGE_HEAD` with no conflicts, so skip to step 4. Any other error: stop and write `Blocked: …`.
2. List the conflicts: `git diff --name-only --diff-filter=U`. If any conflicted file is outside your files, run `git merge --abort` and write `Blocked: …`.
3. Resolve each file with minimal edits. Keep both sides when that's safe. Otherwise keep the variant that compiles and preserves public behavior.
4. **Lockfiles, for clean and conflicted merges alike.** Never hand-edit a lockfile. If the merge touched a lockfile or its manifest (package.json, Cargo.toml, pyproject.toml, go.mod, …) on either side, regenerate the lockfile with the package manager and check it with the frozen install (`npm ci`, `pnpm install --frozen-lockfile`, `cargo build --locked`, …). If that lockfile isn't yours, `git merge --abort` and write `Blocked: …`.
5. `git add` each file you resolved, reviewed, or regenerated. Then check that nothing is left: `git ls-files -u` prints nothing, and `git diff --cached --check` reports no conflict markers.
6. Run the candidate **Verify with** checks. Commit (`git commit --no-edit`) only once they pass.

## Hand back
1. Update the return handoff with the root error or conflicted files, the fixes in order, key resolution choices, and the verify output. Refresh the passing result for any named must-not-break check. If its claim, check, or broken-case setup changed, refresh the failing evidence too. Commit the handoff **before** the final push, so the SHA you report contains it.
2. `git push <REMOTE> HEAD:orch/K-<slug>`, then reply on the PR with the same summary.
3. Read `gh pr checks <n>` once for the pushed SHA and report what it shows. Don't wait for pending checks, and don't guess whether CI will run. The lead watches CI. If it prints "no checks reported", report exactly that.

Final message: outcome, the pushed head SHA (`git rev-parse HEAD`), and the check status at that SHA: passed, failed, pending, or "no checks reported".

---
Adapted from `fix-ci` and `fix-merge-conflicts` (c) 2026 Cursor, MIT, via [pstack-claude](https://github.com/michael-denyer/pstack-claude). See `licenses/` in the kit.
