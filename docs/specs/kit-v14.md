# Kit v14: autonomous merges by risk, and less edge-case chasing

- **Status:** approved by the human on 2026-12-30, through a verified Mybuddy relay (alert `ady2`)
- **Author:** lead (Claude) · **Date:** 2026-12-30
- **Base:** kit v13, merged in #31 on 2026-12-30. This builds on `orch-merge`, `LEAD.md` and the autonomy levels
- **Companion:** a change to `pepperhorn/mybuddy` (section F), specced and shipped there

## Problem

1. **Too many merges wait for the human.** Between 2026-11-24 and 2026-12-30 Mybuddy sent 252 merge alerts for 197 PRs, about 7 a day. The kit's limit for merging without asking is 50 changed lines in most repos, and it counts docs and lockfiles.
2. **Mybuddy can't take that load today.** It has been in dry run throughout, and by design it refuses to merge in ph-orch repos (232 refusals: "the lead merges"). In other repos its merge gate checks CI, size, paths and open threads, but not whether anyone reviewed the PR.
3. **Size is the only risk measure.** Nothing records whether a change can be undone, or what happens if it is wrong.
4. **Some reviews chase edge cases.** Of 242 recently merged PRs in 9 ph-orch repos, 37 (15%) took three or more review rounds. The rate is 8% up to 250 lines and 44% from 501 to 1,000. v13 only offers a bounded final check after three `high` rounds.

Sizes here leave out docs, lockfiles, generated files and tests. They come from the first 100 files of each PR, so they are approximate.

| Substantive lines | Merged PRs | Three or more rounds |
|---|---|---|
| up to 250 | 152 (63%) | 12 |
| 251–500 | 31 (13%) | 5 |
| 501–1,000 | 25 (10%) | 11 |
| over 1,000 | 34 (14%) | 9 |

## Goals

- G1. The lead merges low-risk, reviewed, tested PRs without asking, under limits a script enforces.
- G2. Every reviewed PR carries a door rating and a risk score that decide who may merge it.
- G3. Reviews block on what matters in this PR. Rare edge cases go to a cleanup run and aren't lost.
- G4. Each merge leaves a record in the PR that a person can audit.

## Non-goals

- Mybuddy doesn't review or merge ph-orch PRs.
- No automatic production deploys, and no change to branch protection.
- No merge queue. `orch-merge` already tests the reviewed SHA merged into the current base, and starts again if the base moves.

## Behaviour

### A. Who decides

**The lead of each repo decides and merges.** It has the spec, the findings and the checkout, and `orch-merge` already pins the SHA, verifies the combined result and cleans up. A second agent with merge rights would add races and know less.

The lead also wants its own work merged, so it doesn't mark its own homework:

| Part | Who | Can the lead override it? |
|---|---|---|
| Size, protected paths, checks, review SHA | `orch-gate`, a script | No |
| Door, risk score, scope, protected subsystems, finding classes | the reviewer | It can make them stricter, never looser |
| Merge | the lead, through `orch-merge`, which runs `orch-gate` itself | Only the human can lift a limit |
| Noticing a stalled PR | Mybuddy's sweep | It prompts the lead and never approves |

### B. Door and risk rating

Every PR review ends its findings with:

```
Door: two-way | one-way — <how it would be undone>
Risk: <chance 1-3> x <impact 1-3> = <score> — <the most likely way this goes wrong>
Tests: relevant | not enough — <the tests that would fail if this change broke>
Scope: inside | outside — <what is outside>
Protected: none | <subsystem>
```

**Door.** Two-way means reverting the commit, and redeploying if needed, restores the earlier behaviour with nothing lost and nobody outside affected. Otherwise it is one-way. These are always one-way: production data or schema changes, deleting data, publishing a package, breaking an API with outside consumers, sending email or messages, taking payments, rotating credentials.

**Chance that it is wrong:** 1 = well tested and familiar code; 2 = some behaviour is untested or the code is shared; 3 = new, concurrent or hard to test.
**Impact if it is wrong:** 1 = cosmetic or internal; 2 = a feature breaks for some users, with a workaround; 3 = an outage, or lost data, money or security.

Take the first row that matches:

| Rating | When | Meaning |
|---|---|---|
| high | one-way, or impact 3, or score 6 or more | the human decides |
| medium | score 3–4 | eligible up to 250 lines |
| low | score 1–2 | eligible up to 1,000 lines, or more for an item approved at `item` or `e2e` |

A missing or malformed rating counts as high. If two reviewers differ, the stricter rating applies.

### C. The merge policy

`AUTO_MERGE` sets what a repo allows, and it caps every autonomy level:

| Value | Autonomous merges into the main branch |
|---|---|
| `off` | none, at any level |
| `small` | this section's rules, up to `AUTO_MERGE_MAX_LINES` and never above 250 |
| `policy` | this section's rules in full |

