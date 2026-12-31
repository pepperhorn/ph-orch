# Kit v15 — one architect per item

- **Status:** draft
- **Author:** Astra · **Date:** 2026-12-31
- **Base:** kit v14 at `0fda48b`

## Problem

The lead can design a feature, choose its reviewer and dismiss a spec finding. A low-risk feature can reach implementation before anyone outside the author's vendor checks the design. Even a thorough review against the plan can miss that it solves the wrong problem.

Eleven routes leave the next design question without a clear owner. A list of launches tells the lead little about whether either provider has capacity left to challenge the work.

## Goals

- G1. Give each item one owner for the grill, spec, plan and revisions. Keep routine questions cheap and get UI advice from Opus.
- G2. Challenge every planned feature against the human's request before approval. Make disagreement visible to the human.
- G3. Confirm who leads and who builds. Keep roles stable and reviewers independent through fixes, outages and upgrades.
- G4. Give a cheaper model small, verifiable jobs with a bounded cost of failure.
- G5. Show measured usage and protect review capacity without filling the ledger.

## Non-goals

- No rotation between features, equal token targets, model selector for a running lead, new scheduler or changes to T3.
- No change to what qualifies for the quick lane, when plan review is required, who may authorise work, or the merge gate. No new source of approval.
- No billing estimates, account polling or central store of conversations.

## Behaviour

### A. Startup and roles

The human opens the lead thread. Recommend **Sol high**. `LEAD_HARNESS` still filters hook nudges and Stop blocks. It can't select a model.

At setup and once per new interactive lead thread, before dispatch (including a sweep), ask in one batch.

> Keep the current lead (show actual model and effort)? Who should build code, Sonnet high or Sol high?

Show saved preferences. Count explicit answers in the opening message. For a different lead, wait for the human to open that thread. At setup, migration or a routing change, show the full table and which providers will see project material. Offer Qwen Max, DeepSeek or off for simple work. Recommend Qwen Max to keep DeepSeek eligible for review.

| Role | Default model and effort | Work |
|---|---|---|
| Lead | Sol high | Human conversation, routing, handoffs, ledger, project records, verification and merges |
| Architect | Astra xhigh | Grill, spec, plan, design answers and revisions |
| UI | Opus high | UI advice and UI implementation |
| Builder | Sonnet high or Sol high, human chooses | All other implementation, including performance and interfaces |
| Simple | Qwen Max or DeepSeek on Alibaba | Only §E |
| Outside reviewer | DeepSeek | Independent seat in §D |

Store confirmed choices in `.ph-orch.json` under `ROLES`. Keys `lead`, `architect`, `ui`, `builder`, `simple` and `outside` each hold a T3 target (`providerInstanceId`, `model`, `options`). Use `null` for simple off or outside unavailable. The lead entry is a preference. Read the object directly, without new template placeholders. For new setups drop the separate spec, performance, alternate and duplicate review routes. New plans use `Kind: impl` or `ui`, `Risk: low` or `high` and no route override.

Keep pinned IDs and v14's `latest:<family>` resolution, `reasoningEffort` for Codex and `effort` for Claude. Propose `claudeAgent_alibaba` with `qwen4-max` or `deepseek-v4-pro-0813` and `{}` for either. Check each child target against `orchestrator_capabilities` for availability, model and options before saving and dispatching. Pin the result per assignment through fixes. New answers affect unassigned work only.

No repeat on resume, clear, child start, task or fix unless requested or a route fails. While awaiting an interactive answer, continue lookups and existing assignments only. An unattended lead uses saved choices. Where a choice is needed and missing, set `human: routing` and hold new assignments. Keep the immediate v14 revert dispatch after failed main verification using the recorded builder. Route choices grant no work or merge authority.

### B. Who answers and who writes

| Incoming message | Lead's action |
|---|---|
| Status, check results, where something lives, what the code or an agreed decision says | Look it up and answer with evidence. No design call |
| Approval, refusal, pause, priority or routing instruction | Verify its source, record and act within its scope. Pass on any resulting constraint |
| Idea, suggestion, question about what to do, trade-off, change to requirements, plan or behaviour | Send the original question and constraints to the item's architect. Include suggestions the lead disagrees with |
| Anything above needing judgement about layout, copy, interaction, accessibility or a user journey | Also ask UI for a read-only opinion. Give it the same question. Send its reply to the architect to reconcile |

