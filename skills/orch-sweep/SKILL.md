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
[ "$(wc -c < "$LEDGER")" -le 20480 ] || orch-ledger archive   # over 20KB: moves Done rows and Log lines older than 30 days
```

## 1. Ledger rows that need you
A row needs you when its Waiting on starts with `lead`, or it's empty and the status is dispatched, in-review, changes-requested, ready, or merged. For each one, do the next step from `orch-dispatch`: delegate (C), review (E), resume the implementer (D), merge (F), or write back and close (F step 5, G). A row left at `lead: merge` or `lead: close` by an interrupted session is safe to pick up: `orch-merge` on a merged PR skips the merge and finishes the cleanup. If you check and the row is really waiting on someone else, correct its Waiting on with `orch-ledger set`.

**Owed write-backs.** List the rows closed with `GBrain: pending`. If GBrain is reachable, write each one back (`orch-dispatch` G), which logs the slugs and takes it off this list:
```bash
awk '/^## /{on = tolower($2) == "log"} on && /GBrain:/ {sub(/^[-*] /, ""); sub(/,$/, "", $2); if (!seen[$2]++ && /GBrain: *pending/) print $2}' "$LEDGER"
```

## 2. Open PRs not in the ledger
Skip this if `.ph-orch.json` has `"SWEEP_PRS": false`.
```bash
gh pr list --state open --json number,title,author,headRefName,isDraft,labels,url
```
A PR is tracked when `#<n>` or `/pull/<n>` appears in the **PR column** of an Active or Done row. For head branches `orch/K-<slug>` (including `orch/K-<slug>-rN`), an Active row with key `K` or the bare item ID `NNNN` also tracks the PR. Always record the PR in that column when the child reports it. For each untracked PR:
1. **Skip** PRs labelled `do-not-merge` or `wip`. Add a row with Waiting on `human: labelled <label>` (PR in the PR column) so the hook stops flagging them.
2. **Add a ledger row** by hand, and commit and push all new rows together before the next `orch-ledger` call: next `NNNN`, title `[pr] <title>` (or `[quick] <title>` if it's small), status `in-review`, owner = the author or `unknown`, branch = its head branch, and the PR URL in the PR column.
3. **Check it**: `gh pr view <n> --json mergeable,mergeStateStatus,headRefOid,additions,deletions,files` and `gh pr checks <n>`. Record any active or completed CI run for this SHA. Leave readiness and labels alone during adoption. Follow `orch-dispatch` §F2 at merge time.
4. **Review it**: a new `delegate_task` with the tier, brief and routing from `orch-dispatch` E, naming the PR's own base branch. If the author's vendor is unknown, use `REVIEW_*` and record the unknown vendor in Limitations. With no spec or handoff, review against the PR's description and repo conventions. Record it as in E.
5. **Follow through**: on changes requested, resume the author's thread if the ledger knows it; otherwise dispatch a fresh implementer on the PR branch (`orch-dispatch` D, "If the child thread is gone"). Merge as in `orch-dispatch` F, under the `AUTO_MERGE` limits. `orch-merge` refuses a PR whose base isn't the main branch or its item's `orch/NNNN-int`: leave that one to the human. A draft PR opened by a human gets a review only. Don't mark it ready or merge it unless they ask.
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
Skip if the ledger's `Last health scan:` date is newer than `SCAN_DAYS` days, or `SCAN_DAYS` is `0`. Otherwise dispatch **one read-only research task** (a native read-only subagent, or `delegate_task` with `role:"review"` and `isolation:"worktree"` on a cheaper route) in parallel with the rest of the sweep. Brief:
```
Read-only. Do not edit files. Survey this repo and report at most 8 findings, ranked by value/effort, each with evidence (file:line, command output, or a doc/changelog link):
- outdated or vulnerable dependencies (e.g. `npm outdated`, `npm audit --omit=dev`, or the stack's equivalent)
- duplicated or dead code, needlessly slow paths, slow or flaky tests
- a better-supported library, framework feature, or stack choice for something hand-rolled here
- risks: missing tests on critical paths, error handling gaps, config drift
Skip anything listed in the ledger's Suggestions table, including declined rows: <paste the table>.
Final message: a markdown table | Kind | Suggestion | Evidence | Effort S/M/L | Value |.
```
When it returns, add its findings to the Suggestions table (`Source: scan YYYY-MM-DD`) and update `Last health scan:` by hand in one commit, remove the scan's worktree and branch if it had one, and route any that fit the quick lane to step 3. The rest wait for the human.

## 5. Leftover worktrees and branches
`orch-merge` and the reviewer cleanup normally leave none. Find what they missed with `git worktree list` and `git for-each-ref --format='%(refname:short)' refs/heads/orch refs/heads/spec refs/heads/t3`. Look up each branch's PR with `gh pr list --head <branch> --state all --json number,state,headRefOid,baseRefName`. Something is a leftover only if no open PR uses it, no Active row or running thread needs it, and one of these holds. `SAFE` is the commit that must already contain its work:

| Leftover | `SAFE` |
|---|---|
| `orch/K-<slug>`, any `-rN`, or a `t3/…` branch, whose PR is merged or closed and whose row, if it has one, is in Done | the PR's `headRefOid`, after `git fetch -q $REMOTE refs/pull/<n>/head` |
| `spec/NNNN-<slug>` whose spec is merged, or whose row left through the quick lane | `$REMOTE/$MAIN` |
| a detached review worktree, or the `t3/…` branch it started on, whose verdict the ledger log records | the reviewed SHA |

Leave everything else alone, above all a `t3/…` branch you can't tie to a PR or a logged review: it may be another thread's work.

For a **merged** `orch/` PR into the main branch, run `orch-merge <n> --sha <headRefOid>` again. It skips the merge, verifies `$MAIN` and cleans up under its own rules. For the rest, use the same keep-and-report rule. A worktree goes only if its work is contained in `SAFE` and it has no modified, untracked or hidden files, and any check that fails keeps it:
```bash
drop_wt() { # <path> <SAFE>
  local head flags
  git -C "$1" reflog --format=%gs HEAD | grep -o 'moving from t3/[^ ]*' | tail -n 1   # the branch it started on, to drop next
  head=$(git -C "$1" rev-parse HEAD) && git merge-base --is-ancestor "$head" "$2" &&
    flags=$(git -C "$1" ls-files -v) && ! grep -qv '^H ' <<< "$flags" &&
    git -c status.showUntrackedFiles=normal worktree remove "$1" && echo "removed $1" || echo "kept $1"
}
drop_br() { # <branch> <SAFE>; git refuses while a worktree has it checked out
  git merge-base --is-ancestor "refs/heads/$1" "$2" && git branch -D "$1" || echo "kept $1"
}
```
Never add `--force` or `rm` a worktree. Report what was removed, the space it freed (`du -sh` before removing), and each kept path with the reason.

## 6. Batch, commit, report
- Dispatch everything from 1-4 in **this one turn** (all `delegate_task` calls before waiting on any).
- Commit and push hand edits to the ledger (new rows, suggestions, scan date) once, as `docs(ledger): sweep YYYY-MM-DD`, before the `orch-ledger set` calls.
- Run the end-of-turn audit (`orch-dispatch` H).
- Report one compact table with re-measured counts:

| K | Title | Action taken | Waiting on |
|---|---|---|---|

Then one line each for: merged this sweep, in flight, waiting on the human, GBrain write-backs still owed, worktrees and branches removed and kept. Finish with **Next steps**: up to 3 suggestions from the Suggestions table, each with why and your recommendation (accept, quick-fix, or decline).
