---
name: orch-dispatch
description: Lead-only playbook (Claude or Codex). Dispatch the planned tasks of a work item (NNNN) to implementers in isolated T3 worktrees, have them open PRs, run cross-model PR reviews, merge, and write back to GBrain. Use on "/orch-dispatch NNNN", "$orch-dispatch NNNN", "dispatch 0007", "send the plan to codex/claude", "kick off implementation", "review 0007", "merge 0007".
---

# orch-dispatch

**Precondition**: you are the lead, in the main checkout on the main branch, and `AGENTS.md` has a `ph-orch:begin` block (if it doesn't, run the `orch-init` skill first). Read `AGENTS.md` (paths and naming in §1, routing in §2, PR rules in §4, GBrain in §8), `.ph-orch.json`, the ledger, and the spec and plan for NNNN.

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

## B. Write dispatch handoffs, commit, and push
For each task that's ready (all its dependencies merged), write a handoff from the template with type `dispatch`, plus its branch, port, and base commit. Set the ledger row(s) to `dispatched`. **Commit and push** to `$MAIN`. Worktrees are created from the local commit, and uncommitted edits are not copied.

## C. Delegate (T3 orchestration v2)
Choose the implementer route from AGENTS.md §2. Make one `delegate_task` per task:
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
When done: commit a return handoff …--<you>-to-lead.md, then
  git push -u <REMOTE> orch/K-<slug>
  gh pr create --draft --base <MAIN> --head orch/K-<slug> --title "K: <title>" --body "<links to spec, plan, both handoffs; verification output>"
Don't watch or poll the PR.
Final message: outcome, PR URL, branch, worktree path (`git rev-parse --show-toplevel`), head SHA, return-handoff path.
```
If the call fails or its response is lost, check `task_status` or `t3_thread_list` before retrying, and retry with the **same** `clientRequestId`.

Use `t3_thread_launch` (a top-level conversation) **only when the human explicitly asks** for a separate thread for a task. Then pass `workspaceStrategy: {type:"worktree", baseRef:"$MAIN", branch:"orch/K-<slug>", startFromOrigin:false}` and put the brief in `message`. The branch already exists there, which is why the brief's branch step is conditional.

Record the taskId **and childThreadId** in the ledger (fix rounds need it), then commit and push. **End the turn.** Don't poll, because the completion notification wakes you.

## D. On completion
1. Read the final message, then read the return handoff or acknowledgement **at the head SHA it reports** (`git show <head sha>:<path>`). Worktrees share local refs. Don't read it by branch name, because a replacement child may have worked on a different local branch. Record the worktree path, the branch it actually used, and the head SHA in the ledger.
2. **Check the outcome first.**
   - **Blocked** (there may be no PR yet): set the ledger to `blocked`. Answer the questions yourself, or take them to the human. Write the answers in a handoff on `$MAIN`, then commit and push it. **Resume the same implementer** (see "Resuming an implementer" below) with: "Answers are in `git show <sha>:<path>`. Continue the original handoff." Don't assume a PR exists.
   - **Done or partial with a PR**: call **`link_pull_request`** with the PR URL, record the URL in the ledger, set the ledger to `in-review`, then commit and push.

### Resuming an implementer (blocked answers and fix rounds)
Send the follow-up to the implementer's own child thread: `t3_thread_send` to the `childThreadId` you recorded. The implementer keeps its worktree, its branch, and its context. Record any new run or task ID it returns. This applies to **implementation** children only. Reviews always use a fresh `delegate_task` (see E).

If the child thread is gone, make a fresh `delegate_task` with `isolation:"worktree"` (replacement round `rN`). Work out its start point first:
- If the branch was pushed (`git ls-remote $REMOTE orch/K-<slug>` is non-empty), start from `$REMOTE/orch/K-<slug>`.
- Otherwise start from the last head SHA recorded in the ledger, which is the local `orch/K-<slug>`.

Its brief says: `git fetch $REMOTE; git switch -c orch/K-<slug>-rN <start point>`. It then reads the answers or review with `git show <sha>:<path>` (include that SHA and path in the brief), works, and runs `git push $REMOTE HEAD:orch/K-<slug>` (which creates the remote branch and opens the draft PR if neither exists yet). Its final message reports its head SHA. You can't check out the original branch name, because the old worktree still has it. Record `orch/K-<slug>-rN` as the local branch in the ledger. The remote and PR branch stays `orch/K-<slug>`.

## E. Review rounds (cross-model, on the PR)
Each review round is a **new** `delegate_task`:
- `role:"review"`
- the review route for the *other* family from the implementer
- `isolation:"worktree"`
- `clientRequestId: "K-review-rN"`

Brief:
```
You are a reviewer. Do not edit files. In this worktree: `git fetch <REMOTE> && git switch --detach <REMOTE>/orch/K-<slug>`.
Review PR <url> against <spec>, <plan task>, <dispatch handoff>, <return handoff>. Run the verify commands.
Post one review: `gh pr review <n> --comment --body-file <tmpfile>`. The body's first line is `Verdict: approve` or `Verdict: changes-requested`, followed by findings ranked by severity with file:line, the problem, and the fix.
(The shared GitHub account can't approve or request changes on its own PRs, so always use --comment.)
Prior rounds: <all earlier findings, the implementer's responses, and anything unresolved>. Don't raise again anything already resolved.
Final message: the verdict, the review URL, and the head SHA you reviewed.
```
Record the reviewed head SHA in the ledger, because the merge is gated on it.
Don't use `t3_thread_send` on a childThreadId to continue a review. Each round is a fresh `delegate_task` with its full history included.

- **Approve**: set the ledger to `ready`, commit, and go to F.
- **Changes requested**: set the ledger to `changes-requested`. **Resume the implementer** (see D, "Resuming an implementer") with: "Address the review on PR <url> (`gh pr view <n> --comments`). Push to the same branch, update your return handoff, and reply on the PR with what changed."  Then review again in a new round. After 3 rounds, escalate to the human.

## F. Merge
Merge in the plan's merge order:
1. `gh pr view <n> --json mergeable,mergeStateStatus`. If the PR is behind `$MAIN`, run `gh pr update-branch <n>` and have the reviewer re-run verify if there was any overlap.
2. `gh pr ready <n>`. If the repo has CI, call `watch_pull_request` and end the turn. T3 wakes you when checks finish, **whether they pass or fail**.
3. **Gate on checks for the current head**: `gh pr checks <n>`. Every check must pass, and the head SHA (`gh pr view <n> --json headRefOid`) must be the one that was reviewed. If anything failed, set the ledger to `changes-requested` and resume the implementer with the failing check output. Don't merge. If the head changed after review, run another review round.
4. `gh pr merge <n> --$MERGE --match-head-commit <reviewed sha>` (don't use `--delete-branch`, because the branch is still checked out in a worktree).
5. `git pull --ff-only $REMOTE $MAIN`, then run the item's verify on `$MAIN`. If it fails, open a fix item right away. Don't push follow-up fixes to `$MAIN` directly.
6. Move the ledger row to Done (with the PR URL), add a log line, and set the handoffs to `closed`. Commit and push.
7. Once the human agrees: `t3_worktree_list`, then `git worktree remove <path>`, `git branch -d orch/K-<slug>`, `git push $REMOTE --delete orch/K-<slug>`. Call `unwatch_pull_request` if you watched it.
8. Dispatch any tasks that are now unblocked (back to B).

## G. GBrain write-back (lead only)
After the item is merged, or when an ADR is accepted, write to GBrain:
- an outcome summary (what shipped, with links to the PR, spec, and ADRs)
- new decision pages
- gotchas promoted from the return handoffs

One page per idea. Link back to repo paths. Never include secrets. If GBrain isn't available, add `GBrain: pending write-back` to the ledger log so the next session does it.

## Ledger discipline
You are the only writer. Every status change gets a row update plus a log line, committed and pushed on `$MAIN`.
