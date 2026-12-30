---
name: orch-dispatch
description: Lead-only playbook (Claude or Codex). Dispatch the planned tasks of a work item (NNNN) to implementers in isolated T3 worktrees, have them open PRs, review, gate, merge, and write back to GBrain. Also runs the quick lane for small fixes. Use on "/orch-dispatch NNNN", "$orch-dispatch NNNN", "dispatch 0007", "quick fix", "fix this small thing", "send the plan to codex/claude", "kick off implementation", "review 0007", "merge 0007".
---

# orch-dispatch

**Precondition**: you are the lead, in the main checkout on the main branch, and `AGENTS.md` has a `ph-orch:begin` block (if not, run `orch-init` first). Read `AGENTS.md`, `<DOCS>/LEAD.md`, `.ph-orch.json`, the ledger, and the spec and plan for NNNN.

**Scripts**: `orch-ledger`, `orch-gate`, `orch-merge` and `orch-cleanup` run in your main checkout and print one JSON object. Act on its `outcome` and read its `error` and `warning`. Not on PATH? Run the kit's `install.sh`.

Naming used throughout:
- **Task key** `K` = `NNNN` for a single-task item, or `NNNN-tN` when there are several tasks
- **Item row** `NNNN`: it exists from the spec on, and closes with the item's last task. If it's missing, add it by hand, commit and push first
- **Branch** `orch/K-<slug>` · **PR title** `K: <title>` · **PR base** `$MAIN`, or `orch/NNNN-int` for a swarm shard
- **Port** `PORT_BASE + NNNN*10 + N` · **Bulletin** `<DOCS>/handoffs/NNNN-notes.md`

Shell variables used below: `MAIN=$(jq -r .MAIN_BRANCH .ph-orch.json); REMOTE=$(jq -r .REMOTE .ph-orch.json)`.

## A. Pre-flight
1. **Autonomy**: if the item row and the spec header name different levels, follow "Levels that differ" in `LEAD.md` §Autonomy before anything below.
2. The spec is `approved` with no open questions. Each plan task declares **Owns**, **Acceptance**, **Verify**, **Depends on** and **Stands alone** (the gate sizes by it). Below autonomy `e2e`, the human has approved the plan.
3. Parallel tasks' **Owns** globs don't overlap. If they do, run them in turn or fix the plan.
4. `git status` is clean except for the docs you're about to commit. Run `git pull --ff-only $REMOTE $MAIN`. `git rev-parse HEAD` is now the handoff's "Base commit".
5. **GBrain**: search it once (`LEAD.md` §GBrain) and put what matters, with page names, under "Known gotchas" in each handoff.
6. If an unresolved assumption could invalidate the plan, test the smallest slice that could disprove it first. If that needs code, make it a scoped first task.
7. For an important boundary between tasks, name one owner for an integrated check (best the task that depends on the other side), when it can run, and the failure or recovery it must cover. For stateful behavior, name the transitions, end state and invariants.
8. If 6 or more tasks can run in parallel, check the criteria in `orch-swarm`. If they hold and the human hasn't chosen yet, start or suggest the swarm as `LEAD.md` §Autonomy allows. A suggestion sets the item row to `human: swarm choice`.

