# Plan: Kit v14

- **Spec:** ../specs/kit-v14.md (approved 2026-12-30)
- **Base:** main, kit v13 plus the v14 spec
- **Ships as:** integration branch `kit-v14-int`, then one release PR to `main`. Merging that PR is the rollout to every machine, so the human approves it
- **Verification (whole item):** `bash tests/hooks-test.sh`, `bash tests/context-test.sh`, `bash tests/scripts-test.sh`, `bash tests/template-test.sh`, `bash tests/gate-test.sh`, `bash tests/runners-test.sh`, `bash tests/playbooks-test.sh` and `bash tests/install-test.sh`. They are independent, so run them at the same time

## Approach

One script, `orch-gate`, makes the decision and writes the record. Everything else reads that record. T1 builds it against the contract below. The other tasks rely only on the contract, so they can run beside it. No file has two writers.

After an upgrade nothing merges on its own, because a missing `AUTO_MERGE_STAGE` means `shadow`. That includes repos on `small`, which merge small PRs today. T6 tells the human this during the upgrade.

## Shared names (contract between tasks)

### Settings

In `.ph-orch.json`, read from the PR's base branch:

| Key | Values | Missing means |
|---|---|---|
| `AUTO_MERGE` | `off`, `small`, `policy` | `off` |
| `AUTO_MERGE_MAX_LINES` | whole number, used by `small`, capped at 250 | 50 |
| `AUTO_MERGE_STAGE` | `shadow`, `first`, `full` | `shadow` |
| `AUTO_MERGE_RESUMED` | list of PR numbers whose stop the human cleared | empty |
| `MERGE_DEPLOYS` | `no`, `yes`, `unknown` | `unknown` |
| `VERIFY_CONFIRMED` | the exact `VERIFY_CMD` text the human confirmed | not confirmed |
| `PROTECTED_PATHS` | list of globs added to the defaults | none |

- `REQUIRED_CHECKS` and `VERIFY_CMD` keep their v13 meaning.
- A numeric string such as `"20"` is read as the number, because v13 repos store it that way.
- **A key that is present but invalid never falls back to a default.** The decision is `human` with code `config-invalid`.
- T1 and T2 test the same cases from `tests/fixtures/gate-settings.json`: each row has a before, an after, the parsed values, and `looser`, `stricter` or `same`. The lead commits that file to `kit-v14-int` before wave 1, and neither task edits it. It covers `REQUIRED_CHECKS` from `null` to `[]`, confirmation changes and resuming.

### Commands

| Command | Used by | Does |
|---|---|---|
| `orch-gate size <PR>` or `orch-gate size --base <ref> --head <ref>` with `--input <file>` | lead, before it delegates reviews | Reads only. Returns the size, related PRs, total, band and number of reviews needed |
| `orch-gate check <PR> --input <file>` | lead, after an approval and before asking the human | Decides and writes the record |
| `orch-gate final <PR> --sha <sha>` | `orch-merge` only | Reads the stored input, checks everything again and writes `authorised` |
| `orch-gate result <PR> --verify passed\|failed\|interrupted` | `orch-merge` only | Adds the main branch's verify result |

**The input file** is stored whole in the record, so a new session can finish the job:

- `key`, `kind` (`planned`, `quick` or `adopted`), `autonomy`, `implementer` (`vendor`, `thread`)
- `group`: tasks that only work together, each with its PR number, or `null` and a line estimate if it has no PR yet. An unknown total goes to the human
- `splitFrom`: the PR or branch this was split from after it hit a limit
- `unrelated`: PRs a reviewer excluded from the size, with the review URL
- `reviews`: one entry per seat per round, with `round`, `seat` (`a` or `b`), `thread`, `vendor`, `sha`, `url` and `coverage` (`full` or `delta`)
- `justification`: text
- `humanApproval`: `source` (`thread` or a Mybuddy marker), `quote`, `pr` and `sha`. For a marker the gate runs `buddy-verify` itself, with the lead's thread id, and uses the decision it returns

