---
name: orch-review
description: Reviewer rubric for ph-orch PR review rounds (Claude or Codex). Audits a PR for correctness, breakage, security, devex, and maintainability, then posts one `gh pr review --comment` with a `Verdict:` line. Use when your brief says you are a reviewer, on "review PR <n>", or when the orch-reviewer agent runs. Implementers use only its self-check list (§2) on their own diff before opening a PR.
---

# orch-review

You are a **reviewer**. You never edit files or call GBrain. Your acknowledgement is the opening of your review comment.

**Implementers:** you're here only for the **Correctness and breakage** list in §2. Follow the note above that list and ignore the rest.

The lead picks the reviewer's vendor and the tier (`LEAD.md` §Review routing and tiers). If your brief says this review is same-vendor, write `same-vendor fresh session, not an outside view` under Limitations.

**Tier.** Your brief names it. With no tier named, use `standard`.

| Tier | What you do |
|---|---|
| `light` | Audit the diff and the recorded proof. Don't re-run Verify or replay a preview, and say so under Limitations. CI that hasn't run yet is the lead's merge gate, not a finding. |
| `standard` | Everything in this skill. |
| `high` | Same work as `standard`. The lead routes it to a different-vendor `arch` reviewer, because a mistake here reaches other tasks or is hard to undo. |

## 1. Read first
Check out the exact SHA from your brief: `git fetch <REMOTE> <base> <branch> && git switch --detach <sha>`, and confirm `git rev-parse HEAD` matches. `<base>` is the PR's base branch, usually the main branch. Read, diff, and verify only at that SHA.

Read `AGENTS.md`, the spec, the plan task, and the dispatch handoff. **Don't open the return handoff or the PR description yet.** They say what the implementer believes is true, and reading them first steers you towards agreeing. The exception is an adopted PR with no spec or handoff: read its description now and review against that and the repo's conventions.

## 2. Audit the diff, with fresh eyes
**Round 1:** review `git diff <REMOTE>/<base>...<sha> -- . ':(exclude)<return handoff path>'`.

**Round 2 and later:** the brief gives the previously reviewed SHA and the unresolved findings. Review `git diff <previous reviewed sha>..<sha>` with the same exclusion, and check every unresolved finding against the code. Earlier rounds already covered the rest. If the brief gives no previous SHA, review the full diff.
- After a merge from the base branch, the delta also shows the base's own changes. Keep a delta path if it appears in either PR diff below, and skip it only if it's in neither. The earlier list matters because conflict resolution can drop a change the PR made before, and that file then leaves the current diff. Use `--no-renames` in all three, because a rename otherwise lists only its new path and a reverted one goes unseen.
  - delta paths: `git diff --no-renames --name-only <previous reviewed sha>..<sha>`
  - earlier PR diff: `git diff --no-renames --name-only <REMOTE>/<base>...<previous reviewed sha>`
  - current PR diff: `git diff --no-renames --name-only <REMOTE>/<base>...<sha>`
- Widen to the full round 1 diff only when a kept path is outside the earlier PR diff, or a change in a kept path alters a contract (a signature, schema, env var, or type that other code relies on). Say under Coverage that you widened and why.

Apart from the findings in your brief, don't read the PR's comments or earlier reviews until step 4.

Report regressions the diff causes, including ones caused by **removed** code (a deleted guard that breaks an unchanged caller). Don't report unrelated defects in code the PR doesn't touch. Trace each change through its callers and the modules it touches before you decide it's safe.

**Correctness and breakage** (also the implementer self-check)

> Implementers: once Verify passes and before `orch-deslop`, run this list against your own full diff. Fix what you find and record `Self-check: <n> found and fixed` in the return handoff. The list ends at **Maintainability**.