At `gated`, and for quick items, 1,000 lines is the ceiling. If the human approved the item to run at `item` or `e2e`, a PR over 1,000 lines may merge under the 501–1,000 rules. Every other limit still applies at those levels, which also decide planning, dispatch and follow-ups. A swarm's shard merges into its integration branch keep v13's rules. The final PR into the main branch goes through this gate at its full size.

`orch-gate` makes two separate decisions.

**1. Conditions. Nobody can waive these, and human approval doesn't lift them.**

1. **Review.** `approve` from a reviewer for the exact current head. Any new commit needs a review of the new head, however small. A later round reads only what changed, but only for a reviewer vendor that has already covered the whole PR. When a PR grows into a band that needs two reviews, the new second reviewer reads all of it. Where two reviews are needed, both must approve the current head.
2. **Findings.** Every finding has an ID (`R1-2` is round 1, finding 2). The gate reads every review on the PR and refuses if a `blocker` lacks a later reviewer's `fixed` or `withdrawn`, if a review can't be parsed, or if a review thread is unresolved. The lead can't close a blocker itself. A review that can't be parsed, such as a prose review on an adopted PR, is recovered by a fresh independent reviewer. They link the original, list each of its findings with a class and how it ended, and post a review that can be parsed. The original stays, and unresolved threads still block.
3. **Tests.** Every required check passes, and so does `orch-merge`'s run on the combined result.
4. **Base.** `orch-merge` tests the reviewed SHA merged into the current base, and starts again if the base moves. GitHub's branch protection is always respected.
5. **Record.** The decision record below is posted.

**2. Limits. Within them the lead merges. Outside them the human decides.**

| Substantive lines | Low risk | Medium risk | High risk |
|---|---|---|---|
| up to 250 | one review | one review | human |
| 251–500 | one review and targeted regression tests | human | human |
| 501–1,000 | two reviews, targeted regression tests and a written justification | human | human |
| over 1,000, item approved at `item` or `e2e` | two reviews, targeted regression tests and a written justification | human | human |
| over 1,000, anything else | human | human | human |

The human also decides when any of these is true:

- **Reviewer vendor.** The review came from the implementer's vendor, or either vendor is unknown. Two reviews means two sessions from two vendors, and neither is the implementer's. The lead starts both before either finishes. Each covers the whole PR and skips `orch-review`'s discussion step, so neither sees the other's findings first.
- **Test evidence.** The reviewer didn't confirm `Tests: relevant`, naming the tests that would fail if this change broke. Above 250 lines they must target the changed behaviour. Skipped, missing or lint-only checks don't count.
- **No CI.** The repo has none, unless the human set `REQUIRED_CHECKS: []` and confirmed that `VERIFY_CMD` runs real tests. `VERIFY_CONFIRMED` stores the exact command they confirmed, so changing it cancels the confirmation.
- **Scope or subsystem.** The reviewer didn't answer both `Scope: inside` and `Protected: none`. `Protected` covers v13's tripwires by meaning, not filename: auth, permissions, secrets, payments, schema, production data, CI, deploys, dependencies and public APIs.
- **Protected paths.** The diff touches one, including the old name of a renamed file. The defaults cover CI workflows, migrations, env and secret files, Docker and deploy config, auth, payments, dependency manifests and lockfiles, plus `.ph-orch.json`, `AGENTS.md` and `LEAD.md`. `PROTECTED_PATHS` adds more.
- **Deploys.** `MERGE_DEPLOYS` is `unknown` or missing. `yes` allows only low-risk PRs of up to 250 lines.
- **Stopped, or not yet at this rollout stage** (below, and section H).

**Human approval** lifts these limits for one PR at one full SHA. It must come from the human in the lead's own thread or through a relay that `buddy-verify` confirms, as in v13. The record quotes it with its source. If the head moves, it lapses.

**Counting.** Added plus deleted lines from the merge base. Docs, lockfiles, generated files, snapshots and lines *added* to tests don't count. Lines *deleted* from tests do, so weakening a test isn't free. The record names what was left out. An incomplete file list goes to the human.

**Splitting.** The gate, not the reviewer, finds related PRs, because reviewers don't read the ledger:

- **Planned tasks** of one item are sized alone if the plan says each works alone. Tasks that only work together are sized by their total, from the first one merged.
- **Quick items** are added to any quick PR merged in the last 7 days that touches the same non-test file. The reviewer sees the list and can mark a PR unrelated, with a reason.
- A PR split after hitting a limit is sized by the total of its parts.