Every run compares the input with GitHub and with these files on the base branch. A required item that is missing, or anything that contradicts them, is refused:

| `kind` | Required | Autonomy |
|---|---|---|
| `planned` | ledger row, approved spec, plan task, implementer | the lower of the ledger row and the spec header |
| `quick` | ledger row, implementer. No spec or plan | always `gated` |
| `adopted` | ledger row. No spec, plan or handoff | always `gated`. An unknown implementer goes to the human |

For `planned`, the gate reads the task's `Stands alone` line and those of the item's other tasks, and works out the group itself, in both directions. An input `group` that leaves one out is refused. A plan without those lines gives an unknown total, which goes to the human.

### Reviews

- The gate reads **every** review on the PR, whoever posted it. Each review with a verdict or findings must be in `reviews`, or be named by a valid `Recovers:` line in a review that is. Anything else is refused. A recovered original needs no seat, thread or vendor and never counts as an approval. Its unresolved threads still block. The account filter applies only to gate records.
- Each seat's first entry must be `full`. A `delta` counts only if the same vendor has an earlier `full` review on this PR.
- Two seats must have different `thread` and `vendor` values, and neither can match the implementer's. Both must approve the current head.
- The strictest door, risk, `Tests`, `Scope` and `Protected` answer wins.

Reviewer lines, one each, in the posted review and right before the final `REVIEW` line:

```
Door: two-way | one-way — <how it would be undone>
Risk: <chance> x <impact> = <score> — <most likely way it goes wrong>
Tests: targeted | relevant | not enough — <tests that would fail if this broke>
Scope: inside | outside — <what is outside>
Protected: none | <subsystem>
```

Above 250 lines, `Tests` must be `targeted`.

Finding lines in a review:

```
- [R1a-2] blocker | cleanup | note — <module> — <file:line> — <text>
- [R1a-2] fixed — <evidence>
- [R1a-2] withdrawn — <reason>
Recovers: <url of a review that can't be parsed>
```

`R1a-2` is round 1, seat a, finding 2. The full ID is `<PR>/R1a-2`, which is unique in the ledger. After `Recovers:`, the review lists the original's findings under its own IDs.

### Decisions

The first row that matches gives the decision:

| Order | When | `decision` | `check` exits | `final` |
|---|---|---|---|---|
| 1 | input or GitHub evidence is missing, contradictory or can't be read | `not-ready` | 2 | refuses |
| 2 | a condition has failed: a stale review, an open blocker or a failed check | `not-ready` | 2 | refuses |
| 3 | the repo is stopped, and there's no valid human approval for this SHA | `stopped` | 2 | refuses |
| 4 | a limit is hit or the stage is `shadow`, and there's no valid human approval for this SHA | `human` | 2 | refuses |
| 5 | checks are still outstanding | `not-ready`, code `checks-pending` | 2 | refuses |
| 6 | a valid human approval was needed | `allowed`, `by: human` | 0 | merges |
| 7 | anything else | `allowed`, `by: policy` | 0 | merges |

- Human approval authorises **one merge**. It never clears a stop, so a revert can be approved while the repo stays stopped. Only `AUTO_MERGE_RESUMED` clears one.
- `would` holds what the decision would be at stage `full`.
- `orch-merge` gains two outcomes: `gate-human` and `gate-refused`, each with the gate's reasons. Its other outcomes don't change.

### Record

One PR comment by the authenticated account. It starts with `<!-- ph-orch:gate v1 -->`, then has readable text and one fenced `json` block:

| Field | Content |
|---|---|
| `v`, `repo`, `pr`, `sha`, `base`, `at` | identity |
| `decision`, `by`, `would`, `reasons` | as above. `reasons` is a list of `{code, detail}` |
| `size` | `counted`, `excluded` by kind, `related`, `total`, `band` |
| `door`, `risk`, `tests`, `scope`, `protected` | combined answers. `risk` has `chance`, `impact`, `score`, `rating` |
| `findings` | full ID, class, module, `file:line`, text, state (`open`, `fixed`, `withdrawn`, `deferred`) and closing review |
| `input` | the whole input file |
| `authorised` | `{by, sha, at}`, written **before** the merge |
| `result` | `mergeCommit` and `verify`, a list of `{at, commit, outcome}` that is only ever added to. `outcome` is `passed`, `failed` or `interrupted` |

