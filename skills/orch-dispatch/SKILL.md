---
name: orch-dispatch
description: Lead only. Dispatch planned and quick tasks in isolated T3 worktrees, then review, gate, merge and write back to GBrain. Use on "/orch-dispatch NNNN", "$orch-dispatch NNNN", "dispatch 0007", "quick fix", "fix this small thing", "send the plan to codex/claude", "kick off implementation", "review 0007", "merge 0007".
---

# orch-dispatch

**Precondition.** Lead in the main checkout on main. Run `orch-init` if `AGENTS.md` lacks `ph-orch:begin`. Read `AGENTS.md`, `<DOCS>/LEAD.md`, `.ph-orch.json`, ledger, spec and plan.

**Scripts**. `orch-ledger`, `orch-gate`, `orch-merge` and `orch-cleanup` run in main. Read JSON `outcome`, `error` and `warning`. If missing from PATH run the kit's `install.sh`.

Naming:
- **Task key** `K` = `NNNN` for a single-task item, or `NNNN-tN` when there are several tasks
- **Item row** `NNNN`: from the spec until the item's last task closes. If it's missing, add it by hand, commit and push first
- **Branch** `orch/K-<slug>` · **PR title** `K: <title>` · **PR base** `$MAIN`, or `orch/NNNN-int` for a swarm shard
- **Port** `PORT_BASE + NNNN*10 + N` · **Bulletin** `<DOCS>/handoffs/NNNN-notes.md`

Shell variables: `MAIN=$(jq -r .MAIN_BRANCH .ph-orch.json); REMOTE=$(jq -r .REMOTE .ph-orch.json)`.

## A. Pre-flight
1. **Autonomy**: if the item row and the spec header differ, first follow "Levels that differ" in `LEAD.md` §Autonomy.
2. The spec is `approved` with no open questions. Each plan task declares **Owns**, **Acceptance**, **Verify**, **Depends on** and **Stands alone**. Below autonomy `e2e`, verify the human approved this revision under orch-spec §§A–B.
3. Parallel tasks' **Owns** globs don't overlap. If they do, run them in turn or ask the architect to revise.
4. `git status` is clean except for docs you're about to commit. Run `git pull --ff-only $REMOTE $MAIN`. `git rev-parse HEAD` is then the "Base commit".
5. **GBrain**: search it once (`LEAD.md` §GBrain) and put what matters, with page names, under "Known gotchas" in each handoff.
6. If an unresolved assumption could invalidate the plan, test the smallest in-scope slice that could disprove it before dispatching dependent work. Send the architect the result for any plan edit. If the test needs code, ask for a scoped first task.
7. For an important boundary between tasks, name one owner for an integrated check (best the task that depends on the other side), when it can run, and the failure or recovery it covers. For stateful behavior, name the transitions, end state and invariants.
8. If 6 or more tasks can run in parallel, check the criteria in `orch-swarm`. If they hold and the human hasn't chosen, start or suggest it as `LEAD.md` §Autonomy allows. A suggestion sets the item row to `human: swarm choice`.

### Plan review
Required at every autonomy level for swarms and for plans touching schema or migrations, auth or secrets, payments, public APIs, concurrency, or data deletion. Otherwise optional. The lead runs orch-spec §D on the architect's pushed plan.

**Final check.** Reject missing or invalid Final check before dispatch: require one header naming the last task into main (the integration task for a swarm). List header lines with `sed -n '/^- \*\*Final check:\*\*/p' <plan path>`. If absent, proceed only if the ledger or archive proves approval before the project upgraded to v15. Keep that plan's review rules.

Before B check `git rev-parse HEAD:<plan path>` matches the approved blob and `git diff HEAD -- <plan path>` is empty. A spec edit that changes criteria, scope or contracts requires a fresh plan review. Log other spec edits.

## B. Write dispatch handoffs, commit, and push
For every ready task (all its dependencies merged), write a handoff from the template: type `dispatch`, branch, PR base, port, base commit, your own thread id (**Lead thread**) and the bulletin path. Under **Verify with**, map checks to the acceptance criteria. For a bug fix, put the regression test path in **Files you own**, or name the check that already fails. Copy each integrated check to its owner with timing and merge requirements. The architect names the integrated check owner and orders dependencies.

For a consequential fix or risky behavior change, fill in the template's must-not-break check: one claim, the check that could disprove it, and the failure you expect on the broken base, not a setup failure or unrelated assertion.

**Rows.** For one task use the item row. At first dispatch and on plan additions create missing task rows by hand, including swarm integration: `planned`, item Autonomy, `lead: delegate` if ready, else `deps: <blockers>`. For each dispatch, fill the **Branch** and **Latest handoff** cells.

