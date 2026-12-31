---
name: orch-swarm
description: Lead-only playbook for splitting a large planned item across concurrent implementers. Use only when the human asks for "/orch-swarm NNNN", "$orch-swarm NNNN", or "swarm 0007", or accepts the lead's suggestion, or when the item's autonomy is `e2e` and this skill's criteria hold. The default is orch-dispatch.
---

# orch-swarm

A swarm is `orch-dispatch` with an integration branch: shards merge into `orch/NNNN-int`, and one final PR takes it to `$MAIN`. Meet the `orch-dispatch` preconditions (including `<DOCS>/LEAD.md`) and follow that skill throughout. This one lists only the differences.

**Where commands run:** every `orch-ledger` and `orch-merge` call below runs in your **main checkout**. Both refuse in any other worktree. Of your own commands, only the steps marked "scratch worktree" run elsewhere.

## When to swarm
`orch-dispatch` is the default. Recommend a swarm only when **all five** hold:

1. Six or more tasks are ready at once, with disjoint Owns.
2. You can write T0 (below) with confidence.
3. Each shard is large enough to outweigh its fixed overhead: a worktree, an install, a review and a merge.
4. Verify runs in a few minutes.
5. Wall-clock time matters for this item.

It is a poor fit for coupled logic, uncertain design, refactors through shared files, ordered migrations, or a total under about 1,500 changed lines.

**Check for automatic CI first.** For each file in `.github/workflows`, check the `pull_request` and `pull_request_target` triggers for PRs into `orch/NNNN-int`, and `push` for `orch/` branches. Compare their activity types with what a shard PR does (opened, pushed to, marked ready), their branch filters with those branches, and their path filters with the paths each PR changes: the Owns of T0 or the shard, plus its return handoff in `<DOCS>/handoffs/`. Once a PR or push exists, use the paths it really changed. Conclude whether **all, some or none** of these PRs would run CI, and which.

**Then suggest it and wait**, with your evidence for each point. If the human asked for the swarm, name any point that fails. Either way, tell them in plain words:
> Shards merge into the integration branch after review without asking you again. The final PR to main goes through the merge gate at its full size, so you may be asked to approve it.

Add whether all, some (name them) or none of the shard PRs would run CI. If any would, offer to go ahead anyway. Log the answer on the item row with `orch-ledger set NNNN --log "swarm accepted, shard merges included: <where>"`. **Without that logged acceptance, don't merge T0 or any shard.** The one exception is autonomy `e2e`, which also lets you start unasked. It counts only if the human set it for this item and you confirmed that (`LEAD.md` §Autonomy); a spec header alone doesn't. Then put the CI finding in your report.

## Plan shape
Have the same architect make every plan edit. Recheck sign-off (orch-spec §B) and review (orch-dispatch §A) before dispatch from the edit. Every swarm needs plan review.

- **T0, interfaces.** Runs alone, and merges before any shard starts. It owns contracts, types, schema, fixtures and the hot files: package manifests, lockfiles, barrel and index exports, shared config, route registries. Only T0 or a later interfaces task may own a hot file.
  - It installs **every dependency** the shards need. A runtime dependency the spec doesn't name is a tripwire (`LEAD.md` §Tripwires), so get them into the spec before approval.
  - It ships **contract tests or stubs** for each interface, and each shard's Verify runs the ones it relies on.
- **Shards.** One concern each, disjoint Owns, and their own Acceptance, Verify, Kind and Risk. Split a shard above about 300 changed lines.
- **Integration**, the last task. It depends on every shard, writes the end-to-end tests, and opens the final PR. It owns those tests and, since it runs alone, any file the item owns.
- **A verify list per wave**, in the integration task: the item Verify commands that must pass once that wave has merged. Checks that need later work, such as the end-to-end tests, stay out of the earlier lists, and only the full item Verify has them. If the plan has no such list, get one from its author before you dispatch wave 1. Don't guess it.

