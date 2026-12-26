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

**Check for automatic CI first.** Read `.github/workflows` for anything that starts on `pull_request` (readiness included) for PRs into `orch/NNNN-int`, or on pushes to `orch/` branches. If something does, every shard PR runs CI, not only the final one.

**Then suggest it and wait**, with your evidence for each point. If the human asked for the swarm, name any point that fails. Either way, tell them in plain words:
> Shards merge into the integration branch after review without asking you again. The final PR to main follows the item's autonomy level and the `AUTO_MERGE` limits.

If you found automatic CI, add that each shard PR will run it, and offer to go ahead anyway. Log the answer with `orch-ledger set <K> --log "swarm accepted, shard merges included: <where>"`. **Without that logged acceptance, don't merge T0 or any shard.** The one exception is autonomy `e2e`, which also lets you start unasked. It counts only if the human set it for this item and you confirmed that (`LEAD.md` §Autonomy); a spec header alone doesn't. Then put the CI finding in your report.

## Plan shape
Fix the plan if any of this is missing, then get it through "Plan review" in `orch-dispatch` "A. Pre-flight", which every swarm needs.

- **T0, interfaces.** Runs alone, and merges before any shard starts. It owns contracts, types, schema, fixtures and the hot files: package manifests, lockfiles, barrel and index exports, shared config, route registries. Only T0 or a later interfaces task may own a hot file.
  - It installs **every dependency** the shards need. A runtime dependency the spec doesn't name is a tripwire (`LEAD.md` §Tripwires), so get them into the spec before approval.
  - It ships **contract tests or stubs** for each interface, and each shard's Verify runs the ones it relies on.
- **Shards.** One concern each, disjoint Owns, and their own Acceptance, Verify, Kind and Risk. Split a shard above about 300 changed lines.
- **Integration**, the last task. It depends on every shard, writes the end-to-end tests, and opens the final PR. It owns those tests and, since it runs alone, any file the item owns.
- **A verify list per wave**, in the integration task: the item Verify commands that must pass once that wave has merged. Checks that need later work, such as the end-to-end tests, stay out of the earlier lists. If the plan has no such list, get one from its author before you dispatch wave 1. Don't guess it.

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
- **Launch** each wave (the shards at one dependency level) in one turn, up to `SWARM_MAX` (`.ph-orch.json`, default 4). It counts **running implementers** of this item only. Reviewers don't count. Fill a freed slot in the same turn. A blocked shard holds up only its dependents.
- **Review tiers** (`LEAD.md` §Review routing and tiers): `high` for T0, later interfaces tasks, any `Risk: high` shard and the final PR. Other shards are `light` or `standard`. If no different-vendor `arch` reviewer resolves, that section decides what happens.
- **Merge in approval order.** Take each shard through `orch-dispatch` "F. Merge" as soon as it is approved, one at a time. Plan order applies only across dependencies.
  ```bash
  orch-merge <PR> --sha <full reviewed sha> --base orch/NNNN-int --verify "<shard Verify>"
  ```
  - It needs an `approve` verdict for the current head and a passing shard Verify. The logged acceptance (or confirmed `e2e`) replaces the merge permission `orch-dispatch` asks for. Tripwires still stop you.
  - On this base `orch-merge` waives required check names, but a **reported** check that is pending or failed still stops the merge. Handle every outcome as in "F. Merge". Don't add a CI label to a shard PR.
  - On `merged`, skip the item verify and close. Run `orch-ledger set <K> --status merged --waiting "deps: final PR" --log "<PR url> merged into orch/NNNN-int"`.
  - `kept` may list the `t3/…` branch the worktree started on, because it sits on docs commits that only `$MAIN` has. The final PR can do the same. Remove it with `orch-dispatch` "Safe removal": `safe_remove "" "$REMOTE/$MAIN" <t3/… branch>`.
  - Update a shard branch from `orch/NNNN-int` only on `conflict`, or when it needs a contract merged since it started. The new head needs a review.
- **Verify the wave** yourself when all its shards are merged or blocked. Run its list, joined with `&&`, on the integration tip in a scratch worktree. Leave out commands that need a blocked shard, and run them once it merges:
  ```bash
  ( w=$(mktemp -d)/wave; git fetch -q $REMOTE orch/NNNN-int && git worktree add -q --detach "$w" FETCH_HEAD || exit 1
    ( cd "$w" && git rev-parse HEAD && bash -c "$(jq -r '.WORKTREE_SETUP // ""' .ph-orch.json)" || exit 97; bash -c "<wave Verify>" ); rc=$?
    git worktree remove --force "$w"; exit $rc )   # 97: setup failed, which is yours to fix, not a shard's
  ```
  - **Pass:** log the SHA and commands on the integration row, then launch the dependents.
  - **Fail:** a defect only if the command is in this wave's list. Send it to the task that owns the broken files, as a fresh child on `orch/K-fix<n>` from `orch/NNNN-int`: same key, same Owns, normal review and merge. Then verify again. If no task owns them, edit the plan and get it reviewed.
- **Cross-shard notes.** The bulletin, `QUESTION`, `RESULT` and GBrain rules are those of `orch-dispatch` "C. Delegate (T3 orchestration v2)". Shards don't message each other: put what siblings need in the bulletin.
- **A contract changes.** Update the bulletin and push it, then send each affected running shard the change and the `orch/NNNN-int` SHA that carries it with `t3_thread_send`. The message queues until its turn ends.
- **Two or more shards block on the same missing contract.** Stop launching. Add an interfaces task to the plan, get the edited plan approved, and merge that task. Then resume the affected shards with the merged contract.

## Final PR
1. When the last wave passes, dispatch the integration task with `orch/NNNN-int` in place of `orch/K-<slug>` in its handoff and brief, so it starts with `git switch -c orch/NNNN-int <REMOTE>/orch/NNNN-int` and pushes there. It adds the end-to-end tests, runs the **full item Verify**, fixes what fails, and opens one draft PR to `$MAIN` titled `NNNN: <title>`. Nothing else merges into the branch from here on.
2. Review it at tier `high`. Give the reviewer every task's return handoff path to exclude. Fix rounds, and a `conflict` with `$MAIN`, go to the integration task, which pushes to `orch/NNNN-int`.
3. Merge it under the item's autonomy level, with every permission check in `orch-dispatch` "E. Review rounds (on the PR)" and "F. Merge", and one CI run:
   ```bash
   orch-merge <final PR> --sha <full reviewed sha> --base $MAIN --verify "<item Verify>"
   ```
   This is what removes the integration branch and its worktree. Never remove them before this PR has merged.
4. Close every row of the item: the shards with `--gbrain none` unless one taught something on its own, and the integration row with the item's slugs (`orch-dispatch` "G. GBrain write-back (lead only)"). Set the handoffs to `closed` only now, because `$MAIN` doesn't have the shards' return handoffs until this merge.

## Track and report
- One ledger row per task key, kept as in `orch-dispatch` "Ledger discipline". A queued task stays `planned`. Report each wave's merged, in-review and blocked tasks, who the open ones wait on, and its verify result.
- **Trial metrics.** The repo's first swarm is a trial of this design. Log `swarm started <date -Is>` on the integration row at the first dispatch. When you close that row, log one line and include it in the report. Mark estimates with `~`: `swarm trial: wall-clock <h:mm>; lead tool calls <n>; review rounds t0=<n> t1=<n> … final=<n>; contract blocks <n>; CI runs <n>`