**Commit and push** handoffs and rows to `$MAIN` as the worktree base. After adding rows, run `orch-ledger set NNNN --status dispatched --waiting "deps: <task keys>"`.

## C. Delegate (T3 orchestration v2)
Use LEAD.md routing and capacity. Check §S before launching. Separate UI work goes to `ui` in its own task, branch and PR. The builder owns inseparable mixed tasks with read-only UI advice. Make one `delegate_task` per task:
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
orch-ledger set <K> --status dispatched --waiting "child <clientRequestId>" --log "<taskId>, thread <childThreadId>, <vendor>; worktree <path>, started on <t3/… branch>; role=<name> provider=<instance> model=<resolved id> effort=<value>"
```
Gate and fixes need threads and vendors; cleanup needs paths and branches. If the path is missing, use `t3_worktree_list` with the child's `threadId`. If still absent, log `worktree unknown`, keep it and report it. Audit (H), then end the turn until completion.

**A `QUESTION` line** doesn't stop the child. Reply with `t3_thread_send` to its `childThreadId` only when its default is wrong. Ask the human only what is theirs to decide. If siblings need the answer, add it to the bulletin (`LEAD.md` §Ledger rules).

## D. On completion
1. **Read the `RESULT` line first**: `outcome`, `pr`, `head`, `handoff`, `assumptions`. If missing or malformed, use the reply and `git ls-remote $REMOTE <head ref>`. Use the PR's headRefName or the current handoff's Branch as <head ref>. Read the return handoff or acknowledgement **at that head** (`git show <sha>:<handoff>`). Give siblings what they need in the bulletin.
2. Before the actions below apply §S to a simple return. **Act on the outcome.**
   - **`blocked`** (maybe no PR yet): answer it yourself, or run `orch-ledger set <K> --status blocked --waiting "human: <question>"` and ask. Commit and push the answers in a handoff on `$MAIN`. **Resume the same implementer** (see below) with: "Answers are in `git show <sha>:<path>`. Continue the original handoff."
   - **`done` or `partial` with a PR**: `link_pull_request` and `orch-ledger set <K> --pr <url>` for all returned PRs before sizing any. In this turn size and start reviews (E), then log and wait on all seats together:
     ```bash
     orch-ledger set <K> --status in-review --waiting "review <clientRequestId>" --log "<head sha>, <local branch>, <assumptions> assumed; <tier> review <taskId>, thread <childThreadId>, <vendor>; worktree <path>, started on <t3/… branch>; role=<name> provider=<instance> model=<resolved id> effort=<value>"
     ```
   - **`done` or `partial` with `pr=none`**: resume the implementer to push and open the PR.

### Resuming an implementer (blocked answers and fix rounds)
When there is a PR, confirm its `isCrossRepository` is the boolean `false` before resuming or replacing the implementer. For outside PRs, follow `orch-sweep` §2.

The PR's writer fixes its findings, including UI. Send the follow-up with `t3_thread_send` to the logged `childThreadId`. Then run `orch-ledger set <K> --status <status> --waiting "child <clientRequestId>" --log "<why, and any new task ID>"`, with status `dispatched` after a blocked answer and `changes-requested` for a fix round.

If the child thread is gone, make a fresh `delegate_task` with `isolation:"worktree"` (round `rN`). `<head>` is the PR's `headRefName` (`gh pr view <n> --json baseRefName,headRefName`), or the handoff's branch before there is a PR. The start point is `$REMOTE/<head>` if that branch was pushed (`git ls-remote $REMOTE <head>`), otherwise the last head SHA in the ledger.

Give the replacement this brief: PR base, `<head>`, and commands to run in its worktree: `git fetch $REMOTE` then `git switch -c <local> --no-track <start point>`. Use `<head>-rN`, or `orch/K-<slug>-rN` for a non-orch head. Supply answers or review via `git show <sha>:<path>`. The writer runs `git push $REMOTE HEAD:<head>`, opens a draft if needed and returns the same `RESULT`. Log C with `<local>`.

## E. Review rounds (on the PR)
Confirm the PR's `isCrossRepository` is the boolean `false` before sizing it or dispatching a review. For outside PRs, follow `orch-sweep` §2.

**1. Size.** Keep gate input current outside the checkout. Recover it from the log or gate comment's `input`. Start `reviews` at `[]` and `humanApproval` at `null`.
```json
{"key": "<K>", "kind": "<planned|quick|adopted>", "autonomy": "<gated|item|e2e>", "implementer": {"vendor": "<vendor>", "thread": "<childThreadId>"},
 "group": [], "splitFrom": null, "unrelated": [], "justification": null,
 "reviews": [{"round": <N>, "seat": "<a|b>", "coverage": "<full|delta>", "thread": "<childThreadId>", "vendor": "<vendor>", "sha": "<full sha>", "url": "<review url>"}],
 "humanApproval": {"source": "thread", "quote": "<their exact words>", "pr": <n>, "sha": "<full sha>"}}