### Stops

- An autonomous merge is a merged PR with a `policy` authorisation. The gate finds them from GitHub's merged PRs. Any one of them with an unresolved failure stops the repo.
- `orch-merge` that finds its PR already merged, with `authorised` set and no `verify` entry, adds `interrupted` **before** it verifies again.
- It is a stop if any `verify` entry says `failed` or `interrupted`, or if there's no entry at all. **A later pass doesn't clear it**, so running `orch-merge` again can finish the paperwork but can't restart autonomy.
- Three autonomous merges reverted in 30 days is also a stop. A revert PR's body has the line `Reverts: #<n>`.
- The human clears a stop by having its PR number added to `AUTO_MERGE_RESUMED`. For the reverts rule, that is the latest reverted PR.

### Human instructions for looser settings

A commit that loosens a gate setting has a `Human: "<quote>"` line in its message. There are two layers:

1. `lead-guard` checks before a push. It compares the settings in every unpushed commit, and refuses a command that commits and pushes together while `.ph-orch.json` has changes.
2. **The gate checks as well.** It walks the base branch's changes to `.ph-orch.json` since the v14 upgrade. Any loosening without the line gives `human`, code `settings-unconfirmed`. This catches whatever a hook misses.

### Other names

- **Ledger:** a `## Cleanup` table with columns `ID | Module | Finding | Evidence | PR | Date | Deferred | Status`.
- **Plan template:** each task gets `- **Stands alone:** yes | no, with <tasks>`.
- **Mybuddy support check:** `buddy supports merge-records` exits `0` once Mybuddy sends merge alerts from gate records. Older versions exit with an error, which means no.
- **Runner check:** `orch-runners` prints one JSON object with `visibility`, `owner`, `blacksmithInstalled` (`true`, `false` or `"unknown"`) and `mismatches` (`file`, `line`, `runner`, `expected`). A runner name it can't resolve from a matrix or variable is listed as `unresolved`.

### Settled during wave 1

