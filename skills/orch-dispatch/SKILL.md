---
name: orch-dispatch
description: Lead-only playbook (Claude or Codex). Dispatch the planned tasks of a work item (NNNN) to implementers in isolated T3 worktrees, have them open PRs, review, merge, and write back to GBrain. Also runs the quick lane for small fixes. Use on "/orch-dispatch NNNN", "$orch-dispatch NNNN", "dispatch 0007", "quick fix", "fix this small thing", "send the plan to codex/claude", "kick off implementation", "review 0007", "merge 0007".
---

# orch-dispatch

**Precondition**: you are the lead, in the main checkout on the main branch, and `AGENTS.md` has a `ph-orch:begin` block (if it doesn't, run the `orch-init` skill first). Read `AGENTS.md` (paths and naming in §1, routing in §2, PR rules in §4, GBrain in §8), `.ph-orch.json`, the ledger, and the spec and plan for NNNN.

**Hooks** (installed by the kit's `install.sh`) guard you in the main checkout: `lead-guard` denies edits outside docs and the ledger and pushes of code commits, `lead-post` flags code that a shell command changed or committed (with undo steps), `lead-stop` blocks ending the turn while any ledger row needs you or an open PR isn't in the ledger, and the SessionStart hook summarises both. A block means act on what it lists. Don't argue with it or work around it. If a row really is waiting on the human, set its Waiting on to `human: <why>` and commit.

**Waiting on**: every ledger update below also sets the row's `Waiting on` column (AGENTS.md §5). Use `child <clientRequestId>` while an implementer works, `review <clientRequestId>` while a reviewer works, `ci` while you watch checks, `human: <why>` when you've asked the human, and `lead: <next action>` when the next move is yours.

**T3 tools** (`delegate_task`, `task_status`, `t3_thread_launch`, `t3_worktree_list`, `link_pull_request`, `watch_pull_request`, `unwatch_pull_request`) come from the `t3-code` MCP server. They might carry a prefix depending on the client (see AGENTS.md §2).

Naming used throughout:
- **Task key** `K` = `NNNN` for a single-task item, or `NNNN-tN` when there are several tasks
- **Branch** `orch/K-<slug>`
- **PR title** `K: <title>`
- **Port** `PORT_BASE + NNNN*10 + N`

Load the shell variables once per session (commands below use them):
```bash
MAIN=$(jq -r .MAIN_BRANCH .ph-orch.json); REMOTE=$(jq -r .REMOTE .ph-orch.json); MERGE=$(jq -r '.MERGE // "squash"' .ph-orch.json)
```

## A. Pre-flight
1. The spec has status `approved` and no open questions. Each plan task declares **Owns**, **Acceptance**, **Verify**, and **Depends on**.
2. Parallel tasks' **Owns** globs don't overlap. If they do, run those tasks one after another or fix the plan first.
3. `git status` is clean except for the docs you're about to commit. Run `git pull --ff-only $REMOTE $MAIN`, then note `BASE=$(git rev-parse HEAD)`. That's the handoff's "Base commit".
4. **GBrain**: search it for the project and for related decisions and gotchas. Add anything relevant to the handoff's "Known gotchas" section.
5. If an unresolved assumption could invalidate the plan, test the smallest in-scope slice that could disprove it before dispatching dependent work. Record the result and adjust the plan if needed. If the check needs implementation, make it a scoped first task.
6. For an important boundary between tasks, name one owner for an integrated check, when it can run, and the failure or recovery it must cover. Prefer the task that already depends on the other side. For stateful behavior, name the relevant transitions, expected end state, and what must always hold.
7. If 6 or more tasks can run in parallel, suggest `/orch-swarm NNNN` in one line. Set Waiting on to `human: swarm choice` and wait. Use `orch-swarm` on yes and continue here if declined. Skip the suggestion if the human has already chosen.

### Plan review

Require plan review for swarms and for any plan touching schema or migrations, auth or secrets, payments, public APIs, concurrency, or data deletion. It is optional for other plans.

1. Commit the approved spec and plan. Record `git rev-parse HEAD` and the plan's blob SHA (`git rev-parse HEAD:<plan path>`). Start a fresh, read-only `delegate_task` with `role:"review"`, `isolation:"worktree"`, and `clientRequestId: "NNNN-planreview-rN"`. Use AGENTS.md §2 to choose a different vendor from the plan's author. If none is available, the gate is blocked.
2. Give the reviewer the spec and plan paths at that commit and the expected plan blob SHA. Have it verify the blob at that commit and review it without editing files. Ask it to check scope, dependencies, acceptance, and verification against the spec. Have it challenge scope too: what existing code already solves part of each task, the minimum set of changes that meets the acceptance criteria, work that could be deferred, and whether a plan touching more than 8 files or adding more than 2 new services or modules can reach the goal with fewer moving parts. For swarms, check disjoint Owns, hot-file ownership, shard size, dependency order, and the final integration task. Ask for `Verdict: APPROVED | REVISE | BLOCKED`, the reviewed blob SHA, findings with severity, evidence and a fix, and **Coverage** and **Limitations** as in `orch-review` §5.
3. Set Waiting on to `review <clientRequestId>`. Log the full `taskId` and `childThreadId`, the verdict, plan commit and blob SHA, author and reviewer vendors, and the lead's disposition for each finding (see E). Revise and send a fresh review round as needed. Take unresolved findings to the human after at most 3 rounds without approval. `BLOCKED` and failed runs never count as approval.
4. For a gated plan, check before B that the ledger has `APPROVED` from a successful review for the current blob (`git rev-parse HEAD:<plan path>`). Check that `git diff HEAD -- <plan path>` is empty. Compare the spec with the version at the reviewed commit. Any plan edit or spec edit that changes acceptance criteria, scope, or a contract invalidates approval. Get a fresh plan review before dispatching. Log spec clarifications that leave those three intact and keep the approval.

## B. Write dispatch handoffs, commit, and push
For every ready task you're launching (all its dependencies merged), write a handoff from the template with type `dispatch`, plus its branch, port, and base commit. Under **Verify with**, map checks to the acceptance criteria. For a bug fix, put the regression test path in **Files you own**, or name the existing check that already fails. For a changed user journey, name the entry point, role or fixture, and expected end state. Set the ledger row(s) to `dispatched`, Waiting on `lead: delegate`. **Commit and push** to `$MAIN`. Worktrees are created from the local commit, and uncommitted edits are not copied.

Copy each integrated check into its owner's **Verify with**. Include when it is due and whether it is required before that task merges.

For a consequential fix or risky behavior change, name one must-not-break claim and the focused check that could disprove it. Use the same check on the broken base or a deliberately broken local fixture and on the candidate. List the broken-case setup separately from candidate commands. Name the expected failure and whether both results are required before merge. A setup failure or unrelated assertion does not count.

## C. Delegate (T3 orchestration v2)
Choose each task's route from its `Kind` or explicit `Route` (AGENTS.md §2). Resolve each selected row once per round and pass its model id to every task using it. If a model or option doesn't resolve, stop that task and tell the human. Make one `delegate_task` per task:
```json
{
  "title": "K <short>",
  "role": "implementation",
  "isolation": "worktree",
  "mode": "async",
  "clientRequestId": "K-impl-r1",
  "target": { "providerInstanceId": "<route>", "model": "<route>", "options": { } },
  "task": "<brief below>"
}
```
Brief (keep it short, because the handoff doc is the source of truth):
```
You are an implementer. Read AGENTS.md, then <handoff path>, and follow it exactly.
Branch: if `git branch --show-current` is not orch/K-<slug>, run `git switch -c orch/K-<slug>`.
Fill in "Receiver ack" first, then implement only within "Files you own".
For a bug fix, find the root cause and start from a failing test (`orch-fix` skill, "Debugging") before changing code.
Once the candidate Verify with checks pass, run the `orch-deslop` skill (`~/.claude/skills/orch-deslop/SKILL.md`, or the same path under `~/.codex/skills`). Apply its prose rules to the return handoff and PR body.
In the return handoff …--<you>-to-lead.md, record proof for each criterion: tested SHA, environment, check, result (pass, fail, or not run), and evidence or reason it was not run. For a named must-not-break check, record the expected failure on the broken base or fixture and the passing result on the candidate, or explain the gap. For a changed user journey, include the preview click-through actions and observed end state. Report partial if required pre-merge proof remains missing, or blocked if you cannot proceed. Commit the handoff, then
  git push -u <REMOTE> orch/K-<slug>
  gh pr create --draft --base <MAIN> --head orch/K-<slug> --title "K: <title>" --body "<links to spec, plan, both handoffs; proof summary and outstanding checks>"
Leave the PR in draft. The lead handles readiness and CI labels. Don't watch or poll the PR.
Final message: outcome, PR URL, branch, worktree path (`git rev-parse --show-toplevel`), head SHA, return-handoff path.
```
If the call fails or its response is lost, check `task_status` or `t3_thread_list` before retrying, and retry with the **same** `clientRequestId`.

Use `t3_thread_launch` (a top-level conversation) **only when the human explicitly asks** for a separate thread for a task. Then pass `workspaceStrategy: {type:"worktree", baseRef:"$MAIN", branch:"orch/K-<slug>", startFromOrigin:false}` and put the brief in `message`. The branch already exists there, which is why the brief's branch step is conditional.

**Launch every ready task in this one turn**: one `delegate_task` call each, back to back, before you wait for anything. For a swarm, launch only up to `SWARM_MAX` running children and replace the brief's final-message line as directed by `orch-swarm`. Use `clientRequestId` in ledger cells. Log it with the full `taskId` and `childThreadId` (fix rounds need the thread id), resolved model id, and vendor. Set Waiting on to `child <clientRequestId>`, then commit and push. Run the end-of-turn audit (H), then **end the turn.** Don't poll, because the completion notification wakes you.

## D. On completion
1. Read the final message, then read the return handoff or acknowledgement **at the head SHA it reports** (`git show <head sha>:<path>`). Worktrees share local refs. Don't read by branch name, because a replacement child may have worked on a different local branch. Record the worktree path, the branch it actually used, and the head SHA in the ledger. For a swarm, look up the branch and worktree in the ledger and `t3_worktree_list`.
2. **Check the outcome first.**
   - **Blocked** (there may be no PR yet): set the ledger to `blocked`, Waiting on `human: <question>` if you take it to the human. Answer the questions yourself, or take them to the human. Write the answers in a handoff on `$MAIN`, then commit and push it. **Resume the same implementer** (see "Resuming an implementer" below) with: "Answers are in `git show <sha>:<path>`. Continue the original handoff." Don't assume a PR exists.
   - **Done or partial with a PR**: call **`link_pull_request`** with the PR URL, record the URL in the ledger, set the ledger to `in-review` with Waiting on `lead: review`, then commit and push. Go straight to E in the same turn.

### Resuming an implementer (blocked answers and fix rounds)
Send the follow-up to the implementer's own child thread: `t3_thread_send` to the `childThreadId` in the log. The implementer keeps its worktree, its branch, and its context. Log any new run or task ID it returns. This applies to **implementation** children only. Reviews always use a fresh `delegate_task` (see E).

If the child thread is gone, make a fresh `delegate_task` with `isolation:"worktree"` (replacement round `rN`). Work out its start point first:
- If the branch was pushed (`git ls-remote $REMOTE orch/K-<slug>` is non-empty), start from `$REMOTE/orch/K-<slug>`.
- Otherwise start from the last head SHA recorded in the ledger, which is the local `orch/K-<slug>`.

Its brief says: `git fetch $REMOTE; git switch -c orch/K-<slug>-rN <start point>`. It then reads the answers or review with `git show <sha>:<path>` (include that SHA and path in the brief), works, and runs `git push $REMOTE HEAD:orch/K-<slug>` (which creates the remote branch and opens the draft PR if neither exists yet). Its final message reports its head SHA. You can't check out the original branch name, because the old worktree still has it. Record `orch/K-<slug>-rN` as the local branch in the ledger. The remote and PR branch stays `orch/K-<slug>`.

## E. Review rounds (on the PR)
Each review round is a **new** `delegate_task`:
- `role:"review"`
- the review route selected by AGENTS.md §2. For a high-risk task, including T0 and later interfaces tasks, use a different-vendor `arch` reviewer. Use `arch (alt)` if the implementer used `arch` or shares its vendor. If neither is eligible, the review is blocked. Resolve the route as in C and record the vendor and model id with the reviewed head SHA
- `isolation:"worktree"`
- `clientRequestId: "K-review-rN"`

Brief:
```
You are a reviewer. Do not edit files. In this worktree: `git fetch <REMOTE> orch/K-<slug> && git switch --detach <sha>`, then check `git rev-parse HEAD` is <sha>.
Read the `orch-review` skill (`~/.claude/skills/orch-review/SKILL.md`, or the same path under `~/.codex/skills`) and follow it.
Review PR <url> at head <sha> against <spec>, <plan task>, <dispatch handoff>, <return handoff>.
Prior rounds: <earlier findings, lead dispositions, implementer responses, and unresolved points>. Don't raise again anything already resolved.
Review routing: <implementer and reviewer vendors, and any limitation to record>.
Final message: the verdict, the review URL, and the head SHA you reviewed.
```
Set Waiting on to `review <clientRequestId>` and log it with the full `taskId` and `childThreadId`. When it returns, record the reviewed head SHA in the ledger, because the merge is gated on it.
Don't use `t3_thread_send` on a childThreadId to continue a review. Each round is a fresh `delegate_task` with its full history included.

- **Approve**: set the ledger to `ready`, Waiting on `lead: merge`, commit, and go to F in the same turn. If AGENTS.md §5a doesn't allow merging without asking, set Waiting on to `human: approve merge` and ask.
- **Changes requested**: decide on each finding before resuming the implementer. Write `accept` or `reject` with the reason in the ledger log and the resume message. Taking every finding defeats the check as surely as ignoring them all. Set the ledger to `changes-requested`. If another round remains, resume the implementer as in D with the PR URL and the dispositions. Ask it to address the accepted findings with the `orch-fix` skill ("Review findings"), which lets it push back with evidence, update the return handoff, run `orch-deslop`, push to the same branch, and reply on the PR. Set Waiting on to `child <clientRequestId>` and review again in a fresh round.
- **After 3 rounds**: bring unresolved findings to the human. For a technical deadlock, first ask for one read-only opinion from a vendor not yet involved, if available. Present the two positions as A and B with evidence. Omit model names and any hint about which position is yours. Give the human both positions and the opinion. The human decides.

## F. Merge
Merge in the plan's merge order:
1. Fetch the current main branch and PR head. Read the PR state with `gh pr view <n> --json mergeable,mergeStateStatus,headRefOid,isDraft,labels`. If the head differs from the reviewed SHA, return to E.
   - If the PR conflicts, set the ledger to `changes-requested`, resume the implementer (D) with "PR <url> conflicts with $MAIN. Use the `orch-fix` skill.", set Waiting on to `child <clientRequestId>`, commit, and end the turn.
   - For a mergeable PR, run `gh pr update-branch <n>` only if a change merged since the PR's base touches a file the PR imports or tests against. Send every new head through E before returning to F.
2. **Start CI once per reviewed revision.** Only the lead changes readiness or CI labels. Follow the repo's CI policy and inspect workflow triggers. Before any action, check this SHA for runs covering the required candidate, including runs from a push (`synchronize`). Reuse passes, watch pending runs and take failures to step 3.
   - **Draft without a CI label.** After review and merge permission, mark ready first (`gh pr ready <n>`). When both `ready_for_review` and `labeled` can start the same jobs, adding `run-ci` first pays for both. Confirm readiness and an unchanged head before the separate label step.
   - **Ready PR.** If the repo uses opt-in CI and hosted verification is needed, add `run-ci` once only when the label and qualifying run are both absent. Never toggle the label to retry. Keep automatic, manual and local-only workflows on their own triggers.
   - **Draft already labelled.** If readiness would repeat a passing run, record its SHA and link. Remove the lead's opt-in label before marking ready only when removal is safe and the repo accepts that evidence. Otherwise respect required checks. If CI has yet to run, let readiness trigger it with the existing label.
   - **Pending checks.** Set Waiting on to `ci`, commit, call `watch_pull_request` unless already watching, and end the turn. On wake, recheck the head and results without repeating the trigger.
3. **Gate on checks for the current head.** Inspect job conclusions and run links. Skipped or missing jobs cannot prove required work ran. Require passing evidence for every applicable gate and confirm the reviewed SHA still matches. If anything failed, set the ledger to `changes-requested` and resume the implementer with the failing check output and "Use the `orch-fix` skill." Don't merge. If the head changed after review, run another review round.
4. **Check the candidate against current main.** Fetch main and compare `git merge-base "$REMOTE/$MAIN" <reviewed sha>` with `git rev-parse "$REMOTE/$MAIN"`. If they differ, including when GitHub reports `CLEAN`, run `git merge --no-ff --no-commit <reviewed sha>` in a detached scratch worktree at `$REMOTE/$MAIN`. If the merge succeeds, run the task's Verify and the item's verify there. Discard the scratch worktree with `git worktree remove --force <scratch path>`.
   - If the merge or verification fails, set the ledger to `changes-requested` and Waiting on to `child <clientRequestId>`. Resume the implementer (D) with the failing output and "Use the `orch-fix` skill." Keep the fix in the implementer's worktree. Commit the ledger and end the turn. Send the new head through E.
   - Fetch main again before merging. If the tip moved since you checked it, recheck step 1 and repeat this step against the new tip.
5. `gh pr merge <n> --$MERGE --match-head-commit <reviewed sha>` (don't use `--delete-branch`, because the branch is still checked out in a worktree).
6. `git pull --ff-only $REMOTE $MAIN`, then run the item's verify on `$MAIN`. If it fails, open a fix item right away. Don't push follow-up fixes to `$MAIN` directly.
7. Move the ledger row to Done (with the PR URL), add a log line, and set the handoffs to `closed`. Record what was verified on `$MAIN` and identify any separately tracked rollout checks still pending. Commit and push. Until this is done the row is `merged` with Waiting on `lead: close`, and the Stop hook will hold you to it.
8. After closing, clean up the item's worktrees and branches. Use the logged end-to-end authorisation in AGENTS.md §5a or ask the human first. Use `t3_worktree_list`, then `git worktree remove <path>`, `git branch -d orch/K-<slug>`, and `git push $REMOTE --delete orch/K-<slug>`. Call `unwatch_pull_request` if you watched it.
9. Dispatch every task that's now unblocked, in this turn (back to B). For a swarm, stay within `SWARM_MAX`.

## G. GBrain write-back (lead only)
After the item is merged, or when an ADR is accepted, write to GBrain:
- an outcome summary (what shipped, with links to the PR, spec, and ADRs)
- new decision pages
- gotchas promoted from the return handoffs

One page per idea. Link back to repo paths. Never include secrets. If GBrain isn't available, add `GBrain: pending write-back` to the ledger log so the next session does it.

## Q. Quick lane (small fixes)

Use it for one small concern that needs no spec: a bug fix, a typo, a failing test, a lint error, a small follow-up from a return handoff or an issue. Use the normal lane (a `proposed` row for the human) for schema or migrations, changes to existing public APIs that have consumers, dependencies, CI or infra, auth, a design choice, or more than one concern.

1. Add a ledger row: next `NNNN`, title `[quick] <title>`, status `dispatched`, Waiting on `lead: delegate`.
2. Write a short handoff from the template with type `quick`. Fill in only Goal, Files you own, Acceptance criteria, and Verify with (plus the branch `orch/NNNN-<slug>`, base commit, and port if needed). Use the same **Verify with** guidance as in B. Commit and push.
3. Delegate it exactly as in C (`clientRequestId: "NNNN-impl-r1"`). Batch it with any other ready work in the same turn.
4. From there it's the normal path: D (draft PR) → E (review) → F (merge, per AGENTS.md §5a) → G only if there's something worth remembering.

Never do a quick fix yourself in the main checkout, however small. That's what the lane is for.

## H. Before ending your turn or reporting

1. Reread the human's latest request and the ledger.
2. Every Active row must have a Waiting on that isn't `lead…`. If one is yours, do it now (dispatch, review, merge, close) instead of ending the turn.
3. Everything the human asked for is either done, in a ledger row, or answered.
4. Report with counts you just re-measured from the ledger and `gh pr list`: done this turn, in flight (and who it's waiting on), blocked or waiting on the human. Never say "done" while any row is waiting on you.
5. Harvest suggestions: copy anything worth keeping from reviewers' `Suggestions (non-blocking)` sections and return handoffs' Follow-ups into the ledger's Suggestions table, deduplicating against existing and declined rows. Close the report with up to 3 next steps (AGENTS.md §5a).

## Ledger discipline
You are the only writer. Every status change gets a row update (Status and Waiting on) plus a log line, committed and pushed on `$MAIN`.