Split mixed messages. Apply this table to a child's `QUESTION` too, preserving reversible defaults and mandatory stops. The lead relays the architect's recommendation, evidence, alternatives and any UI disagreement to the sender. Put remaining decisions to the human and distribute confirmed answers via handoff and bulletin. A suggestion alone grants no implementation authority. Keep the existing quick-lane and follow-up permissions. For advice without an item, use a read-only brief and carry the answer forward if accepted.

**One architect per item.** For planned work the lead creates the row, commits the spec handoff and starts a continuing `delegate_task` (`role: design`, `isolation: worktree`) on `spec/NNNN-<slug>`. Log the child and worktree. Resume that `childThreadId` with `t3_thread_send`, including after a restart. The lead alone dispatches, tracks reviews and writes the ledger, decisions, product docs and GBrain. It never writes code, specs or plans. The architect may search GBrain and writes only this item's spec, plan and spec handoffs.

1. The architect runs `orch-grill`, returning one batch at a time and ending its turn. The lead relays questions intact and sends the human's answers back together. Update Waiting on at each turn. Preserve depth, open taste questions, alternatives, complexity check, autonomy last and explicit summary confirmation. Reuse confirmed answers. A quick exit keeps the row, resets autonomy to `gated` and follows `orch-dispatch` §Q.
2. Relay section sign-offs, then self-review, challenge (§C) and explicit approval of spec and autonomy together. Only then may the architect mark it approved. The same architect writes and self-reviews the plan, including `Stands alone`, ownership, dependencies and integrated checks. Get human plan approval below `e2e`, including after edits. A spec-only request stops at `specced` until planning starts.
3. On each return handoff the lead verifies the pushed SHA, linear history, every touched path including reverts, review evidence and human decisions per `orch-spec` §A. Merge only the checked docs, push and log. After each merge the architect fast-forwards to main before editing again. Keep this worktree through implementation, including sweeps. Run `orch-cleanup` at item close or quick exit.

**Direct grill.** On request or standing authorisation, link the architect so the human can answer directly. Open a separate top-level spec session only if requested at the outset. Use one channel per round. Verify direct sign-offs from human turns with `t3_thread_read`. Keep the spec-session exception for autonomy only. Other work authorisations, tripwires and merge approvals still require the lead's thread or its verified relay. Agent messages alone prove none of these.

**Handoff.** For a lost thread, recover the same model from the verified tip and a written handoff. When a premise invalidates the approach, stop dependent work and ask the human whether to change architects. Retire the old writer before any replacement. Switching models needs the human's choice and a committed handoff covering requirements, decisions and reasons, discarded alternatives, findings, last SHA and next decision. A redesign returns to draft for fresh challenge and approval.

### C. Challenge before approval

Challenge every new or reopened spec, even at low risk and `gated`. Quick items skip spec and plan only. Keep v14 adoption rules for existing PRs.

1. **Freeze.** The architect pushes a clean `draft`. The lead records the commit and blob SHA. Start a fresh, read-only challenger in its own worktree (§D). Supply the human's original request verbatim with corrections and confirmed decisions in order. Keep raw requests in private briefs, redact secrets and mark omissions. Recover missing requirements with the human. Never substitute the author's summary.
2. **Record before discussion.** Verify the commit and blob. Check the draft against each requirement, code, product docs and ADRs. Test for missing cases, extra scope, contradictions, ambiguity and untestable criteria. Withhold author commentary, previous dispositions, conversation history and peer reviews. For this pass replace reading the handoffs and bulletin with settled constraints supplied by the lead. The challenger's completed thread reply records IDs, severity, evidence, proposed fixes, decisions needed, coverage, limitations, blob and the v14 `REVIEW` line. Before forwarding findings, the lead logs the thread, vendor, commit, blob SHA, verdict and IDs. Failed, wrong-revision or `BLOCKED` reviews never count.
3. **Reconcile.** The architect answers each finding. Fix factual errors and take choices to the human with a recommendation. For every rejection send the evidence to the same challenger for one reply **before** the human rules, even if the challenger concedes. Show both positions and the reply. No reply or no decision leaves the dispute open. Log outcomes. This exchange grants no approval.
4. **Recheck.** The v14 spec gate accepts `APPROVED` or `REVISE` with every finding settled. Diff the reviewed blob against the clean committed candidate. Only status, autonomy and wording with identical meaning are exempt. Changed scope, criteria, contracts, substantive fixes or doubt require another challenge. Compare with earlier dispositions only after the new record. Show revised sections before asking for approval. Substantive edits after approval reopen the draft. Only the human can raise autonomy.

