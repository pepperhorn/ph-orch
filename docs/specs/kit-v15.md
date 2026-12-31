# Kit v15 — one architect per item

- **Status:** draft
- **Author:** Astra · **Date:** 2026-12-31
- **Base:** kit v14 at `0fda48b`

## Problem

The lead can design a feature, choose its reviewer and dismiss a spec finding. A reviewer can approve a faithful implementation of a plan that missed the human's request. Eleven routes still leave the next design question without a clear owner.

## Goals

- G1. Keep one architect through planning and revisions. Route questions to the right person.
- G2. Challenge every planned feature against the request and surface disagreements.
- G3. Confirm roles, protect independent review capacity and preserve existing assignments.
- G4. Extract simple jobs with a cheap first attempt and a clear recovery path.
- G5. Agree on project defaults without rewriting existing stacks.

## Non-goals

No rotation, usage quotas or new scheduler. Keep v14 unless changed below. Leave `orch-gate`, `orch-merge`, all merge conditions, human approval sources, autonomy limits and tripwires intact. Recommendations below await the decisions at the end.

## Behaviour

### A. Starting the lead

The human opens the lead, preferably **Sol high**. At the first direct human request in each new lead thread, including setup, ask once before new dispatch. Count explicit answers in that request. Show saved choices for one confirmation.

> Keep the current lead (show actual model and effort)? Who builds code, Sol high or Sonnet high? I recommend Sol so Opus can independently review the final implementation. With Sonnet, Opus shares the builder's vendor and a separate outside review is needed. Work by both Sol and Opus on one PR requires human merge approval.

Until a direct request, hooks, schedules, relays, agent messages and completions are unattended. Use saved choices. If origin is unclear treat it as unattended. With a required choice missing or an answer pending, continue existing assignments and lookups, hold new assignments at `human: routing`. Preserve immediate revert dispatch. No repeat on resume, clear or fixes unless a route fails or the human asks.

Show the startup nudge in the lead checkout on new threads before filtering by `LEAD_HARNESS`. That setting controls hook behaviour. It cannot change models. If it excludes the chosen lead, offer the matching harness or `any` in the same batch. Confirm and apply the correction before dispatch or wait for a matching lead. Run the missed sweep after correction.

At setup, migration or route change show recipients and review consequences. Save confirmed T3 targets (`providerInstanceId`, `model`, `options`) under these `ROLES` keys in `.ph-orch.json`. Keep v14 capability checks and family resolution. Pin each assignment through fixes.

| Key | Proposed target |
|---|---|
| `lead`, `architect`, `ui` | Sol high (preference), Astra xhigh, Opus high |
| `builder` | Human's choice above |
| `simple` | Qwen Max recommended, DeepSeek or off |
| `reviewOpenAI`, `reviewAnthropic` | Sonnet high, Sol high respectively |
| `outside` | DeepSeek |

On Alibaba use `qwen4-max` or `deepseek-v4-pro-0813` with `{}`. Use `null` for disabled optional roles. A missing required role blocks its assignment. Drop alternate rows and free-form overrides from new plans.

**Outages.** Offer one optional backup per role in `FALLBACKS`, keyed by role including derived `challenge`, `highOpenAI`, `highAnthropic` and `final`. Require explicit approval for each. Use only on confirmed unavailability or exhaustion. Recheck independence and log cause, targets and vendors. A lost reply or low balance never triggers a switch. When only one outside vendor resolves, log `single-seat` for plan review or use two fresh sessions from that vendor for a two-seat PR with human merge approval. If a required role still cannot be filled, wait and notify the human. A lead change needs the human to open the new thread. An architect change still needs §B.

### B. Who answers and owns the work

| Message | Lead's action |
|---|---|
| Status, readable fact, approval or operational instruction | Look up, verify authority and answer or act within scope |
| Clear fix meeting `orch-dispatch` §Q | Dispatch quick. Answer child questions from the handoff. A design choice takes it out of quick |
| UI question or suggestion affecting no requirement, contract or plan | Ask Opus alone for read-only advice |
| Design, requirements, contracts, plan or other suggestions | Send the original to the item's architect. For mixed work get Opus's UI advice too and have the architect reconcile |

Split mixed messages. Relay the answer, evidence and remaining choices to the sender. A suggestion without an item gets read-only advice. No suggestion by itself authorises work.

