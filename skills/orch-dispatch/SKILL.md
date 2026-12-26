---
name: orch-dispatch
description: Lead-only playbook (Claude or Codex). Dispatch the planned tasks of a work item (NNNN) to implementers in isolated T3 worktrees, have them open PRs, review, merge, and write back to GBrain. Also runs the quick lane for small fixes. Use on "/orch-dispatch NNNN", "$orch-dispatch NNNN", "dispatch 0007", "quick fix", "fix this small thing", "send the plan to codex/claude", "kick off implementation", "review 0007", "merge 0007".
---

# orch-dispatch

**Precondition**: you are the lead, in the main checkout on the main branch, and `AGENTS.md` has a `ph-orch:begin` block (if it doesn't, run the `orch-init` skill first). Read `AGENTS.md`, `<DOCS>/LEAD.md`, `.ph-orch.json`, the ledger, and the spec and plan for NNNN.

**Scripts**: `orch-ledger`, `orch-merge` and `orch-cleanup` run in your main checkout and print one JSON object. Act on its `outcome` and read its `error` and `warning`. If they aren't on PATH, run the kit's `install.sh`.

**T3 tools** come from the `t3-code` MCP server, possibly with a client prefix.

Naming used throughout:
- **Task key** `K` = `NNNN` for a single-task item, or `NNNN-tN` when there are several tasks
- **Item row** `NNNN`: it exists from the spec on, and is the only row until B adds the task rows. An item of several tasks keeps it until its last task closes. If it's missing, add it by hand, commit and push first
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
2. **Autonomy**: if the spec header names another level than the item row, and the ledger log doesn't show the human setting the row's level, confirm it as `LEAD.md` §Autonomy says. Then run `orch-ledger set NNNN --autonomy <level> --log "<level and where the human set it>"`.
3. Parallel tasks' **Owns** globs don't overlap. If they do, run those tasks one after another or fix the plan first.
4. `git status` is clean except for the docs you're about to commit. Run `git pull --ff-only $REMOTE $MAIN`, then note `BASE=$(git rev-parse HEAD)`. That's the handoff's "Base commit".
5. **GBrain**: search it once (`LEAD.md` §GBrain) and put what matters, with page names, under "Known gotchas" in each handoff.
6. If an unresolved assumption could invalidate the plan, test the smallest in-scope slice that could disprove it before dispatching dependent work. Record the result and adjust the plan if needed. If the check needs implementation, make it a scoped first task.
7. For an important boundary between tasks, name one owner for an integrated check, when it can run, and the failure or recovery it must cover. Prefer the task that already depends on the other side. For stateful behavior, name the relevant transitions, expected end state, and what must always hold.
8. If 6 or more tasks can run in parallel, check the criteria in `orch-swarm`. If they hold, start or suggest the swarm as `LEAD.md` §Autonomy allows. A suggestion sets the item row to `human: swarm choice`. Skip this if the human has already chosen.

### Plan review

Require plan review for swarms and for any plan touching schema or migrations, auth or secrets, payments, public APIs, concurrency, or data deletion, at every autonomy level. It is optional for other plans.

1. Commit and push the approved spec and plan. Record `git rev-parse HEAD` and the plan's blob SHA (`git rev-parse HEAD:<plan path>`).
2. **Seats.** Resolve reviewers from two vendors, neither of them the plan author's, using `LEAD.md` §Review routing and tiers. The extra review route is the second seat. If two resolve, start both in one turn. If only one does, it satisfies the gate and the log says `single-seat`. If none does, the gate is blocked: tell the human.
3. Each seat is a fresh `delegate_task` with `role:"review"`, `isolation:"worktree"`, and `clientRequestId: "NNNN-planreview-rN-a"` or `-b`. The seats don't see each other's findings in the same round. Brief:
   ```
   You are a reviewer. Do not edit files or call GBrain. Run `git switch --detach <commit>` and check that `git rev-parse HEAD:<plan path>` is <blob sha>.
   Review the plan at <plan path> against the spec at <spec path>: scope, dependencies, acceptance, and verification.
   Challenge scope too: what existing code already solves part of each task, the minimum set of changes that meets the acceptance criteria, work that could be deferred, and whether a plan touching more than 8 files or adding more than 2 new services or modules can reach the goal with fewer moving parts.
   <swarms only: check disjoint Owns, hot-file ownership, shard size, dependency order, and the final integration task.>
   Earlier rounds: <findings and dispositions, or none>. Don't raise again anything already resolved.
   Bulletin: `git fetch <REMOTE>`, then `git show <REMOTE>/<MAIN>:<bulletin path>`. Missing means no notes.
   Lead thread: <lead thread id>. Don't wait for answers: settle what is unclear yourself and note it under Limitations.
   Give each finding a severity, evidence and a fix. Add Coverage and Limitations as in the `orch-review` skill §5, and the blob SHA you reviewed.
   `BLOCKED` (with `url=none`) is only for a review you couldn't do at all, such as a commit that won't check out. Give the reason above the line.
   End your final message with exactly this line: REVIEW NNNN verdict=<APPROVED|REVISE|BLOCKED> sha=<commit> url=none
   ```
4. Set the item row's Waiting on to `review <clientRequestId>`, naming both seats, and log each seat's IDs, worktree path and starting branch (C). As they return, log each verdict with both vendors, the plan commit and blob SHA, and your disposition for each finding (see E). Then remove each seat's worktree and branch ("Safe removal"; `--safe` is the plan commit).
5. **The gate**: every seat returned `APPROVED` for the current plan blob. `BLOCKED` and failed runs never count. After an edit to the plan, every seat reviews the new blob. If you rejected a seat's findings and the blob didn't change, only that seat needs a fresh round, with your dispositions. After 3 rounds without approval, take the unresolved findings to the human.
6. Before B, check that `git rev-parse HEAD:<plan path>` is the approved blob and that `git diff HEAD -- <plan path>` is empty. A spec edit since the reviewed commit that changes acceptance criteria, scope, or a contract also needs a fresh plan review. Log other spec clarifications and keep the approval.

## B. Write dispatch handoffs, commit, and push
For every ready task you're launching (all its dependencies merged), write a handoff from the template with type `dispatch`, plus its branch, PR base, port, base commit, your own thread id (**Lead thread**) and the bulletin path. Under **Verify with**, map checks to the acceptance criteria. For a bug fix, put the regression test path in **Files you own**, or name the existing check that already fails. For a changed user journey, name the entry point, role or fixture, and expected end state.

Copy each integrated check into its owner's **Verify with**. Include when it is due and whether it is required before that task merges.

For a consequential fix or risky behavior change, name one must-not-break claim and the focused check that could disprove it. Use the same check on the broken base or a deliberately broken local fixture and on the candidate. List the broken-case setup separately from candidate commands. Name the expected failure and whether both results are required before merge. A setup failure or unrelated assertion does not count.

**Rows.** An item of several tasks needs a row per task before anything addresses one. On the first dispatch, and after a plan edit that adds a task, add every missing one by hand, a swarm's integration task included: status `planned`, the item's Autonomy, Waiting on `lead: delegate` for the ones you're launching and `deps: <blockers>` for the rest. A single-task item uses its item row. Whenever you write a task's dispatch handoff, also fill the **Branch** and **Latest handoff** cells of its row by hand, however old the row is: `orch-ledger` has no option for them.

**Commit and push** handoffs and rows together to `$MAIN`. Worktrees are created from the local commit, and uncommitted edits are not copied. After adding task rows, run `orch-ledger set NNNN --status dispatched --waiting "deps: <task keys>"`.

## C. Delegate (T3 orchestration v2)
Choose and resolve each task's route as in `LEAD.md` §Routing. Make one `delegate_task` per task:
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
If something is unclear, follow AGENTS.md §7 (assume and flag, or stop). To ask without stopping, send lead thread <lead thread id> one line with `t3_thread_send` and carry on with your default:
  QUESTION K: <question> | default: <what I will do> | blocks: <what waits on this>
Once the candidate Verify with checks pass, run the self-check (`orch-review` skill §2, "Correctness and breakage") on your full diff, then the `orch-deslop` skill. Skills are in `~/.claude/skills/<name>/SKILL.md`, or the same path under `~/.codex/skills`. Apply the prose rules to the return handoff and PR body.
Fill the template's Return section in …--<you>-to-lead.md: proof for each criterion, `Self-check: <n> found and fixed`, and each `Assumed: <choice> — <why>`. Missing pre-merge proof means partial. Commit the handoff, then
  git push -u <REMOTE> orch/K-<slug>
  gh pr create --draft --base <PR base> --head orch/K-<slug> --title "K: <title>" --body "<links to spec, plan, both handoffs; proof summary and outstanding checks>"
Leave the PR in draft. The lead handles readiness and CI labels. Don't watch or poll the PR.
Final message: branch and worktree path (`git rev-parse --show-toplevel`), then exactly this as the last line:
RESULT K outcome=<done|partial|blocked> pr=<url|none> head=<sha> handoff=<path> assumptions=<n>
```
If the call fails or its response is lost, check `task_status` or `t3_thread_list` before retrying, and retry with the **same** `clientRequestId`.

Use `t3_thread_launch` (a top-level conversation) **only when the human explicitly asks** for a separate thread for a task. Then pass `workspaceStrategy: {type:"worktree", baseRef:"$MAIN", branch:"orch/K-<slug>", startFromOrigin:false}` and put the brief in `message`.

**Launch every ready task in this one turn**: one `delegate_task` call each, back to back, before you wait for anything. For a swarm, stay within `SWARM_MAX`. Record each:
```bash
orch-ledger set <K> --status dispatched --waiting "child <clientRequestId>" --log "<taskId>, thread <childThreadId>, <model id>, <vendor>; worktree <path>, started on <t3/… branch>"
```
Fix rounds need the thread id, and cleanup needs the path and branch, for reviewers too. If the delegate result doesn't give them, try `t3_worktree_list` with the child's `threadId` (under `current`; it can omit a detached worktree). If neither does, log `worktree unknown`, keep it and report it. Run the end-of-turn audit (H), then **end the turn.** Don't poll, because the completion notification wakes you.

**A `QUESTION` line** doesn't stop the child: it is already working on its default. Reply with `t3_thread_send` to its `childThreadId` only when the default is wrong. The message queues until its turn ends. Take it to the human only if it is theirs to decide. If siblings need the answer, add it to the bulletin (`LEAD.md` §Ledger rules).

## D. On completion
1. **Read the `RESULT` line first**: `outcome`, `pr`, `head`, `handoff`, `assumptions`. If it is missing or malformed, take the facts from the message and `git ls-remote $REMOTE <branch>`, where `<branch>` is the PR's `headRefName`, or `orch/K-<slug>` before there is a PR. Then read the return handoff or acknowledgement **at that head** (`git show <sha>:<handoff>`), not by branch name, because a replacement child may use another local branch. If the handoff has something siblings need, add it to the bulletin.
2. **Act on the outcome.**
   - **`blocked`** (maybe no PR yet): answer the questions yourself, or run `orch-ledger set <K> --status blocked --waiting "human: <question>"` and ask. Write the answers in a handoff on `$MAIN`, then commit and push it. **Resume the same implementer** (see below) with: "Answers are in `git show <sha>:<path>`. Continue the original handoff."
   - **`done` or `partial` with a PR**: call **`link_pull_request`** with the PR URL and go straight to E in the same turn. Start the review, then record both steps in one call:
     ```bash
     orch-ledger set <K> --status in-review --pr <url> --waiting "review <clientRequestId>" --log "<head sha>, <local branch>, <assumptions> assumed; <tier> review <taskId>, thread <childThreadId>, <model id>, <vendor>; worktree <path>, started on <t3/… branch>"
     ```
   - **`done` or `partial` with `pr=none`**: resume the implementer to push and open the PR.

### Resuming an implementer (blocked answers and fix rounds)
Send the follow-up with `t3_thread_send` to the `childThreadId` in the log. The implementer keeps its worktree, branch and context. Then run `orch-ledger set <K> --status <status> --waiting "child <clientRequestId>" --log "<why, and any new task ID>"`, with status `dispatched` after a blocked answer and `changes-requested` for a fix round. This applies to **implementation** children only. Reviews always use a fresh `delegate_task` (see E).

If the child thread is gone, make a fresh `delegate_task` with `isolation:"worktree"` (replacement round `rN`). `<head>` is the PR's `headRefName` (`gh pr view <n> --json baseRefName,headRefName`), or the handoff's branch before there is a PR. Work out the start point first:
- If the branch was pushed (`git ls-remote $REMOTE <head>` is non-empty), start from `$REMOTE/<head>`.
- Otherwise start from the last head SHA recorded in the ledger, which is the tip of the logged local branch.

Its brief names the PR base and `<head>`, and says: `git fetch $REMOTE`, then `git switch -c <local> --no-track <start point>`. `<local>` is `<head>-rN`, or `orch/K-<slug>-rN` if `<head>` isn't an `orch/` branch. It then reads the answers or review with `git show <sha>:<path>` (put both in the brief), works, runs `git push $REMOTE HEAD:<head>`, and opens the draft PR if there is none. It ends with the same `RESULT` line. Log `<local>` as the local branch. The remote and PR branch stays `<head>`.

## E. Review rounds (on the PR)
Pick the tier and the route from `LEAD.md` §Review routing and tiers, and log the tier. Each round is a **new** `delegate_task`: `role:"review"`, `isolation:"worktree"`, `clientRequestId: "K-review-rN"`. If no eligible reviewer resolves, the review is blocked: tell the human.

`<head ref>` in the brief is the PR's real `headRefName`. If the PR comes from a fork (`isCrossRepository`) or that branch isn't on `$REMOTE`, it is `refs/pull/<n>/head`.

Brief:
```
You are the reviewer for K, round N. Tier: <light|standard|high>. Do not edit files, read the ledger or call GBrain.
PR <url>, base branch <PR base>, head <full sha>. In this worktree: `git fetch <REMOTE> <MAIN> <PR base> <head ref> && git switch --detach <full sha>`, then check `git rev-parse HEAD` is that SHA. Diff against <REMOTE>/<PR base>.
Read the `orch-review` skill (`~/.claude/skills/orch-review/SKILL.md`, or the same path under `~/.codex/skills`) and follow it at that tier.
Review against <spec>, <plan task>, <dispatch handoff>, and the bulletin (`git show <REMOTE>/<MAIN>:<bulletin path>`; missing means no notes).
Return handoff: <path>. Exclude it from the diff and open it only when the skill says so.
Previously reviewed SHA: <full sha, or none>. Unresolved findings: <findings with lead dispositions and implementer responses, or none>.
Already resolved, don't raise again: <list, or none>.
Review routing: <implementer and reviewer vendors, and any limitation to record>.
Lead thread: <lead thread id>. Don't wait for answers: settle what is unclear yourself and note it under Limitations.
`BLOCKED` (with `url=none`) is only for a review you couldn't do at all, such as a commit that won't check out. Give the reason above the line.
End your final message with exactly this line:
REVIEW K verdict=<approve|changes-requested|BLOCKED> sha=<full sha> url=<review url|none>
```
Record each launch with the call shown in D.

**When it returns**, read the `REVIEW` line. `approve` and `approved` mean the same. A verdict counts only for the SHA you asked for, and the merge is gated on that SHA. Record it with the call below, then do the reviewer cleanup.

**Reviewer cleanup.** Once a verdict is recorded, whatever it is, remove that child's logged worktree and starting branch ("Safe removal"; `--safe` is the reviewed SHA). **Never remove the implementer's worktree here** (`LEAD.md` §Autonomy).

- **`approve`**: check `LEAD.md` §Autonomy and §Tripwires. If they let you merge, run `orch-ledger set <K> --status ready --waiting "lead: merge" --log "approved at <sha>"` and go to F in the same turn. Otherwise use `--waiting "human: approve merge of <PR url>"`, name the limit or tripwire, and ask.
- **`changes-requested`**: decide on each finding before resuming the implementer. Write `accept` or `reject` with the reason in the resume message and the ledger log. If another round remains, resume the implementer as in D with the PR URL, the reviewed SHA and the dispositions. Ask it to address the accepted findings with the `orch-fix` skill ("Review findings"), which lets it push back with evidence.
- **`BLOCKED`**: nothing was reviewed, so it doesn't count as one of the 3 rounds. Fix the reason above the line (an unpushed SHA, a wrong path in the brief, a route that can't run) and start a fresh review with the same previous SHA and findings. Do the same for a run that failed or ended without a verdict. If the same cause stops it twice, set Waiting on to `human: <cause>`.
- **After 3 rounds without approval**, stop and set Waiting on to `human: review escalation`. For a technical deadlock, first get one read-only opinion on the extra review route, from a vendor not yet involved if there is one. Give the human both positions as A and B with evidence and the opinion, without model names or a hint about which is yours.
- **Findings that keep getting narrower.** If each `high` round finds a smaller class of problem, write down the threat model: what the change must withstand, and what it accepts. Offer the human a bounded final check instead of a fourth open round: one fresh review of only the open findings and that threat model. Anything else it finds becomes a follow-up.

## F. Merge
Merge in the plan's merge order, one `orch-merge` at a time. You need an `approve` verdict for the current head, and permission under `LEAD.md` §Autonomy or §Mybuddy relays.

1. **Look before paying for CI**: `gh pr view <n> --json state,mergeable,headRefOid,isDraft,labels,baseRefName`. If an open PR's head isn't the reviewed SHA, or it conflicts, skip step 2 and act on `head-moved` or `conflict` in step 4. If it is already merged at the reviewed SHA, go to step 3, which finishes the job. If it merged at another SHA, nobody reviewed what landed: set Waiting on to `human: <what landed>`.
2. **Start CI once per reviewed revision.** Only the lead changes readiness or CI labels. The CI policy is `REQUIRED_CHECKS` in `.ph-orch.json` on the main branch (`[]`: no CI; `null` or no key: at least one check must report, and all must pass). Inspect the workflow triggers. Before any action, check this SHA for runs covering the required candidate, including runs from a push (`synchronize`). Reuse passes, and take pending or failed runs to step 4.
   - **Draft without a CI label.** After review and merge permission, mark ready first (`gh pr ready <n>`). When both `ready_for_review` and `labeled` can start the same jobs, adding `run-ci` first pays for both. Confirm readiness and an unchanged head before the separate label step.
   - **Ready PR.** If the repo uses opt-in CI and hosted verification is needed, add `run-ci` once only when the label and qualifying run are both absent. Never toggle the label to retry. Keep automatic, manual and local-only workflows on their own triggers.
   - **Draft already labelled.** If readiness would repeat a passing run, record its SHA and link. Remove the lead's opt-in label before marking ready only when removal is safe and the repo accepts that evidence. Otherwise respect required checks. If CI has yet to run, let readiness trigger it with the existing label.
   - **No CI, or a swarm shard.** Mark the PR ready. The script doesn't merge a draft.
3. **Run the merge**, which also verifies the main branch and cleans up after the implementer:
   ```bash
   orch-merge <n> --sha <full reviewed sha> --verify "<command>"   # one --verify per candidate command in the handoff's Verify with
   ```
   - `VERIFY_CMD` runs anyway. Leave out broken-case setup and manual checks. For the item's last PR into `$MAIN`, add the plan's whole-item verification if it differs. An earlier task or a shard can't pass it yet.
   - A swarm shard adds `--base orch/NNNN-int` and needs at least one `--verify`. `VERIFY_CMD` doesn't run and no check has to report, but a reported check that is pending or failed still stops the merge.
   - **Never end the turn with a merge in flight.** Verify can run four times. If it is slow, start the command in the background with its output in a file and wait in short calls (`timeout 500 tail --pid=<pid> -f /dev/null`). Push nothing to its base meanwhile, ledger updates included: each push makes it verify again.
4. **Act on the outcome.** Only `merged` closes the task. *Send back* means: resume the implementer (D, status `changes-requested`) with the evidence and "Use the `orch-fix` skill", and end the turn. Its new head goes through E before you return here.

   | `outcome` | Do this next |
   |---|---|
   | `merged` | PR into `$MAIN`: step 5. Swarm shard: `orch-swarm` "Merge in approval order", with no whole-item verification and no close. |
   | `head-moved` | This run merged nothing. `evidence.head` is the new head and your approval doesn't cover it. Go to E for a fresh round, with the old SHA as the previously reviewed one. |
   | `conflict` | Send back with the paths in `evidence.conflicts` (or `evidence.reason` when only GitHub sees it) and the PR base to merge in. |
   | `checks-pending` | If `evidence.pending` lists checks, set Waiting on to `ci`, call `watch_pull_request` unless already watching, and end the turn. On wake, go back to step 1 without triggering CI again. With only `evidence.reason`, run step 3 again. If it repeats, read the PR's checks and merge state for the cause. |
   | `checks-failed` | Send back with the names and links in `evidence.failed`. |
   | `checks-missing` | A draft, or CI that never started: step 2. A branch GitHub wants updated: `gh pr update-branch <n>`, then E for the new head. A check in `evidence.missing` that this repo never runs, or skips by design: the CI policy is wrong, so set Waiting on to `human: CI policy` with the `REQUIRED_CHECKS` value you recommend. A skipped or absent check is never a pass. |
   | `checks-missing`, and `evidence.reason` says GitHub blocks the merge | Branch protection wants something `REQUIRED_CHECKS` doesn't name. Don't go back to step 2. Find it with `gh pr view <n> --json reviewDecision,mergeStateStatus,statusCheckRollup` and the rules (`gh api repos/{owner}/{repo}/rules/branches/<base>` and `…/branches/<base>/protection`). A required check that is running: as `checks-pending`. A required review, a check nothing will report, or a rule you can't identify: set Waiting on to `human: <requirement and who can meet it>`. |
   | `verify-failed` | Send back with `evidence.command` and `evidence.output`. If `evidence.step` is `setup`, first check whether `WORKTREE_SETUP` itself is broken. That is yours to fix in `.ph-orch.json` on `$MAIN`, and for a shard on the integration branch too (`orch-swarm`, "Repair `WORKTREE_SETUP`"). Push it and run step 3 again. |
   | `main-verify-failed` | **It is merged**, and the main branch fails (`evidence.step`, `evidence.output`). Merge nothing else. If the step is `fast-forward` or `policy`, fix your checkout or `.ph-orch.json`. Otherwise it is a tripwire: run `orch-ledger set <K> --status merged --waiting "human: <MAIN> fails verify after <PR url>"` and propose a fix item. Once `$MAIN` passes, run step 3 again with the same arguments. |
   | `refused` | This run merged nothing. Fix the precondition `error` names and run step 3 again. |
   | `error` | Read `merged`. `false`: fix what `error` names and run step 3 again. `true`: run step 3 again to finish. `"unknown"`: go back to step 1 before you repeat anything. If `error` says it landed on another base or at another head, set Waiting on to `human: <what landed>`. |

5. **Verify the item on main, then close.** Only for a PR into `$MAIN`, and the whole-item part only for the item's last one. On `$MAIN`, `orch-merge` ran only `VERIFY_CMD`. Run the plan's whole-item verification in your updated main checkout, unless it is the same command. If it fails, follow the `main-verify-failed` tripwire and don't close.

   Then call `unwatch_pull_request` if you watched the PR, report every path in `kept` with its reason, and fix a `WORKTREE_SETUP` named in `evidence.setupSkipped`. Set the handoffs to `closed`, commit and push, write back to GBrain (G), and close. In `evidence.verified`, the last entry ran on `$MAIN` after the merge. Earlier entries, and all of a shard's, ran on the candidate.

   **Close in this order**, so an interruption leaves a row that `orch-sweep` picks up. The final PR of a swarm (head `orch/NNNN-int`) closes with `orch-swarm` "Final PR" step 4 instead. For the last open task of several, first run `orch-ledger set NNNN --waiting "lead: close"` on the item row. Then close the task:
   ```bash
   orch-ledger set <K> --status closed --gbrain "<slugs>|none|pending" --log "<PR url> merged; candidate: <commands>; <MAIN>: <commands, item verification included>; still pending: <rollout checks, or none>; kept: <paths, or none>"
   ```
   After the last task, close `NNNN` the same way, with the item's slugs. If you can't finish this in the same turn, set `--status merged --waiting "lead: close"`.
6. Dispatch every task that's now unblocked, in this turn (back to B). For a swarm, stay within `SWARM_MAX`.

## G. GBrain write-back (lead only)
Write what `LEAD.md` §GBrain lists, then close the row with the page slugs. For a task that isn't the item's last, `none` is right unless it taught something on its own.

To settle a row closed as `pending`, write the pages and run `orch-ledger set <K> --gbrain "<slugs>"`, which works on a closed row.

## Q. Quick lane (small fixes)

Use it for one small concern that needs no spec: a bug fix, a typo, a failing test, a small follow-up. Use the normal lane (a `proposed` row for the human) for anything in `LEAD.md` §Tripwires, a schema change, any dependency change, changes to existing public APIs that have consumers, a design choice, or more than one concern.

1. **Row.**
   - **The item already has one** (for example its spec session sent `quick NNNN: …`): keep the row and its key. Don't allocate a new number. Mark its title `[quick]` by hand.
   - **No row**: add one with the next `NNNN`, title `[quick] <title>`, status `dispatched` and Waiting on `lead: delegate`.
2. Write a short handoff from the template with type `quick`. Fill in only Goal, Files you own, Acceptance criteria, and Verify with (plus the header fields C's brief needs). Use the same **Verify with** guidance as in B. Commit and push it with the row edit.
3. For a reused row, run `orch-ledger set NNNN --status dispatched --waiting "lead: delegate" --log "<why it went quick>"`. Add `--autonomy gated` if the row had a higher level. Then remove the spec session's worktree and its `spec/NNNN-<slug>` branch, local and remote ("Safe removal"; `--safe` is `$REMOTE/$MAIN`).
4. Delegate it exactly as in C (`clientRequestId: "NNNN-impl-r1"`). Batch it with any other ready work in the same turn.
5. From there it's the normal path: D (draft PR) → E (review, `light` when `LEAD.md` allows it) → F (merge under `AUTO_MERGE`) → G with `none` if there's nothing worth remembering.

## H. Before ending your turn or reporting

1. Reread the human's latest request and the ledger.
2. No Active row may wait on `lead…`, except `blocked` and `parked` ones. If one does, do it now (dispatch, review, merge, close).
3. Everything the human asked for is either done, in a ledger row, or answered.
4. Report with counts you just re-measured from the ledger and `gh pr list`: done this turn, in flight (and who it's waiting on), blocked or waiting on the human. List each `Assumed:` line from the return handoffs and each worktree or branch that was kept. Never say "done" while any row is waiting on you.
5. Harvest suggestions: copy anything worth keeping from reviewers' `Suggestions (non-blocking)` sections and return handoffs' Follow-ups into the ledger's Suggestions table, skipping existing and declined ones, and commit and push it. Close the report with up to 3 next steps (`LEAD.md` §Autonomy).

## Safe removal
For a review or spec worktree, or a leftover (`orch-sweep` §5). Identify a worktree by the path and branch the ledger log records, or by its own `orch/` or `spec/` branch, never by SHA. One call per worktree:
```bash
orch-cleanup --safe <sha>|$REMOTE/$MAIN [--worktree <path>] [--branch <name>]… [--remote-branch <name>]…
```
- `--safe` is a full SHA, or exactly `$REMOTE/$MAIN`. It, or the live `$REMOTE/$MAIN`, must already contain the work. A SHA outside `$REMOTE/$MAIN` must also stay reachable from a ref here that the call doesn't delete.
- `--remote-branch` is only for work in `$REMOTE/$MAIN`. A squash or rebase merge doesn't count, and `orch-sweep` lists those branches for the human.
- With `--worktree`, name the logged starting branch as a `--branch`.
- It stops at the first thing it can't prove safe and keeps the rest of the call, still with exit 0. Read `kept`, and report each entry with its reason.
- If the worktree is already gone, leave out `--worktree`. `doesn't exist` for a local branch, and anything in `absent`, needs no action.
- `refused`: nothing changed. `error`: `removed` lists what went first.

Never add `--force` or `rm` a worktree, or delete by hand what the script kept. Keep anything you can't identify.

## Ledger discipline
`LEAD.md` §Ledger rules lists the Waiting on values. Every status change is one `orch-ledger set`, with `--waiting` unless it closes the row.
- After `--waiting "human: …"`, if `notify` isn't `sent`, tell the human in the thread. That is enough.
- Edit by hand only what the script has no option for: a new row, a title or other cell, a suggestion. **Commit and push that before the next `orch-ledger` call**, which refuses until you do.
- `refused`: nothing changed. Fix what `error` names and repeat the call.
- `error` with `pushed: false`: nothing changed, so repeat it once the cause is fixed. With `pushed: "unknown"`, look for `commit` on the remote first: `git fetch $REMOTE $MAIN && git merge-base --is-ancestor <commit> $REMOTE/$MAIN`. If it landed, don't repeat the update. With `pushed: true`, the update is done.
