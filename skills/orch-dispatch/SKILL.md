---
name: orch-dispatch
description: Lead-only playbook (Claude or Codex). Dispatch the planned tasks of a work item (NNNN) to implementers in isolated T3 worktrees, have them open PRs, review, gate, merge, and write back to GBrain. Also the quick lane for small fixes. Use on "/orch-dispatch NNNN", "$orch-dispatch NNNN", "dispatch 0007", "quick fix", "fix this small thing", "send the plan to codex/claude", "kick off implementation", "review 0007", "merge 0007".
---

# orch-dispatch

**Precondition**: you are the lead, in the main checkout on the main branch, and `AGENTS.md` has a `ph-orch:begin` block (if not, run `orch-init` first). Read `AGENTS.md`, `<DOCS>/LEAD.md`, `.ph-orch.json`, the ledger, and the spec and plan for NNNN.

**Scripts**: `orch-ledger`, `orch-gate`, `orch-merge` and `orch-cleanup` run in your main checkout and print one JSON object. Act on its `outcome`, and read `error` and `warning`. Not on PATH: run the kit's `install.sh`.

Naming:
- **Task key** `K` = `NNNN` for a single-task item, or `NNNN-tN` when there are several tasks
- **Item row** `NNNN`: from the spec until the item's last task closes. If it's missing, add it by hand, commit and push first
- **Branch** `orch/K-<slug>` · **PR title** `K: <title>` · **PR base** `$MAIN`, or `orch/NNNN-int` for a swarm shard
- **Port** `PORT_BASE + NNNN*10 + N` · **Bulletin** `<DOCS>/handoffs/NNNN-notes.md`

Shell variables: `MAIN=$(jq -r .MAIN_BRANCH .ph-orch.json); REMOTE=$(jq -r .REMOTE .ph-orch.json)`.

## A. Pre-flight
1. **Autonomy**: if the item row and the spec header differ, first follow "Levels that differ" in `LEAD.md` §Autonomy.
2. The spec is `approved` with no open questions. Each plan task declares **Owns**, **Acceptance**, **Verify**, **Depends on** and **Stands alone**. Below autonomy `e2e`, the human has approved the plan.
3. Parallel tasks' **Owns** globs don't overlap. If they do, run them in turn or fix the plan.
4. `git status` is clean except for docs you're about to commit. Run `git pull --ff-only $REMOTE $MAIN`. `git rev-parse HEAD` is then the "Base commit".
5. **GBrain**: search it once (`LEAD.md` §GBrain) and put what matters, with page names, under "Known gotchas" in each handoff.
6. If an unresolved assumption could invalidate the plan, test the smallest in-scope slice that could disprove it before dispatching dependent work. Record the result and adjust the plan. If the test needs code, make it a scoped first task.
7. For an important boundary between tasks, name one owner for an integrated check (best the task that depends on the other side), when it can run, and the failure or recovery it covers. For stateful behavior, name the transitions, end state and invariants.
8. If 6 or more tasks can run in parallel, check the criteria in `orch-swarm`. If they hold and the human hasn't chosen, start or suggest it as `LEAD.md` §Autonomy allows. A suggestion sets the item row to `human: swarm choice`.