```
- For `humanApproval.source`, use the literal word `thread` or the Mybuddy marker, for example `[mybuddy #id]`.
- `kind` follows the row's title: `[quick]` is `quick`, `[pr]` is `adopted`, the rest `planned`. `autonomy` is the lower of row and spec header, or `gated` if not `planned`. `implementer` is `null` if an adopted PR's author is unknown.
- **More than one vendor wrote it** (including retained code from replacements and swarm shards): `implementer` is the latest thread with vendor `unknown`, so the human decides. First log it under the input's `key`: `orch-ledger set <K> --log "implementer: thread <childThreadId>, unknown; written by <vendors>"`.
- `group`: the plan's **Stands alone** companions, as `{"task": "T2", "pr": 41}`. Record the related PR in its row first (D), or estimate: `{"task": "T2", "pr": null, "lines": <estimate>}`.
- `splitFrom`: the original PR number or branch, shared across all split parts.

Except for shards, run `orch-gate size <n> --input <input file>`. `reviewsNeeded` is the number of seats, and `size.related` lists the other PRs in the total.

**Final check.** Only plans approved under v15 use the named Final check (A; see LEAD.md for legacy). Wait at `deps: <earlier tasks>` until they land on their planned bases. Have the writer include landed work in the final head. Check the whole item against the original request and ordered corrections, at the last PR's exact head. Read the logged threads with `t3_thread_read`. Pass those words privately, with secrets redacted. On a moved head repeat the final check on the delta and open findings, retaining required full reads. An unmet original requirement blocks the last PR even in merged work. The PR writer fixes it within Owns; otherwise the architect adds a task that lands first. Repeat E on the new head.

**2. Delegate.** Follow LEAD.md §Review routing and tiers. Each round use a new `delegate_task` per seat with `role:"review"`, `isolation:"worktree"` and `clientRequestId: "K-review-rN-<a|b>"`. A single seat is `a`. Start both before either finishes. Withhold peer findings until both return, even from a seat added later. Use full coverage until that seat has a parsed review and its vendor has read the whole PR. Every used seat reviews every new head. `<head ref>` is the PR's `headRefName`. Brief:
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
Review routing: <writer and reviewer vendors, and limitations>.
<final: include private request, corrections, landed heads and earlier final findings. Paraphrase requirements. Never quote or attach the request or corrections in posts.>
<if awaiting an assessment: return the blind findings privately and end the turn with BLIND K sha=<full sha>. Use REVIEW only after resuming.>
Lead thread: <lead thread id>. Resolve doubt without waiting and report it under Limitations.
`BLOCKED` (with `url=none`) is only for a review you couldn't do at all, such as a commit that won't check out. Give the reason above the line.
End your final message with exactly this line:
REVIEW K verdict=<approve|changes-requested|BLOCKED> sha=<full sha> url=<review url|none>
```

**Separate assessment.** Use the same review delegate settings with `clientRequestId: "K-assess-rN"` and this brief:
```
Read-only final assessment for K. Checkout: <filled PR checkout instructions>
Read AGENTS.md and <item docs and landed heads>. Use orch-review §3 to class findings. Read no PR reviews or comments. Compare the whole item with <private request and corrections> and revisit <earlier assessment findings>.
Paraphrase requirements. Never quote or attach the request or corrections in posts.
Label shared coverage `same-vendor fresh session, not an outside view`.
Assessment IDs: `A<N>-<n>`. Send blockers, cleanups and evidence privately to the lead; post no review and fill no seat.
Use `findings` for open blockers. Cleanups allow `clear`. Use `BLOCKED` only if the check could not run. Give the reason.
End with ASSESS K sha=<full sha> verdict=<clear|findings|BLOCKED>
```

**3. When it returns.** Log final clearance by head. For separate assessments also log thread, routing limits and IDs. Resume each seat after its blind reply with the assessment findings. Take rejected assessment blockers to the human before merge. Log dispositions and keep unresolved blockers open. Clean up after reconciliation.

Count only verdicts at the requested SHA. Log each posted review in its own call exactly as below. Wait on `review <its clientRequestId>` while a seat is out:
```bash
orch-ledger set <K> --waiting "lead: run the gate" --log "review: round=<N> seat=<a|b> coverage=<full|delta>, thread <childThreadId>, <vendor>, sha=<full sha>, <review url>"
```
For parsed reviews add the record to `reviews` and `{"pr": <n>, "url": "<review url>"}` to `unrelated` for each `Unrelated:` line. After any new commit, empty `unrelated` until a current approval repeats it. When all seats approve this head go to E4. After each verdict remove only that reviewer's logged worktree and starting branch ("Safe removal"; `--safe` is the reviewed SHA).
- **`changes-requested`**: A first blocker on a simple attempt goes to §S. Otherwise resume the implementer (D) with the PR URL, reviewed SHA, open findings by ID, and "Use the `orch-fix` skill". `LEAD.md` "Findings" says which to fix, and what a stop sign means.
- **You dispute a class**: the next reviewer settles it, on the evidence in your brief. If you dispute every open blocker, start that round now, on the same head.
- **A review that can't be parsed**, a bot's or a v13 `changes-requested` in prose included, blocks the PR. Leave it on GitHub and in the log, but out of `reviews`, and put its URL under `Recover:` in the next brief, to anyone but its author or the implementer. Paired reviews skip recovery: give it to seat `a` in a further round of its own, without the paired line.
- **`BLOCKED`, a failed run or no verdict** isn't a round. Fix the cause and start again with a new `clientRequestId`. Twice for one cause: `human: <cause>`.
- **3 rounds without approval**: stop at `human: review escalation`. For a technical deadlock, first get one read-only opinion via `outside` (prefer a vendor not yet involved; skip if unavailable). Then give the human both positions as A and B with evidence, without model names or which is yours.

**4. Run the gate.** If this PR has the final check, require clearance at this head before gating or merging. Gate after approvals, even before CI or asking the human. Above 500 lines, first fill in `justification`: why it can't be smaller and why it is safe. Then run `orch-gate check <n> --input <input file>` on its own. Use JSON `outcome`, including on nonzero exit (`human` exits 2).

| `outcome` | Do this next |
|---|---|
| `allowed` | A revert PR: ask the human first (Q). Otherwise `orch-ledger set <K> --status ready --waiting "lead: merge" --log "gate allowed at <full sha>"`, then F in the same turn. |
| `human` or `stopped` | `orch-ledger set <K> --status ready --waiting "human: approve merge of <PR url>" --log "gate <outcome> at <full sha>, would be <would>: <reason codes>"`, then ask. |
| `not-ready`, with only `checks-pending` to fix (limits the human approved may be listed too) | Set the row to `ready` at `lead: merge`, then F step 1. |
| `not-ready` for anything else | Fix each reason, then run it again. `review-stale` needs a new round, `reviews-needed` another seat, `checks-failed` a fix round. |
| `refused` or `error` | Undecided. Fix what `error` names. |

**Ask the human** with the PR link, `would` (what the gate would decide at stage `full`), each reason in plain words, size, door, risk, tests, outstanding checks and your recommendation. When they approve, fill in `humanApproval` and run the gate again. It holds for this head only (`LEAD.md` §Human approval).

## F. Merge
Merge in plan order, one at a time. For the final-check PR apply E's hold, also on sweep recovery. Into `$MAIN` you need the gate's `allowed` for the current head. A swarm shard skips the gate and CI: look (step 1), mark it ready, then merge as in `orch-swarm` "Merge in approval order".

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
4. **Act on the outcome.** Only `merged` closes the task. For simple Verify or CI failures go to §S when sending back. Otherwise *Send back* means: resume the implementer (D, status `changes-requested`) with the evidence and "Use the `orch-fix` skill". Its new head goes through E first.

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
   After the last task, close `NNNN` the same way, with the item's slugs. On item closure clean up its architect (orch-spec §A). If you can't this turn, set `--status merged --waiting "lead: close"`.
6. Dispatch newly unblocked tasks (B) and final reviews (E) this turn.

## G. GBrain write-back (lead only)
Write what `LEAD.md` §GBrain lists, then close the row with the page slugs. Before the item's last task, `none` is right unless it taught something on its own. To settle a row closed as `pending`, write the pages and run `orch-ledger set <K> --gbrain "<slugs>"`.

## Q. Quick lane (small fixes)
Use for one small concern (bug, follow-up or accepted cleanup) needing no spec. Tripwires, schema or dependency changes, design choices and multiple concerns need a `proposed` row for the human.

1. On `quick NNNN: …` from the architect, reuse the row and key and mark the title `[quick]` by hand. Otherwise add the next `NNNN` as `[quick] <title>`, `dispatched`, Waiting on `lead: delegate`.
2. Write a `quick` handoff with C's header fields, Goal, Files you own, Acceptance criteria, Verify with (B) and §S's decision. Commit and push with the row edit.
3. For reuse run `orch-ledger set NNNN --status dispatched --waiting "lead: delegate" --log "<why it went quick>"`. Add `--autonomy gated` if higher. Log the exit and remove the architect's worktree and local and remote spec branch (Safe removal, `--safe` is `$REMOTE/$MAIN`).
4. Delegate with other ready work (C), then D → E (`light` only as LEAD.md allows) → F → G.

**Revert PR.** When a merge makes `$MAIN` fail verify, dispatch the revert in that turn, before the human answers. It takes this lane whatever it touches, titled `[quick] revert <title>`. The handoff says to revert `<mergeCommit>` and nothing else, with `Reverts: #<n>` on a line of its own in the PR body. It goes through E and F like any PR, except that **the human approves every revert**. Run the gate first, then ask, even if it says `allowed` or only waits for checks, and merge only the exact head they approved.

**Once it has merged** and `$MAIN` passes, finish the original PR's row. Its own checks may be gone, so run `orch-merge <reverted PR> --sha <its full reviewed sha>` without `--verify`. Close the row as in F step 5, with `reverted by <revert PR url>` first in the log. The stop stays until the human clears it (`LEAD.md` §Stops).

## S. Simple work
Check planned candidates and quick fixes against all three tests. The plan label alone grants nothing.

1. One specified outcome, existing pattern or reproducer and deterministic local check. Planned tasks need `Kind: impl`, `Risk: low` and `Stands alone: yes`.
2. Reject estimates above 250 additions plus deletions. Keep atomic changes together and preserve related sizing.
3. No design, UI, contracts, concurrency, data deletion, protected changes, dependencies, tripwires, swarms, reverts or adopted PRs. Check Owns, gate protection and tripwires.

Record the decision and reason in the dispatch or quick handoff. Use `simple` when enabled and available, otherwise the normal owner. Log C with the actual target.

On return verify scope, test 3's exclusions, checks and actual size at the fetched PR base and reported head SHAs. Use only the handoff directory as an exclusion. A failed command or binary result is unknown size and fails eligibility. Discard output on nonzero exit.
```bash
set -o pipefail
git diff --numstat --no-renames --no-ext-diff --no-textconv <PR base>...<head> -- ':(top)' ':(exclude,top)<DOCS>/handoffs' |
  awk -F '\t' 'NF != 3 || $1 !~ /^[0-9]+$/ || $2 !~ /^[0-9]+$/ { bad=1; exit 1 }
    { total += $1 + $2 } END { if (!bad) print total+0 }'
```
If size alone exceeds 250, keep the in-scope, passing PR with its writer and review at actual size.

After one blocked, partial, out-of-scope or failed attempt (Verify, CI or first blocker), have the original writer run `gh pr close <n>` for any PR it opened and stop. Restart on unknown size or any test 3 breach. Confirm closure before dispatch. Recheck scope and the eligibility evidence. Start the chosen builder from the recorded task base on a new branch and PR. In C replace the Branch line with `git switch -c <restart branch> <task base>`, run in the builder's new worktree. Use the restart branch throughout C. Use a fresh request ID, update the handoff and row branch, and give the builder the committed handoff by SHA after switching. Log the old PR, writer, head, cause and rounds. Clear the old PR column. Carry evidence and old findings as context only. Reuse no code from that attempt. Start the new PR with a full review and fresh IDs and gate input. Continue round numbering and count earlier rounds towards the three-round stop.

## H. Before ending your turn or reporting
1. Reread the human's latest request and the ledger. If an Active row waits on `lead…` and isn't `blocked` or `parked`, do it now (dispatch, review, merge, close).
2. Everything the human asked for is done, in a ledger row, or answered. Report with counts re-measured from the ledger and `gh pr list`: done this turn, in flight (and on whom), blocked or waiting on the human. List each `Assumed:` line from the return handoffs and each worktree or branch that was kept.
3. Harvest suggestions: copy `note` findings and handoffs' Follow-ups worth keeping into the ledger's Suggestions table, except existing and declined ones, and push it. Close with up to 3 next steps.

## Safe removal
For an advice, review or spec worktree, or a leftover (`orch-sweep` §5). Identify it by the path and branch in the log, or its own `orch/` or `spec/` branch, never by SHA. One call per worktree:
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