Replace inline authorship with one continuing `delegate_task` per planned item (`design`, own worktree, existing spec branch and handoff). The lead logs and resumes the same child with `t3_thread_send` for questions, edits and plans. Keep that worktree through item closure or quick exit. The lead commissions reviews and owns dispatch, ledger, project records and merges. The architect writes the spec and plan, including swarm revisions.

The architect runs `orch-grill` one batch per turn. The lead relays each batch intact, once each way, through summary confirmation, section sign-offs, §C and approval of spec and autonomy together. On request or standing authorisation, link the same architect for direct conversation. Verify actual human turns and keep `orch-spec` §A's handback checks and narrow autonomy exception. Below `e2e` get plan approval again after edits unless the human explicitly included meaning-preserving wording fixes. Log the two revisions and reason. Any doubt requires sign-off. Required plan reviews still cover every new blob.

Recover a lost thread on the same model from a written handoff and verified tip. If the design premise fails, stop dependent work. Switching architects needs a human decision, retiring the old writer and a committed handoff of decisions, rationale, alternatives, open findings, SHA and next action. Confirm a different-vendor challenger with every architect switch, including a backup, overriding the default challenge route if needed. Reopen a redesign as draft.

### C. Challenge before approval

The lead runs `orch-spec` §D for **every** planned draft, even low-risk `gated`. Quick fixes skip this. Keep v14's plan review triggers and seats. By default Opus challenges Astra, joined by DeepSeek for required plan review. Use fresh different-vendor reviewers.

1. Budget one fresh read per challenge. Give each reviewer the pinned document, original human request verbatim and corrections in order. Redact secrets. Keep raw requests out of commits. Supply settled constraints without author commentary, peer findings or conversation history. From round two include earlier findings and dispositions. Reopen settled points only on new evidence.
2. Each reviewer compares requirements to the document and records findings by ID in its completed reply before seeing responses to this round. Log thread, vendor, blob, IDs and verdict. Wait for all seats before sharing. Remove challenger worktrees only after reconciliation. If a challenger is lost, get a fresh independent challenge before sending the disputed response.
3. The architect reconciles each ID. On rejection return the evidence to the challenger for one reply. Close only explicit withdrawals without a ruling and list them for the human. Otherwise show both sides and the reply to the human for a ruling. Silence leaves it open.
4. Apply v14 freshness and approval tests. A settled `REVISE` on a current spec meets the review gate. A plan needs every appointed seat's `APPROVED` on the current blob. After three unsuccessful rounds stop for human rulings, then allow one confirmation round on rulings and edits. Broader changes restart full review. If confirmation fails, ask whether to cut scope, change architect or park. No ruling substitutes for review.

### D. Reviewing and fixing PRs

Use model vendors even through another provider. Sol and Astra share OpenAI, Sonnet and Opus share Anthropic. Log DeepSeek as `deepseek` and Qwen as `alibaba`. Keep v14 sizing, fresh sessions, blind pairs, coverage and finding rules. The table shows defaults. Take the second seat when required.

| Writer | Ordinary seats in order | High seats in order |
|---|---|---|
| Sol | Sonnet, DeepSeek | Opus, DeepSeek |
| Sonnet or Opus | Sol, DeepSeek | Astra, DeepSeek |
| DeepSeek | Sonnet, Sol | Opus, Astra |
| Qwen | Sonnet, DeepSeek | Opus, DeepSeek |

For all `light` work use the ordinary seats with DeepSeek moved first unless it wrote the code or is unavailable. Simple alone never qualifies for `light`. Use a fresh architecture session for high review. Disclose when the review model also designed the item.

**Final implementation.** For plans approved under v15 only, name the last task into main and require this check subject to the legacy exception in Upgrade path. Once the others land, fresh Opus checks the whole item, including that PR at its exact head, against the original request and corrections. On later heads check the delta and open findings, retaining any required full reads. On a single-vendor PR put Opus first unless Anthropic built it. For Anthropic keep the outside seats and run a separate, labelled same-vendor Opus assessment first. This extra read posts no review and fills no seat. After their blind pass and before posting, outside reviewers answer each assessment finding by ID and take rejected blockers to the human through the lead. A different final model needs an explicit waiver of Opus in the backup approval. A missing required final check blocks merge.

An unmet original requirement blocks the last PR even when the gap is in a merged task. The last PR's writer fixes it within the task's files or, if other files must change, the architect adds a task that lands first.

