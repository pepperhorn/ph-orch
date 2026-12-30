# Kit v14: autonomous merges by risk, and less edge-case chasing

- **Status:** draft
- **Author:** lead (Claude) · **Date:** 2026-12-30
- **Base:** kit v13 (PR #31), which must merge first. This builds on `orch-merge`, `LEAD.md` and the autonomy levels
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
| Door, risk score, finding classes | the reviewer | It can make them stricter, never looser |
| Merge | the lead, through `orch-merge`, which runs `orch-gate` itself | Only the human can approve what the gate refuses |
| Noticing a stalled PR | Mybuddy's sweep | It prompts the lead and never approves |

### B. Door and risk rating

Every PR review ends its findings with:

```
Door: two-way | one-way — <how it would be undone>
Risk: <chance 1-3> x <impact 1-3> = <score> — <the most likely way this goes wrong>
```

**Door.** Two-way means reverting the commit, and redeploying if needed, restores the earlier behaviour with nothing lost and nobody outside affected. Otherwise it is one-way. These are always one-way: production data or schema changes, deleting data, publishing a package, breaking an API with outside consumers, sending email or messages, taking payments, rotating credentials.

**Chance that it is wrong:** 1 = well tested and familiar code; 2 = some behaviour is untested or the code is shared; 3 = new, concurrent or hard to test.
**Impact if it is wrong:** 1 = cosmetic or internal; 2 = a feature breaks for some users, with a workaround; 3 = an outage, or lost data, money or security.

| Rating | When | Meaning |
|---|---|---|
| low | two-way, score 1–2 | eligible in every size band up to 1,000 |
| medium | two-way, score 3–4 | eligible, with a second review above 250 lines |
| high | one-way, or score 6 or more, or impact 3 | the human decides |

A missing or malformed rating counts as high. If two reviewers differ, the stricter rating applies.

### C. The merge policy

`AUTO_MERGE: "policy"` turns this on for a repo. `small` and `off` keep their v13 meaning. The table applies at every autonomy level, so `item` no longer means "no line limit". The levels still decide planning, dispatch and follow-ups.

| Substantive lines | Low risk | Medium risk | High risk |
|---|---|---|---|
| up to 250 | one review | one review | human |
| 251–500 | one review and targeted regression tests | two reviews and targeted regression tests | human |
| 501–1,000 | two reviews and a written justification | two reviews and a written justification | human |
| over 1,000 | human | human | human |

In every band:

1. **Review.** `approve` for the exact current head, from a different vendor than the implementer. A same-vendor review never allows an autonomous merge. Two reviews means two fresh sessions on two vendors, at least one of them not the implementer's, and neither sees the other's findings before posting.
2. **Findings.** No open `blocker` (section D). A later reviewer confirms each fix.
3. **Tests.** Every required check passes, and so does `orch-merge`'s run on the combined result. A repo without CI qualifies only if `REQUIRED_CHECKS` is `[]` by the human's choice and `VERIFY_CMD` runs real tests. The human confirms that once per repo as `VERIFY_IS_TESTS: true`. Without it, the human merges.
4. **Scope.** The reviewer confirms that the PR stays inside its declared scope.
5. **Protected paths.** None are touched: v13's tripwires, plus the repo's `PROTECTED_PATHS`. The defaults cover CI workflows, migrations, env and secret files, Docker and deploy config, auth, payments, and dependency manifests and lockfiles. `.ph-orch.json`, `AGENTS.md` and `LEAD.md` are protected too, so a PR can't loosen its own gate.
6. **Deploys.** `MERGE_DEPLOYS` says whether merging deploys production: `no`, `yes` or `unknown`. `unknown` means the human merges. `yes` allows only low-risk PRs of up to 250 lines.
7. **Base.** `orch-merge` tests the combined result. Any new commit on the PR needs a review of the new head, however small. A later round reads only what changed.

**Counting.** `orch-gate` counts added plus deleted lines from the merge base. It leaves out docs, lockfiles, generated files and snapshots, plus lines *added* to tests. Lines *deleted* from tests count, so weakening a test isn't free. The decision record names what was left out. An incomplete file list is refused.

**Splitting.** Planned tasks that each work alone are sized alone. PRs that only work together, or that were split after hitting a limit, are sized by their total. The reviewer says which applies, and quick items on the same concern within 7 days count together.

**An approved spec doesn't lift the table.** A tripwire named in an approved spec lets the work go ahead, and the human still approves the merge.

**The record.** `orch-gate` posts one PR comment and updates it: decision, SHA, size and exclusions, door, risk, review links, findings and how each was resolved, deferred items, test evidence, any justification, and the rule that allowed or refused the merge. If the comment can't be posted, nothing merges.

**When it goes wrong.** If the main branch fails verify after an autonomous merge, autonomous merging stops in that repo until the human turns it back on. The lead prepares a revert PR at once and asks. Three autonomous merges reverted within 30 days also stop it.

### D. Findings: block or defer

Each finding gets a class and a one-line reason:

| Class | Test | Effect |
|---|---|---|
| `blocker` | It fails an acceptance criterion, breaks something that works today, or fails in normal use. Or it risks security, data, money or privacy, **however rare** | Fixed before merge |
| `cleanup` | It is real, but needs an unusual state or input, does limited harm, and can be fixed later at the same cost | Recorded, doesn't block |
| `note` | Taste, or an idea | At most 3, doesn't block |

- A `blocker` must name how someone reaches it in real use. If the reviewer can't, it is `cleanup`, unless it concerns security, data, money or privacy.
- An existing defect that the PR doesn't worsen is never a blocker.
- **Later rounds narrow.** Round 2 onwards may raise only an unfixed blocker, something the fix broke, or a new blocker. Everything else is `cleanup`.
- **Stop sign.** If a round's only blockers are edge cases of the previous round's fix, the reviewer says so. The lead then chooses a simpler design or a smaller scope, not another patch.
- The lead can dispute a class with evidence. The next reviewer settles it, and the lead never downgrades one alone.
- Fixing a `cleanup` finding in the same PR is allowed only when it adds no new branch or state and the PR needs another round anyway.

### E. Cleanup runs

Deferred findings go in a **Cleanup** table in the ledger: module, finding, evidence, PR and date. Duplicates are merged into one row.

`orch-sweep` proposes a run when a module has 5 rows, the table has 15, or the oldest is 30 days old. A run is one normal PR per module, under the same policy. It starts by dropping rows that no longer apply and does the most likely failures first. What it doesn't reach is kept once more, then closed as accepted risk. If a deferred case happens in real use, it becomes a bug at once.

### F. Mybuddy

Its sweep keeps running every 10 minutes and gains one job: get stalled PRs moving.

- **Prompt the lead.** When a ph-orch PR has an approval for its current head and nothing has moved for 20 minutes, the sweep posts "PR #N looks ready. Run your merge gate." It does this at most once per head. The message carries a marker with no `decision`, so `buddy-verify` can't treat it as approval.
- **Ask the human less.** It sends a merge alert only when the gate's record says `human`. The alert gives the door, the risk and the reason. If a thread asks for approval that the policy doesn't need, it prompts the lead.
- **Report.** The digest lists autonomous merges, refusals by reason, reverts and stopped repos.
- **Other repos.** Set `merge: ask`. Its gate doesn't check for a review, so turning dry run off as things stand could merge unreviewed PRs.
- Prompting gets its own on switch, so it can go live while everything else stays in dry run.

### G. Rollout

1. Merge v13, and use it for real merges with approval first. `orch-merge` hasn't yet merged a real PR.
2. **Shadow.** v14 ships with `orch-gate` recording what it would decide. The human still merges. Check it against at least 10 PRs.
3. **Live up to 250 lines**, two-way and low risk, in repos the human picks. They need `MERGE_DEPLOYS: no` and either CI or confirmed tests.
4. **The other bands**, after 10 autonomous merges with no revert.

`orch-init` leaves `AUTO_MERGE` alone on upgrade, and asks the human for `MERGE_DEPLOYS`, `VERIFY_IS_TESTS` and the protected paths. `crf-admin` doesn't qualify yet: its `VERIFY_CMD` is `git diff --check`, and its recent merges had no CI. **ph-orch itself stays with the human**, because a merge there reaches every machine.

## Risk of this change

- **Door:** two-way. Setting `AUTO_MERGE` to `off` stops it, though a bad merge still needs its own revert.
- **Risk:** 2 x 3 = 6, high. The most likely failure is a wrong rating from a reviewer. The script's limits, deploy rule and rollout stages contain that.

## Constraints

- The gate reads its settings from the base branch, never from the PR.
- Anything it can't read or prove is a refusal.
- The reviewer's rating is parsed only from the review named in the lead's log, at the reviewed SHA. All agents share one GitHub account, so the script can't prove who wrote a comment. This protects against mistakes, not against a hostile agent.

## Acceptance criteria

- [ ] `orch-gate` tests cover each cell of the policy table, both sides of 250, 500 and 1,000 lines, and each refusal: stale review, same vendor, missing rating, one-way, protected path, unknown deploy, no CI without confirmed tests, incomplete file list.
- [ ] Deleted test lines count and added ones don't. A rename out of a protected path is caught.
- [ ] `orch-merge` into the main branch can't merge without a passing gate for the same SHA or a recorded human approval of that SHA.
- [ ] A PR that edits the gate's settings is judged by the base branch's settings.
- [ ] A failed main verify stops the next autonomous merge in that repo.
- [ ] The review and dispatch skills carry the three finding classes, the narrowing rule and the stop sign, and the brief asks for `Door:` and `Risk:`.
- [ ] The sweep files, merges and proposes cleanup rows at the thresholds above.
- [ ] Mybuddy prompts once per head, and `buddy-verify` never returns a prompt as a decision.

## Open questions

1. Does the 1,000-line stop apply to an item approved at `item` or `e2e`? v13 sets no limit there. This draft applies it everywhere, as the policy says. On recent numbers that leaves about 1 PR in 7 for the human on size alone.
2. Which repos go live first? Suggested: `mybuddy` and `new-rangesevents`. Both have CI on recent PRs, but whether merging deploys them still needs checking.