### Plan review
Required at every autonomy level for swarms and for any plan touching schema or migrations, auth or secrets, payments, public APIs, concurrency, or data deletion. Optional for other plans.
1. Commit and push the approved spec and plan. Record `git rev-parse HEAD` and the plan's blob SHA (`git rev-parse HEAD:<plan path>`).
2. **Seats.** Resolve two reviewers from two vendors, neither the plan author's (`LEAD.md` §Review routing and tiers). The extra review route is the second seat. Start both in one turn. If only one resolves, it is enough and the log says `single-seat`. If none does, tell the human.
3. Each seat is a fresh `delegate_task` with `role:"review"`, `isolation:"worktree"`, and `clientRequestId: "NNNN-planreview-rN-a"` or `-b`. The seats don't see each other's findings in the same round. Brief:
   ```
   You are a reviewer. Do not edit files or call GBrain. Run `git switch --detach <commit>` and check that `git rev-parse HEAD:<plan path>` is <blob sha>.
   Review the plan at <plan path> against the spec at <spec path>: scope, dependencies, acceptance, and verification.
   Challenge scope too: what existing code already solves, the smallest set of changes that meets the acceptance criteria, work that could wait, and whether a plan touching more than 8 files or adding more than 2 services or modules needs that many.
   <swarms only: check disjoint Owns, hot-file ownership, shard size, dependency order, and the final integration task.>
   Earlier rounds: <findings and dispositions, or none>. Don't raise again anything already resolved.
   Bulletin: `git fetch <REMOTE>`, then `git show <REMOTE>/<MAIN>:<bulletin path>`. Missing means no notes.
   Lead thread: <lead thread id>. Don't wait for answers: settle what is unclear yourself and note it under Limitations.
   Give each finding a severity, evidence and a fix. Add Coverage and Limitations as in the `orch-review` skill §5, and the blob SHA you reviewed.
   `BLOCKED` (with `url=none`) is only for a review you couldn't do at all, such as a commit that won't check out. Give the reason above the line.
   End your final message with exactly this line: REVIEW NNNN verdict=<APPROVED|REVISE|BLOCKED> sha=<commit> url=none
   ```
4. Set the item row's Waiting on to `review <clientRequestId>`, naming both seats, and log each seat's launch (C). As they return, log each verdict with both vendors, the plan commit and blob SHA, and what you did about each finding. Then remove each seat's worktree and branch ("Safe removal"; `--safe` is the plan commit).
5. **Approval**: every seat returned `APPROVED` for the current plan blob. `BLOCKED` and failed runs never count. After an edit to the plan, every seat reviews the new blob. If you dispute a seat's findings and the blob didn't change, only that seat needs a fresh round, with your evidence. After 3 rounds without approval, take the open findings to the human.
6. Before B, check that `HEAD:<plan path>` is the approved blob and `git diff HEAD -- <plan path>` is empty. A spec edit since then that changes acceptance criteria, scope, or a contract also needs a fresh plan review. Log any other.

## B. Write dispatch handoffs, commit, and push
For every ready task (all its dependencies merged), write a handoff from the template with type `dispatch`, its branch, PR base, port, base commit, your own thread id (**Lead thread**) and the bulletin path. Under **Verify with**, map checks to the acceptance criteria. For a bug fix, put the regression test path in **Files you own**, or name the check that already fails. Copy each integrated check to its owner, with when it is due and whether that task's merge needs it.

For a consequential fix or risky behavior change, fill in the template's must-not-break check: one claim, the check that could disprove it, and the failure you expect on the broken base. A setup failure or unrelated assertion doesn't count.