## Integration branch
Create it once the approved docs and the first handoffs are on `$MAIN` (`orch-dispatch` "B. Write dispatch handoffs, commit, and push"):
```bash
git push --no-follow-tags $REMOTE $MAIN:refs/heads/orch/NNNN-int
```
Don't check it out in the main checkout. Until the final PR opens, only `orch-merge` changes it, apart from the setup repair below. T0 and every shard branch from it and open their PRs against it.

T3 creates worktrees from `$MAIN`, and handoffs written after this point exist only there. So change this in the handoffs and in the briefs from `orch-dispatch` "C. Delegate (T3 orchestration v2)" and "E. Review rounds (on the PR)":
- **Base commit** is the tip of `orch/NNNN-int`. **PR base** is `orch/NNNN-int` for T0 and shards, and `$MAIN` for the integration task.
- The branch line for T0 and shards becomes two commands: `git fetch <REMOTE>`, then `git switch -c orch/K-<slug> --no-track <REMOTE>/orch/NNNN-int`.
- Name the dispatch handoff, spec and plan as `git show <REMOTE>/<MAIN>:<path>`, for reviewers too.
- "Receiver ack" goes at the top of the return handoff. The dispatch handoff is never edited on a branch, because that would conflict with `$MAIN` in the final PR.

## Run the waves
A **wave** is the shards at one dependency level, including any fix or interfaces task added to it. It has exactly two results:
- **PASS**: every shard in the wave is merged, **and** the wave's complete verify list passes on the integration tip. A shard sent back for a fix is unmerged until the fix merges.
- **PARTIAL**: anything else. A blocked shard never lets its wave pass.

**Only a PASS releases the next wave, and only a PASS of the last wave starts the integration task.** This overrides "all its dependencies merged" in `orch-dispatch` "B. Write dispatch handoffs, commit, and push" and "now unblocked" in its "F. Merge". T0 comes before wave 1 and has no list: its merge releases wave 1.

- **Launch** a released wave in one turn, up to `SWARM_MAX` (`.ph-orch.json`, default 4). It counts this item's **running implementers** only, fix rounds included. Reviewers don't count. When a slot frees, fill it in the same turn: waiting fix rounds first, then queued shards of the released wave.
- **Reviews.** Shards skip `orch-gate size` and get one review each. Tiers (`LEAD.md` §Review routing and tiers): `high` for T0, later interfaces tasks, any `Risk: high` shard and the final PR. Other shards are `light` or `standard`. If no different-vendor `arch` reviewer resolves, that section decides what happens.
- **Merge in approval order.** Take each shard through `orch-dispatch` "F. Merge" as soon as it is approved, one at a time. Plan order applies only across dependencies.
  ```bash
  orch-merge <PR> --sha <full reviewed sha> --base orch/NNNN-int --verify "<shard Verify>"
  ```
  - It needs an `approve` verdict for the current head and a passing shard Verify, with one `--verify` per command. The logged acceptance (or confirmed `e2e`) stands in for the merge gate, which shards don't use, so check for yourself that no blocker is open. Tripwires still stop you.
  - On this base `orch-merge` waives required check names, but a **reported** check that is pending or failed still stops the merge. Handle every outcome as in "F. Merge". Don't add a CI label to a shard PR.
  - On `merged`, a merge that `orch-sweep` recovers included, skip the closing in "F. Merge": it waits for the final PR. Run `orch-ledger set <K> --status merged --waiting "deps: final PR" --log "<PR url> merged into orch/NNNN-int"`.
  - `kept` may list the `t3/…` branch the worktree started on, because it sits on docs commits that only `$MAIN` has. The final PR can do the same. Remove it with `orch-dispatch` "Safe removal": `orch-cleanup --safe $REMOTE/$MAIN --branch <t3/… branch>`.
  - Update a shard branch from `orch/NNNN-int` only on `conflict`, or when it needs a contract merged since it started. The new head needs a review.
