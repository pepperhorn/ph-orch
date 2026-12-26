# Plan — Kit v13

- **Spec:** ../specs/kit-v13.md
- **Base:** main @ c9daf14
- **Verification (whole item):** `bash tests/hooks-test.sh && bash tests/context-test.sh && bash tests/scripts-test.sh && bash tests/template-test.sh`

## Approach

The spec groups work by theme (A to I). This plan regroups it by file ownership, because the themes all touch the same few files (`template/AGENTS.md`, `skills/orch-dispatch/SKILL.md`, the handoff template). Each task owns whole files, so four tasks can run at once in the first wave and no file has two writers.

The names every task relies on are pinned below. A task that needs a name not listed here stops and reports it.

## Shared names (contract between tasks)

- **Scripts:** `orch-ledger set <K> [--status S] [--waiting W] [--pr URL] [--log "note"] [--gbrain "<slugs>|none|pending"]`, `orch-ledger archive`, `orch-merge <PR> --sha <reviewed sha> [--base <branch>]`. One JSON object on stdout. Exit `0` done, `1` error, `2` refused.
- **`orch-merge` outcomes:** `merged`, `head-moved`, `conflict`, `checks-pending`, `checks-failed`, `checks-missing`, `verify-failed`, `main-verify-failed`. JSON fields: `outcome`, `pr`, `sha`, `evidence`, `removed` (paths), `kept` (paths with reasons).
- **Lead doc:** `{{DOCS}}/LEAD.md`, kit source `template/docs/LEAD.md`, with headings `## Routing`, `## Review routing and tiers`, `## Ledger rules`, `## Autonomy`, `## Tripwires`, `## Mybuddy relays`, `## GBrain`. Skills cite it as `LEAD.md §<heading>`.
- **Other new template files:** `template/docs/PRODUCT.md`, `template/docs/wip/LEDGER-archive.md`, `template/GEMINI.md`.
- **Ledger:** column `Autonomy` directly after `Waiting on`, values `gated | item | e2e`. Close log lines carry `GBrain: <slugs> | none | pending`.
- **Spec header field:** `- **Autonomy:** gated | item | e2e`.
- **Handoff Return fields:** `- **Self-check:**` and, under Decisions made, lines starting `Assumed:`.
- **Review tiers:** `light`, `standard`, `high`.
- **Item bulletin:** `{{DOCS}}/handoffs/NNNN-notes.md`.
- **Final lines:** `RESULT <K> outcome=<done|partial|blocked> pr=<url|none> head=<sha> handoff=<path> assumptions=<n>` and `REVIEW <K> verdict=<approve|changes-requested|APPROVED|REVISE|BLOCKED> sha=<sha> url=<url|none>`.
- **Question line:** `QUESTION <K>: <question> | default: <what I will do> | blocks: <what waits on this>`.
- **Swarm integration branch:** `orch/NNNN-int`.

## Verification risks

- **`orch-merge` deletes worktrees and branches.** T1 must show, on a fixture repo, that a worktree with commits beyond the reviewed SHA is kept. This is the must-not-break check for the item: it has to fail on a deliberately broken build of the containment test and pass on the candidate.
- **The AGENTS.md split can drop a rule a child needs.** T2 lists every paragraph it moves to `LEAD.md` in its return handoff and states which role reads it. The reviewer checks that list against both agent definitions.
- **Boundary between T1 and T3.** T3 rewrites `orch-dispatch` §F around the script's real outcomes. T3 owns the integrated check: one dry run of §F against T1's fixture repo for `merged`, `head-moved` and `checks-failed`.

## Tasks

