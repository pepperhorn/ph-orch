# WIP Ledger

> Single writer: the **lead**, on the main branch only. Implementers report status through their return handoff.
> Status: proposed · specced · planned · dispatched · in-review · changes-requested · ready · merged · closed · blocked · parked
> Waiting on: `child <clientRequestId>` · `review <clientRequestId>` · `ci` · `human: <why>` · `deps: <blockers and waits>` · `lead: <next action>`. Set it on every status change. Use `clientRequestId` in cells and log the full `taskId` and `childThreadId`. A row needs the lead when it starts with `lead`, or when it's empty and Status is dispatched, in-review, changes-requested, ready, or merged. The lead's Stop hook won't let the lead end its turn while any row needs it.
> Autonomy: `gated` · `item` · `e2e`, the level the human set for the item. Empty means `gated`, and quick items are always `gated`. See `LEAD.md`, Autonomy.
> GBrain: the Log line that closes a row ends with `GBrain: <slugs>`, `GBrain: none` (nothing worth keeping) or `GBrain: pending` (unreachable, still to write back).
> Type: normal items have a spec and plan. Quick items have the title prefix `[quick]` (no spec or plan, a short handoff). PRs adopted by `orch-sweep` have the prefix `[pr]`.

Next ID: 0001

## Active

| K | Title | Status | Waiting on | Autonomy | Owner (provider/model) | Branch | PR | Worktree | T3 request | Spec | Plan | Latest handoff | Updated |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|

## Done / closed

| K | Title | PR | Merged | Notes |
|---|---|---|---|---|

## Suggestions

> Lead-curated ideas: next steps, improvements, code efficiencies, stack changes, risks. Each needs evidence (file:line, a measurement, or a link). Status: `new` · `accepted → NNNN` · `declined: <why>` · `done`. Keep declined rows so they aren't suggested again. Track PRs by number in the PR column of Active or Done rows, or by head branch `orch/K-…` matching an Active key `K` or its bare item ID `NNNN`.

| S | Kind | Suggestion | Evidence | Effort (S/M/L) | Value | Source | Status |
|---|---|---|---|---|---|---|---|

Last health scan: never

## Cleanup

> Real but rare findings that reviews deferred, one row each. ID: `<PR>/<finding>`, e.g. `42/R1a-2`. Deferred: how many cleanup runs didn't reach it. Status: `open` · `fixed` · `no longer applies` · `accepted risk`. See `LEAD.md`, Ledger rules.

| ID | Module | Finding | Evidence | PR | Date | Deferred | Status |
|---|---|---|---|---|---|---|---|

## Log
<!-- One line per status change, newest first: YYYY-MM-DD NNNN old→new — note. Closing: YYYY-MM-DD NNNN merged→closed — note. GBrain: <slugs> | none | pending -->