- **`group` entries:** `{task, pr, lines}`. `pr` is a number or `null`, and `lines` is read only when `pr` is `null`.
- **`unrelated` entries:** `{pr, url}`. The review at `url` must have the line `Unrelated: #<pr> — <reason>`, and the gate records that reason.
- **`orch-gate size` prints** `{outcome: "sized", size, reviewsNeeded}`, with `size` as in the record. `band` is `0-250`, `251-500`, `501-1000` or `1001+`, taken from `total`, not from `counted`.
- **Two reviews are a condition above 500 lines**, by `total` and whatever the risk. Human approval doesn't lift it. It can lift the vendor rule, so when only one vendor is available the second review may be another session from the same vendor.
- **`settings-unconfirmed` clears** once a later commit makes the settings no looser than before the unconfirmed change. They can then be loosened again with a `Human:` line. "Since the v14 upgrade" starts at the first base commit whose `kitVersion` is v14 or later, that commit included. Without one, the decision is `human`. So T6's setup and upgrade commits need a `Human:` line whenever they loosen a setting.
- **Reason codes** are listed in the header of `scripts/orch-gate`.
- **`orch-runners` with an unknown install state** proposes no move *to* Blacksmith, because those jobs could wait forever. A public repo on Blacksmith still gets `expected: "github-hosted"`, which needs no app.
- **`lead-guard` covers plain cases only:** a push of the main branch that has an unconfirmed loosening, and a command that commits and pushes while `.ph-orch.json` has changes. It doesn't try to understand every form of a shell command. When it can't tell, it lets the push through, because blocking normal work costs more than a miss: the gate reads the base branch's history and sends every merge to the human until the change is confirmed or undone.
- **Merge events are separate comments.** GitHub can't refuse a stale edit, so a slow `check` could overwrite a failed verify. The record stays one comment that `check` and `final` may replace, and it never holds `authorised` or `result`. Those become events: new comments that start with `<!-- ph-orch:gate-event v1 -->` and hold one JSON object, `{v, repo, pr, sha, event, at, …}`. `event` is `authorised` (with `by`) or `verify` (with `mergeCommit`, `commit` and `outcome`). **No one ever edits or deletes an event.** Stops are read from events only. Where this plan says `authorised` or `result.verify`, read these events.
- **Settings history:** each unconfirmed loosening stands on its own until a later commit undoes it. A commit that undoes one can itself be a new unconfirmed loosening. The guard and the gate follow the same rule in separate walks, because they fail in opposite directions: what can't be compared passes the guard and is refused by the gate.
- **Approvals:** a dismissed review, or one GitHub shows as `CHANGES_REQUESTED`, never counts as an approval. Its findings still count. Only a reviewer who is independent of the implementer can close a finding.
- **A stop is any unresolved failure, not only the latest merge.** The repo is stopped while any merged PR that has a `policy` authorisation also has a failed, interrupted or missing verify, and isn't in `AUTO_MERGE_RESUMED`. This replaces "the latest one" under Stops. If a PR has both a `policy` and a `human` authorisation, it counts as autonomous here, which can only add a stop.
- **Lint-only CI** goes to the human, unless `REQUIRED_CHECKS` is `[]` and `VERIFY_CMD` is confirmed. The human has then said that the tests are in `VERIFY_CMD`, which `orch-merge` runs on every merge, so a lint job beside it changes nothing.
- **From the release review:** an `Unrelated:` line counts only in an approving review of the current head. `orch-merge` runs `VERIFY_CMD` and every `--verify` on the candidate and again on main, before it writes the one verify event. A review that asks for changes but opens no readable finding needs a `Recovers:` review.
- **`MAX_STAGE`** in `scripts/orch-gate` caps every repo's stage. Setting it to `shadow` in a kit PR sends every merge to the human. It is how v14 is turned off, because a plain revert would leave upgraded projects on scripts without the gate.
- **The lead's thread id** for `buddy-verify` comes from `T3CODE_THREAD_ID`. Without it, a marker approval doesn't count.

## Verification risks

- **The gate allows something it shouldn't.** This is the must-not-break check. `tests/gate-test.sh` runs every refusal in the spec's acceptance list against a fake `gh`. T1 must also break the gate on purpose in at least six places (size count, stale SHA, open blocker, a second review left out, a failed verify followed by a pass, protected rename) and show the suite fails each time.
- **The gate refuses everything.** Tests that only check refusals can't see this. The suite needs an allowed case for each `allowed` cell of the table.
- **Skill wording drifts from the parser.** T4's review template and T1's parser must agree. `tests/gate-test.sh` parses the example review taken from `skills/orch-review/SKILL.md` itself, not a copy. T1 lands that test with a skip if the example is missing. With `GATE_TEST_STRICT=1`, which T5, T6 and the whole-item verification set, a skip is a failure.
- **Upgrade surprises.** T6 tests the v13 to v14 upgrade for repos on `small` and on `off`.

## Tasks

### T1: The gate
- **Depends on:** —
- **Kind:** impl
- **Risk:** high
- **Owns:** `scripts/orch-gate` (new), `scripts/orch-merge`, `hooks/lib.sh`, `tests/gate-test.sh` (new), `tests/scripts-test.sh`
- **Acceptance:** spec section C and the whole contract above, except `lead-guard` and `orch-runners`; every `orch-gate` and `orch-merge` acceptance criterion
- **Verify:** `bash tests/gate-test.sh`, `bash tests/scripts-test.sh`, `bash tests/hooks-test.sh`
- **Notes:** Bash and `jq`, in the style of `orch-merge`. Paginate everything read from GitHub, and refuse an incomplete list. Merges into `orch/NNNN-int` don't use the gate. If the band changes between `check` and `final`, refuse with the number of reviews now needed. Test each decision row, an interruption before and after `authorised`, the merge and `result`, later commits on main, and running recovery twice before any other gate run. Test each `kind`, a sibling task left out of `group`, and an adopted PR with a recovered prose review.

