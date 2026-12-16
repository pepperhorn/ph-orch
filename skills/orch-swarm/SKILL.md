---
name: orch-swarm
description: Lead-only playbook for splitting a large planned item across concurrent implementers. Use only when the human asks for "/orch-swarm NNNN", "$orch-swarm NNNN", or "swarm 0007", or accepts the lead's suggestion. The default is orch-dispatch.
---

# orch-swarm

Use `orch-dispatch` preconditions and §A. Follow its §§B–H for handoffs, dispatch, review, merge, write-back, and reporting, with the changes below.

## Pre-flight

Swarm when roughly 6 or more tasks can run at once with disjoint Owns, or when a greenfield build can settle its interfaces up front. For smaller plans, use `orch-dispatch`. A swarm adds a serial interfaces task, more worktrees and installs, and more reviews and branch updates for the lead.

Fix the plan if any of these are missing:

- **T0 — interfaces** owns contracts, types, stubs, schema, fixtures, and hot files such as package manifests, lockfiles, barrel and index exports, shared config, and route registries. Merge T0 before starting any shard. Only T0 or a later interfaces task can own hot files.
- Each shard covers one concern, has disjoint Owns, and has its own Acceptance, Verify, Kind, and Risk (`low` or `high`). Split shards larger than about 300 changed lines.
- The last task is `integration`. It depends on all shards and runs the end-to-end journey after they merge. Open a fix item if it fails.

Require approval for the current plan blob before dispatching any task. Use `orch-dispatch` §A to review the plan and any edits.

## Run waves

- Group shards by dependency level. Launch each ready wave in one turn, up to `SWARM_MAX` running children for the item (`.ph-orch.json`, default 8). This cap overrides `orch-dispatch` §C "launch every ready task" and §F step 8. Fill freed slots in the same turn. A blocked shard holds up only its dependents.
- If two or more shards in a wave block on the same missing contract, stop launching shards. Add an interfaces task, get the edited plan approved, and merge the interfaces task. Update affected shard branches before resuming them.
- Route each shard by `Kind` or explicit `Route` (AGENTS.md §2). Use `orch-dispatch` §E for reviews. High-risk shards need a different-vendor `arch` reviewer. Low-risk shards use normal review routing.
- Merge approved shards in plan order using `orch-dispatch` §F. After each merge, run `gh pr update-branch <n>` for the other open shard PRs. Re-verify any shard whose base changed files it imports or tests against. Use §E again if the head changed.

## Track and report

- Use one ledger row per task key `NNNN-tN`. A queued task stays `planned` and copies the current Waiting on of what blocks it: `child <taskId>` for a running child or a held slot, or the blocking dependency's own `review <taskId>`, `ci`, or `human: <why>`. Update it when the blocker's wait changes. Use `lead: …` only when the next move on the blocker is yours; `lead-stop` treats that as work for you.
- Ask each implementer for a one-line final message with outcome, PR URL, head SHA, and return handoff path. Use the dispatch and PR records for branch and worktree details. Read completed handoffs when starting review.
- Report each wave's merged, in-review, and blocked tasks and who the open tasks are waiting on.
