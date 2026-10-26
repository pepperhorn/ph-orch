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

`$MAIN`, `$REMOTE`, and `$MERGE` come from `.ph-orch.json`.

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

If a task is long-lived or needs the human in the loop, use `t3_thread_launch` with `workspaceStrategy: {type:"worktree", baseRef:"$MAIN", branch:"orch/K-<slug>", startFromOrigin:false}` and put the brief in `message`. The branch already exists there, which is why the brief's branch step is conditional.

Record the taskId or threadId in the ledger, then commit and push. **End the turn.** Don't poll, because the completion notification wakes you.

## D. On completion
1. Read the final message and the return handoff (`git show orch/K-<slug>:<path>`). Worktrees share refs.
2. Call **`link_pull_request`** with the PR URL. Record the PR URL and worktree path in the ledger.
3. If the outcome is `blocked`: answer the questions in a handoff on `$MAIN`, then run a fix round (see E). Or take the questions to the human.
4. Otherwise, set the ledger to `in-review`, then commit and push.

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
Final message: the verdict plus the review URL.
```
Don't use `t3_thread_send` on a childThreadId to continue a review. Each round is a fresh `delegate_task` with its full history included.

- **Approve**: set the ledger to `ready`, commit, and go to F.
- **Changes requested**: set the ledger to `changes-requested`. Run a **fix round** in the *existing* worktree: `t3_thread_launch` with `workspaceStrategy: {type:"existing_worktree", worktreePath:"<from ledger>", branch:"orch/K-<slug>"}` and the message "Read AGENTS.md. Address the review on PR <url> (`gh pr view <n> --comments`), push to the same branch, update your return handoff, and reply on the PR with what changed." Don't start a new worktree on that branch, because git refuses to check out a branch that another worktree already has. Then review again in a new round. After 3 rounds, escalate to the human.

## F. Merge
Merge in the plan's merge order:
1. `gh pr view <n> --json mergeable,mergeStateStatus`. If the PR is behind `$MAIN`, run `gh pr update-branch <n>` and have the reviewer re-run verify if there was any overlap.
2. `gh pr ready <n>`. If the repo has CI, call `watch_pull_request` and end the turn. T3 wakes you when checks finish.
3. `gh pr merge <n> --$MERGE` (don't use `--delete-branch`, because the branch is still checked out in a worktree).
4. `git pull --ff-only $REMOTE $MAIN`, then run the item's verify on `$MAIN`. If it fails, open a fix item right away. Don't push follow-up fixes to `$MAIN` directly.
5. Move the ledger row to Done (with the PR URL), add a log line, and set the handoffs to `closed`. Commit and push.
6. Once the human agrees: `t3_worktree_list`, then `git worktree remove <path>`, `git branch -d orch/K-<slug>`, `git push $REMOTE --delete orch/K-<slug>`. Call `unwatch_pull_request` if you watched it.
7. Dispatch any tasks that are now unblocked (back to B).

## G. GBrain write-back (lead only)
After the item is merged, or when an ADR is accepted, write to GBrain:
- an outcome summary (what shipped, with links to the PR, spec, and ADRs)
- new decision pages
- gotchas promoted from the return handoffs

One page per idea. Link back to repo paths. Never include secrets. If GBrain isn't available, add `GBrain: pending write-back` to the ledger log so the next session does it.

## Ledger discipline
You are the only writer. Every status change gets a row update plus a log line, committed and pushed on `$MAIN`.
