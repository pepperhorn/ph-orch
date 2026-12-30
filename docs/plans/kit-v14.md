# Plan: Kit v14

- **Spec:** ../specs/kit-v14.md (approved 2026-12-30)
- **Base:** main, kit v13 plus the v14 spec
- **Ships as:** integration branch `kit-v14-int`, then one release PR to `main`. Merging that PR is the rollout to every machine, so the human approves it
- **Verification (whole item):** `bash tests/hooks-test.sh`, `bash tests/context-test.sh`, `bash tests/scripts-test.sh`, `bash tests/template-test.sh` and `bash tests/gate-test.sh`. They are independent, so run them at the same time

## Approach

One script, `orch-gate`, makes the decision and writes the record. Everything else reads that record. T1 builds it against the contract below. The other tasks rely only on the contract, so they can run beside it. No file has two writers.

After an upgrade nothing merges on its own, because a missing `AUTO_MERGE_STAGE` means `shadow`. That includes repos on `small`, which merge small PRs today. T6 tells the human this during the upgrade.

## Shared names (contract between tasks)

**Settings** in `.ph-orch.json`, read from the PR's base branch:

| Key | Values | Missing means |
|---|---|---|
| `AUTO_MERGE` | `off`, `small`, `policy` | `off` |
| `AUTO_MERGE_MAX_LINES` | number, used by `small`, capped at 250 | 50 |
| `AUTO_MERGE_STAGE` | `shadow`, `first`, `full` | `shadow` |
| `AUTO_MERGE_RESUMED` | number of the PR whose stop the human cleared | none |
| `MERGE_DEPLOYS` | `no`, `yes`, `unknown` | `unknown` |
| `VERIFY_CONFIRMED` | the exact `VERIFY_CMD` text the human confirmed | not confirmed |
| `PROTECTED_PATHS` | list of globs added to the defaults | none |

A value outside the list counts as missing. `REQUIRED_CHECKS` and `VERIFY_CMD` keep their v13 meaning.

**Command:**

```
orch-gate <PR> --sha <full sha> --key <K> --autonomy gated|item|e2e --kind planned|quick
  --impl-vendor <vendor> --review <url>=<vendor>…      one per review round, every round
  [--justification <file>] [--human-approval <file>] [--group <PR,PR>] [--final | --result <file>]
```

- With no mode flag it is the preliminary run. It reports the limits even while checks are outstanding.
- `--final` enforces every condition. Only `orch-merge` uses it. `--result` adds the main branch's verify result to the record after a merge, and is also only for `orch-merge`.
- `--group` names PRs that only work together, taken from the plan.
- `--human-approval` is JSON: `source` (`thread` or a Mybuddy marker), `quote`, `pr` and `sha`.
- One JSON object on stdout. Exit `0` allowed, `2` not allowed, `1` error.

**Record:** one PR comment that starts with `<!-- ph-orch:gate v1 -->`, then readable text, then one fenced `json` block:

| Field | Content |
|---|---|
| `v`, `pr`, `sha`, `base`, `key`, `at` | identity |
| `decision` | `allowed`, `human`, `not-ready` or `stopped` |
| `would` | the decision the policy would give at stage `full`. Used in `shadow` |
| `reasons` | list of `{code, detail}` |
| `size` | `counted`, `excluded` by kind, `related` PRs, `total` |
| `door`, `risk` | `risk` has `chance`, `impact`, `score` and `rating` |
| `reviews` | URL, vendor, SHA and verdict of each |
| `findings` | ID, class, state (`open`, `fixed`, `withdrawn` or `deferred`) and the review that closed it |
| `tests`, `justification`, `humanApproval` | evidence |
| `result` | `null` until merged, then `merged`, `mergeCommit`, `mainVerify` (`passed` or `failed`) and `autonomous` |

`human` applies when a limit is hit and no condition has failed for good. Outstanding checks go in `reasons` beside it. `stopped` wins over `human`, and `human` wins over `not-ready` in a preliminary run.