**The record** is one PR comment that holds readable text and one JSON block, and everything else reads it: `orch-merge`, the ledger log and Mybuddy. It has the decision (`allowed`, `human`, `not-ready` or `stopped`) with reasons, the SHA, size and exclusions, related PRs, door, risk, review links, findings and how each ended, deferred items, test evidence, any justification, any human approval, and the main branch's verify result once merged. The gate runs as soon as a review approves, **before** the lead asks for permission, so a request to the human always has a record behind it. That first run reports the limits even while CI hasn't started or finished: the decision is `human` if a limit applies, with outstanding checks listed separately. `orch-merge` runs the gate again and enforces every condition.

**When it goes wrong.** Each gate run looks at the repo's autonomous merges. If the main branch failed verify after any of them, or one has no result, and the human hasn't cleared it, the decision is `stopped`. That holds across sessions, machines and interrupted runs. Three autonomous merges reverted in 30 days also stop it. A revert PR names the PR it reverts, so the gate can count them. The human restarts it, and the lead records that in `AUTO_MERGE_RESUMED` with the PR it answers. After a failed verify the lead prepares a revert PR at once and asks.

**Settings.** The gate reads them from the base branch. The lead may commit project setup straight to the main branch in v13, so v14 adds a rule: loosening any gate setting needs the human's instruction, quoted in the commit message. Tightening doesn't. `lead-guard` refuses a loosening commit that lacks it.

### D. Findings: block or defer

Each finding gets a class and a one-line reason:

| Class | Test | Effect |
|---|---|---|
| `blocker` | It fails an acceptance criterion, breaks something that works today, or fails in normal use. Or it risks security, data, money or privacy, **however rare** | Fixed before merge |
| `cleanup` | It is real, but needs an unusual state or input, does limited harm, and can be fixed later at the same cost | Recorded, doesn't block |
| `note` | Taste, or an idea | At most 3, doesn't block |

- A `blocker` must name how someone reaches it in real use. If the reviewer can't, it is `cleanup`, unless it concerns security, data, money or privacy.
- A defect that was there before is a blocker only if fixing it is part of this PR's acceptance criteria, or the PR makes it worse.
- **Later rounds narrow.** Round 2 onwards may raise only an unfixed blocker, something the fix broke, or a new blocker. Everything else is `cleanup`. Missing required proof and security, data, money or privacy risks can always be raised.
- **Stop sign.** If a round's only blockers are edge cases of the previous round's fix, the reviewer says so. The lead then chooses a simpler design or a smaller scope, not another patch.
- The lead can dispute a class with evidence, and the next reviewer settles it. This replaces v13's rule that lets the lead reject a finding.
- Fixing a `cleanup` finding in the same PR is allowed only when it adds no new branch or state and the PR needs another round anyway.

### E. Cleanup runs

Deferred findings go in a **Cleanup** table in the ledger: ID, module, finding, evidence, PR, date, times deferred, and status (`open`, `fixed`, `no longer applies` or `accepted risk`). Duplicates are merged into one row.

`orch-sweep` proposes a run when a module has 5 open rows, the table has 15, or the oldest is 30 days old. A run is one normal PR per module, under the same policy. It starts by closing rows that no longer apply, and does the most likely failures first. A row that two runs didn't reach becomes `accepted risk`, stays searchable, and is listed in the sweep's report. If it happens in real use, it becomes a bug at once.

### F. Mybuddy

Its sweep keeps running every 10 minutes and gains one job: get stalled PRs moving.

- **Prompt the lead.** When an open ph-orch PR has an approval for its current head and nothing has moved for 20 minutes, the sweep posts "PR #N looks ready. Run your merge gate." This check runs for unchanged threads too, which the sweep skips today. It covers a missing record, `allowed` and `not-ready`.
- **Once per head.** A new `buddy gate prompt` command checks the PR, saves the PR and head before posting, and returns a marker. `reconcile` must recognise that marker, or it would pause Mybuddy. `buddy-verify` must reject it as a decision.
- **Ask the human less.** In repos on `policy`, the sweep sends a merge alert only when the record says `human` or `stopped`, with the door, risk and reason. If a prompt gets no record within an hour, it alerts the human anyway. `orch-ledger` already notifies when a row waits on the human, so both use the PR and head as the key and only one alert goes out. Repos on `small` or `off` keep today's alerts.
- **Report.** The digest lists autonomous merges, refusals by reason, reverts and stopped repos.
- **Non-ph-orch repos.** Set `merge: ask`. That gate doesn't check for a review, so turning dry run off as things stand could merge unreviewed PRs.
- Prompting gets its own on switch, so it can go live while everything else stays in dry run.

### G. CI runners

Private repos run CI on Blacksmith, and public repos on GitHub's own runners.

- `orch-init` and `orch-sweep` compare the repo's visibility with every `runs-on`, including runner names in a matrix or variable, and report a mismatch. The fix is a normal PR. Changing CI is a tripwire, but the human has approved this one change.
- Blacksmith needs its GitHub app installed on the organisation that owns the repo. Where it isn't, the sweep reports that and changes nothing, because the jobs would wait forever.
- A repo that becomes public or private gets the matching change.