### T2: Guarding the settings, and the runner check
- **Depends on:** —
- **Kind:** impl
- **Risk:** high
- **Owns:** `hooks/lead-guard.sh`, `hooks/lead-post.sh`, `hooks/gate-settings.sh` (new), `tests/hooks-test.sh`, `scripts/orch-runners` (new), `tests/runners-test.sh` (new)
- **Acceptance:** loosening a gate setting needs `Human: "<quote>"` in the commit message, and tightening doesn't; `orch-runners` meets section G
- **Verify:** `bash tests/hooks-test.sh`, `bash tests/runners-test.sh`
- **Notes:** Compare parsed values, not diff text, using the shared fixtures. Removing a `REQUIRED_CHECKS` entry, or changing `VERIFY_CMD`, is loosening. `gate-settings.sh` holds the comparison. T1's gate calls it through one function, `ph_settings_change <before> <after>`, which prints `looser`, `stricter` or `same`; until T2 lands, T1 tests against a stub. Cover combined commands, staged changes, amended commits and several commits at once, and show that the remote branch hasn't moved after a refusal. If the app's install state can't be read, `orch-runners` says `"unknown"` and proposes nothing.

### T3: Templates
- **Depends on:** —
- **Kind:** impl
- **Risk:** low
- **Owns:** `template/**`, `tests/template-test.sh`
- **Acceptance:** `LEAD.md` carries the policy table, conditions and limits, human approval, stopping, the Cleanup table and the finding rules. The ledger and plan templates have the new parts. `AGENTS.md` stays within its size limit
- **Verify:** `bash tests/template-test.sh`
- **Notes:** Leave the version markers at v13. T6 moves them. State each rule once. `LEAD.md` explains what the gate decides, and leaves the exact rules to the script. Remove v13's separate `AUTO_MERGE` limits text.

### T4: Review and fix playbooks
- **Depends on:** —
- **Kind:** impl
- **Risk:** low
- **Owns:** `skills/orch-review/SKILL.md`, `skills/orch-fix/SKILL.md`
- **Acceptance:** section B's rating, section D's classes, narrowing and stop sign, the reviewer lines and finding lines above, blind second reviews, and recovery of a review that can't be parsed
- **Verify:** `bash tests/template-test.sh`, plus one trial review of a merged PR, written to a file and never posted, whose output matches the contract
- **Notes:** Include one complete example review between `<!-- example:begin -->` and `<!-- example:end -->` for T1's test.

### T5: Lead playbooks
- **Depends on:** T1, T2, T3, T4
- **Kind:** impl
- **Risk:** high
- **Owns:** `skills/orch-dispatch/SKILL.md`, `skills/orch-sweep/SKILL.md`, `skills/orch-swarm/SKILL.md`, `skills/orch-spec/SKILL.md`, `skills/orch-grill/SKILL.md`, `tests/playbooks-test.sh` (new)
- **Acceptance:** `orch-gate size` runs before reviews are delegated; the log line for each review has every field the input needs; the gate runs before the human is asked; paired reviews start together; disputes go to the next reviewer; the lead prepares a revert PR as soon as main fails verify; sections E and G in the sweep; grill explains the levels as they now work
- **Verify:** `GATE_TEST_STRICT=1 bash tests/gate-test.sh`, `bash tests/playbooks-test.sh`, `bash tests/template-test.sh`
- **Notes:** `orch-dispatch` is already long. Cut what the gate now decides instead of adding to it. `playbooks-test.sh` runs the commands quoted in the skills against T1's fixtures for each decision row. For cleanup rows it covers filing, merging duplicates, each of the three thresholds, a repeated sweep and two missed runs.