**Reviewer lines**, one each, right before the final `REVIEW` line and in the posted review:

```
Door: two-way | one-way — <how it would be undone>
Risk: <chance> x <impact> = <score> — <most likely way it goes wrong>
Tests: relevant | not enough — <tests that would fail if this broke>
Scope: inside | outside — <what is outside>
Protected: none | <subsystem>
```

**Finding line** in a review: `- [R<round>-<n>] blocker|cleanup|note — <file:line> — <text>`. A second reviewer in the same round uses `R<round>b-<n>`. A later review closes one with `- [R1-2] fixed — <evidence>` or `- [R1-2] withdrawn — <reason>`.

**Ledger:** a `## Cleanup` table with columns `ID | Module | Finding | Evidence | PR | Date | Deferred | Status`.

**Plan template:** each task gets `- **Stands alone:** yes | no, with <tasks>`.

**Runner check:** `orch-runners` prints one JSON object with `visibility`, `owner`, `blacksmithInstalled` (`true`, `false` or `"unknown"`) and `mismatches` (`file`, `line`, `runner`, `expected`).

## Verification risks

- **The gate allows something it shouldn't.** This is the must-not-break check. `tests/gate-test.sh` runs every refusal in the spec's acceptance list against a fake `gh`. T1 must also break the gate on purpose in at least five places (size count, stale SHA, open blocker, stop state, protected rename) and show the suite fails each time.
- **The gate refuses everything.** Tests that only check refusals can't see this. The suite needs an allowed case for each `allowed` cell of the table.
- **Skill wording drifts from the parser.** T4's review template and T1's parser must agree. `tests/gate-test.sh` parses the example review taken from `skills/orch-review/SKILL.md` itself, not a copy. T1 lands that test with a skip if the example is missing. The integration check makes the skip a failure.
- **Upgrade surprises.** T6 tests the v13 to v14 upgrade for repos on `small` and on `off`.

## Tasks

### T1: The gate
- **Depends on:** —
- **Kind:** impl
- **Risk:** high
- **Owns:** `scripts/orch-gate` (new), `scripts/orch-merge`, `hooks/lib.sh`, `tests/gate-test.sh` (new), `tests/scripts-test.sh`
- **Acceptance:** spec section C, the settings and record above, the "when it goes wrong" rules, and every `orch-gate` and `orch-merge` acceptance criterion
- **Verify:** `bash tests/gate-test.sh`, `bash tests/scripts-test.sh`, `bash tests/hooks-test.sh`
- **Notes:** Bash and `jq`, in the style of `orch-merge`. Paginate everything read from GitHub, and refuse on an incomplete list. `orch-merge` into the main branch runs the gate with `--final` using the arguments in the record, right before it merges. Merges into `orch/NNNN-int` don't use the gate. `orch-merge` writes `result` as soon as main verify ends. A crash before that leaves `null`, which the next run reads as `stopped`. Running `orch-merge` again on a merged PR fills the result in. Comments that aren't from the authenticated account are ignored.

### T2: Guarding the settings, and the runner check
- **Depends on:** —
- **Kind:** impl
- **Risk:** high
- **Owns:** `hooks/lead-guard.sh`, `hooks/lead-post.sh`, `hooks/gate-settings.sh` (new), `tests/hooks-test.sh`, `scripts/orch-runners` (new), `tests/runners-test.sh` (new)
- **Acceptance:** loosening a gate setting needs `Human: "<quote>"` in the commit message, and tightening doesn't; `orch-runners` meets section G
- **Verify:** `bash tests/hooks-test.sh`, `bash tests/runners-test.sh`
- **Notes:** Compare parsed values, not diff text. A deleted or unreadable key counts as loosening unless the missing value is stricter. Removing a `REQUIRED_CHECKS` entry, or changing `VERIFY_CMD`, is loosening. Settings logic goes in `gate-settings.sh`, because T1 owns `lib.sh`. If the app's install state can't be read, `orch-runners` says `"unknown"` and proposes nothing.

