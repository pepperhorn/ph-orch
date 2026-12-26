---
name: orch-sweep
description: Lead-only (Claude or Codex). Sweep a ph-orch repo for outstanding work and act on it - ledger rows waiting on the lead, open PRs not in the ledger, and small issues or follow-ups that can go through the quick lane. Use on "/orch-sweep", "$orch-sweep", "sweep", "what's outstanding", "anything left?", when the SessionStart hook reports rows or PRs needing the lead, and whenever nothing is in flight.
---

# orch-sweep

**Precondition**: you are the lead, in the main checkout on the main branch of a repo with `.ph-orch.json`. Read `<DOCS>/LEAD.md` and the `orch-dispatch` skill. Every action below uses the steps from `orch-dispatch`, including its "Ledger discipline"; this skill only decides what to act on.

```bash
MAIN=$(jq -r .MAIN_BRANCH .ph-orch.json); REMOTE=$(jq -r .REMOTE .ph-orch.json)
LEDGER=$(jq -r '.LEDGER // ((.DOCS // "docs") + "/wip/LEDGER.md")' .ph-orch.json)
git pull --ff-only $REMOTE $MAIN
wc -c "$LEDGER"
```
Over 20480 bytes, give the size in the report and recommend `orch-ledger archive`, which moves Done rows and Log lines older than 30 days. **Don't run it unasked**: only when the human says so, or when the row you're working on or the session is at `e2e`.

## 1. Ledger rows that need you
A row needs you when its Waiting on starts with `lead`, or it's empty and the status is dispatched, in-review, changes-requested, ready, or merged. `blocked` and `parked` rows never do. For each one, do the next step from `orch-dispatch`: delegate (C), review (E), resume the implementer (D), merge (F), or write back and close (F step 5, G). If you check and the row is really waiting on someone else, correct its Waiting on with `orch-ledger set`.

**Interrupted merges.** For each row at `ci` or `lead: merge`, run `gh pr view <n> --json state,baseRefName,headRefName,headRefOid,mergeCommit`. The reviewed SHA is in the row's log. If the PR is already merged, the row is yours whatever it says, and running `orch-merge` again finishes the job without a second merge:
- **Base `$MAIN`**: go to `orch-dispatch` F step 1, which also verifies the item and closes the row. If the head is `orch/NNNN-int`, it is a swarm's final PR: once the item is verified on `$MAIN`, close with `orch-swarm` "Final PR" step 4, which closes every shard row too.
- **Base `orch/NNNN-int`, a swarm shard**: follow `orch-swarm` "Merge in approval order", with that `--base` and the shard's `--verify`. The row goes to `merged` at `deps: final PR`. Don't verify the whole item or close the row before the final PR has merged into `$MAIN`. Then go on with "Verify the wave".

**Interrupted closes.** An item row `NNNN` at `lead: close` has been verified on `$MAIN`. Look up its task rows `NNNN-tN`:
- **All in Done, or none exist**: close `NNNN` with `orch-ledger set NNNN --status closed --gbrain "<slugs>|none|pending"`. Take the slugs from the last task's close line, or write back first (`orch-dispatch` G).
- **Some still Active**: finish those first. For a swarm whose final PR has merged, that is `orch-swarm` "Final PR" step 4. A task at `lead: merge` is an interrupted merge, as above.

A `ci` row whose PR is open and whose checks have finished also goes back to F step 1.

**Owed write-backs.** List the rows closed with `GBrain: pending`. If GBrain is reachable, write each one back (`orch-dispatch` G), which logs the slugs and takes it off this list:
```bash
awk '/^## /{on = tolower($2) == "log"} on && match($0, /GBrain: *[[:alnum:]\/_-]+/) {note = substr($0, RSTART, RLENGTH); sub(/^GBrain: */, "", note); sub(/^[-*] /, ""); sub(/,$/, "", $2); if (!seen[$2]++ && note == "pending") print $2}' "$LEDGER"
```