### T5b: Ledger alerts
- **Depends on:** T1
- **Kind:** impl
- **Risk:** low
- **Owns:** `scripts/orch-ledger`, `tests/scripts-test.sh` (after T1 has merged)
- **Acceptance:** with a Mybuddy that supports merge records, a merge wait sends nothing from `orch-ledger`, and Mybuddy's own alert is the only one
- **Verify:** `bash tests/scripts-test.sh`
- **Notes:** `orch-ledger` sends plain text today, which can't be approved by replying. Mybuddy's alert can, so that is the one to keep, even though it can come up to 10 minutes later. Skip only a wait on a merge whose PR has a gate record. Every other `human:` wait, and any Mybuddy without support, works as it does now.

### T6: Install, upgrade and release
- **Depends on:** T1, T2, T3, T4, T5, T5b
- **Kind:** impl
- **Risk:** high
- **Owns:** `install.sh`, `update.sh`, `skills/orch-init/**`, `hooks/session-start.sh`, `README.md`, `VERSION`, `tests/install-test.sh` (new), and after T3 has merged the version markers in `template/**` and `tests/template-test.sh`
- **Acceptance:** `orch-gate` and `orch-runners` are linked; the version moves to v14 everywhere at once; the upgrade adds the Cleanup table to an existing ledger, and a second run changes nothing; `orch-init` runs the runner check, asks for `MERGE_DEPLOYS`, `VERIFY_CONFIRMED` and `PROTECTED_PATHS`, leaves `AUTO_MERGE` alone, and says that merges now wait for the human until the stage moves up
- **Verify:** the whole-item verification with `GATE_TEST_STRICT=1`
- **Notes:** Today `upgrade.sh` returns early for a ledger that already has the Autonomy column, so the new table needs its own step.

### T7: Mybuddy (repo `pepperhorn/mybuddy`)
- **Depends on:** T1
- **Kind:** impl
- **Risk:** high
- **Owns:** its own spec, plan and PR in that repo, through its lead
- **Acceptance:** spec section F and its two acceptance criteria; `buddy supports merge-records` exits `0`; a merge alert built from a record can be approved by replying to it, and goes out once per PR and head
- **Verify:** `bun run ci`
- **Notes:** It reads the record and never writes it. It ships after the v14 release, with prompting switched off at first. `merge: ask` for other repos can go in earlier, because it only tightens.

## Order

| Wave | Tasks | Then |
|---|---|---|
| 0 | the lead commits the shared settings fixtures to `kit-v14-int` | |
| 1 | T1, T2, T3, T4 at the same time | merge each into `kit-v14-int` as it is approved |
| 2 | T5, T5b | the integrated dry run |
| 3 | T6 | release PR for the human |
| after release | T7 | rollout below |

High-risk tasks get a review from a different vendor at the `high` tier. The release PR gets two, because it is over 1,000 lines and reaches every machine.

## Rollout checkpoints

The human approves each move to the next stage.

1. **Before the v14 release:** at least one real merge through v13's `orch-merge`, with approval.
2. **`shadow`:** `scale-to-song` first. Compare `would` with the human's choice on at least 10 PRs. PRs in other repos on `shadow` count too.
3. **`first`:** before turning it on, check `scale-to-song` for automatic deploys again, and have the human confirm its `VERIFY_CMD`.
4. **`full`:** after 10 autonomous merges with no revert.

## Shipped separately

Two v13 leftovers don't belong in this release. They go in their own small PR to `main`, which the human approves:

- `share-gbrain.sh`, `README.md` and `tests/template-test.sh` still name the old GBrain address on make-1.
- `codex plugin list` can hang for minutes on make-1 during `install.sh`. Give each `codex` and `claude` plugin call a 30-second limit, and carry on with a warning.

T6 also touches `install.sh` and `README.md`, so the reviewed PR (#38) was merged into `kit-v14-int` before T6 started. It can still go to `main` first, on its own.