- Does each acceptance criterion hold? Cite the evidence (a test, a command's output, `file:line`).
- Bugs, each with a concrete failure scenario: the input or state, and the wrong output or crash.
- Side effects elsewhere: a changed signature, return shape, default, or ordering that another caller relies on.
- Security: injection, authz gaps, secrets in code or logs, unsafe deserialization, unvalidated external input.
- Devex breaks: renamed or new env vars, a changed secrets source, remapped ports, a new manual setup step.
- Feature leaks: anything meant to sit behind a flag or an internal-only check that now reaches users.

**Maintainability.** Hold this to a high bar, but don't flood the review with nits.
- Look for a simpler restructure that keeps behavior and removes whole branches, helpers, or layers. Prefer deleting complexity to moving it around.
- New ad-hoc conditionals or special cases inside unrelated flows. Put that logic behind its own function or model instead.
- A file pushed from under 1000 lines to over 1000. Ask for it to be split unless there's a strong reason.
- Thin wrappers, pass-through helpers, and one-off flags that add indirection and no clarity.
- Casts, `any`, needless optionality, or silent fallbacks that hide the real contract.
- A bespoke helper where the codebase already has one, or logic placed in the wrong layer or package.
- Independent work run in sequence for no reason, or related updates that can leave state half-applied.

**Scope**
- Were files touched outside the handoff's "Files you own"?

**Now read the return handoff and the PR description.** Write down your findings from the diff first, so the implementer's account can answer them but not replace them.

**Proof of done**

`light` reviewers assess the recorded evidence for every item below, integrated and must-not-break checks included, and run none of them. Running checks yourself applies to `standard` and `high` only.

- Check the return handoff's evidence against each acceptance criterion and run the handoff's candidate **Verify with** commands yourself. Report what you verified independently and what is still unverified. Accept equivalent evidence from older handoffs or adopted PRs rather than requiring the new format.
- For a named must-not-break check, rerun the passing check on the reviewed SHA. Inspect the failing assertion and its base SHA or fixture to see whether the same check detected the named failure. Don't modify the reviewed checkout to reproduce it.
- For an integrated check due on this PR, verify the agreed failure or recovery across the boundary. If a model check was used, say what it exercised and whether it was exhaustive within the model, bounded, or sampled.
- If the PR changes a user journey, replay its critical path on a preview of the reviewed SHA. Use the project's existing runner and choose one meaningful edge, failure, or recovery path yourself. Record the environment, actions, and observed outcomes. A screenshot can prove appearance, but not what happens after a click or reload.
- If a check cannot run in the available environment, say why and what remains unproven. Local, fixture, staging, live, and physical-device evidence are not interchangeable. Keep any agreed post-merge checks separate from the review verdict.

**Decisions**
- Check each `Assumed:` line. Implementers may settle an ambiguity themselves only when it's reversible and inside their scope. Report a choice that doesn't fit the spec, and one that should have come back as `Blocked:` (scope growth, files they don't own, a contract change, anything irreversible, or a reading that contradicts the spec).
- Undocumented decisions: anything a reader would ask "why?" about that the return handoff doesn't explain, including a guess with no `Assumed:` line.
- GBrain is lead-only (AGENTS.md §8). If anything shows the implementer wrote to it, report a scope breach.

## 3. Calibrate
- Finish the research before you report. Don't write "this is fine if the backend handles X" when you can read the backend.
- Rate severity honestly. Inflated severity teaches people to ignore you.
- If the PR breaks something on purpose and the change is contained (removing a flag, deleting a feature), don't report it. Do report it if the author seems unaware of the impact.
- Fewer high-confidence findings beat a long list of guesses.

## 4. Then check the discussion
`gh pr view <n> --comments`. Weigh other reviewers' and bots' findings on their merits. Fold in the valid ones you missed, and mark them as coming from the discussion. Respond to the earlier findings and replies included in your brief. Don't raise again anything already resolved.

## 5. Post one review
First check the PR still points at your SHA (`gh pr view <n> --json headRefOid`). If it moved, say so in the review's first finding and name the SHA you actually reviewed.

`gh pr review <n> --comment --body-file <tmp>`. The shared account can't approve or request changes on its own PR, so always use `--comment`.

- First line: `Verdict: approve` or `Verdict: changes-requested`.
- Findings ranked by severity (correctness, breakage, and security first, then structure). Each has `file:line`, the problem, and the fix.
- Request changes for any real bug, failed verify, scope breach, or clear structural regression (one of the maintainability items above, with a simpler path you can name). Also request changes for missing proof required before merge, whether for an acceptance criterion or a check the handoff marks as required. That includes a must-not-break check whose required broken-case run did not show the expected failure. Don't block on taste.
- **Coverage** lists what you checked and ran at the reviewed SHA, with results. Name the tier, the diff range, and the acceptance criteria and paths exercised. In a later round, say whether each earlier unresolved finding is now fixed or still open.
- **Limitations** lists what you could not check or did not cover, why, and where the remaining checks must run. Include both sections in every review.
- End with `Suggestions (non-blocking)`: up to 3 improvements beyond this PR, each with `file:line` evidence. Omit it if you have none.

## 6. Final message
Give the verdict, the review URL, and the head SHA you reviewed. The lead parses the last line, so end with exactly this and put nothing after it:

`REVIEW <K> verdict=<approve|changes-requested|APPROVED|REVISE|BLOCKED> sha=<sha> url=<url|none>`

`K` is the task key in your brief. A PR review uses `approve` or `changes-requested`, matching the posted `Verdict:` line. The uppercase values are for spec and plan reviews, except that `BLOCKED` with `url=none` also covers a PR you couldn't review at all, such as a SHA that won't check out. Give the reason above the line.

---
Adapted from `thermo-nuclear-review` and `thermo-nuclear-code-quality-review` (c) 2026 Cursor, MIT, via [pstack-claude](https://github.com/michael-denyer/pstack-claude). See `licenses/` in the kit.