### T1 — Lead scripts
- **Depends on:** —
- **Kind:** impl
- **Risk:** high
- **Owns:** `scripts/orch-ledger`, `scripts/orch-merge`, `tests/scripts-test.sh`, `hooks/lead-guard.sh`, `hooks/lib.sh`, `tests/hooks-test.sh`
- **May read:** anything
- **Acceptance:** AC3, AC4, AC5, AC6, AC6a, AC7. Spec B1, B2, D6 (script side).
- **Verify:** `bash tests/scripts-test.sh && bash tests/hooks-test.sh`
- **Notes / gotchas:** Bash and `jq` only, in the style of `hooks/lib.sh`. Reuse its ledger parsing; do not write a second parser. `buddy notify` failure never fails a ledger update. Squash merges leave the branch unmerged in git's eyes, so removal is gated on HEAD being contained in the reviewed SHA, never on `git branch -d`. Scripts are called by name; T7 puts them on PATH.

### T2 — Templates and the AGENTS.md split
- **Depends on:** —
- **Kind:** impl
- **Risk:** low
- **Owns:** `template/**`, `hooks/session-start.sh`, `tests/template-test.sh`
- **May read:** anything
- **Acceptance:** AC1, AC2, AC12, AC14 (template side), the template parts of AC11 and AC13, and the agent-definition part of AC17. Spec A2, A3, D1 (header field, ledger column, level table), D2, D3, E1, F2 (AGENTS.md §8, handoff template, agent definitions), H (handoff and agent-definition text), I (`GEMINI.md`).
- **Verify:** `bash tests/template-test.sh && bash tests/hooks-test.sh`
- **Notes / gotchas:** `tests/template-test.sh` renders the templates with sample values and checks size, the absence of lead-only text in `AGENTS.md`, and the SessionStart line in lead context versus a worktree. It may call `hooks/session-start.sh` but must not edit `tests/hooks-test.sh`. Keep the `ph-orch:begin` and `ph-orch:end` markers; `LEAD.md` gets its own managed block.

### T3 — Lead playbooks: dispatch and sweep
- **Depends on:** T1, T2
- **Kind:** impl
- **Risk:** low
- **Owns:** `skills/orch-dispatch/SKILL.md`, `skills/orch-sweep/SKILL.md`
- **May read:** anything
- **Acceptance:** AC10, the brief parts of AC8 and AC17, the dispatch parts of AC11 and AC14. Spec A1 (sweep runs the archive), B (skills call the scripts), C3 and C6 (lead side), D4, D5, D6 (review worktrees, sweep leftovers), F2 and F3 (pre-flight search, write-back at close), H1 to H3 (lead side).
- **Verify:** the integrated check in "Verification risks", plus `grep` checks that §F names every `orch-merge` outcome and that no brief tells a child to search GBrain.
- **Notes / gotchas:** Every ledger change in the skill goes through `orch-ledger set`. §F keeps step F2 (CI readiness and labels) with the lead.

### T4 — Swarm
- **Depends on:** T3
- **Kind:** impl
- **Risk:** low
- **Owns:** `skills/orch-swarm/SKILL.md`
- **May read:** anything
- **Acceptance:** AC16. Spec G1 to G6.
- **Verify:** `grep` checks for the integration branch, `SWARM_MAX` meaning and default, approval-order merges, the five recommendation criteria and the trial metrics.
- **Notes / gotchas:** Refers to `orch-dispatch` sections by the headings T3 leaves in place. The `SWARM_MAX` default itself changes in T7.

### T5 — Child playbooks: review and fix
- **Depends on:** —
- **Kind:** impl
- **Risk:** low
- **Owns:** `skills/orch-review/SKILL.md`, `skills/orch-fix/SKILL.md`, `skills/orch-deslop/SKILL.md`
- **May read:** anything
- **Acceptance:** the rubric parts of AC8 and AC17. Spec C1 (the self-check list implementers run), C2, C3, C4, D3 (reviewers check assumptions; `orch-fix` applies assume-and-flag), F2 (a child writing to GBrain is a scope breach), H3.
- **Verify:** `grep` checks for the three tiers, the diff-before-return-handoff order, the scoped-round rule and both final lines.

### T6 — Grill and spec
- **Depends on:** —
- **Kind:** impl
- **Risk:** low
- **Owns:** `skills/orch-grill/SKILL.md`, `skills/orch-spec/SKILL.md`
- **May read:** anything
- **Acceptance:** AC9 and the skill part of AC13. Spec C5, D1 (the autonomy question and the spec header), E2.
- **Verify:** `grep` checks for the three depths, the new questions, the open-question rule, the autonomy question, and the spec review requirement with its logged fields.