### Plan review
Required at every autonomy level for swarms and for plans touching schema or migrations, auth or secrets, payments, public APIs, concurrency, or data deletion. Otherwise optional.
1. Commit and push the approved spec and plan. Record `git rev-parse HEAD` and the plan's blob SHA (`git rev-parse HEAD:<plan path>`).
2. **Seats.** Resolve two reviewers from two vendors, neither the plan author's (`LEAD.md` §Review routing and tiers). The extra review route is the second seat. Start both in one turn. One is enough if only one resolves: log `single-seat`. If none does, tell the human.
3. Each seat is a fresh `delegate_task` with `role:"review"`, `isolation:"worktree"`, and `clientRequestId: "NNNN-planreview-rN-a"` or `-b`. Seats don't see each other's findings in the same round. Brief:
   ```
   You are a reviewer. Do not edit files or call GBrain. Run `git switch --detach <commit>` and check that `git rev-parse HEAD:<plan path>` is <blob sha>.
   Review the plan at <plan path> against the spec at <spec path>: scope, dependencies, acceptance, and verification.
   Challenge scope too: what existing code already solves, the smallest change that meets the acceptance criteria, work that could wait, and whether more than 8 files or 2 new services or modules are needed.
   <swarms only: check disjoint Owns, hot-file ownership, shard size, dependency order, and the final integration task.>
   Earlier rounds: <findings and dispositions, or none>. Don't raise again anything already resolved.
   Bulletin: `git fetch <REMOTE>`, then `git show <REMOTE>/<MAIN>:<bulletin path>`. Missing means no notes.
   Lead thread: <lead thread id>. Don't wait for answers: settle what is unclear yourself and note it under Limitations.
   Give each finding a severity, evidence and a fix. Add Coverage and Limitations as in the `orch-review` skill §5, and the blob SHA you reviewed.
   `BLOCKED` (with `url=none`) is only for a review you couldn't do at all, such as a commit that won't check out. Give the reason above the line.
   End your final message with exactly this line: REVIEW NNNN verdict=<APPROVED|REVISE|BLOCKED> sha=<commit> url=none
   ```
4. Set the item row's Waiting on to `review <clientRequestId>`, naming both seats, and log each seat's launch (C). As they return, log each verdict with both vendors, the plan commit and blob SHA, and what you did about each finding. Then remove its worktree and branch ("Safe removal"; `--safe` is the plan commit).
5. **Approval**: every seat returned `APPROVED` for the current plan blob. `BLOCKED` and failed runs never count. After a plan edit, every seat reviews the new blob. If you only dispute a seat's findings, only that seat needs a fresh round, with your evidence. After 3 rounds without approval, take the open findings to the human.
6. Before B, check that `HEAD:<plan path>` is the approved blob and `git diff HEAD -- <plan path>` is empty. A spec edit since then that changes acceptance criteria, scope, or a contract also needs a fresh plan review. Log any other.

## B. Write dispatch handoffs, commit, and push
For every ready task (all its dependencies merged), write a handoff from the template: type `dispatch`, branch, PR base, port, base commit, your own thread id (**Lead thread**) and the bulletin path. Under **Verify with**, map checks to the acceptance criteria. For a bug fix, put the regression test path in **Files you own**, or name the check that already fails. Copy each integrated check to its owner, with when it is due and whether that task's merge needs it.

For a consequential fix or risky behavior change, fill in the template's must-not-break check: one claim, the check that could disprove it, and the failure you expect on the broken base, not a setup failure or unrelated assertion.