**Plans.** Keep `orch-dispatch` §A's triggers, including every swarm, and its scope and verification checks. After docs land, start both reviewers together. Use the same request and dispute procedure. Wait for both independent records before sharing findings. Every appointed seat must return `APPROVED` for the current plan blob before dispatch. A dispute alone needs a fresh round for that seat against its recorded findings, now with evidence and the ruling. A plan edit or substantive spec change repeats review for all seats. Recheck clean files and blobs at dispatch.

For either document stop after three rounds without approval. Human answers never replace required reviews. Keep each reviewer available through reconciliation, then clean up safely. If a challenger is lost before replying, get a fresh independent challenge, then put the outstanding dispute to that challenger before the human rules.

### D. Review assignments and fixes

Use model vendors in the log and gate input. Sol and Astra are `openai`, Sonnet and Opus are `anthropic`, DeepSeek is `deepseek` even on Alibaba, and Qwen is `alibaba`. For specs use one seat. For plans use two when required. For PRs follow `orch-gate size` including related changes, except for the existing single-review swarm shards.

| Author or builder | First reviewer | Second if needed |
|---|---|---|
| Astra spec or plan | Opus | Outside (plan only) |
| Sol | Opus | Outside |
| Sonnet or Opus UI | Astra | Outside |
| DeepSeek | Opus | Astra |
| Qwen | Opus | Outside |

Read-only UI advice leaves the architect as sole document author. Use a fresh session and worktree per seat per round, separate from the lead, advisers, authors and prior reviewers. Paired PR seats launch together, blind, skipping discussion. Keep v14 tiers, finding classes, narrowing and proof rules. High-risk tasks, T0, interfaces and final swarm PRs use `high` with Opus or Astra in the first seat. If a lower tier reveals v14 high risk, escalate to a fresh high review. First reads per seat, replacements and the first high round cover the full PR. Later deltas follow v14.

**Conflicts and outages.** Exclude all known writers' vendors for the artifact under review and the other seat's vendor. For mixed builds take eligible routes in order Opus, Astra, outside. The outside route alone cannot replace a required architecture reviewer. Keep every used seat on new heads. If a replacement builder disqualifies a reviewer, refill that seat and retain all earlier reviews and blockers. Log the latest implementer with `unknown` for multiple vendors, including swarm finals. For adoption with unknown author retain `null` and use Opus then outside. Both cases need the human at merge.

If a required seat conflicts or can't run, wait for restoration or ask the human to name an eligible replacement at the same tier. Log the exception for that item. A final PR written by Sol and Opus needs the human to designate a third vendor for architecture review and, over 500 lines, a fourth vendor for the other seat. Never substitute on timeout or count two sessions as two vendors. For plan review only, log `single-seat` if just one vendor is eligible at initial selection. With none, stop. Never shrink a panel after launch. Existing same or unknown vendor evidence still goes to the human.

**Fix ownership.** Opus owns presentation and interaction. The chosen builder owns logic and contracts. Split disjoint files, order dependencies and name one integrated check owner. For an inseparable change the builder owns the entire task with read-only UI advice. Resume each affected file owner in plan order. The integration owner alone fixes a final swarm PR. For an already merged task use the existing follow-up or swarm repair procedure. New ownership or contracts require the architect to revise the plan and the lead to refresh approvals and handoffs first. At a stop sign the architect proposes the simpler design or scope cut. Only a later PR reviewer can close a blocker.

