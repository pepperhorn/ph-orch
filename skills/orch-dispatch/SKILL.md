---
name: orch-dispatch
description: Lead-only playbook (Claude or Codex). Dispatch the planned tasks of a work item (NNNN) to implementers in isolated T3 worktrees, have them open PRs, review, merge, and write back to GBrain. Also runs the quick lane for small fixes. Use on "/orch-dispatch NNNN", "$orch-dispatch NNNN", "dispatch 0007", "quick fix", "fix this small thing", "send the plan to codex/claude", "kick off implementation", "review 0007", "merge 0007".
---

# orch-dispatch

**Precondition**: you are the lead, in the main checkout on the main branch, and `AGENTS.md` has a `ph-orch:begin` block (if it doesn't, run the `orch-init` skill first). Read `AGENTS.md`, `<DOCS>/LEAD.md`, `.ph-orch.json`, the ledger, and the spec and plan for NNNN. `LEAD.md` holds the routes, review tiers, autonomy levels and tripwires this skill applies.

**Hooks** guard you in the main checkout (`LEAD.md` §Routing). A block means act on what it lists. Don't argue with it or work around it.

**Scripts**: `orch-ledger` and `orch-merge` print one JSON object. Act on its `outcome` and read its `error` and `warning`. If they aren't on PATH, run the kit's `install.sh`. How to change the ledger is under "Ledger discipline" at the end.

**T3 tools** (`delegate_task`, `task_status`, `t3_thread_send`, `t3_thread_read`, `t3_thread_launch`, `link_pull_request`, `watch_pull_request`, `unwatch_pull_request`) come from the `t3-code` MCP server, possibly with a client prefix.

Naming used throughout:
- **Task key** `K` = `NNNN` for a single-task item, or `NNNN-tN` when there are several tasks
- **Branch** `orch/K-<slug>`
- **PR title** `K: <title>`
- **PR base** `$MAIN`, or `orch/NNNN-int` for a swarm shard
- **Port** `PORT_BASE + NNNN*10 + N`
- **Bulletin** `<DOCS>/handoffs/NNNN-notes.md`

Load the shell variables once per session (commands below use them):
```bash
MAIN=$(jq -r .MAIN_BRANCH .ph-orch.json); REMOTE=$(jq -r .REMOTE .ph-orch.json)
```

## A. Pre-flight
1. The spec has status `approved` and no open questions. Each plan task declares **Owns**, **Acceptance**, **Verify**, and **Depends on**. Below autonomy `e2e`, the human has approved the plan.
2. **Autonomy**: the ledger column holds the level. If it is empty but the spec header names `item` or `e2e`, confirm that the human set it (`LEAD.md` §Autonomy). For a spec session, read its thread with `t3_thread_read`. Then run `orch-ledger set <K> --autonomy <level> --log "<level and where the human set it>"`. Unconfirmed means `gated`.
3. Parallel tasks' **Owns** globs don't overlap. If they do, run those tasks one after another or fix the plan first.
4. `git status` is clean except for the docs you're about to commit. Run `git pull --ff-only $REMOTE $MAIN`, then note `BASE=$(git rev-parse HEAD)`. That's the handoff's "Base commit".
5. **GBrain**: search it once for the project and for related decisions and gotchas. Children don't call it, so put what matters, with page names, under "Known gotchas" in each handoff.
6. If an unresolved assumption could invalidate the plan, test the smallest in-scope slice that could disprove it before dispatching dependent work. Record the result and adjust the plan if needed. If the check needs implementation, make it a scoped first task.
7. For an important boundary between tasks, name one owner for an integrated check, when it can run, and the failure or recovery it must cover. Prefer the task that already depends on the other side. For stateful behavior, name the relevant transitions, expected end state, and what must always hold.
8. If 6 or more tasks can run in parallel, check the criteria in `orch-swarm`. If they hold, start the swarm at `e2e`. At `gated` and `item`, suggest `/orch-swarm NNNN` in one line, set Waiting on to `human: swarm choice` and wait. Skip this if the human has already chosen.

### Plan review

Require plan review for swarms and for any plan touching schema or migrations, auth or secrets, payments, public APIs, concurrency, or data deletion, at every autonomy level. It is optional for other plans.

1. Commit and push the approved spec and plan. Record `git rev-parse HEAD` and the plan's blob SHA (`git rev-parse HEAD:<plan path>`).
2. **Seats.** Resolve reviewers from two vendors, neither of them the plan author's, using `LEAD.md` §Review routing and tiers. The extra review route is the second seat. If two resolve, start both in parallel in one turn. If only one resolves, one seat satisfies the gate and the log says `single-seat`. If none resolves, the gate is blocked: tell the human.
3. Each seat is a fresh `delegate_task` with `role:"review"`, `isolation:"worktree"`, and `clientRequestId: "NNNN-planreview-rN-a"` or `-b`. The seats don't see each other's findings in the same round. Brief:
   ```
   You are a reviewer. Do not edit files or call GBrain. Run `git switch --detach <commit>` and check that `git rev-parse HEAD:<plan path>` is <blob sha>.
   Review the plan at <plan path> against the spec at <spec path>: scope, dependencies, acceptance, and verification.
   Challenge scope too: what existing code already solves part of each task, the minimum set of changes that meets the acceptance criteria, work that could be deferred, and whether a plan touching more than 8 files or adding more than 2 new services or modules can reach the goal with fewer moving parts.
   <swarms only: check disjoint Owns, hot-file ownership, shard size, dependency order, and the final integration task.>
   Earlier rounds: <findings and dispositions, or none>. Don't raise again anything already resolved.
   Give each finding a severity, evidence and a fix. Add Coverage and Limitations as in the `orch-review` skill §5, and the blob SHA you reviewed.
   End your final message with exactly this line: REVIEW NNNN verdict=<APPROVED|REVISE|BLOCKED> sha=<commit> url=none
   ```
4. Set Waiting on to `review <clientRequestId>`, naming both seats, and log each `taskId` and `childThreadId`. As they return, log each verdict with the reviewer's vendor, the author's vendor, the plan commit and blob SHA, and your disposition for each finding (see E). Then remove both review worktrees (E, "Reviewer cleanup").
5. **The gate**: every seat returned `APPROVED` for the current plan blob. `BLOCKED` and failed runs never count. After an edit to the plan, every seat reviews the new blob. If you rejected a seat's findings and the blob didn't change, only that seat needs a fresh round, with your dispositions. After 3 rounds without approval, take the unresolved findings to the human.
6. Before B, check that `git rev-parse HEAD:<plan path>` is the approved blob and that `git diff HEAD -- <plan path>` is empty. A spec edit since the reviewed commit that changes acceptance criteria, scope, or a contract also needs a fresh plan review. Log other spec clarifications and keep the approval.

## B. Write dispatch handoffs, commit, and push
For every ready task you're launching (all its dependencies merged), write a handoff from the template with type `dispatch`, plus its branch, PR base, port, base commit, your own thread id (**Lead thread**) and the bulletin path. Under **Verify with**, map checks to the acceptance criteria. For a bug fix, put the regression test path in **Files you own**, or name the existing check that already fails. For a changed user journey, name the entry point, role or fixture, and expected end state.

Copy each integrated check into its owner's **Verify with**. Include when it is due and whether it is required before that task merges.

For a consequential fix or risky behavior change, name one must-not-break claim and the focused check that could disprove it. Use the same check on the broken base or a deliberately broken local fixture and on the candidate. List the broken-case setup separately from candidate commands. Name the expected failure and whether both results are required before merge. A setup failure or unrelated assertion does not count.

Add any missing ledger row by hand (status `planned`, Waiting on `lead: delegate`, the item's Autonomy, branch and handoff filled in). **Commit and push** handoffs and rows together to `$MAIN`. Worktrees are created from the local commit, and uncommitted edits are not copied.

## C. Delegate (T3 orchestration v2)
Choose each task's route from its `Kind` or explicit `Route` (`LEAD.md` §Routing). Resolve each selected row once per round and pass its model id to every task using it. If a model or option doesn't resolve, stop that task and tell the human. Make one `delegate_task` per task:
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
You are the implementer for K. Read AGENTS.md, then <handoff path>, and follow it exactly. Don't read the ledger or call GBrain.
Branch: if `git branch --show-current` is not orch/K-<slug>, run `git switch -c orch/K-<slug>`.
Bulletin: read it now and again before opening the PR, with `git fetch <REMOTE> && git show <REMOTE>/<MAIN>:<bulletin path>`. Missing means no notes yet.
Fill in "Receiver ack" first, then implement only within "Files you own".
For a bug fix, find the root cause and start from a failing test (`orch-fix` skill, "Debugging") before changing code.
If something is unclear, follow AGENTS.md §7: settle what is reversible and in scope yourself and record it as `Assumed: <choice> — <why>`. If you need an answer but can keep working, send lead thread <lead thread id> one line with `t3_thread_send` and carry on with your default:
  QUESTION K: <question> | default: <what I will do> | blocks: <what waits on this>
Once the candidate Verify with checks pass, run the self-check (`orch-review` skill §2, "Correctness and breakage") on your full diff, then the `orch-deslop` skill. Skills are in `~/.claude/skills/<name>/SKILL.md`, or the same path under `~/.codex/skills`. Apply the prose rules to the return handoff and PR body.
Fill the template's Return section in …--<you>-to-lead.md: proof for each criterion at its tested SHA (including any must-not-break comparison and preview click-through the handoff asks for), `Self-check: <n> found and fixed`, and each `Assumed:` line. Report partial if required pre-merge proof is missing, or blocked if you cannot proceed. Commit the handoff, then
  git push -u <REMOTE> orch/K-<slug>
  gh pr create --draft --base <PR base> --head orch/K-<slug> --title "K: <title>" --body "<links to spec, plan, both handoffs; proof summary and outstanding checks>"
Leave the PR in draft. The lead handles readiness and CI labels. Don't watch or poll the PR.
Final message: branch and worktree path (`git rev-parse --show-toplevel`), then exactly this as the last line:
RESULT K outcome=<done|partial|blocked> pr=<url|none> head=<sha> handoff=<path> assumptions=<n>
```
If the call fails or its response is lost, check `task_status` or `t3_thread_list` before retrying, and retry with the **same** `clientRequestId`.

Use `t3_thread_launch` (a top-level conversation) **only when the human explicitly asks** for a separate thread for a task. Then pass `workspaceStrategy: {type:"worktree", baseRef:"$MAIN", branch:"orch/K-<slug>", startFromOrigin:false}` and put the brief in `message`. The branch already exists there, which is why the brief's branch step is conditional.

**Launch every ready task in this one turn**: one `delegate_task` call each, back to back, before you wait for anything. For a swarm, stay within `SWARM_MAX`. Then record each with one call:
```bash
orch-ledger set <K> --status dispatched --waiting "child <clientRequestId>" --log "<taskId>, thread <childThreadId>, <model id>, <vendor>"
```
Fix rounds need the thread id. Run the end-of-turn audit (H), then **end the turn.** Don't poll, because the completion notification wakes you.

**A `QUESTION` line** from a running child doesn't stop it: it is already working on its default. Reply with `t3_thread_send` to its `childThreadId` only when the default is wrong. The message queues until its turn ends. Take it to the human only if it is theirs to decide. If siblings need the answer, add it to the bulletin (`LEAD.md` §Ledger rules).

## D. On completion
1. **Read the `RESULT` line first**: `outcome`, `pr`, `head`, `handoff`, `assumptions`. If it is missing or malformed, take the facts from the message and `git ls-remote $REMOTE orch/K-<slug>`, not from a guess. Then read the return handoff or acknowledgement **at that head** (`git show <head>:<handoff>`). Worktrees share local refs. Don't read by branch name, because a replacement child may have worked on a different local branch. If the handoff has something siblings need, add it to the bulletin.
2. **Act on the outcome.**
   - **`blocked`** (there may be no PR yet): answer the questions yourself, or run `orch-ledger set <K> --status blocked --waiting "human: <question>"` and take them to the human. Write the answers in a handoff on `$MAIN`, then commit and push it. **Resume the same implementer** (see below) with: "Answers are in `git show <sha>:<path>`. Continue the original handoff."
   - **`done` or `partial` with a PR**: call **`link_pull_request`** with the PR URL and go straight to E in the same turn. Start the review, then record both steps in one call:
     ```bash
     orch-ledger set <K> --status in-review --pr <url> --waiting "review <clientRequestId>" --log "<head sha>, <local branch>, <worktree path>, <assumptions> assumed; <tier> review <taskId>, thread <childThreadId>, <vendor>, <model id>"
     ```
   - **`done` or `partial` with `pr=none`**: resume the implementer to push and open the PR.

### Resuming an implementer (blocked answers and fix rounds)
Send the follow-up to the implementer's own child thread: `t3_thread_send` to the `childThreadId` in the log. The implementer keeps its worktree, its branch, and its context. Then run `orch-ledger set <K> --status <status> --waiting "child <clientRequestId>" --log "<why, and any new task ID>"`, with status `dispatched` after a blocked answer and `changes-requested` for a fix round. This applies to **implementation** children only. Reviews always use a fresh `delegate_task` (see E).

If the child thread is gone, make a fresh `delegate_task` with `isolation:"worktree"` (replacement round `rN`). Work out its start point first:
- If the branch was pushed (`git ls-remote $REMOTE orch/K-<slug>` is non-empty), start from `$REMOTE/orch/K-<slug>`.
- Otherwise start from the last head SHA recorded in the ledger, which is the local `orch/K-<slug>`.

Its brief says: `git fetch $REMOTE; git switch -c orch/K-<slug>-rN <start point>`. It then reads the answers or review with `git show <sha>:<path>` (include that SHA and path in the brief), works, and runs `git push $REMOTE HEAD:orch/K-<slug>` (which creates the remote branch and opens the draft PR if neither exists yet). It ends with the same `RESULT` line. You can't check out the original branch name, because the old worktree still has it. Log `orch/K-<slug>-rN` as the local branch. The remote and PR branch stays `orch/K-<slug>`.

## E. Review rounds (on the PR)
Pick the tier (`light`, `standard` or `high`) from `LEAD.md` §Review routing and tiers and log it. Each round is a **new** `delegate_task` in a fresh session:
- `role:"review"`, `isolation:"worktree"`, `clientRequestId: "K-review-rN"`
- a route from a different vendor than the implementer, resolved as in C. If only the same vendor is available, a `high` review is blocked, and any other follows the same-vendor rule in `LEAD.md`

Brief:
```
You are the reviewer for K, round N. Tier: <light|standard|high>. Do not edit files, read the ledger or call GBrain.
PR <url>, base branch <PR base>, head <full sha>. In this worktree: `git fetch <REMOTE> <MAIN> <PR base> orch/K-<slug> && git switch --detach <full sha>`, then check `git rev-parse HEAD` is that SHA. Diff against <REMOTE>/<PR base>.
Read the `orch-review` skill (`~/.claude/skills/orch-review/SKILL.md`, or the same path under `~/.codex/skills`) and follow it at that tier.
Review against <spec>, <plan task>, <dispatch handoff>, and the bulletin (`git show <REMOTE>/<MAIN>:<bulletin path>`; missing means no notes).
Return handoff: <path>. Exclude it from the diff and open it only when the skill says so.
Previously reviewed SHA: <full sha, or none>. Unresolved findings: <findings with lead dispositions and implementer responses, or none>.
Already resolved, don't raise again: <list, or none>.
Review routing: <implementer and reviewer vendors, and any limitation to record>.
Lead thread: <lead thread id>. Don't wait for answers: settle what is unclear yourself and note it under Limitations.
End your final message with exactly this line. Use these verdict values in it, whatever the posted review's `Verdict:` line says:
REVIEW K verdict=<approved|changes-requested|blocked> sha=<full sha> url=<review url|none>
```
Record each launch with the call shown in D: status `in-review`, Waiting on `review <clientRequestId>`, and the IDs in the log.

**When it returns**, read the `REVIEW` line. Treat `approve` as `approved`. A verdict counts only for the SHA you asked for, and the merge is gated on that SHA. Record it with the call below for its verdict, then do the reviewer cleanup.

**Reviewer cleanup.** Once a verdict is recorded, whatever it is, remove that review's worktree and local branch. In `git worktree list` it is the detached one at the reviewed SHA, or still on its `t3/…` branch if the review never got that far. `git -C <path> reflog --format=%gs HEAD` names the `t3/…` branch it started on. Then run `git worktree remove <path> && git branch -d <branch>`, without force. If git refuses, keep it and report the path. **Never remove the implementer's worktree here**: it stays through every fix round, and `orch-merge` removes it after the merge.

- **`approved`**: check `LEAD.md` §Autonomy and §Tripwires. If they let you merge, run `orch-ledger set <K> --status ready --waiting "lead: merge" --log "approved at <sha>"` and go to F in the same turn. Otherwise use `--waiting "human: approve merge of <PR url>"`, name the limit or tripwire, and ask.
- **`changes-requested`**: decide on each finding before resuming the implementer. Write `accept` or `reject` with the reason in the resume message and the ledger log. Taking every finding defeats the check as surely as ignoring them all. If another round remains, resume the implementer as in D with the PR URL, the reviewed SHA and the dispositions. Ask it to address the accepted findings with the `orch-fix` skill ("Review findings"), which lets it push back with evidence. Review its new head in a fresh round.
- **`blocked`, usually with `url=none`**: nothing was reviewed, so it is neither an approval nor one of the 3 rounds. Read the reason above the line and fix it (an unpushed SHA, a wrong path in the brief, a route that can't run). Start a fresh review with the same previous SHA and findings. Do the same for a run that failed or ended without a verdict. If the same cause stops it twice, set Waiting on to `human: <cause>`.
- **After 3 rounds without approval**, stop and set Waiting on to `human: review escalation`. For a technical deadlock, first get one read-only opinion on the extra review route, from a vendor not yet involved if there is one. Give the human both positions as A and B with evidence and the opinion. Omit model names and any hint about which position is yours. The human decides.
- **Findings that keep getting narrower.** When a `high` review closes one class of problem and each round finds a smaller one, more open rounds won't converge. Write down the threat model: what the change must withstand, and what it accepts. Offer the human a bounded final check instead of a fourth open round: one fresh review that checks only the open findings and that threat model. Anything new it finds becomes a follow-up, not a blocker, unless it breaks the threat model.

## F. Merge
Merge in the plan's merge order, one `orch-merge` at a time. You need an `approved` verdict for the current head, and permission under `LEAD.md` §Autonomy (or a verified Mybuddy relay, `LEAD.md` §Mybuddy relays).

1. **Look before paying for CI**: `gh pr view <n> --json state,mergeable,headRefOid,isDraft,labels,baseRefName`. If an open PR's head isn't the reviewed SHA, or it conflicts, skip step 2 and act on `head-moved` or `conflict` in step 4. If it is already merged at the reviewed SHA, go to step 3, which finishes the job. If it merged at another SHA, nobody reviewed what landed: set Waiting on to `human: <what landed>`.
2. **Start CI once per reviewed revision.** Only the lead changes readiness or CI labels. The CI policy is `REQUIRED_CHECKS` in `.ph-orch.json` on the main branch: a list names the checks that must pass, `[]` means the repo has no CI, and no key means at least one check must be reported and every one must pass. Inspect the workflow triggers. Before any action, check this SHA for runs covering the required candidate, including runs from a push (`synchronize`). Reuse passes, watch pending runs and take failures to `checks-failed` in step 4.
   - **Draft without a CI label.** After review and merge permission, mark ready first (`gh pr ready <n>`). When both `ready_for_review` and `labeled` can start the same jobs, adding `run-ci` first pays for both. Confirm readiness and an unchanged head before the separate label step.
   - **Ready PR.** If the repo uses opt-in CI and hosted verification is needed, add `run-ci` once only when the label and qualifying run are both absent. Never toggle the label to retry. Keep automatic, manual and local-only workflows on their own triggers.
   - **Draft already labelled.** If readiness would repeat a passing run, record its SHA and link. Remove the lead's opt-in label before marking ready only when removal is safe and the repo accepts that evidence. Otherwise respect required checks. If CI has yet to run, let readiness trigger it with the existing label.
   - **No CI, or a swarm shard.** Mark the PR ready. The script doesn't merge a draft.
   - **Pending checks.** Act on `checks-pending` in step 4.
3. **Run the merge.** It tests the reviewed SHA merged into the current base, checks CI, merges only that SHA, verifies the main branch, and cleans up the implementer's worktrees and branches:
   ```bash
   orch-merge <n> --sha <full reviewed sha> --verify "<command>"   # one --verify per candidate command in the handoff's Verify with
   ```
   - It already runs `VERIFY_CMD` for a PR into the main branch. Leave out broken-case setup and manual checks. Add the plan's whole-item verification if it differs.
   - `--base` is only for a swarm shard: `--base orch/NNNN-int`. At least one `--verify` is then required, and neither CI nor `VERIFY_CMD` applies.
   - Verify can run three times before the merge and once after. If that could take more than a few minutes, first run `orch-ledger set <K> --waiting ci --log "orch-merge running"`, start the merge in the background and end the turn. **Don't push anything to its base while it runs, ledger updates included**: each push makes it verify again.
4. **Act on the outcome.** Only `merged` closes the task. *Send back* means: resume the implementer (D, status `changes-requested`) with the evidence and "Use the `orch-fix` skill", and end the turn. Its new head goes through E before you return here.

   | `outcome` | Do this next |
   |---|---|
   | `merged` | Go to step 5. |
   | `head-moved` | This run merged nothing. `evidence.head` is the new head and your approval doesn't cover it. Go to E for a fresh round, with the old SHA as the previously reviewed one. |
   | `conflict` | Send back with the paths in `evidence.conflicts` (or `evidence.reason` when only GitHub sees it) and the PR base to merge in. |
   | `checks-pending` | If `evidence.pending` lists checks, set Waiting on to `ci`, call `watch_pull_request` unless already watching, and end the turn. On wake, go back to step 1 without triggering CI again. With only `evidence.reason`, GitHub reports `UNSTABLE` or hasn't worked out mergeability: run step 3 again. If it repeats, read the PR's checks and merge state for the cause. |
   | `checks-failed` | Send back with the names and links in `evidence.failed`. |
   | `checks-missing` | Read `evidence.reason` and `evidence.missing`. A draft, or CI that never started: step 2. A branch GitHub wants updated: `gh pr update-branch <n>`, then E for the new head. A check that this repo never runs, or skips by design: the CI policy is wrong, so set Waiting on to `human: CI policy` with the `REQUIRED_CHECKS` value you recommend. A skipped or absent check is never a pass. |
   | `verify-failed` | Send back with `evidence.command` and `evidence.output`. If `evidence.step` is `setup`, first check whether `WORKTREE_SETUP` itself is broken. That is yours to fix in `.ph-orch.json` on `$MAIN`; push it and run step 3 again. |
   | `main-verify-failed` | **It is merged**, and the main branch fails (`evidence.step`, `evidence.output`). Merge nothing else. If the step is `fast-forward` or `policy`, fix your checkout or `.ph-orch.json`. Otherwise it is a tripwire: run `orch-ledger set <K> --status merged --waiting "human: <MAIN> fails verify after <PR url>"` and propose a fix item. Never push the fix to `$MAIN` directly. The worktrees stay. Once `$MAIN` passes, run step 3 again with the same arguments: it skips the merge and cleans up. |
   | `refused` | This run merged nothing. `error` names a precondition: unpushed commits on `$MAIN`, a closed or retargeted PR, a missing `VERIFY_CMD` or `--verify`. Fix it and run step 3 again. Don't work around it. |
   | `error` | Read `merged`. `false`: nothing merged, so fix what `error` names and run step 3 again. `true`: it is merged but not verified or cleaned up, so run step 3 again to finish. `"unknown"`: check the PR on the remote with step 1 before you repeat anything, then run step 3 again if it is still open or merged at the reviewed SHA. If `error` says it landed on another base or at another head, set Waiting on to `human: <what landed>`. |

5. **Close.** Call `unwatch_pull_request` if you watched the PR. Report every path in `kept` with its reason, and don't force its removal. Fix a `WORKTREE_SETUP` named in `evidence.setupSkipped`. Set the handoffs to `closed`, commit and push, write back to GBrain (G), then:
   ```bash
   orch-ledger set <K> --status closed --gbrain "<slugs>|none|pending" --log "<PR url> merged; verified on <MAIN>: <commands>; still pending: <rollout checks, or none>; kept: <paths, or none>"
   ```
   If you can't finish this in the same turn, set `--status merged --waiting "lead: close"`.
6. Dispatch every task that's now unblocked, in this turn (back to B). For a swarm, stay within `SWARM_MAX`.

## G. GBrain write-back (lead only)
After the item is merged, or when an ADR is accepted, write what `LEAD.md` §GBrain lists. Include the gotchas worth promoting from the return handoffs' "For GBrain". Then close the row with the page slugs. For a task that isn't the item's last, `none` is right unless it taught something on its own.

If GBrain is unreachable, close with `--gbrain pending`. Once you can reach it, write the pages and run `orch-ledger set <K> --gbrain "<slugs>"`, which works on a closed row.

## Q. Quick lane (small fixes)

Use it for one small concern that needs no spec: a bug fix, a typo, a failing test, a lint error, a small follow-up from a return handoff or an issue. Use the normal lane (a `proposed` row for the human) for anything in `LEAD.md` §Tripwires, a schema change, any dependency change, changes to existing public APIs that have consumers, a design choice, or more than one concern.

1. **Row.**
   - **The item already has one** (for example its spec session sent `quick NNNN: …`): keep the row and its key. Don't allocate a new number. Mark its title `[quick]` by hand.
   - **No row**: add one with the next `NNNN`, title `[quick] <title>`, status `dispatched` and Waiting on `lead: delegate`.
2. Write a short handoff from the template with type `quick`. Fill in only Goal, Files you own, Acceptance criteria, and Verify with (plus the header fields C's brief needs). Use the same **Verify with** guidance as in B. Commit and push it with the row edit.
3. For a reused row, run `orch-ledger set NNNN --status dispatched --waiting "lead: delegate" --log "<why it went quick>"`. That clears the spec-session wait. Add `--autonomy gated` if the row had a higher level. Then remove the spec session's worktree and its `spec/NNNN-<slug>` branch, local and remote. If the worktree has uncommitted files or the branch has commits that aren't on `$MAIN`, keep both and report them.
4. Delegate it exactly as in C (`clientRequestId: "NNNN-impl-r1"`). Batch it with any other ready work in the same turn.
5. From there it's the normal path: D (draft PR) → E (review, `light` when `LEAD.md` allows it) → F (merge under `AUTO_MERGE`) → G with `none` if there's nothing worth remembering.

Never do a quick fix yourself in the main checkout, however small. That's what the lane is for.

## H. Before ending your turn or reporting

1. Reread the human's latest request and the ledger.
2. Every Active row must have a Waiting on that isn't `lead…`. If one is yours, do it now (dispatch, review, merge, close) instead of ending the turn.
3. Everything the human asked for is either done, in a ledger row, or answered.
4. Report with counts you just re-measured from the ledger and `gh pr list`: done this turn, in flight (and who it's waiting on), blocked or waiting on the human. List each `Assumed:` line from the return handoffs and each worktree or branch that was kept. Never say "done" while any row is waiting on you.
5. A question to the human carries your recommendation, and for a reversible choice the default you'll take if work would otherwise stall.
6. Harvest suggestions: copy anything worth keeping from reviewers' `Suggestions (non-blocking)` sections and return handoffs' Follow-ups into the ledger's Suggestions table, deduplicating against existing and declined rows. Close the report with up to 3 next steps (`LEAD.md` §Autonomy).

## Ledger discipline
You are the only writer (`LEAD.md` §Ledger rules). Every status change is one `orch-ledger set`, which updates the row and Log, commits and pushes:
```bash
orch-ledger set <K> [--status S] [--waiting W] [--autonomy gated|item|e2e] [--pr URL] [--log "note"] [--gbrain "<slugs>"|none|pending]
```
- **Waiting on** goes with every status change except `closed`: `child <clientRequestId>`, `review <clientRequestId>`, `ci`, `human: <why>`, or `lead: <next action>`.
- `human: …` also notifies through Mybuddy where it's installed. If `notify` isn't `sent`, tell the human in the thread. That is enough.
- Edit by hand only what the script has no option for: a new row, a title or other cell, a suggestion. **Commit and push that before the next `orch-ledger` call**, which refuses while the ledger has uncommitted edits or `$MAIN` has unpushed commits.
- `refused`: nothing changed. Fix what `error` names and repeat the call.
- `error` with `pushed: false`: nothing changed, so repeat it once the cause is fixed. With `pushed: "unknown"`, look for `commit` on the remote first: `git fetch $REMOTE $MAIN && git merge-base --is-ancestor <commit> $REMOTE/$MAIN`. If it landed, don't repeat the update. With `pushed: true`, the update is done.