### T7 — Install, init, context, release
- **Depends on:** T1, T2, T3, T4, T5, T6
- **Kind:** impl
- **Risk:** low
- **Owns:** `install.sh`, `update.sh`, `share-gbrain.sh`, `skills/orch-init/SKILL.md`, `skills/orch-context/SKILL.md`, `skills/handoff/SKILL.md`, `scripts/context-*`, `tests/context-test.sh`, `tests/context-verification.md`, `README.md`, `VERSION`, `licenses/**`
- **May read:** anything
- **Acceptance:** AC15, AC18, AC19. Spec A4, A5, C7, F1, I (install paths), the Upgrade section.
- **Verify:** whole-item verification, plus an upgrade of a v12 fixture repo that leaves no `{{` placeholder and one managed block per file.
- **Notes / gotchas:** `install.sh` links `orch-ledger` and `orch-merge` onto PATH and registers the HTTP `gbrain` server on the brain host too. `SWARM_MAX` moves to 4 only where a repo still holds the old default of 8. Never print token values.

## Self-review

- [x] Every spec acceptance criterion maps to at least one task's Acceptance (AC1 to AC19 and AC6a).
- [x] No placeholders: each task says what to build and where.
- [x] Each task names its exact Owns paths, and no path has two owners.
- [x] Names used by more than one task are pinned under "Shared names".
- [x] Nothing outside the spec's scope is included. The Mybuddy and infra work stays in "Companion work" in the spec.

## Merge order

Wave 1 (parallel): T1, T2, T5, T6 → Wave 2: T3 → Wave 3: T4 → Wave 4: T7

## Risks

- T3 is the largest task and sits on the critical path. If it grows past about 300 changed lines, split the sweep changes into their own task.
- T5 and T6 start before `LEAD.md` exists and rely on the pinned headings. A heading T2 has to change means a follow-up edit in those skills.
- This repo is the kit, not a ph-orch project, so it has no ledger or hooks guarding the lead. Track the seven tasks in the PR description of each task and in this plan's merge order.

## Amendments after wave 1 (lead, 2026-12-26)

Wave 1 (T1, T2, T5, T6) is merged into `kit-v13-int`. All v13 work lands there; one final PR takes it to `main` after T7, because every machine fast-forwards the kit from `main`.

**Contract changes (these replace the matching lines under "Shared names"):**
- `orch-ledger set` also takes `--autonomy gated|item|e2e`. `--status closed` moves the row to Done.
- `orch-merge <PR> --sha <sha> [--base <branch>] [--verify "<cmd>"]...`. `--base` is the main branch or `orch/NNNN-int` only. On main it runs `VERIFY_CMD` (from the fetched base tip) plus every `--verify`. On an integration base it needs at least one `--verify`, skips hosted checks and `VERIFY_CMD`, and reports `policy: "integration"`.
- Outcomes add `refused` (exit 2) and `error` (exit 1). `checks-pending` also covers an `UNSTABLE` or not-yet-computed mergeability; `evidence.reason` says which. Errors carry `merged` (`orch-merge`) or `pushed` and the commit (`orch-ledger`), either of which can be `"unknown"`: check the remote before repeating.
- CI policy is `REQUIRED_CHECKS` in `.ph-orch.json` at the fetched base: a list of check names; `[]` means no CI and local verify is the gate; absent means every reported check must pass and zero checks is `checks-missing`.
- Cleanup keeps and reports any worktree with untracked non-ignored files, modifications, hidden entries or a failed inspection. After a merge it also deletes the local `t3/…` branch the worktree started on. Reviewer worktrees are the lead's to remove once the verdict is recorded.
- `orch-ledger` refuses when local main has unpushed commits or the ledger has uncommitted edits, so new rows are committed and pushed first.
- A spec author may dispatch exactly one thing: the read-only different-vendor spec review. It does not read the ledger. A spec review goes stale on an edit to acceptance criteria, scope or a contract.
- `REVIEW` verdict values in use: `approved | changes-requested | blocked`.