**Rows.** An item of several tasks needs a row per task. On the first dispatch, and after a plan edit that adds a task, add every missing one by hand (a swarm's integration task too): status `planned`, the item's Autonomy, Waiting on `lead: delegate` if you're launching it and `deps: <blockers>` if not. A single-task item uses its item row. With each dispatch handoff, also fill the **Branch** and **Latest handoff** cells of its row by hand, because `orch-ledger` has no option for them.

**Commit and push** handoffs and rows together to `$MAIN`, because worktrees start from the commit. After adding task rows, run `orch-ledger set NNNN --status dispatched --waiting "deps: <task keys>"`.

## C. Delegate (T3 orchestration v2)
Choose and resolve each task's route as in `LEAD.md` §Routing. Make one `delegate_task` per task:
```json
{ "title": "K <short>", "role": "implementation", "isolation": "worktree", "mode": "async", "clientRequestId": "K-impl-r1",
  "target": { "providerInstanceId": "<route>", "model": "<route>", "options": { } }, "task": "<brief below>" }
```
Brief (keep it short: the handoff is the source of truth):
```
You are the implementer for K. Read AGENTS.md, then <handoff path>, and follow it exactly. Don't read the ledger or call GBrain.
Branch: if `git branch --show-current` is not orch/K-<slug>, run `git switch -c orch/K-<slug>`.
Bulletin: read it now and again before opening the PR, with `git fetch <REMOTE> && git show <REMOTE>/<MAIN>:<bulletin path>`. Missing means no notes yet.
Fill in "Receiver ack" first, then implement only within "Files you own".
For a bug fix, find the root cause and start from a failing test (`orch-fix` skill, "Debugging") before changing code.
If something is unclear, follow AGENTS.md §7 (assume and flag, or stop). To ask without stopping, send lead thread <lead thread id> one line with `t3_thread_send` and carry on with your default:
  QUESTION K: <question> | default: <what I will do> | blocks: <what waits on this>
Once the candidate Verify with checks pass, run the self-check (`orch-review` skill §2, "Correctness and breakage") on your full diff, then the `orch-deslop` skill. Skills are in `~/.claude/skills/<name>/SKILL.md` or `~/.codex/skills`. Apply the prose rules to the return handoff and PR body.
Fill the template's Return section in …--<you>-to-lead.md: proof for each criterion, `Self-check: <n> found and fixed`, and each `Assumed: <choice> — <why>`. Missing pre-merge proof means partial. Commit the handoff, then
  git push -u <REMOTE> orch/K-<slug>
  gh pr create --draft --base <PR base> --head orch/K-<slug> --title "K: <title>" --body "<links to spec, plan, both handoffs; proof summary and outstanding checks>"
Leave the PR in draft. The lead handles readiness and CI labels. Don't watch or poll the PR.
Final message: branch and worktree path (`git rev-parse --show-toplevel`), then exactly this as the last line:
RESULT K outcome=<done|partial|blocked> pr=<url|none> head=<sha> handoff=<path> assumptions=<n>
```
If the call fails or its response is lost, check `task_status` or `t3_thread_list` first, then retry with the **same** `clientRequestId`.

Use `t3_thread_launch` **only when the human explicitly asks** for a separate thread, with `workspaceStrategy: {type:"worktree", baseRef:"$MAIN", branch:"orch/K-<slug>", startFromOrigin:false}` and the brief as `message`.

**Launch every ready task in this one turn** (a swarm: up to `SWARM_MAX`). Record each:
```bash
orch-ledger set <K> --status dispatched --waiting "child <clientRequestId>" --log "<taskId>, thread <childThreadId>, <model id>, <vendor>; worktree <path>, started on <t3/… branch>"
```
The gate needs the implementer's thread and vendor from this line, fix rounds the thread, and cleanup the path and branch, for reviewers too. If the delegate result lacks them, try `t3_worktree_list` with the child's `threadId`. Failing that, log `worktree unknown`, keep it and report it. Run the end-of-turn audit (H), then **end the turn.** Don't poll: completion wakes you.

**A `QUESTION` line** doesn't stop the child. Reply with `t3_thread_send` to its `childThreadId` only when its default is wrong. Take it to the human only if it is theirs to decide. If siblings need the answer, add it to the bulletin (`LEAD.md` §Ledger rules).

## D. On completion
1. **Read the `RESULT` line first**: `outcome`, `pr`, `head`, `handoff`, `assumptions`. If it is missing or malformed, take the facts from the message and `git ls-remote $REMOTE <the PR's headRefName, or orch/K-<slug>>`. Then read the return handoff **at that head** (`git show <sha>:<handoff>`), not by branch name. If it has something siblings need, add it to the bulletin.
2. **Act on the outcome.**
   - **`blocked`** (maybe no PR yet): answer the questions yourself, or run `orch-ledger set <K> --status blocked --waiting "human: <question>"` and ask. Write the answers in a handoff on `$MAIN`, then commit and push it. **Resume the same implementer** (see below) with: "Answers are in `git show <sha>:<path>`. Continue the original handoff."
   - **`done` or `partial` with a PR**: call **`link_pull_request`** with the PR URL and go straight to E in the same turn. Size the PR, start its reviews, then record it all in one call (for two, name both in Waiting on and log both):
     ```bash
     orch-ledger set <K> --status in-review --pr <url> --waiting "review <clientRequestId>" --log "<head sha>, <local branch>, <assumptions> assumed; <tier> review <taskId>, thread <childThreadId>, <model id>, <vendor>; worktree <path>, started on <t3/… branch>"
     ```
   - **`done` or `partial` with `pr=none`**: resume the implementer to push and open the PR.

### Resuming an implementer (blocked answers and fix rounds)
Send the follow-up with `t3_thread_send` to the logged `childThreadId`. Then run `orch-ledger set <K> --status <status> --waiting "child <clientRequestId>" --log "<why, and any new task ID>"`, with status `dispatched` after a blocked answer and `changes-requested` for a fix round.

If the child thread is gone, make a fresh `delegate_task` with `isolation:"worktree"` (replacement round `rN`). `<head>` is the PR's `headRefName` (`gh pr view <n> --json baseRefName,headRefName`), or the handoff's branch before there is a PR. The start point is `$REMOTE/<head>` if that branch was pushed (`git ls-remote $REMOTE <head>`), otherwise the last head SHA in the ledger.

Its brief names the PR base and `<head>`, and says: `git fetch $REMOTE`, then `git switch -c <local> --no-track <start point>`. `<local>` is `<head>-rN`, or `orch/K-<slug>-rN` if `<head>` isn't an `orch/` branch. It then reads the answers or review with `git show <sha>:<path>` (put both in the brief), works, runs `git push $REMOTE HEAD:<head>`, opens the draft PR if there is none, and ends with the same `RESULT` line. Log `<local>`. The PR branch stays `<head>`.

## E. Review rounds (on the PR)
Pick the tier and the route from `LEAD.md` §Review routing and tiers, and log the tier. If no eligible reviewer resolves, tell the human.

**1. Size.** Write the gate's input to a file outside the checkout and keep it current until the merge. If lost, rebuild it from the log or `input` in the PR's gate comment. `reviews` starts as `[]` and `humanApproval` as `null`.
```json
{"key": "<K>", "kind": "<planned|quick|adopted>", "autonomy": "<gated|item|e2e>", "implementer": {"vendor": "<vendor>", "thread": "<childThreadId>"},
 "group": [], "splitFrom": null, "unrelated": [], "justification": null,
 "reviews": [{"round": <N>, "seat": "<a|b>", "coverage": "<full|delta>", "thread": "<childThreadId>", "vendor": "<vendor>", "sha": "<full sha>", "url": "<review url>"}],
 "humanApproval": {"source": "<thread, or [mybuddy #id]>", "quote": "<their exact words>", "pr": <n>, "sha": "<full sha>"}}
```
- `kind` follows the row's title: `[quick]` is `quick`, `[pr]` is `adopted`, the rest `planned`. `autonomy` is the lower of row and spec header, or `gated` if not `planned`. `implementer` is `null` if an adopted PR's author is unknown.
- `group`: the tasks this one only works with (the plan's **Stands alone** lines), as `{"task": "T2", "pr": 41}`. That task's own row must name the same PR. Without a PR yet: `{"task": "T2", "pr": null, "lines": <estimate>}`.
- `splitFrom`: the PR number or branch this was split from after it hit a limit, written the same in every part.

Then run `orch-gate size <n> --input <input file>`. `reviewsNeeded` is the number of seats, and `size.related` lists the other PRs in the total.

**2. Delegate.** Each round is a **new** `delegate_task` per seat: `role:"review"`, `isolation:"worktree"`, `clientRequestId: "K-review-rN-<a|b>"`. A single review is seat `a`. For two, start both in one turn, from two vendors that aren't the implementer's. Neither sees the other's findings until both have returned, and a seat added later isn't told them. A seat's first round is `full`. Later ones are `delta` if that vendor has already read the whole PR, otherwise `full`. Every seat you have used reviews every new head. `<head ref>` is the PR's `headRefName`, or `refs/pull/<n>/head` for a fork or a branch that isn't on `$REMOTE`. Brief:
```
You are the reviewer for K, round <N>, seat <a|b>. Tier: <light|standard|high>. Do not edit files, read the ledger or call GBrain.
<two seats only: This is one of two reviews of this head, so work blind.>
PR <url>, base branch <PR base>, head <full sha>. Run `git fetch <REMOTE> <MAIN> <PR base> <head ref> && git switch --detach <full sha>`, then check `git rev-parse HEAD` is that SHA. Diff against <REMOTE>/<PR base>.
Read the `orch-review` skill (in `~/.claude/skills` or `~/.codex/skills`) and follow it at that tier.
Review against <spec>, <plan task>, <dispatch handoff>, and the bulletin (`git show <REMOTE>/<MAIN>:<bulletin path>`; missing means no notes).
Return handoff: <path>. Open it only when the skill says so.
Coverage: <full|delta>. Previously reviewed SHA: <full sha, or none>. Earlier rounds covered: <round, seat, SHA and full or delta for each, or none>.
Open findings: <ID, class, text, the implementer's reply, and my evidence for any class I dispute, or none>. Already closed: <IDs, or none>.
Related PRs, counted in the size: <size.related, or none>. Mark a `quick` one that has nothing to do with this PR as `Unrelated:`.
Recover: <URLs of reviews that can't be parsed, or none>.
Review routing: <implementer and reviewer vendors, and any limitation to record>.
Lead thread: <lead thread id>. Don't wait for answers: settle what is unclear yourself and note it under Limitations.
`BLOCKED` (with `url=none`) is only for a review you couldn't do at all, such as a commit that won't check out. Give the reason above the line.
End your final message with exactly this line:
REVIEW K verdict=<approve|changes-requested|BLOCKED> sha=<full sha> url=<review url|none>
```

**3. When it returns.** A verdict counts only for the SHA you asked for. Log each posted review in its own call, exactly like this, because the gate reads it (while the other seat is out, wait on `review <its clientRequestId>` instead):
```bash
orch-ledger set <K> --waiting "lead: run the gate" --log "review: round=<N> seat=<a|b> coverage=<full|delta>, thread <childThreadId>, <vendor>, sha=<full sha>, <review url>"
```
Add the same facts to `reviews`, and `{"pr": <n>, "url": "<review url>"}` to `unrelated` for each `Unrelated:` line. When every seat approves the head, go to step 4. Whatever the verdict, remove that reviewer's logged worktree and starting branch ("Safe removal"; `--safe` is the reviewed SHA), **never the implementer's** (`LEAD.md` §Autonomy).
- **`changes-requested`**: resume the implementer (D) with the PR URL, the reviewed SHA, the open findings by ID, and "Use the `orch-fix` skill". See `LEAD.md` "Findings" for which to fix and for a stop sign.
- **You dispute a class**: put your evidence in the next brief, and that reviewer settles it. If you dispute every open blocker, start that round now, on the same head.
- **A review that can't be parsed**, a bot's included, blocks the PR. Put its URL under `Recover:` in the next brief. That reviewer can't be its author or the implementer. Paired reviews skip recovery, so give it to seat `a` in a further round of its own, without the paired line.
- **`BLOCKED`, a failed run or no verdict** isn't a round. Fix the cause and start it again with a new `clientRequestId`. Twice for the same cause: `human: <cause>`.
- **3 rounds without approval**: stop at `human: review escalation`. For a technical deadlock, first get one read-only opinion on the extra review route, then give the human both positions as A and B, without saying which is yours.

**4. Run the gate** as soon as the reviews approve, even if CI hasn't started, and before you ask the human or set the row. Above 500 lines, first fill in `justification`: why the PR can't be smaller and why it is safe. Then run `orch-gate check <n> --input <input file>`.

| `outcome` | Do this next |
|---|---|
| `allowed` | `orch-ledger set <K> --status ready --waiting "lead: merge" --log "gate allowed at <full sha>"`, then F in the same turn. |
| `human` or `stopped` | `orch-ledger set <K> --status ready --waiting "human: approve merge of <PR url>" --log "gate <outcome> at <full sha>, would be <would>: <reason codes>"`, then ask. |
| `not-ready`, with only `checks-pending` to fix (limits the human approved may be listed too) | Set the row to `ready` at `lead: merge` and go to F step 2. |
| `not-ready` for anything else | Fix each reason, then run it again. `review-stale` needs a new round, `reviews-needed` another seat, `checks-failed` a fix round. |
| `refused` or `error` | Nothing was decided. Fix what `error` names. |

**Ask the human** with the PR link, what the gate would decide at stage `full` (`would`), each reason in plain words, size, door, risk, tests, outstanding checks, and your recommendation. At stage `shadow` every merge comes this way. When they approve, fill in `humanApproval` and run the gate again. It holds for this head only (`LEAD.md` §Human approval).

## F. Merge
Merge in the plan's merge order, one `orch-merge` at a time. Into `$MAIN` you need the gate's `allowed` for the current head. A swarm shard doesn't use the gate: it needs an `approve` for the current head, no open blocker, and the swarm's logged acceptance.

1. **Look before paying for CI**: `gh pr view <n> --json state,mergeable,headRefOid,isDraft,labels,baseRefName`. Another head or a conflict: act on `head-moved` or `conflict` in step 4. Already merged at the reviewed SHA: step 3 finishes the job. Merged at another SHA: nobody reviewed it, so set Waiting on to `human: <what landed>`.
2. **Start CI once per reviewed revision**, and only when the gate says `allowed` or lacks nothing but checks. The policy is `REQUIRED_CHECKS` on the main branch (`[]`: no CI; `null` or no key: at least one must report, and all must pass). First look for runs on this SHA, including ones a push started: reuse passes, and take pending or failed ones to step 4.
   - **Draft**: mark it ready (`gh pr ready <n>`), CI or not: a draft can't merge. If that starts CI, stop there.
   - **Opt-in CI**: once the PR is ready and its head unchanged, add `run-ci` if both the label and a qualifying run are absent. Labelling a draft first can pay for the same jobs twice. Never toggle it to retry.
   - **Labelled draft whose CI passed**: log its SHA and link, and remove your label before marking ready if the repo accepts that run.
3. **Run the merge**, which asks the gate again, verifies the main branch and cleans up after the implementer. If the gate's last answer was `not-ready`, run `orch-gate check` (E) again once the checks finish, because `orch-merge` goes by that record.
   ```bash
   orch-merge <n> --sha <full reviewed sha> --verify "<command>"   # one --verify per candidate command in the handoff's Verify with
   ```
   - `VERIFY_CMD` runs anyway. Leave out broken-case setup and manual checks. Only for the item's last PR into `$MAIN`, add the plan's whole-item verification.
   - A swarm shard adds `--base orch/NNNN-int` and needs at least one `--verify`. `VERIFY_CMD` doesn't run and no check has to report, but a pending or failed one still stops the merge.
   - **Never end the turn with a merge in flight.** If verify is slow, run it in the background with its output in a file and wait in short calls (`timeout 500 tail --pid=<pid> -f /dev/null`). Push nothing to its base meanwhile, ledger updates included, or it verifies again.
4. **Act on the outcome.** Only `merged` closes the task. *Send back* means: resume the implementer (D, status `changes-requested`) with the evidence and "Use the `orch-fix` skill". Its new head goes through E first.

   | `outcome` | Do this next |
   |---|---|
   | `merged` | PR into `$MAIN`: step 5. Swarm shard: `orch-swarm` "Merge in approval order", with no whole-item verification and no close. |
   | `gate-human`, `gate-refused` | Nothing was merged. Run `orch-gate check` again and act on its answer (E step 4). For `band-changed`, run `orch-gate size` first and add the seat it now needs. |
   | `head-moved` | Go to E for a fresh round of `evidence.head`, with the old SHA as the previously reviewed one. |
   | `conflict` | Send back with the paths in `evidence.conflicts` (or `evidence.reason` when only GitHub sees it) and the PR base to merge in. |
   | `checks-pending` | With checks in `evidence.pending`, set Waiting on to `ci`, call `watch_pull_request`, and end the turn. On wake, go back to step 1 without triggering CI again. With only `evidence.reason`, run step 3 again. |
   | `checks-failed` | Send back with the names and links in `evidence.failed`. |
   | `checks-missing` | A draft, or CI that never started: step 2. A branch GitHub wants updated: `gh pr update-branch <n>`, then E. A check that this repo never runs or skips by design: `human: CI policy`, with the `REQUIRED_CHECKS` you recommend. A skipped or absent check is never a pass. |
   | `checks-missing`, and `evidence.reason` says GitHub blocks the merge | Find what it wants with `gh pr view <n> --json reviewDecision,mergeStateStatus,statusCheckRollup` and `gh api repos/{owner}/{repo}/rules/branches/<base>` (or `…/branches/<base>/protection`). A required check that is running: as `checks-pending`. Anything else: `human: <requirement and who can meet it>`. |
   | `verify-failed` | Send back with `evidence.command` and `evidence.output`. If `evidence.step` is `setup` and `WORKTREE_SETUP` itself is broken, fix it in `.ph-orch.json` on `$MAIN` (for a shard also `orch-swarm`, "Repair `WORKTREE_SETUP`"), push, and run step 3 again. |
   | `main-verify-failed` | **It is merged**, and the main branch fails (`evidence.step`, `evidence.output`). Merge nothing else. For step `fast-forward` or `policy`, fix your checkout or `.ph-orch.json`. Otherwise run, in this turn, `orch-ledger set <K> --status merged --waiting "human: <MAIN> fails verify after <PR url>"`, start the revert PR (Q) and tell the human. Once `$MAIN` passes, run step 3 again to finish. Only the human clears the stop (`LEAD.md` §Stops). |
   | `refused`, or `error` with `merged: false` | Nothing was merged. Fix what `error` names and run step 3 again. |
   | `error` otherwise | `merged: true`: run step 3 again to finish. `"unknown"`: go back to step 1 first. If it landed on another base or at another head, set Waiting on to `human: <what landed>`. |

5. **Verify the item on main, then close.** Only for a PR into `$MAIN`. For the item's last one, run the plan's whole-item verification in your updated main checkout if it differs from `VERIFY_CMD`. If it fails, act as for `main-verify-failed` and don't close.

   Then call `unwatch_pull_request` if you watched it, report each path in `kept` with its reason, and fix a `WORKTREE_SETUP` named in `evidence.setupSkipped`. File the PR's `cleanup` findings (`orch-sweep` "Cleanup table"), set the handoffs to `closed`, commit and push, write back to GBrain (G), and close.

   **Close in this order**, so an interruption leaves a row that `orch-sweep` picks up. If the PR's head is `orch/NNNN-int`, first apply the final-PR test in `orch-swarm` "Final PR": a swarm's final PR closes with step 4 there instead. For the last open task of several, first run `orch-ledger set NNNN --waiting "lead: close"` on the item row. Then close the task:
   ```bash
   orch-ledger set <K> --status closed --gbrain "<slugs>|none|pending" --log "<PR url> merged; candidate: <commands>; <MAIN>: <last evidence.verified entry, item verification>; still pending: <rollout checks, or none>; kept: <paths, or none>"
   ```
   After the last task, close `NNNN` the same way, with the item's slugs. If that can't happen this turn, set `--status merged --waiting "lead: close"`.
6. Dispatch every task that's now unblocked, in this turn (B).

## G. GBrain write-back (lead only)
Write what `LEAD.md` §GBrain lists, then close the row with the page slugs. For a task that isn't the item's last, `none` is right unless it taught something on its own. To settle a row closed as `pending`, write the pages and run `orch-ledger set <K> --gbrain "<slugs>"`.

## Q. Quick lane (small fixes)
Use it for one small concern that needs no spec: a bug fix, a typo, a failing test, a small follow-up, or an accepted cleanup run for one module. Use the normal lane (a `proposed` row for the human) for anything in `LEAD.md` §Tripwires, any schema or dependency change, a design choice, or more than one concern.

1. **Row.**
   - **The item already has one** (for example its spec session sent `quick NNNN: …`): keep its row and key, and mark its title `[quick]` by hand.
   - **No row**: add one with the next `NNNN`, title `[quick] <title>`, status `dispatched` and Waiting on `lead: delegate`.
2. Write a handoff of type `quick`: only Goal, Files you own, Acceptance criteria and **Verify with** (as in B), plus the header fields C's brief needs. Commit and push it with the row edit.
3. For a reused row, run `orch-ledger set NNNN --status dispatched --waiting "lead: delegate" --log "<why it went quick>"`. Add `--autonomy gated` if the row had a higher level. Then remove any spec session's worktree and its `spec/NNNN-<slug>` branch, local and remote ("Safe removal"; `--safe` is `$REMOTE/$MAIN`).
4. Delegate it as in C, together with any other ready work. From there it's the normal path: D (draft PR) → E (review, `light` when `LEAD.md` allows it, then the gate) → F → G with `none` if there's nothing worth remembering.

**Revert PR.** When a merge makes `$MAIN` fail verify, dispatch the revert in the same turn, before you hear from the human. It takes this lane whatever it touches, titled `[quick] revert <title>`. The handoff says to revert `<mergeCommit>` and nothing else, with `Reverts: #<n>` on a line of its own in the PR body. It goes through E like any PR, and the human approves that one merge (`LEAD.md` §Stops).

## H. Before ending your turn or reporting
1. Reread the human's latest request and the ledger. No Active row may wait on `lead…`, except `blocked` and `parked` ones. If one does, do it now (dispatch, review, merge, close).
2. Everything the human asked for is done, in a ledger row, or answered. Report with counts just re-measured from the ledger and `gh pr list`: done this turn, in flight (and who it's waiting on), blocked or waiting on the human. List each `Assumed:` line from the return handoffs and each worktree or branch that was kept.
3. Harvest suggestions: copy `note` findings and return handoffs' Follow-ups worth keeping into the ledger's Suggestions table, skipping existing and declined ones, and push it. Close with up to 3 next steps (`LEAD.md` §Autonomy).

## Safe removal
For a review or spec worktree, or a leftover (`orch-sweep` §5). Identify it by the path and branch in the ledger log, or by its own `orch/` or `spec/` branch, never by SHA. One call per worktree:
```bash
orch-cleanup --safe <sha>|$REMOTE/$MAIN [--worktree <path>] [--branch <name>]… [--remote-branch <name>]…
```
- `--safe` is a full SHA, or exactly `$REMOTE/$MAIN`. It, or the live `$REMOTE/$MAIN`, must already contain the work. A SHA outside `$REMOTE/$MAIN` must also stay reachable from a ref here that the call doesn't delete.
- `--remote-branch` is only for work in `$REMOTE/$MAIN`, which a squash or rebase merge isn't.
- With `--worktree`, name the logged starting branch as a `--branch`. If the worktree is already gone, leave it out.
- It stops at the first thing it can't prove safe, still with exit 0. Report each entry in `kept` with its reason. `doesn't exist` and `absent` need no action.
- `refused`: nothing changed. `error`: `removed` lists what went first.

Never add `--force` or `rm` a worktree, or delete by hand what the script kept. Keep anything you can't identify.

## Ledger discipline
`LEAD.md` §Ledger rules lists the Waiting on values. Every status change is one `orch-ledger set`, with `--waiting` unless it closes the row.
- After `--waiting "human: …"`, also ask in the thread unless `notify` is `sent`. `mybuddy` is fine: it sends its own alert.
- Edit by hand only what the script has no option for: a new row, a title or other cell, a suggestion. **Commit and push that before the next `orch-ledger` call**, which refuses until you do.
- `refused`, or `error` with `pushed: false`: nothing changed. Fix what `error` names and repeat the call. With `pushed: "unknown"`, look for `commit` on the remote first: `git fetch $REMOTE $MAIN && git merge-base --is-ancestor <commit> $REMOTE/$MAIN`. If it landed, don't repeat the update. With `pushed: true`, the update is done.