## 2. Open PRs not in the ledger
Skip this if `.ph-orch.json` has `"SWEEP_PRS": false`.
```bash
gh pr list --state open --json number,title,author,headRefName,isDraft,labels,url
```
A PR is tracked when `#<n>` or `/pull/<n>` appears in the **PR column** of an Active or Done row. For head branches `orch/K-<slug>` (including `orch/K-<slug>-rN`), an Active row with key `K` or the bare item ID `NNNN` also tracks the PR. Always record the PR in that column when the child reports it. For each untracked PR:
1. **Skip** PRs labelled `do-not-merge` or `wip`. Add a row with Waiting on `human: labelled <label>` (PR in the PR column) so the hook stops flagging them.
2. **Add a ledger row** by hand, and commit and push all new rows together before the next `orch-ledger` call: next `NNNN`, title `[pr] <title>` (or `[quick] <title>` if it's small), status `in-review`, owner = the author or `unknown`, branch = its head branch, and the PR URL in the PR column.
3. **Check it**: `gh pr view <n> --json mergeable,mergeStateStatus,headRefOid,headRefName,isCrossRepository,baseRefName,additions,deletions,files` and `gh pr checks <n>`. Record any active or completed CI run for this SHA. Leave readiness and labels alone during adoption. Follow `orch-dispatch` §F2 at merge time.
4. **Review it**: a new `delegate_task` with the tier, brief and routing from `orch-dispatch` E, with the PR's own base and head ref. If the author's vendor is unknown, use `REVIEW_*` and record the unknown vendor in Limitations. With no spec or handoff, review against the PR's description and repo conventions. Record it as in E.
5. **Follow through**: on changes requested, resume the author's thread if the ledger knows it; otherwise dispatch a fresh implementer on the PR branch (`orch-dispatch` D, "If the child thread is gone"), which pushes to the PR's own head. You can't push to a fork, so take that one to the human. Merge as in `orch-dispatch` F, under the `AUTO_MERGE` limits. `orch-merge` refuses a PR whose base isn't the main branch or its item's `orch/NNNN-int`: leave that one to the human. A draft PR opened by a human gets a review only. Don't mark it ready or merge it unless they ask.
6. Never close someone else's PR without asking.

## 3. Small work worth picking up
```bash
gh issue list --state open --limit 30 --json number,title,labels,url
```
Also read "Follow-ups" and "Out-of-scope issues found" in recent return handoffs (`ls -t <DOCS>/handoffs/*--*-to-lead.md | head`).
- **Small and clear** (fits the quick lane criteria in `orch-dispatch` Q): make it a quick item and dispatch it. Link the issue number in the row.
- **Bigger or unclear**: add a `proposed` row with Waiting on `human: needs spec` and list it in your report. Don't spec it unasked.
- Skip anything already in the ledger.

## 4. Health scan (at most every `SCAN_DAYS`, default 7)
Skip if the ledger's `Last health scan:` date is newer than `SCAN_DAYS` days, or `SCAN_DAYS` is `0`. Otherwise dispatch **one read-only research task** (a native read-only subagent, or `delegate_task` with `role:"review"` and `isolation:"worktree"` on a cheaper route) in parallel with the rest of the sweep. Record a delegated one in the ledger Log by hand at launch, worktree and branch included (`orch-dispatch` C), and commit and push that. Brief:
```
Read-only. Do not edit files. Survey this repo and report at most 8 findings, ranked by value/effort, each with evidence (file:line, command output, or a doc/changelog link):
- outdated or vulnerable dependencies (e.g. `npm outdated`, `npm audit --omit=dev`, or the stack's equivalent)
- duplicated or dead code, needlessly slow paths, slow or flaky tests
- a better-supported library, framework feature, or stack choice for something hand-rolled here
- risks: missing tests on critical paths, error handling gaps, config drift
Skip anything listed in the ledger's Suggestions table, including declined rows: <paste the table>.
Final message: a markdown table | Kind | Suggestion | Evidence | Effort S/M/L | Value |.
```
When it returns, add its findings to the Suggestions table (`Source: scan YYYY-MM-DD`) and update `Last health scan:` by hand in one pushed commit, remove the scan's logged worktree and branch (`orch-dispatch` "Safe removal", `--safe` is `$REMOTE/$MAIN`), and route any that fit the quick lane to step 3. The rest wait for the human.

## 5. Leftover worktrees and branches
`orch-merge` and the reviewer cleanup normally leave none. Find what they missed with `git worktree list` and `git for-each-ref --format='%(refname:short)' refs/heads/orch refs/heads/spec refs/heads/t3`, and what is only on the remote with `git ls-remote --heads $REMOTE 'refs/heads/orch/*' 'refs/heads/spec/*'`. Look up each branch's PR with `gh pr list --head <branch> --state all --json number,state,headRefOid,baseRefName`. Something is a leftover only if no open PR uses it, no Active row or running thread needs it, and one of these holds. `--safe` is the commit that must already contain its work:

| Leftover | `--safe` |
|---|---|
| `orch/K-<slug>`, any `-rN`, or a `t3/…` branch, whose PR is merged or closed and whose row, if it has one, is in Done | the PR's `headRefOid`, after `git fetch -q $REMOTE refs/pull/<n>/head` |
| `spec/NNNN-<slug>` whose spec is merged, or whose row left through the quick lane | `$REMOTE/$MAIN` |
| a worktree and the `t3/…` branch it started on, both in the ledger log, of a review with a verdict or a finished health scan | the reviewed SHA, or `$REMOTE/$MAIN` for a scan |

Leave everything else alone, above all a `t3/…` branch you can't tie to a PR or a logged review or scan: it may be another thread's work.

For a **merged** `orch/` PR into the main branch, run `orch-merge <n> --sha <headRefOid>` again. It skips the merge, verifies `$MAIN` and cleans up under its own rules. For the rest, run `orch-cleanup` once per leftover (`orch-dispatch` "Safe removal"). It removes a tip that `--safe` or the live `$REMOTE/$MAIN` contains. If `--safe` isn't in `$REMOTE/$MAIN`, a non-symbolic local branch, tag or remote-tracking ref that the call doesn't delete must still reach it. Pass `--remote-branch` only with `--safe $REMOTE/$MAIN`, never for unmerged work. List for the human to delete, each with its PR: the remote branch of every closed, unmerged PR, any left from a squash or rebase merge, and any leftover that is only on the remote. If there are any, recommend turning on GitHub's "Automatically delete head branches". Report what was removed, the space it freed (`du -sh` before removing), and each kept path with the reason.

## 6. Batch, commit, report
- Dispatch everything from 1-4 in **this one turn** (all `delegate_task` calls before waiting on any).
- Commit and push hand edits to the ledger (new rows, suggestions, scan date) together, as `docs(ledger): sweep YYYY-MM-DD`, before the next `orch-ledger` call, which refuses until you do.
- Run the end-of-turn audit (`orch-dispatch` H).
- Report one compact table with re-measured counts:

| K | Title | Action taken | Waiting on |
|---|---|---|---|

Then one line each for: merged this sweep, in flight, waiting on the human, GBrain write-backs still owed, worktrees and branches removed and kept, and the ledger's size if it's over the limit. Finish with **Next steps**: up to 3 suggestions from the Suggestions table, each with why and your recommendation (accept, quick-fix, or decline).