**Carried into T3:**
- §F passes the task's own Verify as `--verify`, handles all ten outcomes, and reconciles `merged`/`pushed: "unknown"` against the remote.
- Reviewer briefs name the return handoff path (the diff excludes it) and the PR's base branch.
- §Q reuses an existing row and key when a spec session exits through the quick lane, and clears its spec-session wait. The session's worktree and `spec/` branch are removed then; `orch-sweep` catches leftovers.
- A reviewer's `blocked` result with `url=none` is handled.

**Carried into T7 (T7 also takes these files):**
- `hooks/session-start.sh`: stop asking before a kit upgrade (A5) and list rows closed with `GBrain: pending` (F3).
- The `v12` marker lines in the template files, bumped with `VERSION`.
- Upgrade sets `REQUIRED_CHECKS` (`[]` where a repo has no CI, this repo included) and fixes `WORKTREE_SETUP` values that are not valid shell (six of seven repos checked); notes go after a `#`.

**Accepted residuals in the scripts:** truncated-but-successful reads other than blobs and `ls-files`; clean/smudge filters; a worktree created in the instant before its branch is deleted; the window between the last PR re-read and GitHub's merge; hostile local checkouts. Not yet exercised for real: a GitHub merge, hosted CI, a Mybuddy notification.

## Amendments after waves 2 and 3 (lead, 2026-12-27)

T3, T4 and a new task T8 are merged into `kit-v13-int`. Only T7 remains.

**T8 (added).** Safe removal moved out of skill prose into `scripts/orch-cleanup`, sharing code in `hooks/lib.sh` with `orch-merge`. Five review rounds had each found a defect in the hand-written helper, and one of them was also in `orch-merge`.

**Contract changes since the first amendments:**
- `orch-cleanup --safe <full commit OID | <remote>/<main>> [--worktree <path>] [--branch <name>]... [--remote-branch <name>]...`. One JSON object with `removed`, `kept` and `absent`. Only `orch/`, `spec/` and `t3/` branches can be named. It stops at the first thing it cannot prove safe, so the lead makes one call per leftover.
- A tip is removable when the safe commit or the pinned main tip contains it. With `--remote-branch`, the safe commit must be in pinned main, else `refused`. With no remote branch there is no push, and an unmerged safe commit needs a non-symbolic branch, tag or remote-tracking ref the call leaves alone.
- `orch-merge` deletes the task's remote branch after it confirms the merge by readback, when the reviewed SHA contains the remote tip (squash, rebase, merge and shard merges). `orch-cleanup` never deletes the remote branch of a closed unmerged PR or one left behind after a squash; `orch-sweep` lists those for the human.
- Kit cleanups take one repository-wide lock (`ph-orch-cleanup.lock` in the git common dir). If it is busy `orch-cleanup` is `refused`; `orch-merge` reports `merged` with the reason in `kept`, and a re-run finishes cleanup.
- A remote whose push URL differs from its fetch URL never has branches deleted.
- Every `orch-ledger` and `orch-merge` call runs in the lead's main checkout.
- Swarm: accepting a swarm authorises shard merges into `orch/NNNN-int` after review; the final PR keeps the full autonomy gate and `AUTO_MERGE` limits. The lead, not the integration task, runs each wave's Verify list; a wave is PASS only when every shard is merged and its full list passes. The lead may push `.ph-orch.json`, copied from main, to an existing integration branch to repair `WORKTREE_SETUP`; it is the only direct push the lead makes.
- `REVIEW` verdict token: `approve` (canonical, as in `orch-review`); the lead accepts `approved` too.
- After three open review rounds without approval, or sooner for a high-tier script change that keeps surfacing narrower cases, the lead states a threat model and offers the human a bounded final check: fixed scope, new findings filed as follow-ups.