**Mixed PRs.** Keep the actual writers in the log and `unknown` in the gate. For OpenAI plus Anthropic use DeepSeek first and fresh Opus when a second seat is needed. If Alibaba and any approved outside backup are unavailable, use fresh Opus and Astra together even below 501 lines. Label shared-vendor coverage `same-vendor fresh session, not an outside view`. Every mixed seat reads the whole PR. Ask once per project at setup or migration and save `MIXED_HIGH_SAME_VENDOR` beside `FALLBACKS`. Only explicit `true` permits a shared-vendor seat at `high`. Otherwise use outside reviewers under §A or wait. For other mixes choose the first non-writing vendors from Opus, Astra, DeepSeek. For final checks use the Opus seat if present, otherwise the separate assessment. All mixed merges into main need human approval for the exact head, separate from routing consent.

**One active writer per PR.** Opus owns UI tasks. The chosen builder owns inseparable mixed tasks with read-only Opus advice. The PR's writer fixes its findings, including UI issues. Separate UI work has its own task, branch and PR. The architect orders dependencies and names the integrated check owner.

### E. Simple work and capacity

The architect extracts independently testable mechanical tasks such as cases with specified expected results or internal renames. Mark `Simple: yes` with estimate, example and check. Keep atomic changes together and preserve related sizing. The lead checks candidates and quick fixes against all three tests and records the decision in the handoff.

- One specified outcome, existing pattern or reproducer and deterministic local check. Planned tasks need `Kind: impl`, `Risk: low`, `Stands alone: yes`.
- Up to 250 additions plus deletions from the merge base with renames disabled. Exclude only handoffs. Unknown or binary changes fail. Verify actual size on return.
- No design, UI, contracts, concurrency, data deletion, protected changes, dependencies, tripwires, swarms, reverts or adopted PRs.

Use the simple route when enabled and available for eligible work. Otherwise use the normal owner. If the only issue is exceeding 250 lines, keep the in-scope, passing PR with its original writer and review at actual size.
After one blocked, partial, out-of-scope or failed attempt (verification, CI or first blocker), have the original writer close any PR it opened and stop. Recheck scope and have the chosen builder restart from the task base on a new branch and PR under normal review and gate rules, carrying over the evidence and old findings as context, not as open finding IDs, and none of the code. Start the new PR with a full review, and count earlier rounds towards the three-round stop in the log.

**Capacity.** Add provider, model, role and effort to existing task launch logs and keep verdicts. Report directly available measured usage separately. Check headroom before new builds and prioritise reviews. When a current Codex window is visible, show remaining percent and reset. Warn at 20% or less, even on weekly windows. Claude token counts give no allowance. Missing or expired readings are unknown. No automatic holds or switches based on the warning.

**Deferred metering proposal.** Before building `orch-usage`, prove thread, session and log association in real Codex and Claude Stop hooks across concurrent children and resume. Unproven associations stay unknown. Keep samples local outside the ledger in a separate file keyed by provider instance, thread and session. Report deduplicated tokens per task and latest remaining percent, observation and reset per instance and window.

### F. Project defaults

At setup or upgrade offer applicable defaults as a `STACK` array in config. Render only selected lines in managed `AGENTS.md`. Missing or empty means none. The architect reads these with `PRODUCT.md` before speccing. Offer `js` with `web`. Apply to new projects and undecided parts. Record human-approved exceptions and reasons under product constraints.

- `js` — pnpm for every JavaScript package workflow, TypeScript for code and Zod for validation. Use pnpm in kit examples. Propose a separate migration from other managers, including intentional Bun setups, unless already tracked or explicitly excepted. Keep existing commands and lockfiles until migration.
- `web` — Astro for web and PWAs, React for components.
- `db` — SQLite first. Propose PostgreSQL for writes from multiple hosts or a repeatable failure of the agreed concurrent-write latency or error target. Use Directus when **both** a database admin UI and authentication are needed.

No conversion at setup or upgrade. Existing stacks stay until separately changed.

## Upgrade path

Keep `orch-init` upgrade safeguards. Preserve all saved routes and pins. Ask after the upgrade commit, saving confirmed changes separately. A decline or silence keeps saved routes, including for unattended work. Confirm moving from inline authorship before assigning a new architect. Keep active assignments and approved plans.