### T3: Templates
- **Depends on:** —
- **Kind:** impl
- **Risk:** low
- **Owns:** `template/**`, `tests/template-test.sh`
- **Acceptance:** `LEAD.md` carries the policy table, conditions and limits, human approval, stopping, the Cleanup table and the finding rules. The ledger and plan templates have the new parts. `AGENTS.md` stays within its size limit
- **Verify:** `bash tests/template-test.sh`
- **Notes:** State each rule once. `LEAD.md` explains what the gate decides, and leaves the exact rules to the script. Remove v13's separate `AUTO_MERGE` limits text.

### T4: Review and fix playbooks
- **Depends on:** —
- **Kind:** impl
- **Risk:** low
- **Owns:** `skills/orch-review/SKILL.md`, `skills/orch-fix/SKILL.md`
- **Acceptance:** section B's rating, section D's classes, narrowing and stop sign, the reviewer lines and finding lines above, blind second reviews, and recovery of a review that can't be parsed
- **Verify:** `bash tests/template-test.sh`, plus one trial review of a merged PR whose output matches the contract
- **Notes:** Include one complete example review between `<!-- example:begin -->` and `<!-- example:end -->` for T1's test.

### T5: Lead playbooks
- **Depends on:** T1, T2, T3, T4
- **Kind:** impl
- **Risk:** high
- **Owns:** `skills/orch-dispatch/SKILL.md`, `skills/orch-sweep/SKILL.md`, `skills/orch-swarm/SKILL.md`, `skills/orch-spec/SKILL.md`, `skills/orch-grill/SKILL.md`
- **Acceptance:** the gate runs before the human is asked; paired reviews start together; disputes go to the next reviewer; sections E and G in the sweep; grill explains the levels as they now work
- **Verify:** `bash tests/template-test.sh`, plus a dry run of dispatch section F against T1's fixtures for `allowed`, `human`, `not-ready` and `stopped`
- **Notes:** `orch-dispatch` is already long. Cut what the gate now decides instead of adding to it.

### T6: Install, upgrade and release
- **Depends on:** T1, T2, T3, T4, T5
- **Kind:** impl
- **Risk:** high
- **Owns:** `install.sh`, `update.sh`, `share-gbrain.sh`, `skills/orch-init/**`, `hooks/session-start.sh`, `README.md`, `VERSION`, `tests/install-test.sh` (new)
- **Acceptance:** `orch-gate` and `orch-runners` are linked; `orch-init` asks for `MERGE_DEPLOYS`, `VERIFY_CONFIRMED` and `PROTECTED_PATHS`, leaves `AUTO_MERGE` alone, and says that merges now wait for the human until the stage moves up
- **Verify:** the whole-item verification
- **Notes:** Two v13 leftovers go here. `share-gbrain.sh` and `README.md` still name the old GBrain address on make-1. `codex plugin list` can hang for minutes on make-1, so give each `codex` and `claude` plugin call a 30-second limit and carry on with a warning.

### T7: Mybuddy (repo `pepperhorn/mybuddy`)
- **Depends on:** T1
- **Kind:** impl
- **Risk:** high
- **Owns:** its own spec, plan and PR in that repo, through its lead
- **Acceptance:** spec section F and its two acceptance criteria
- **Verify:** `bun run ci`
- **Notes:** It reads the record and never writes it. It ships after the v14 release, with prompting switched off at first. `merge: ask` for other repos can go in earlier, because it only tightens.

## Order

| Wave | Tasks | Then |
|---|---|---|
| 1 | T1, T2, T3, T4 at the same time | merge into `kit-v14-int` as each is approved |
| 2 | T5 | the integrated dry run |
| 3 | T6 | release PR for the human |
| after release | T7, then `scale-to-song` in `shadow` | the human moves the stage up |

High-risk tasks get a review from a different vendor at the `high` tier. The release PR gets two, because it is over 1,000 lines and reaches every machine.
