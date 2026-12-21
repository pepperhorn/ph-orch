---
name: orch-sweep
description: Lead-only (Claude or Codex). Sweep a ph-orch repo for outstanding work and act on it - ledger rows waiting on the lead, open PRs not in the ledger, and small issues or follow-ups that can go through the quick lane. Use on "/orch-sweep", "$orch-sweep", "sweep", "what's outstanding", "anything left?", when the SessionStart hook reports rows or PRs needing the lead, and whenever nothing is in flight.
---

# orch-sweep

**Precondition**: you are the lead, in the main checkout on the main branch of a repo with `.ph-orch.json`. Read `AGENTS.md` (§2 inline vs dispatch, §5 ledger and Waiting on, §5a autonomy) and the `orch-dispatch` skill. Every action below uses the steps from `orch-dispatch`; this skill only decides what to act on.

```bash
MAIN=$(jq -r .MAIN_BRANCH .ph-orch.json); REMOTE=$(jq -r .REMOTE .ph-orch.json)
git pull --ff-only $REMOTE $MAIN
```

## 1. Ledger rows that need you
A row needs you when its Waiting on starts with `lead`, or it's empty and the status is dispatched, in-review, changes-requested, ready, or merged. For each one, do the next step from `orch-dispatch`: delegate (C), review (E), resume the implementer (D), merge (F), or close and write back (F7, G). If you check and the row is really waiting on someone else, correct its Waiting on.

## 2. Open PRs not in the ledger
Skip this if `.ph-orch.json` has `"SWEEP_PRS": false`.
```bash
gh pr list --state open --json number,title,author,headRefName,isDraft,labels,url
```
A PR is tracked when `#<n>` or `/pull/<n>` appears in the **PR column** of an Active or Done row. For head branches `orch/K-<slug>` (including `orch/K-<slug>-rN`), an Active row with key `K` or the bare item ID `NNNN` also tracks the PR. Always record the PR in that column when the child reports it. For each untracked PR:
1. **Skip** PRs labelled `do-not-merge` or `wip`. Add a row with Waiting on `human: labelled <label>` (PR in the PR column) so the hook stops flagging them.
2. **Add a ledger row**: next `NNNN`, title `[pr] <title>` (or `[quick] <title>` if it's small), status `in-review`, owner = the author or `unknown`, branch = its head branch, and the PR URL in the PR column.
3. **Check it**: `gh pr view <n> --json mergeable,mergeStateStatus,headRefOid,additions,deletions,files` and `gh pr checks <n>`. Record any active or completed CI run for this SHA. Leave readiness and labels alone during adoption. Follow `orch-dispatch` §F2 at merge time.
4. **Review it**: a new `delegate_task` with the brief and routing from `orch-dispatch` E. If the author's vendor is unknown, use `REVIEW_*` and record the unknown vendor in Limitations. With no spec or handoff, review against the PR's description and repo conventions. Set Waiting on to `review <clientRequestId>` and log the full IDs as in E.
5. **Follow through**: on changes requested, resume the author's thread if the ledger knows it; otherwise dispatch a fresh implementer on the PR branch (`orch-dispatch` D, "If the child thread is gone"). Merge per AGENTS.md §5a. A draft PR opened by a human gets a review only. Don't mark it ready or merge it unless they ask.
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
When it returns, add its findings to the Suggestions table (`Source: scan YYYY-MM-DD`), update `Last health scan:`, and route any that fit the quick lane to step 3. The rest wait for the human.

## 5. Batch, commit, report
- Dispatch everything from 1-4 in **this one turn** (all `delegate_task` calls before waiting on any).
- Commit and push the ledger once: `docs(ledger): sweep YYYY-MM-DD`.
- Run the end-of-turn audit (`orch-dispatch` H).
- Report one compact table with re-measured counts:

| K | Title | Action taken | Waiting on |
|---|---|---|---|

Then one line each for: merged this sweep, in flight, waiting on the human. Finish with **Next steps**: up to 3 suggestions from the Suggestions table, each with why and your recommendation (accept, quick-fix, or decline).