Use one deterministic projection from template and config in `upgrade.sh` for validation, normal and preview renders, `old_block_rules` and `from_kit`. Compare previous managed text against committed settings. Derive stack lines and the `LEAD.md` table here only. Show each effective role's provider, model, options and fallback or disabled. Re-render on change. All playbooks use the same table.

- With `ROLES` derive challenge, final and highOpenAI from UI, highAnthropic from architect. Invalid settings stop routing.
- Without it, map the saved `SPEC`, `UI`, `IMPL`, `REVIEW`, `ALT_REVIEW`, `EXTRA_REVIEW` triples respectively to architect, UI, builder, reviewOpenAI, reviewAnthropic and outside. Challenge with the review route opposite the author's vendor. Keep `ARCH` and `ARCH_ALT` for high reviews. Use saved `UI` for `final` if it resolves to Opus. Otherwise retain v14 review and log the skipped final check. Leave other new choices unset. In both modes honour old route names and kinds in existing plans through aliases from saved keys.

## Delivery

Land four reviewed PRs in order on a v15 integration branch. Each includes its tests.

1. Roles, startup hooks, renderer and upgrades.
2. Architect ownership, grill relay, challenge and escalation.
3. PR review, fixes and capacity reporting.
4. Stack defaults, simple jobs, size check, release docs and v15 version markers.

Pilot the pinned integration tip on one isolated machine with automatic kit updates disabled. Complete the live criteria before opening the release PR to main. Recheck affected steps after fixes. Only the human approves that merge, which reaches other machines through automatic updates.

## Acceptance criteria

- [ ] **Script · G3, G5** — Run the kit suites. Compare preview and installed tables for new, legacy and opted-in projects. Change routing and stack, commit and repeat. Expect `droppedRules: []`, no duplicate rows and unchanged custom text, pins and gate settings. A genuine local rule still surfaces.
- [ ] **Script · G3** — With Codex and a Claude-only harness setting, assert the startup prompt appears. After correction show sweep and Stop firing. Resume and child starts add no routing prompt.
- [ ] **Script · G3** — Exercise §D's seat combinations with the gate fixtures at 500 and 501 lines, including a mixed outage. Verify human-only mixed merges and rejection of missing seats, stale heads and open blockers even with approval.
- [ ] **Script · G1–G5** — Cap `wc -c template/AGENTS.md template/docs/LEAD.md skills/*/SKILL.md` combined at v14's 186,349 bytes, counting relocated required text too. Set a lower target after the pilot.
- [ ] **Wording · G1, G2, G3** — Inspect briefs for quick exits, pure UI, handoffs, independent first findings, withdrawals, unsettled disputes, third-round recovery, plan edits and logged outages. No approval by proxy or vendor inferred from harness.
- [ ] **Wording · G4–G5** — Check the plan template and examples for extraction at 250 lines, rejection of a 251-line estimate, size-only overruns, clean restarts, pnpm exceptions, database thresholds and both Directus conditions.
- [ ] **Live · G1–G5** — Take a real planned item through startup, grill, challenge, sign-off, dispatch, review, merge and main verification with a Sol high Codex lead. Record integration SHA, the first challenge before author response, selected stack lines, all four hooks firing, actual T3 calls, revision order, roles, usage gaps, gate record and merged SHA. Demonstrate a factual question without a child, pure UI going only to Opus, the same architect returning, a simple task and final Opus coverage. Keep private evidence out of the public kit.

## Decisions for the human

1. Ask at setup only or each new lead thread? **Each interactive thread**, one confirmation.
2. Which reviews need Opus? **Every final planned implementation**, plus high-tier work where eligible. Prefer Sol builds. With Sonnet, pay for a separate Opus check alongside outside review. Keep ordinary rounds on Sonnet or Sol.
3. Allow shared-vendor reviewers for mixed high-tier PRs? **Ask once per project and save the answer.** Recommend yes under §D, with exact-head human approval still required.
4. Allow one backup per role? **Yes, opt in for outages only**, with every use logged.
5. How large can simple jobs be? **250 changed lines at dispatch.** Keep size-only overruns and restart failures from the base without reusing code.
6. Ship automatic metering now? **Defer it**, report visible usage and warn at 20% without pausing builds.
7. Repeat human plan sign-off for typos? **Let the human include wording-only edits at sign-off.** Keep every required blob review.
8. Keep other package managers? **Only by recorded human exception.** Plan pnpm migrations separately.
9. Use Directus for either need or both? **Both admin UI and authentication.**
