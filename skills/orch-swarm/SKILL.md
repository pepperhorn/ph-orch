---
name: orch-swarm
description: Lead-only playbook for splitting a large planned item across concurrent implementers. Use only when the human asks for "/orch-swarm NNNN", "$orch-swarm NNNN", or "swarm 0007", or accepts the lead's suggestion, or when the item's autonomy is `e2e` and this skill's criteria hold. The default is orch-dispatch.
---

# orch-swarm

A swarm is `orch-dispatch` with an integration branch: shards merge into `orch/NNNN-int`, and one final PR takes it to `$MAIN`. Meet the `orch-dispatch` preconditions (including `<DOCS>/LEAD.md`) and follow that skill throughout. This one lists only the differences.

## When to swarm

`orch-dispatch` is the default. Recommend a swarm only when **all five** hold:

1. Six or more tasks are ready at once, with disjoint Owns.
2. You can write T0 (below) with confidence.
3. Each shard is large enough to outweigh its fixed overhead: a worktree, an install, a review and a merge.
4. Verify runs in a few minutes.
5. Wall-clock time matters for this item.

It is a poor fit for coupled logic, uncertain design, refactors through shared files, ordered migrations, or a total under about 1,500 changed lines.

Suggest it with your evidence for each point and wait for the answer. Start one unasked only at autonomy `e2e` (`LEAD.md` §Autonomy). If the human asks for a swarm and a point fails, say which before you start.

## Plan shape

Fix the plan if any of this is missing, then get it through "Plan review" in `orch-dispatch` "A. Pre-flight", which every swarm needs.

- **T0, interfaces.** Runs alone, and merges before any shard starts. It owns contracts, types, schema, fixtures and the hot files: package manifests, lockfiles, barrel and index exports, shared config, route registries. Only T0 or a later interfaces task may own a hot file.
  - It installs **every dependency** the shards need. A runtime dependency the spec doesn't name is a tripwire (`LEAD.md` §Tripwires), so get them into the spec before approval.
  - It ships **contract tests or stubs** for each interface, and each shard's Verify runs the ones it relies on.
- **Shards.** One concern each, disjoint Owns, and their own Acceptance, Verify, Kind and Risk. Split a shard above about 300 changed lines.
- **Integration**, the last task. It depends on every shard. One implementer keeps it for the whole swarm: it verifies each wave, then writes the end-to-end tests and opens the final PR. It owns those tests and, once every shard has merged, any file the item owns. Its handoff says which parts of the item verify can only pass after the last wave.

## Integration branch

Create it once the approved docs and the first handoffs are on `$MAIN` (`orch-dispatch` "B. Write dispatch handoffs, commit, and push"):
```bash
git push $REMOTE $MAIN:refs/heads/orch/NNNN-int
```
Don't check it out in the main checkout. Until the final PR opens, only `orch-merge` changes it. T0 and every shard branch from it and open their PRs against it.

T3 creates worktrees from `$MAIN`, and handoffs written after this point exist only there. So change this in the handoffs and in the briefs from `orch-dispatch` "C. Delegate (T3 orchestration v2)" and "E. Review rounds (on the PR)":
- **Base commit** is the tip of `orch/NNNN-int`. **PR base** is `orch/NNNN-int` for T0 and shards, and `$MAIN` for the integration task.
- The branch line for T0 and shards is `git fetch <REMOTE> && git switch -c orch/K-<slug> --no-track <REMOTE>/orch/NNNN-int`.
- Name the dispatch handoff, spec and plan as `git show <REMOTE>/<MAIN>:<path>`, for reviewers too.
- "Receiver ack" goes at the top of the return handoff. The dispatch handoff is never edited on a branch, because that would conflict with `$MAIN` in the final PR.

## Run the waves

A wave is the shards at one dependency level.

- **Launch** every ready shard in one turn, up to `SWARM_MAX` (`.ph-orch.json`, default 4). It counts **running implementers** of this item only, the integration task included. Reviewers don't count. Fill a freed slot in the same turn. A blocked shard holds up only its dependents.
- **Route** by `Kind` or `Route` (`LEAD.md` §Routing). **Review tiers** come from `LEAD.md` §Review routing and tiers: `high` for T0, later interfaces tasks, `Risk: high` shards and the final PR, and `light` or `standard` for the other shards.
- **Merge in approval order.** Take each shard through `orch-dispatch` "F. Merge" as soon as it is approved, one at a time. Plan order applies only across dependencies.
  ```bash
  orch-merge <PR> --sha <full reviewed sha> --base orch/NNNN-int --verify "<shard Verify>"
  ```
  - A shard merge needs an `approve` verdict for the current head and a passing shard Verify. It doesn't reach `$MAIN`, so the item's autonomy level and the `AUTO_MERGE` limits apply to the final PR instead. Tripwires still stop you. Don't add a CI label to a shard PR.
  - On `merged`, skip the item verify and close. Run `orch-ledger set <K> --status merged --waiting "deps: final PR" --log "<PR url> merged into orch/NNNN-int"`.
  - `kept` may list the `t3/…` branch the worktree started on, because it sits on docs commits that only `$MAIN` has. The final PR can do the same. Remove it with `orch-dispatch` "Safe removal": `safe_remove "" "$REMOTE/$MAIN" <t3/… branch>`.
  - Update a shard branch from `orch/NNNN-int` only on `conflict`, or when it needs a contract merged since it started. The new head needs a review.