**T7 also owns, in addition to its listed files:** `hooks/session-start.sh`; `template/**` and `tests/template-test.sh`; `docs/specs/kit-v13.md`; and wording-only edits in `skills/orch-dispatch`, `orch-sweep`, `orch-swarm`, `orch-spec`, `orch-review` SKILL.md limited to the items below.

**T7 work list carried from earlier tasks:**
- Install `orch-ledger`, `orch-merge` and `orch-cleanup` onto PATH; add `orch-cleanup` to the "Scripts" line in `orch-dispatch`; name it in `orch-spec` and `LEAD.md`, which still describe removing reviewer worktrees by hand.
- `hooks/session-start.sh`: stop asking before a kit upgrade (A5); list rows closed with `GBrain: pending` (F3).
- Bump the `v12` marker lines in the template files with `VERSION`.
- Upgrade step: set `REQUIRED_CHECKS` (`[]` where a repo has no CI, this repo included); fix `WORKTREE_SETUP` values that are not valid shell (notes go after a `#`); recommend GitHub's "Automatically delete head branches".
- `LEAD.md §Autonomy`: one line for the shard-merge rule above. `LEAD.md` and `template/AGENTS.md`: the verdict token.
- Plan template: a field for the per-wave Verify list of a swarm item.
- `orch-dispatch`: line 174 says CI does not apply to a shard (reported checks still stop the merge); line 187 says to fix a broken `WORKTREE_SETUP` on main only. Trim the file where text repeats `LEAD.md` or a script's own behaviour (it grew from 22.9KB to about 31KB).
- `orch-init` line 45 and `README.md` line 119: 4 running implementers, not 8 children. `orch-init` line 115: the `e2e` exception for unasked swarms.
- Spec text to bring into line: G1 (lead runs wave checks), D6 line 119 (who deletes which remote branch), G4 (a `Risk: high` shard gets the `high` tier), C4 verdict token.

**Accepted residuals in the scripts:** two `ls-files` calls returning the same truncated output; truncated-but-successful reads other than blobs and `ls-files`; a remote delete also removes the local ref the fetch mapping points at; the cleanup lock covers only kit scripts, not T3 or `git fetch --prune`; interrupted `orch-merge` cleanup does not report the removal in flight (a re-run finishes it); the window between the last PR re-read and GitHub's merge; hostile local checkouts. Not yet exercised for real: a GitHub merge, hosted CI, a Mybuddy notification, a swarm.

## Amendments after the release review (lead, 2026-12-27)

- **T9** (#32) fixed nine integration findings from the release review of #31, and six more found in its own two review rounds. No script under `scripts/orch-*` or `hooks/` changed.
- **`REQUIRED_CHECKS`** supersedes the two lines above that say the upgrade writes `[]` where a repo has no CI: the upgrade preserves an existing value, never infers `[]`, and writes `null` until the human confirms the check list. `[]` is written only after the human confirms the repo has no CI of any kind. While it is `null`, merges to main report `checks-missing`.
- **Autonomy column** is a required part of the v12 to v13 upgrade. Only the ledger archive is an offer, and the sweep never archives unasked.
- **Levels that differ**: when the item row and the spec header name different autonomy levels, the more restrictive applies and the lead asks the human before raising either (`LEAD.md` §Autonomy).
- **Item rows** of multi-task items stay open at `deps: <task keys>`, go to `lead: close` before the last task closes, and the sweep finishes them.
- **Final-PR test** (`orch-swarm` "Final PR") decides whether a merged PR from `orch/NNNN-int` may close shard rows. Every swarm logs `swarm started` on its integration row.
- **Ledger relocation**: `orch-init` pushes the move before `LEDGER` changes.
- **`orch-fix` and `orch-deslop`** take the PR's real base and head from `gh pr view`.
- **Follow-ups, not done**: propagate read failures in `hooks/lib.sh` helpers (branch read, PR-reference scan); `update.sh` installs and records an unpushed local commit on a checkout ahead of origin; `install.sh` links skills and hooks into the default home directories even when a harness config override is set; the "no CI" wording in `orch-init` noted in T9 round 2.