**Rows.** An item of several tasks needs a row per task. On the first dispatch, and after a plan edit that adds a task, add every missing one by hand (a swarm's integration task too): status `planned`, the item's Autonomy, Waiting on `lead: delegate` if you're launching it, else `deps: <blockers>`. A single-task item uses its item row. With each dispatch handoff, also fill the **Branch** and **Latest handoff** cells of its row by hand.

**Commit and push** handoffs and rows together to `$MAIN`: worktrees start from the commit. After adding task rows, run `orch-ledger set NNNN --status dispatched --waiting "deps: <task keys>"`.

## C. Delegate (T3 orchestration v2)
Choose and resolve each task's route as in `LEAD.md` §Routing. Make one `delegate_task` per task:
```json
{ "title": "K <short>", "role": "implementation", "isolation": "worktree", "mode": "async", "clientRequestId": "K-impl-r1",
  "target": { "providerInstanceId": "<route>", "model": "<route>", "options": { } }, "task": "<brief below>" }
```
Brief:
```
You are the implementer for K. Read AGENTS.md, then <handoff path>, and follow it exactly. Don't read the ledger or call GBrain.
Branch: if `git branch --show-current` is not orch/K-<slug>, run `git switch -c orch/K-<slug>`.
Bulletin: read it now and again before opening the PR, with `git fetch <REMOTE> && git show <REMOTE>/<MAIN>:<bulletin path>`. Missing means no notes yet.
Fill in "Receiver ack" first, then implement only within "Files you own".
For a bug fix, find the root cause and start from a failing test (`orch-fix` skill, "Debugging") before changing code.
If something is unclear, follow AGENTS.md §7 (assume and flag, or stop). To ask without stopping, send lead thread <lead thread id> one line with `t3_thread_send` and carry on with your default:
  QUESTION K: <question> | default: <what I will do> | blocks: <what waits on this>
Once the candidate Verify with checks pass, run the self-check (`orch-review` skill §2, "Correctness and breakage") on your full diff, then the `orch-deslop` skill. Apply its prose rules to the return handoff and PR body.
Fill the template's Return section in …--<you>-to-lead.md: proof for each criterion, `Self-check: <n> found and fixed`, and each `Assumed: <choice> — <why>`. Missing pre-merge proof means partial. Commit the handoff, then
  git push -u <REMOTE> orch/K-<slug>
  gh pr create --draft --base <PR base> --head orch/K-<slug> --title "K: <title>" --body "<links to spec, plan, both handoffs; proof summary and outstanding checks>"
Leave the PR in draft. The lead handles readiness and CI labels. Don't watch or poll the PR.
Final message: branch and worktree path (`git rev-parse --show-toplevel`), then exactly this as the last line:
RESULT K outcome=<done|partial|blocked> pr=<url|none> head=<sha> handoff=<path> assumptions=<n>
```
If the call fails or its response is lost, check `task_status` or `t3_thread_list`, then retry with the **same** `clientRequestId`.

Use `t3_thread_launch` **only when the human asks** for a separate thread: the brief as `message`, `workspaceStrategy: {type:"worktree", baseRef:"$MAIN", branch:"orch/K-<slug>", startFromOrigin:false}`.

**Launch every ready task in this turn** (a swarm: up to `SWARM_MAX`). Record each:
```bash
orch-ledger set <K> --status dispatched --waiting "child <clientRequestId>" --log "<taskId>, thread <childThreadId>, <model id>, <vendor>; worktree <path>, started on <t3/… branch>"
```
The gate needs the implementer's thread and vendor, fix rounds the thread, and cleanup the path and branch, for reviewers too. If the delegate result lacks a path, try `t3_worktree_list` with the child's `threadId`. Failing that, log `worktree unknown`, keep it and report it. Run the audit (H), then **end the turn**: completion wakes you.

**A `QUESTION` line** doesn't stop the child. Reply with `t3_thread_send` to its `childThreadId` only when its default is wrong. Ask the human only what is theirs to decide. If siblings need the answer, add it to the bulletin (`LEAD.md` §Ledger rules).

## D. On completion
1. **Read the `RESULT` line first**: `outcome`, `pr`, `head`, `handoff`, `assumptions`. If missing or malformed, take the facts from the message and `git ls-remote $REMOTE <the PR's headRefName, or orch/K-<slug>>`. Then read the return handoff, or the acknowledgement if it stopped before one, **at that head** (`git show <sha>:<handoff>`), not by branch name. Put what siblings need in the bulletin.
2. **Act on the outcome.**
   - **`blocked`** (maybe no PR yet): answer it yourself, or run `orch-ledger set <K> --status blocked --waiting "human: <question>"` and ask. Commit and push the answers in a handoff on `$MAIN`. **Resume the same implementer** (see below) with: "Answers are in `git show <sha>:<path>`. Continue the original handoff."
   - **`done` or `partial` with a PR**: call **`link_pull_request`** and `orch-ledger set <K> --pr <url>`, for every PR that has come back before you size one. Go straight to E in the same turn: size it, start its reviews, then record them in one call (for two, name both in Waiting on and log both):
     ```bash
     orch-ledger set <K> --status in-review --waiting "review <clientRequestId>" --log "<head sha>, <local branch>, <assumptions> assumed; <tier> review <taskId>, thread <childThreadId>, <model id>, <vendor>; worktree <path>, started on <t3/… branch>"
     ```
   - **`done` or `partial` with `pr=none`**: resume the implementer to push and open the PR.

### Resuming an implementer (blocked answers and fix rounds)
When there is a PR, confirm its `isCrossRepository` is the boolean `false` before resuming or replacing the implementer. For outside PRs, follow `orch-sweep` §2.

Send the follow-up with `t3_thread_send` to the logged `childThreadId`. Then run `orch-ledger set <K> --status <status> --waiting "child <clientRequestId>" --log "<why, and any new task ID>"`, with status `dispatched` after a blocked answer and `changes-requested` for a fix round.

If the child thread is gone, make a fresh `delegate_task` with `isolation:"worktree"` (round `rN`). `<head>` is the PR's `headRefName` (`gh pr view <n> --json baseRefName,headRefName`), or the handoff's branch before there is a PR. The start point is `$REMOTE/<head>` if that branch was pushed (`git ls-remote $REMOTE <head>`), otherwise the last head SHA in the ledger.

Its brief names the PR base and `<head>`, and says: `git fetch $REMOTE`, then `git switch -c <local> --no-track <start point>`. `<local>` is `<head>-rN`, or `orch/K-<slug>-rN` if `<head>` isn't an `orch/` branch. It then reads the answers or review with `git show <sha>:<path>` (put both in the brief), works, runs `git push $REMOTE HEAD:<head>`, opens the draft PR if there is none, and ends with the same `RESULT` line. Record it as in C, with `<local>`.

## E. Review rounds (on the PR)
Confirm the PR's `isCrossRepository` is the boolean `false` before sizing it or dispatching a review. For outside PRs, follow `orch-sweep` §2.

Pick the tier and the route from `LEAD.md` §Review routing and tiers, and log the tier. If no eligible reviewer resolves, tell the human.

**1. Size.** Keep the gate's input in a file outside the checkout, current until the merge. If lost, rebuild it from the log or `input` in the PR's gate comment. `reviews` starts as `[]`, `humanApproval` as `null`.
```json
{"key": "<K>", "kind": "<planned|quick|adopted>", "autonomy": "<gated|item|e2e>", "implementer": {"vendor": "<vendor>", "thread": "<childThreadId>"},
 "group": [], "splitFrom": null, "unrelated": [], "justification": null,
 "reviews": [{"round": <N>, "seat": "<a|b>", "coverage": "<full|delta>", "thread": "<childThreadId>", "vendor": "<vendor>", "sha": "<full sha>", "url": "<review url>"}],
 "humanApproval": {"source": "thread", "quote": "<their exact words>", "pr": <n>, "sha": "<full sha>"}}
```
- For `humanApproval.source`, use the literal word `thread` or the Mybuddy marker, for example `[mybuddy #id]`.
- `kind` follows the row's title: `[quick]` is `quick`, `[pr]` is `adopted`, the rest `planned`. `autonomy` is the lower of row and spec header, or `gated` if not `planned`. `implementer` is `null` if an adopted PR's author is unknown.
- **More than one vendor wrote it** (a replacement, a swarm's tasks): `implementer` is the latest thread with vendor `unknown`, so the human decides. First log it under the input's `key`: `orch-ledger set <K> --log "implementer: thread <childThreadId>, unknown; written by <vendors>"`. Prefer reviewers from other vendors.
- `group`: the tasks this one only works with (the plan's **Stands alone** lines), as `{"task": "T2", "pr": 41}`. Its own row must name that PR first (D). No PR yet: `{"task": "T2", "pr": null, "lines": <estimate>}`.
- `splitFrom`: the PR number or branch this was split from after hitting a limit, the same in every part.

Then run `orch-gate size <n> --input <input file>`. `reviewsNeeded` is the number of seats, and `size.related` lists the other PRs in the total.

**2. Delegate.** Each round is a **new** `delegate_task` per seat: `role:"review"`, `isolation:"worktree"`, `clientRequestId: "K-review-rN-<a|b>"`. A single review is seat `a`. For two, start both in one turn, from two vendors that aren't the implementer's. If only one such vendor resolves, start two sessions on it, and the gate asks the human. Neither sees the other's findings until both return, and a seat added later isn't told them. A round is `full` until that seat has a parsed review and its vendor has read the whole PR, then `delta`. Every seat you have used reviews every new head. `<head ref>` is the PR's `headRefName`. Brief:
```
You are the reviewer for K, round <N>, seat <a|b>. Tier: <light|standard|high>. Do not edit files, read the ledger or call GBrain.
<two seats only: This is one of two reviews of this head, so work blind.>
PR <url>, base branch <PR base>, head <full sha>. Run `git fetch <REMOTE> <MAIN> <PR base> <head ref> && git switch --detach <full sha>`, then check `git rev-parse HEAD` is that SHA. Diff against <REMOTE>/<PR base>.
Read the `orch-review` skill and follow it at that tier. Rate the whole PR on all five lines: `Door:`, `Risk:`, `Tests:`, `Scope:`, `Protected:`.
<from round 2: Raise only a blocker that isn't fixed, something the fix broke, or a new blocker. Everything else is `cleanup`.>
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

**3. When it returns.** A verdict counts only for the SHA you asked for. Log each posted review in its own call, exactly like this (while the other seat is out, wait on `review <its clientRequestId>`):
```bash
orch-ledger set <K> --waiting "lead: run the gate" --log "review: round=<N> seat=<a|b> coverage=<full|delta>, thread <childThreadId>, <vendor>, sha=<full sha>, <review url>"
```
If the review parses, add the same facts to `reviews`, and `{"pr": <n>, "url": "<review url>"}` to `unrelated` for each `Unrelated:` line. After any new commit, empty `unrelated` until an approval of the new head repeats the line. When every seat approves the head, go to step 4. After any verdict, remove that reviewer's logged worktree and starting branch ("Safe removal"; `--safe` is the reviewed SHA), **never the implementer's** (`LEAD.md` §Autonomy).
- **`changes-requested`**: resume the implementer (D) with the PR URL, reviewed SHA, open findings by ID, and "Use the `orch-fix` skill". `LEAD.md` "Findings" says which to fix, and what a stop sign means.
- **You dispute a class**: the next reviewer settles it, on the evidence in your brief. If you dispute every open blocker, start that round now, on the same head.
- **A review that can't be parsed**, a bot's or a v13 `changes-requested` in prose included, blocks the PR. Leave it on GitHub and in the log, but out of `reviews`, and put its URL under `Recover:` in the next brief, to anyone but its author or the implementer. Paired reviews skip recovery: give it to seat `a` in a further round of its own, without the paired line.
- **`BLOCKED`, a failed run or no verdict** isn't a round. Fix the cause and start again with a new `clientRequestId`. Twice for one cause: `human: <cause>`.
- **3 rounds without approval**: stop at `human: review escalation`. For a technical deadlock, first get one read-only opinion on the extra review route (a vendor not yet involved, if any). Then give the human both positions as A and B with evidence, without model names or which is yours.

**4. Run the gate** once the reviews approve, even before CI, and before you ask the human or set the row. Above 500 lines, first fill in `justification`: why it can't be smaller and why it is safe. Then run `orch-gate check <n> --input <input file>` on its own. A non-zero exit is normal here (for example, `human` exits 2). Read the JSON `outcome` before taking the next step.

| `outcome` | Do this next |
|---|---|
| `allowed` | A revert PR: ask the human first (Q). Otherwise `orch-ledger set <K> --status ready --waiting "lead: merge" --log "gate allowed at <full sha>"`, then F in the same turn. |
| `human` or `stopped` | `orch-ledger set <K> --status ready --waiting "human: approve merge of <PR url>" --log "gate <outcome> at <full sha>, would be <would>: <reason codes>"`, then ask. |
| `not-ready`, with only `checks-pending` to fix (limits the human approved may be listed too) | Set the row to `ready` at `lead: merge`, then F step 1. |
| `not-ready` for anything else | Fix each reason, then run it again. `review-stale` needs a new round, `reviews-needed` another seat, `checks-failed` a fix round. |
| `refused` or `error` | Undecided. Fix what `error` names. |

**Ask the human** with the PR link, `would` (what the gate would decide at stage `full`), each reason in plain words, size, door, risk, tests, outstanding checks and your recommendation. When they approve, fill in `humanApproval` and run the gate again. It holds for this head only (`LEAD.md` §Human approval).

## F. Merge
Merge in the plan's order, one `orch-merge` at a time. Into `$MAIN` you need the gate's `allowed` for the current head. A swarm shard skips the gate and CI: look (step 1), mark it ready, then merge as in `orch-swarm` "Merge in approval order".

1. **Look before paying for CI**: `gh pr view <n> --json state,mergeable,headRefOid,isDraft,labels,baseRefName`. Another head or a conflict: act on `head-moved` or `conflict` in step 4. Already merged at the reviewed SHA: step 3 finishes the job. At another SHA, unreviewed: `human: <what landed>`.
2. **Start CI once per reviewed revision**, and only if the gate says `allowed` or lacks only checks. The policy is `REQUIRED_CHECKS` on the main branch (`[]`: no CI; `null` or no key: at least one must report, and all must pass). Read the workflow triggers, and look for this SHA's runs, also from a push: reuse passes, ignore skipped optional checks, and send pending and failed runs to step 4. For a skipped required check, start its trigger below first: step 4 only if it stays skipped.
   - **Draft**: mark it ready (`gh pr ready <n>`), CI or not. If CI starts, act on `checks-pending`.
   - **Opt-in CI**: once it is ready, on the same head, add `run-ci` if the label and an unskipped run are both absent, then act on `checks-pending`. Never toggle it to retry. Leave manual and local-only workflows alone.
   - **Labelled draft whose CI passed**: if ready would repeat it, log its SHA and link, and first remove the label, only if you added it, that is safe and the repo accepts that run.
3. **Run the merge**, which asks the gate again, verifies the main branch and cleans up after the implementer. After a `not-ready`, first run `orch-gate check` (E) again once the checks finish: `orch-merge` goes by that record.
   ```bash
   orch-merge <n> --sha <full reviewed sha> --verify "<command>"   # one --verify per candidate command in the handoff's Verify with
   ```
   - `VERIFY_CMD` runs anyway. Leave out broken-case setup and manual checks. The item's last PR into `$MAIN` adds the plan's whole-item verification. All of it runs on the candidate and again on the merged `$MAIN`, so pass the same in an ordinary rerun.
   - **Never end the turn with a merge in flight.** If verify is slow, run it in the background with output to a file and wait in short calls (`timeout 500 tail --pid=<pid> -f /dev/null`). Push nothing to its base meanwhile, ledger updates included, or it verifies again.
4. **Act on the outcome.** Only `merged` closes the task. *Send back* means: resume the implementer (D, status `changes-requested`) with the evidence and "Use the `orch-fix` skill". Its new head goes through E first.

   | `outcome` | Do this next |
   |---|---|
   | `merged` | PR into `$MAIN`: step 5. A swarm shard isn't closed yet (`orch-swarm`). |
   | `gate-human`, `gate-refused` | Not merged. Run `orch-gate check` again and act on its answer (E step 4). For `band-changed`, run `orch-gate size` first and add the seat it now needs. |
   | `head-moved` | Go to E for a round of `evidence.head`, with the old SHA as the previously reviewed one. |
   | `conflict` | Send back with the paths in `evidence.conflicts` (or `evidence.reason` when only GitHub sees it) and the PR base to merge in. |
   | `checks-pending` | Checks are running: set Waiting on to `ci`, call `watch_pull_request`, and end the turn. On wake, go to step 1 without triggering CI again. With only `evidence.reason`, run step 3 again. If that repeats, find the cause in the PR's checks and merge state. |
   | `checks-failed` | Send back with the names and links in `evidence.failed`. |
   | `checks-missing` | A draft, or CI that never started: step 2. A branch GitHub wants updated: `gh pr update-branch <n>`, then E. A check that this repo never runs or skips by design: `human: CI policy`, with the `REQUIRED_CHECKS` you recommend. |
   | `checks-missing`, and `evidence.reason` says GitHub blocks the merge | Find what it wants with `gh pr view <n> --json reviewDecision,mergeStateStatus,statusCheckRollup`, `gh api repos/{owner}/{repo}/rules/branches/<base>` and `gh api repos/{owner}/{repo}/branches/<base>/protection`. A required check still running: as `checks-pending`. Anything else: `human: <requirement and who can meet it>`. |
   | `verify-failed` | Send back with `evidence.command` and `evidence.output`. If `evidence.step` is `setup` and `WORKTREE_SETUP` itself is broken, fix it in `.ph-orch.json` on `$MAIN` (shards: `orch-swarm` "Repair `WORKTREE_SETUP`"), push, and run step 3 again. |
   | `main-verify-failed` | **It is merged**, and the main branch fails (`evidence.step`, `evidence.output`). Merge nothing else. Step `fast-forward` or `policy`: fix your checkout or `.ph-orch.json`. Otherwise, in this turn, run `orch-ledger set <K> --status merged --waiting "human: <MAIN> fails verify after <PR url>"`, start the revert PR (Q) and tell the human. Once `$MAIN` passes, run step 3 again to finish (after a revert: Q). |
   | `refused`, or `error` with `merged: false` | Not merged. Fix what `error` names and run step 3 again. |
   | `error` otherwise | `merged: true`: run step 3 again to finish. `"unknown"`: step 1 first. Landed on another base or at another head: `human: <what landed>`. |

5. **Close.** Only for a PR into `$MAIN`. `unwatch_pull_request` if you watched it, report each `kept` path with its reason, and fix a `WORKTREE_SETUP` named in `evidence.setupSkipped`. File the PR's `cleanup` findings (`orch-sweep` "Cleanup table"), set the handoffs to `closed`, commit and push, write back to GBrain (G), and close.

   **Close in this order**, so `orch-sweep` can pick up an interruption. If the PR's head is `orch/NNNN-int`, first apply the final-PR test in `orch-swarm` "Final PR": a swarm's final PR closes with step 4 there instead. For the last open task of several, first run `orch-ledger set NNNN --waiting "lead: close"` on the item row. Then close the task:
   ```bash
   orch-ledger set <K> --status closed --gbrain "<slugs>|none|pending" --log "<PR url> merged; candidate: <commands>; <MAIN>: <last evidence.verified entry>; still pending: <rollout checks, or none>; kept: <paths, or none>"
   ```
   After the last task, close `NNNN` the same way, with the item's slugs. If you can't this turn, set `--status merged --waiting "lead: close"`.
6. Dispatch every task that's now unblocked, in this turn (B).

## G. GBrain write-back (lead only)
Write what `LEAD.md` §GBrain lists, then close the row with the page slugs. Before the item's last task, `none` is right unless it taught something on its own. To settle a row closed as `pending`, write the pages and run `orch-ledger set <K> --gbrain "<slugs>"`.

## Q. Quick lane (small fixes)
Use it for one small concern that needs no spec: a bug fix, a small follow-up, or an accepted cleanup run. Anything in `LEAD.md` §Tripwires, a schema or dependency change, a design choice or more than one concern takes the normal lane (a `proposed` row for the human).

1. **Row.**
   - **The item already has one** (its spec session sent `quick NNNN: …`): keep its row and key, and mark its title `[quick]` by hand.
   - **No row**: add one with the next `NNNN`, title `[quick] <title>`, status `dispatched` and Waiting on `lead: delegate`.
2. Write a handoff of type `quick`: only Goal, Files you own, Acceptance criteria, **Verify with** (as in B) and the header fields C's brief needs. Commit and push it with the row edit.
3. For a reused row, run `orch-ledger set NNNN --status dispatched --waiting "lead: delegate" --log "<why it went quick>"`. Add `--autonomy gated` if the row had a higher level. Then remove any spec session's worktree and its `spec/NNNN-<slug>` branch, local and remote ("Safe removal"; `--safe` is `$REMOTE/$MAIN`).
4. Delegate it as in C, with any other ready work. Then D → E (`light` when `LEAD.md` allows it) → F → G.

**Revert PR.** When a merge makes `$MAIN` fail verify, dispatch the revert in that turn, before the human answers. It takes this lane whatever it touches, titled `[quick] revert <title>`. The handoff says to revert `<mergeCommit>` and nothing else, with `Reverts: #<n>` on a line of its own in the PR body. It goes through E and F like any PR, except that **the human approves every revert**. Run the gate first, then ask, even if it says `allowed` or only waits for checks, and merge only the exact head they approved.

**Once it has merged** and `$MAIN` passes, finish the original PR's row. Its own checks may be gone, so run `orch-merge <reverted PR> --sha <its full reviewed sha>` without `--verify`. Close the row as in F step 5, with `reverted by <revert PR url>` first in the log. The stop stays until the human clears it (`LEAD.md` §Stops).

## H. Before ending your turn or reporting
1. Reread the human's latest request and the ledger. If an Active row waits on `lead…` and isn't `blocked` or `parked`, do it now (dispatch, review, merge, close).
2. Everything the human asked for is done, in a ledger row, or answered. Report with counts re-measured from the ledger and `gh pr list`: done this turn, in flight (and on whom), blocked or waiting on the human. List each `Assumed:` line from the return handoffs and each worktree or branch that was kept.
3. Harvest suggestions: copy `note` findings and handoffs' Follow-ups worth keeping into the ledger's Suggestions table, except existing and declined ones, and push it. Close with up to 3 next steps.

## Safe removal
For a review or spec worktree, or a leftover (`orch-sweep` §5). Identify it by the path and branch in the log, or its own `orch/` or `spec/` branch, never by SHA. One call per worktree:
```bash
orch-cleanup --safe <sha>|$REMOTE/$MAIN [--worktree <path>] [--branch <name>]… [--remote-branch <name>]…
```
- `--safe` is a full SHA, or exactly `$REMOTE/$MAIN`. It, or the live `$REMOTE/$MAIN`, must already contain the work. A SHA outside `$REMOTE/$MAIN` must also stay reachable from a ref here that the call doesn't delete.
- `--remote-branch` is only for work in `$REMOTE/$MAIN`, which a squash or rebase merge isn't.
- With `--worktree`, name the logged starting branch as a `--branch`. Worktree gone: leave it out.
- It stops at the first thing it can't prove safe, still with exit 0. Report each entry in `kept` with its reason. `doesn't exist` and `absent` need no action. After an `error`, `removed` lists what went first.

Never add `--force`, `rm` a worktree, or delete by hand what the script kept. Keep what you can't identify.

## Ledger discipline
`LEAD.md` §Ledger rules lists the Waiting on values. Every status change is one `orch-ledger set`, with `--waiting` unless it closes the row.
- After `--waiting "human: …"`, also ask in the thread unless `notify` is `sent`. `mybuddy` is fine: it sends its own alert.
- Edit by hand only what the script has no option for, such as a new row, a title or a suggestion. **Commit and push that before the next `orch-ledger` call**, which refuses until you do.
- `refused`, or `error` with `pushed: false`: nothing changed. Fix what `error` names and repeat it. With `pushed: "unknown"`, first look for `commit` on the remote: `git fetch $REMOTE $MAIN && git merge-base --is-ancestor <commit> $REMOTE/$MAIN`. If it landed, or `pushed` is `true`, the update is done.