### E. Simple jobs

The lead records eligibility in the handoff. Assign the enabled simple builder only when all these tests pass.

- One mechanical change with a specified result, existing example or reproducer and no design decision. It qualifies for the quick lane or has `Kind: impl`, `Risk: low` and `Stands alone: yes` in the plan.
- At most two named files and 50 additions plus deletions including tests, excluding only handoffs. Estimate before launch and check the actual diff on return.
- An existing local command gives a deterministic pass or fail. Keep the failing regression check for bugs.
- No UI, contract, concurrency, deletion of data, protected path or subsystem, tripwire, dependency, swarm, revert or adopted PR.

Adding a specified case to a table-driven test can qualify. Choosing the expected value cannot. Never split to qualify. Use the chosen builder if the simple route is off, unavailable or would leave no independent reviewer.

One attempt. Stop on a blocked or partial return, failed final verification or CI, scope or size overrun, or first PR blocker. Confirm the old writer stopped, preserve its work, recheck lane and ownership, then use `orch-dispatch` §D replacement with the chosen builder, exact head, handoff, findings and failed proof. A lost response needs a state check first. Unrecoverable work waits for the human. A design choice leaves the quick lane. Carry forward contributors, blockers and round counts.

### F. Usage and capacity

Keep the existing ledger. On launch log the task key, thread, role, provider instance, resolved model, vendor and effort. Put design work and the actual lead on the item row. Record overrides, reviewer verdicts and exceptions. Preserve the exact review lines the gate reads. Join local measurements by thread, showing a shared lead's usage once.

Install one new script, `orch-usage`.

- `sample` takes the existing Stop hook input before its lead-only check, including configured child worktrees. Honour guard opt-outs. Require `T3CODE_THREAD_ID`, hook session ID and that session's regular file under the local harness log root. Never guess from directory or recency. Missing data or errors can't change a Stop decision.
- Append one cumulative record to `ph-orch-usage.jsonl` under the Git common directory. Keep only thread, session, observation time, token counts and window readings with their source times. Owner-only, concurrent-safe appends. No symlinks, network calls, account IDs, prompt text or tracked files.
- `report <thread>…` returns JSON per requested thread. Take the latest sample per session, counting each session once. Codex uses the last cumulative input and output token counts. Claude sums input and output once per assistant message ID using its last usage record. Report cache counts separately and never add reasoning tokens to output a second time. Mark partial totals. Missing or ambiguous values, including unsupported effort, display as `unknown`.

At handback report usage per task. Before each batch the lead checks the latest window readings by logged provider instance. Show observation time, reset and remaining percentage (100 minus used percent). Treat expired windows or readings over 30 minutes old as unknown. Repeating an old reading doesn't refresh it. Claude message tokens alone leave allowance unknown.

Start outstanding reviews first. Check that an independent reviewer can run before starting a build. At **20% or less** in any current window reserve that instance for reviews and hold new non-review assignments. Zero means unavailable. Report the reset and ask whether to wait or change the route. Keep the immediate revert exception in §A. Unknown alone doesn't block work. Never switch builders for balance. Other sessions can spend allowance between readings.

### G. Cost and limits

| Change | Extra cost over v14 |
|---|---|
| Startup | One batched answer per new interactive lead, no child |
| Routing and grill | One architect context per item and one relay each way per batch. UI adds one opinion and reconciliation per UI question batch. Facts cost no child turn |
| Challenge | One fresh read of request, spec and relevant code per previously unreviewed draft or substantive revision. A rejection adds one reply and one human decision |
| Plan and PR | Same seat counts. Fresh high review can cost another full diff. Opus and Astra replace cheaper default reads. Missing vendors can stall dispatch |
| Simple jobs | Same handoff, worktree and review. Failure adds at most one wasted attempt |
| Usage | One local sample per Stop and a short report per dispatch batch. No model call or ledger commit for samples |

**Constraints.** Keep the lower of ledger and spec autonomy. Preserve v14's tripwires, three-round stops, verified relays and safe removal rules. An approved spec covers work it names as an expected tripwire. Its merge still needs human approval for that PR and full SHA. Leave `orch-gate` and `orch-merge` unchanged, including size aggregation, exact-head approvals and counts, findings, CI, combined verification, records, stops and rollout stages. This kit's own merge stays with the human.