- **Verify the wave** yourself, in the turn its last shard merges. If you can't, set the integration row to `--waiting "lead: verify wave <n>"`. Run one command per step and check its result before the next. Steps 4 and 5 run in the scratch worktree, the rest in your main checkout:
  1. `git fetch $REMOTE orch/NNNN-int`, then `git rev-parse FETCH_HEAD`. That SHA is the tip you verify.
  2. `git worktree add --detach <new path outside the checkout> <tip>`.
  3. Read the setup command, under the type rule `orch-merge` applies. Exit 0 with no text means there is none (missing, null or `""`). Any other type, or a file that isn't one JSON object, is an error.
     ```bash
     jq -rs 'if length == 1 and (.[0] | type == "object") then .[0].WORKTREE_SETUP | if . == null then "" elif type == "string" then . else error("not a string") end else error("not one JSON object") end' <path>/.ph-orch.json
     ```
  4. Run what it printed, if anything, in that worktree.
  5. Run each command of the wave's list there.
  6. Whatever happened, `git worktree remove --force <path>`. It is your own scratch copy.

  A failure in steps 1 to 4, a failed read included, is **yours, not a shard's**: run no list command, and the wave stays PARTIAL. After a repair, start again at step 1.
- **Repair `WORKTREE_SETUP`** by fixing it on `$MAIN` and pushing. Then copy that one file to the integration branch, where `orch-merge` reads it too. This is the only direct push you may make to `orch/NNNN-int` once it exists, and it covers nothing else. Make a fresh scratch worktree with steps 1 and 2 above. Then, again one command per step, run 1 to 6 **in that scratch worktree** and 7 and 8 **in your main checkout**:
  1. `git rev-parse $REMOTE/$MAIN` gives `<main sha>`.
  2. `git checkout <main sha> -- .ph-orch.json`
  3. `git commit -m "NNNN: repair WORKTREE_SETUP"`, then `git rev-parse HEAD` gives `<repair sha>`.
  4. `git diff-tree --no-commit-id --name-only -r <repair sha>` must print `.ph-orch.json` and nothing else.
  5. `git rev-parse <main sha>:.ph-orch.json <repair sha>:.ph-orch.json` must print the same blob twice.
  6. `git push --no-follow-tags $REMOTE <repair sha>:refs/heads/orch/NNNN-int`
  7. `git worktree remove --force <path>`
  8. `orch-ledger set <K> --log "WORKTREE_SETUP repair: .ph-orch.json from <main sha> as <repair sha>"` on the integration row.
- **Log the result** from your main checkout, on the integration row, after each verification, and when only blocked shards are left unmerged. Use `orch-ledger set <K> --waiting "deps: wave <n>" --log "…"`, where `<n>` is the wave still to pass (`lead: delegate` after the last PASS):
  - `wave <n> PASS at <tip>: <commands>`
  - `wave <n> PARTIAL at <tip>: unmerged <shards>; failed <commands>; deferred <commands not run>`

  While shards are blocked you may run the commands that don't need them, but the result is PARTIAL. Once they merge, run the complete list on the new tip.
- **A list command fails:** send it to the task that owns the broken files, as a fresh child on `orch/K-fix<n>` from `orch/NNNN-int`: same key, same Owns, normal review and merge. Set its row back to `dispatched`. If no task owns them, have the architect add one to this wave, clear plan review and sign-off, and add its row by hand, committed and pushed. A failure outside the list isn't a defect yet.
- **A shard you give up on** leaves its wave only through a reviewed plan edit. Dropping a criterion also reopens the spec for challenge and human approval.
- **Cross-shard notes.** The bulletin, `QUESTION`, `RESULT` and GBrain rules are those of `orch-dispatch` "C. Delegate (T3 orchestration v2)". Shards don't message each other: put what siblings need in the bulletin.
- **A contract changes.** Update the bulletin and push it, then send each affected running shard the change and the `orch/NNNN-int` SHA that carries it with `t3_thread_send`. The message queues until its turn ends.
- **Two or more shards block on the same missing contract.** Stop launching. Have the architect add an interfaces task to this wave and clear plan review and sign-off, add its row as above, and merge that task. Then resume the affected shards with the merged contract.