- **Verify the wave.** When every shard of the wave is merged or blocked, the integration task runs the item verify on `orch/NNNN-int`. Launch dependents once it passes. T0 needs no run of its own.
  - Dispatch the task after the first wave, with `orch/NNNN-int` in place of `orch/K-<slug>` in its handoff and brief, so it starts with `git switch -c orch/NNNN-int <REMOTE>/orch/NNNN-int`. For later waves, resume it as in `orch-dispatch` "D. On completion" with "`git pull --ff-only <REMOTE> orch/NNNN-int`, then verify".
  - Until the last wave it commits and pushes nothing, and ends with `RESULT … pr=none head=<tested sha> handoff=none`: `done` for a pass, `partial` for a failure, with the failing command, output and suspected task above the line. Here `pr=none` is expected, so don't ask it for a PR. Set its row to `--waiting "deps: wave <n>"`.
  - **A failure before the last wave** goes back to the task that owns the broken files, as a fresh child on `orch/K-fix<n>` from `orch/NNNN-int`: same key, same Owns, normal review and merge. Then verify again. If no task owns them, edit the plan and get it reviewed. After the last wave, the integration task fixes it.

## Contract changes and cross-shard notes

Shards work under the `orch-dispatch` brief as it is: they read the bulletin (`<DOCS>/handoffs/NNNN-notes.md`), send the non-terminal `QUESTION <K>: … | default: … | blocks: …` line, end with `RESULT`, and never search or write GBrain. They don't message each other. Put what siblings need in the bulletin.

- **A contract changes:** update the bulletin and push it, then send each affected running shard the change and the `orch/NNNN-int` SHA that carries it with `t3_thread_send`. The message queues until its turn ends.
- **Two or more shards block on the same missing contract:** stop launching. Add an interfaces task to the plan, get the edited plan approved, and merge that task. Then resume the affected shards with the merged contract.

## Final PR

1. When the last wave has merged, resume the integration task: pull, add the end-to-end tests, run the item verify, fix what fails, write the return handoff, push to `orch/NNNN-int`, and open one draft PR to `$MAIN` titled `NNNN: <title>`. Nothing else merges into the branch from here on.
2. Review it at tier `high`. Give the reviewer every task's return handoff path to exclude. Fix rounds, and a `conflict` with `$MAIN`, go to the integration task, which pushes to `orch/NNNN-int`.
3. Merge it under the item's autonomy level, with one CI run, as in `orch-dispatch` "F. Merge":
   ```bash
   orch-merge <final PR> --sha <full reviewed sha> --base $MAIN --verify "<item Verify>"
   ```
   This is what removes the integration branch and its worktree. Never remove them before this PR has merged.
4. Close every row of the item: the shards with `--gbrain none` unless one taught something on its own, and the integration row with the item's slugs (`orch-dispatch` "G. GBrain write-back (lead only)"). Set the handoffs to `closed` only now, because `$MAIN` doesn't have the shards' return handoffs until this merge.

## Track and report

- One ledger row per task key, changed only as in `orch-dispatch` "Ledger discipline". A queued task stays `planned`. Its Waiting on is the blocker's own wait, `child <clientRequestId>` for the child holding its slot, or with several blockers all of them in one cell, e.g. `deps: review 0007-t1-review-r1, child 0007-t3-impl-r1`. Use `lead: …` only when you hold the next move.
- Report each wave's merged, in-review and blocked tasks, who the open ones wait on, and the wave's verify result.
- **Trial metrics.** The repo's first swarm is a trial of this design. Log `swarm started <date -Is>` on the integration row at the first dispatch. When you close that row, log one line and include it in the report. Mark estimates with `~`:
  `swarm trial: wall-clock <h:mm>; lead tool calls <n>; review rounds t0=<n> t1=<n> … final=<n>; contract blocks <n>; CI runs <n>`