## Upgrade path

Ship through the existing installer, managed blocks and `orch-init`. Align the README, manuals, agent definitions, templates and affected skills. Add the routing nudge only on new lead startup. Keep v14's clean-tree, customisation, quote and gate-setting safeguards. The upgrade commit changes no gate settings or routes.

After that commit show saved and proposed assignments and ask §A. Keep every old key, pin and option. Commit `ROLES` separately only on acceptance. A decline or no answer keeps saved routing. An unattended sweep can still use it. Ask again next interactive startup. Invalid `ROLES` needs repair.

For older projects without `ROLES`, confirm the move from inline authorship before starting a new architect. Use saved `SPEC_*` for that role, `UI_*` for UI and v14's Kind and Route mappings for builds. Keep the saved review routes, including high and extra seats. For challenge use the saved review route opposite the author (`REVIEW_*` for OpenAI, `ALT_REVIEW_*` for Anthropic). Apply the new independence checks. No simple assignments. Missing or conflicting choices go to the human.

Even after opt-in, honour active assignments and explicit old plan routes, including `arch` and `perf` kinds. Never rewrite approved docs or restart work to migrate. Challenge at the next draft. Raising an older item to `item` or `e2e` without a covering review still requires reopening and fresh approval.

## Acceptance criteria

Use temporary projects, synthetic session logs and recorded T3 call sequences. Exercise the commands in the playbooks against the real kit scripts. Run the existing hook, installer, template, playbook, script and gate suites.

- [ ] **G1** — Status and a factual UI lookup launch no child. A mixed suggestion reaches the same architect and UI, the lead returns both positions, and no edit follows without authority.
- [ ] **G1** — Trace a grill through confirmation, section edits, approval, plan, fix question and restart. One writer persists. A changed owner has a written handoff. A forged direct approval and a reverted out-of-scope commit both fail handback. A quick exit keeps its key.
- [ ] **G2** — A low-risk gated draft missing an original requirement gets challenged. Inspect the brief and event order. Findings precede author replies, a rejection gets a rebuttal then a human ruling, and an unanswered dispute blocks. A substantive fix needs another challenge. A status-only edit doesn't.
- [ ] **G2** — A failed run, wrong blob, dirty draft or stale plan blocks. Both required plan seats approve the final blob, including at `e2e`. Only one available seat logs `single-seat`. Three unsuccessful rounds stop.
- [ ] **G3** — Test new setup, new lead, resume, child, unattended, declined upgrade and accepted upgrade twice. Check the question count, effective routes, saved pins, custom text, old plan overrides and unchanged gate settings. A missing option never selects a substitute.
- [ ] **G3** — Exercise every row of §D at one and two seats where applicable, including a 500 to 501 line transition. Check distinct vendors, fresh high sessions, blind paired launches, unavailable reviewer, mixed-vendor replacement, adopted unknown and swarm final. Pass the resulting logs through the unchanged gate.
- [ ] **G3** — A mixed finding goes to each file owner with one integrated check. An inseparable change has one writer. Neither the lead nor the architect closes a PR blocker.
- [ ] **G4** — A two-file 50-line mechanical fix qualifies. A third file, 51 lines, design choice, missing check or protected change doesn't. A failing cheap attempt passes its exact head to the selected builder once. DeepSeek never reviews its own code.
- [ ] **G5** — Repeat a Codex total, duplicate a Claude message, resume a session and finish two children concurrently. Verify exact counts, unknowns for missing data, no double charge to tasks, no sensitive fixture text or tracked changes, and unchanged Stop behaviour on write failure.
- [ ] **G5** — At 21%, 20%, zero, stale and reset, check the dispatch decision and displayed allowance. A provider with tokens alone stays unknown and an available independent review runs before a competing build.

## Decisions for the human

1. How much allowance should the lead hold for reviews? **Recommend a trial at 20% of each reported window.** Compare that reserve with observed second-round usage before adjusting it.