## Final PR
**The final-PR test.** A branch name proves nothing: an ordinary PR can come from `orch/NNNN-int` too. Apply this before you close any row after such a PR merges. It is the item's final PR only when all three hold:
- Its head is `orch/NNNN-int` and its base is `$MAIN`. A PR **into** `orch/NNNN-int` is a shard, and never changes any row but its own.
- The ledger has the item's integration row: the Log has `swarm started` for that key (look in `LEDGER-archive.md` too), and its PR column holds this PR.
- Every other task in the plan has a row, either at `merged` and `deps: final PR` or already in Done.

Without that integration row it is an ordinary PR: only its own row may close (`orch-dispatch` "F. Merge" step 5). If only the last point fails, **close nothing**. Leave the rows as they are and report the item with each row that failed. Settle each one from its own PR or with the human, then apply the test again.

1. When the last wave is PASS, dispatch the integration task with `orch/NNNN-int` in place of `orch/K-<slug>` in its handoff and brief, so it starts with `git fetch <REMOTE>`, then `git switch -c orch/NNNN-int <REMOTE>/orch/NNNN-int` and pushes there. It adds the end-to-end tests, runs the **full item Verify**, fixes what fails, and opens one draft PR to `$MAIN` titled `NNNN: <title>`. Nothing else merges into the branch from here on.
2. Review it at tier `high`. Give each reviewer every task's return handoff path to exclude. The gate sizes this PR as the whole item, so the input's `key` is `NNNN`, and the item row needs what the gate reads: the PR (`orch-ledger set NNNN --pr <url>`), a log line with the `implementer`, and the review lines. If the item's tasks, T0 and fixes included, came from more than one vendor, follow "More than one vendor wrote it" in `orch-dispatch` E step 1. The integration row keeps the PR too. Above 500 lines it takes two reviews. Fix rounds, and a `conflict` with `$MAIN`, go to the integration task, which pushes to `orch/NNNN-int`.
3. Run the gate (`orch-dispatch` "E. Review rounds (on the PR)" step 4), then merge as in "F. Merge", with one CI run:
   ```bash
   orch-merge <final PR> --sha <full reviewed sha> --base $MAIN --verify "<item Verify>"
   ```
   This is what removes the integration branch and its worktree. Never remove them before this PR has merged.
4. After "F. Merge" has verified the item on `$MAIN` and the PR passes the test above, set the handoffs to `closed`, and commit and push that. It waits until now because `$MAIN` doesn't have the shards' return handoffs before this merge. File the `cleanup` findings of every shard PR and this one (`orch-sweep` "Cleanup table"). Write back to GBrain (`orch-dispatch` "G. GBrain write-back (lead only)"). Then close every row, in this order, also when `orch-sweep` recovers this merge or an interrupted close (skip rows already in Done):
   1. `orch-ledger set NNNN --waiting "lead: close"` on the item row, so an interruption stays visible.
   2. Each T0, shard and interfaces row: `orch-ledger set <K> --status closed --gbrain none`, or its slugs if it taught something on its own.
   3. The integration row, then the item row `NNNN`, with the item's slugs. Clean up the architect (orch-spec §A).

## Track and report
- One ledger row per task key, T0 and integration included, all added on the first dispatch (`orch-dispatch` "B. Write dispatch handoffs, commit, and push") and kept as in `orch-dispatch` "Ledger discipline". Two waits are specific to a swarm, besides `deps: final PR` above:
  - A shard in a later wave stays `planned` at `deps: wave <n>`, the wave that must pass first. Wave 1 waits at `deps: T0`.
  - A shard or fix round with no free slot waits on `child <clientRequestId>`, an implementer holding one, so the end-of-turn audit leaves it alone. When any slot frees, set the next one to `lead: delegate` and launch it in the same turn.
- Report each wave's merged, in-review and blocked tasks, who the open ones wait on, and its PASS or PARTIAL.
- **Every swarm** logs `swarm started <date -Is>` on the integration row at the first dispatch. The final-PR test needs it.
- **Trial metrics.** The repo's first swarm is a trial of this design. When you close the integration row, log one line and include it in the report. Mark estimates with `~`: `swarm trial: wall-clock <h:mm>; lead tool calls <n>; review rounds t0=<n> t1=<n> … final=<n>; contract blocks <n>; CI runs <n>`
