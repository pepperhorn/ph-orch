---
name: orch-fix
description: Implementer fix-round playbook (Claude or Codex) for failing PR checks, bugs, review findings and merge conflicts on a PR branch. Use when the lead resumes you with failing check output or review findings, when `gh pr checks` is red, when the PR conflicts with its base, when a bug-fix task needs its root cause, or on "fix CI" / "fix merge conflicts" / "address review".
---

# orch-fix

You're in your own worktree. Before anything else, read the PR's base, head, and `isCrossRepository` with `gh pr view <n> --json baseRefName,headRefName,isCrossRepository`. Only proceed on a PR whose `isCrossRepository` is the boolean `false`. For an outside PR, follow `orch-sweep` §2. Before there is a PR, use the **PR base** and **Branch** in your handoff. Don't assume main or a branch name: a swarm shard's base is its integration branch, an adopted PR can have any head, and your local branch may be a `-rN` replacement. Run `git fetch <REMOTE> <base>`, and compare with `<REMOTE>/<base>`.

Push with `git push <REMOTE> HEAD:<head>`. Touch only files you own. Never push to main or to the PR's base, never force-push, and never watch or poll checks.

**Ambiguity: assume and flag.** When something is unclear but the choice is reversible and inside your scope, pick the reading that best fits the spec, record `Assumed: <choice> — <why>` under "Decisions made" in the return handoff, and continue. The reviewer checks each one, so a wrong guess costs less than a stopped run. Stop and write `Blocked: …` in the return handoff for scope growth, a file you don't own, a contract change, anything irreversible, or a reading that contradicts the spec, and wherever a step below says to.

## Failing checks
1. `gh pr checks <n> --json name,bucket,state,workflow,link` for the current head. Sort the checks by `bucket`. Investigate `fail` and `cancel`, leave `pending` to the lead, and report `skipping` separately from `pass`.
2. Work only on finished failures. For each one, find the **first** actionable error: `gh run view <run-id> --log-failed`, or the check's link for external checks.
3. Reproduce it locally if you can, then find its cause with **Debugging** below and make the smallest safe fix. One failure at a time. Run the candidate **Verify with** checks and commit.
4. If a fix needs something outside your files or your scope, stop and write `Blocked: …` in the return handoff.

## Debugging (failing checks and bug-fix tasks)
1. **Root cause before any fix.** Read the whole error and stack trace. Reproduce the failure reliably. Check what changed recently (`git log -p`, `git diff <REMOTE>/<base>...HEAD`). In a multi-step path, log what goes in and out at each boundary to find the step that breaks, then trace the bad value back to where it starts.
2. **Start from a failing test.** For a bug, write the smallest test that reproduces it and watch it fail for the expected reason before you change code. It becomes the must-not-break evidence in the return handoff.
3. **One hypothesis at a time.** Write it down ("X fails because Y"), make the smallest change that tests it, and check. If it's wrong, undo it and form a new one. Don't stack fixes.
4. **After 3 failed fixes, stop.** Three wrong fixes usually mean the design is wrong, not the last guess. Write `Blocked: …` with the hypotheses tried, what each showed, and the design question, so the lead can take it to an `arch` route or the human.
5. Never weaken or skip a test, or add a sleep or retry, to make a check pass. If you think a test is wrong, say why in the handoff.

## Review findings
The lead resumes you with the open findings. Each has an ID, such as `R1a-2`, and a class. Fix every `blocker`, except one whose class the lead disputes: the next reviewer settles that. Fix a `cleanup` finding only if the PR needs another round anyway and the edit adds no new branch or state. Leave notes alone.
1. **Verify before changing.** Read the code each finding points at and confirm the problem is real at your head. A reviewer can be wrong, or right about a different line.
2. **Push back with evidence.** If a finding is wrong for this code (it breaks something, misreads the contract, or conflicts with the spec), don't make the change. Reply on the PR with its ID and the evidence (`file:line`, a test, a command's output) and record it in the return handoff. The next reviewer decides. Neither you nor the lead can close a `blocker`.
3. **No agreement for its own sake.** Skip "good catch" and "you're right". State what you changed, or why you didn't.
4. **Fix the cause, not the example.** If a finding is an edge case of your last fix, look for a simpler design that removes the whole case. If that needs a scope or contract change, write `Blocked: …` with the design you suggest. When the lead sends a simpler design or a smaller scope, replace the earlier fix instead of patching it.
5. Fix one finding at a time, testing each. Re-run the candidate **Verify with** checks and `orch-deslop` before pushing.

Reply with `gh pr comment`, never `gh pr review`. The merge gate reads every review on the PR, and one of yours would stop the merge.

## Merge conflicts
1. `git fetch <REMOTE> <base>`, then `git merge --no-ff --no-commit <REMOTE>/<base>`. Merge, don't rebase a pushed branch. "Already up to date" means there's nothing to merge, so say so and hand back. A clean merge leaves `MERGE_HEAD` with no conflicts, so skip to step 4. Any other error: stop and write `Blocked: …`.
2. List the conflicts: `git diff --name-only --diff-filter=U`. If any conflicted file is outside your files, run `git merge --abort` and write `Blocked: …`.
3. Resolve each file with minimal edits. Keep both sides when that's safe. Otherwise keep the variant that compiles and preserves public behavior.
4. **Lockfiles, for clean and conflicted merges alike.** Never hand-edit a lockfile. If the merge touched a lockfile or its manifest (package.json, Cargo.toml, pyproject.toml, go.mod, …) on either side, regenerate the lockfile with the package manager and check it with the frozen install (`npm ci`, `pnpm install --frozen-lockfile`, `cargo build --locked`, …). If that lockfile isn't yours, `git merge --abort` and write `Blocked: …`.
5. `git add` each file you resolved, reviewed, or regenerated. Then check that nothing is left: `git ls-files -u` prints nothing, and `git diff --cached --check` reports no conflict markers.
6. Run the candidate **Verify with** checks. Commit (`git commit --no-edit`) only once they pass.

## Hand back
1. Update the return handoff with the root error or conflicted files, the root cause, the fixes in order, findings you pushed back on and why, key resolution choices, and the verify output. Add new `Assumed:` lines and correct any that a fix overturned. Refresh the passing result for any named must-not-break check. If its claim, check, or broken-case setup changed, refresh the failing evidence too. Commit the handoff **before** the final push, so the SHA you report contains it.
2. `git push <REMOTE> HEAD:<head>`, then post the same summary with `gh pr comment`, naming each finding by its ID.
3. Read `gh pr checks <n>` once for the pushed SHA and report what it shows, including skipped jobs. Don't wait or change readiness or CI labels. The push may already have triggered CI. The lead handles it under `orch-dispatch` §F2. If it prints "no checks reported", report exactly that.

Report the outcome, pushed head SHA (`git rev-parse HEAD`) and checks at that SHA, distinguishing passed, failed, pending, skipped and "no checks reported". The lead parses the last line, so end every hand back, blocked ones included, with exactly this and put nothing after it:

`RESULT <K> outcome=<done|partial|blocked> pr=<url|none> head=<sha> handoff=<path> assumptions=<n>`

`n` counts the `Assumed:` lines now in the return handoff, earlier rounds included.

---
Adapted from `fix-ci` and `fix-merge-conflicts` (c) 2026 Cursor, MIT, via [pstack-claude](https://github.com/michael-denyer/pstack-claude). Debugging and review findings draw on `systematic-debugging`, `test-driven-development` and `receiving-code-review` from [superpowers](https://github.com/obra/superpowers) (c) 2025 Jesse Vincent, MIT. See `licenses/` in the kit.
