---
name: orch-swarm
description: Lead-only playbook for splitting a large planned item across concurrent implementers. Use only when the human asks for "/orch-swarm NNNN", "$orch-swarm NNNN", or "swarm 0007", or accepts the lead's suggestion. The default is orch-dispatch.
---

# orch-swarm

Use `orch-dispatch` preconditions and §A. Follow its §§B–H for handoffs, dispatch, review, merge, write-back, and reporting, with the changes below.

## Pre-flight

Swarm when roughly 6 or more tasks can run at once with disjoint Owns, or when a greenfield build can settle its interfaces up front. For smaller plans, use `orch-dispatch`. A swarm adds a serial interfaces task, more worktrees and installs, and more reviews for the lead.

Fix the plan if any of these are missing:

- **T0 — interfaces** owns contracts, types, stubs, schema, fixtures, and hot files such as package manifests, lockfiles, barrel and index exports, shared config, and route registries. Merge T0 before starting any shard. Only T0 or a later interfaces task can own hot files.
- Each shard covers one concern, has disjoint Owns, and has its own Acceptance, Verify, Kind, and Risk (`low` or `high`). Split shards larger than about 300 changed lines.
- The last task is `integration`. It depends on all shards and runs the end-to-end journey after they merge. Open a fix item if it fails.

Require approval for the current plan blob before dispatching any task. Use `orch-dispatch` §A for a fresh plan review after any plan edit or a spec edit that changes acceptance criteria, scope, or a contract. Log spec clarifications and keep the approval.

## Run waves

- Group shards by dependency level. Launch each ready wave in one turn, up to `SWARM_MAX` running children for the item (`.ph-orch.json`, default 8). This cap overrides `orch-dispatch` §C "launch every ready task" and §F step 9. Fill freed slots in the same turn. A blocked shard holds up only its dependents.
- If two or more shards in a wave block on the same missing contract, stop launching shards. Add an interfaces task, get the edited plan approved, and merge the interfaces task. Resume affected shards with the merged contract.
- Route each shard by `Kind` or explicit `Route` (AGENTS.md §2). T0 and later interfaces tasks count as high-risk. For high-risk tasks use a different-vendor `arch` reviewer. Use `arch (alt)` if the implementer used `arch` or shares its vendor. Low-risk tasks use normal review routing (§E).
- Merge approved shards in plan order using `orch-dispatch` §F. When a shard's base is stale, merge the reviewed head onto current main in a scratch worktree and run the shard's Verify and the item verify. Merge with `--match-head-commit <reviewed sha>`. Update a shard branch only for a conflict or when a merged change touches a file it imports or tests against. Review the new head in §E.

## Track and report

- Use one ledger row per task key `NNNN-tN`. A queued task stays `planned`. Copy a single blocker's Waiting on, or use `child <clientRequestId>` for the child holding a slot. With several blockers, list each blocker and its wait in one cell, e.g. `deps: t1 review K-review-r1, t3 ci`. Update the cell as waits change. Use `lead: …` only when you hold the next move on at least one blocker.
- Replace §C's final-message line with one line giving outcome, PR URL, head SHA, and return handoff path. Get branch and worktree details from the ledger and `t3_worktree_list`. Read completed handoffs when starting review.
- Report each wave's merged, in-review, and blocked tasks and who the open tasks are waiting on.
- After closing the item, clean up its worktrees and branches under `orch-dispatch` §F8. Use the logged end-to-end authorisation in AGENTS.md §5a or ask the human first.