### H. Rollout

1. Use v13 for real merges with approval first. `orch-merge` hasn't yet merged a real PR.
2. **`shadow`.** The gate records what it would decide. The human still merges. Check it against at least 10 PRs.
3. **`first`.** Live up to 250 lines at low risk, in repos the human picks. They need `MERGE_DEPLOYS: no` and either CI or a confirmed `VERIFY_CMD`.
4. **`full`.** Everything in section C, after 10 autonomous merges with no revert.

`AUTO_MERGE_STAGE` holds the stage. The gate reads it on every run, a missing value means `shadow`, and only the human moves it up. It applies to `small` and `policy` alike.

`orch-init` leaves `AUTO_MERGE` alone on upgrade, and asks the human for `MERGE_DEPLOYS`, `VERIFY_CONFIRMED` and the protected paths. `crf-admin` doesn't qualify yet: its `VERIFY_CMD` is `git diff --check`, and its recent merges had no CI. **ph-orch itself stays with the human**, because a merge there reaches every machine.

## Risk of this change

- **Door:** two-way. Setting `AUTO_MERGE` to `off` stops it, though it can't undo a merge that already happened. That is why one-way changes always go to the human.
- **Risk:** 2 x 3 = 6, high. The most likely failure is a wrong rating from a reviewer. The script's limits, deploy rule and rollout stages contain that.

## Constraints

- Anything the gate can't read or prove goes to the human or stops the merge. It is never a pass.
- All agents share one GitHub account, so a script can't prove who wrote a comment or that a human gave an instruction. This protects against mistakes, not against a hostile agent. The gate matches each review to the delegated review in the lead's log by SHA and URL.
- **Known gap.** GitHub pins the PR's head at merge, not the base. If another commit lands in the seconds between `orch-merge`'s last check and the merge, the exact combination wasn't tested beforehand. The verify run on the main branch straight after can detect a failure its tests cover, but it can't undo the merge.

## Acceptance criteria

- [ ] `orch-gate` tests cover every cell of the table at each autonomy level and `AUTO_MERGE` value, and both sides of 250, 500 and 1,000 lines.
- [ ] Each of these is refused or sent to the human: stale review, open blocker, a second reviewer's blocker missing from the lead's log, same or unknown vendor, missing rating, one-way, impact 3 at score 3, no relevant tests, protected path, protected subsystem, unknown deploy, unconfirmed or changed `VERIFY_CMD`, incomplete file list.
- [ ] Human approval of an oversized PR lifts the limit, but doesn't get past a failed check or an open blocker. It lapses when the head moves.
- [ ] Deleted test lines count and added ones don't. A rename out of a protected path is caught. Two small quick PRs on the same file are sized together.
- [ ] `orch-merge` into the main branch refuses without an `allowed` record, or a `human` record with approval, for the same SHA.
- [ ] A PR that edits the gate's settings is judged by the base branch's settings, and `lead-guard` refuses a direct loosening commit without the human's instruction.
- [ ] After a failed or interrupted main verify, a fresh session's gate says `stopped`. So does the third revert in 30 days.
- [ ] A ledger push between review and merge doesn't invalidate the review, and the new base is tested.

- [ ] The review and dispatch skills carry the three finding classes, the narrowing rule and the stop sign, and the brief asks for `Door:` and `Risk:`.
- [ ] The sweep files, merges and proposes cleanup rows at the thresholds above.
- [ ] A low-risk PR of 1,200 lines goes to the human at `gated`, and is allowed at `item` with two reviews, targeted tests and a justification.
- [ ] The runner check flags a private repo on GitHub runners and a public one on Blacksmith, and proposes no change where Blacksmith isn't installed.
- [ ] Mybuddy prompts once per head, including in a thread with no new activity. `reconcile` accepts the marker and `buddy-verify` rejects it as a decision.
- [ ] A PR that needs the human produces one alert, even if its record is missing.

## Decisions by the human (2026-12-30)

1. The 1,000-line stop doesn't apply to an item already approved to run on its own (`item` or `e2e`).
2. `orch-merge`'s own test of the combined result is enough. No server-enforced freshness or merge queue.
3. Private repos use Blacksmith and public repos use GitHub's runners.
4. `scale-to-song` goes live first, once checked for automatic deploys. Checked on 2026-12-30: no webhooks, GitHub deployments, Pages or workflows, and it isn't among the Coolify apps. Check again just before it goes live. The human still confirms its `VERIFY_CMD` (typecheck, tests and build), because it has no CI. `new-rangesevents` can't be in the `first` stage, because Coolify deploys its main branch to production. `mybuddy` can't either, because it runs from its main checkout.

## Open questions

None.
