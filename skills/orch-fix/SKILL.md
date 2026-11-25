---
name: orch-fix
description: Implementer fix-round playbook (Claude or Codex) for failing PR checks and merge conflicts on an orch/ branch. Use when the lead resumes you with failing check output, when `gh pr checks` is red, when the PR conflicts with main, or on "fix CI" / "fix merge conflicts".
---

# orch-fix

You're in your own worktree on your `orch/K-<slug>` branch (or its `-rN` replacement). Touch only files you own. Never push to main, never force-push someone else's branch.

## Failing checks
1. `gh pr checks <n> --json name,bucket,state,workflow,link`. That's the source of truth for CI state.
2. For each failed job, find the **first** actionable error: `gh run view <run-id> --log-failed`, or the check's link for external checks.
3. Reproduce it locally if you can, then make the smallest safe fix. One failure at a time.
4. Run **Verify with**, commit, push, and re-check. Repeat until green or until the fix needs something outside your scope. In that case stop and write `Blocked: …` in the return handoff.

## Merge conflicts
1. `git fetch <REMOTE> && git merge <REMOTE>/<MAIN>` (merge, don't rebase a pushed branch).
2. List conflicts with `git diff --name-only --diff-filter=U`. Resolve each with minimal edits. Keep both sides when that's safe. Otherwise keep the variant that compiles and preserves public behavior.
3. Regenerate lockfiles with the package manager. Never hand-edit them.
4. Check no conflict markers remain: `git grep -nE '^(<<<<<<<|>>>>>>>)'` (and `=======` at line start).
5. Run **Verify with**, commit the merge, push.

## Report
Update the return handoff and reply on the PR with: the root error or the conflicted files, the fixes in order, key resolution choices, and the verify result. Final message: outcome, head SHA, check status.

---
Adapted from `fix-ci` and `fix-merge-conflicts` (c) 2026 Cursor, MIT, via [pstack-claude](https://github.com/michael-denyer/pstack-claude). See `licenses/` in the kit.
