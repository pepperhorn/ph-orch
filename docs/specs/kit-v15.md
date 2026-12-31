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
- G6. Start new work with a consistent stack and make departures explicit.

## Non-goals

- No rotation between features, equal token targets, model selector for a running lead, new scheduler or changes to T3.
- No change to what qualifies for the quick lane, when plan review is required, who may authorise work, or the merge gate. No new source of approval.
- No billing estimates, account polling or central store of conversations.

## Behaviour

### A. Startup and roles

The human opens the lead thread. Recommend **Sol high**. `LEAD_HARNESS` still filters hook nudges and Stop blocks. It can't select a model.

An **interactive** start is the first direct human request to the lead in a new thread. A hook, schedule, relay, agent message, completion or other wake without that request is **unattended**. Treat uncertain origin as unattended. If a human joins later, ask then. Ask once at interactive setup or the first such request before new dispatch, including a sweep.

> Keep the current lead (show actual model and effort)? Who should build code, Sonnet high or Sol high?

Show saved choices. Count explicit answers in the request. For a different lead, wait for the human to open that thread. At setup, migration or a route change, show the assignments and providers, including §D's review seats. Offer Qwen Max, DeepSeek or off for simple work. Recommend Qwen Max to keep DeepSeek eligible for review.

| Role | Proposed target | Work |
|---|---|---|
| `lead` | Sol high | Conversation, routing, handoffs, ledger, project records, verification and merges |
| `architect` | Astra xhigh | Grill, spec, plan, design answers and revisions |
| `ui` | Opus high | UI advice and implementation |
| `builder` | Sonnet high or Sol high | Other implementation, including performance and interfaces |
| `simple` | Qwen Max or DeepSeek on Alibaba | Only §E |
| `reviewOpenAI`, `reviewAnthropic` | Sonnet high, Sol high respectively | Ordinary review of the named vendor's work |
| `outside`, `reserve` | DeepSeek, Qwen Max respectively | Independent review, including mixed builds |

Save confirmed targets in `.ph-orch.json` under `ROLES`, keyed as above. Each holds `providerInstanceId`, `model` and `options`. Use `null` for disabled simple or unavailable outside or reserve. The lead entry is a preference. The challenger and high reviewers reuse UI and architect targets in fresh sessions (§D). Drop alternate, separate spec and performance routes from new setups. New plans use `Kind: impl` or `ui`, `Risk: low` or `high` and no route override.

Keep pinned IDs and v14's `latest:<family>` resolution, `reasoningEffort` for Codex and `effort` for Claude. Propose the Alibaba instance with `qwen4-max` or `deepseek-v4-pro-0813` and `{}` for either. Validate each child target against `orchestrator_capabilities` before saving and dispatching. Pin assignments through fixes. New answers affect unassigned work only.

No repeat on resume, clear, child start, task or fix unless requested or a route fails. While waiting, continue lookups and existing assignments. Unattended starts use saved choices. Without a required choice set `human: routing` and hold new assignments. Keep immediate v14 revert dispatch after failed main verification using the recorded builder. Route choices grant no work or merge authority.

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
2. **Record before discussion.** Verify commit and blob. Check each requirement against the draft, code, product docs and ADRs for missing cases, extra scope, contradictions, ambiguity and untestable criteria. In round one withhold commentary, past reviews, author responses and conversation history. Supply settled constraints in place of reading handoffs and bulletin. From round two include prior IDs, findings and dispositions, including human rulings. Reopen settled points only with new evidence. Never pass a defence of the new changes or the other seat's current findings before the record.
3. **Reconcile.** The challenger's completed reply records IDs, severity, evidence, fixes, decisions needed, coverage, limitations, blob and the v14 `REVIEW` line. Failed, wrong-revision or `BLOCKED` runs never count. Log thread, vendor, commit, blob, verdict and IDs before the architect responds. The architect fixes factual errors and takes choices to the human. On rejection send the reason and evidence to that challenger for one reply. Only an explicit withdrawal by the challenger closes the point without a separate ruling. Log it and list it for the human at sign-off or in the next report. Otherwise show both positions and the reply for a human decision. Silence leaves the dispute open.
4. **Recheck.** The v14 spec gate accepts `APPROVED` or `REVISE` with every finding settled. Diff the reviewed blob against the clean committed candidate. Only status, autonomy and wording with identical meaning are exempt. Changed scope, criteria, contracts, substantive fixes or doubt require another challenge. Show revised sections before asking for approval. Substantive edits after approval reopen the draft. Only the human can raise autonomy.

**Plans.** Keep `orch-dispatch` §A's triggers, including every swarm, and its scope and verification checks. After docs land, start both reviewers together. Use the same request and dispute procedure. Wait for both records before sharing findings. Every appointed seat must return `APPROVED` for the current plan blob before dispatch. A dispute alone needs a fresh round for that seat with the resolution. A plan edit or substantive spec change repeats review for all seats. Recheck clean files and blobs at dispatch.

For either document stop after three rounds without approval. Human answers never replace required reviews. Keep each reviewer available through reconciliation, then clean up safely. If a challenger is lost before replying, get a fresh independent challenge, then put the outstanding dispute to that challenger before the human rules.

### D. Review assignments and fixes

Use model vendors in log and gate input. Sol and Astra are `openai`, Sonnet and Opus `anthropic`, DeepSeek `deepseek` even on Alibaba, and Qwen `alibaba`. The architect alone writes the spec and plan. UI advice is read-only. Use the effective roles in the lead manual. The examples below assume §A defaults, with Opus challenging Astra's spec and reviewing its plan alongside DeepSeek when required.

**PRs.** Take the first seat, then the second if `orch-gate size` requires it, including related changes. Keep one seat for swarm shards. Use v14's tier tests. Simple work never implies `light`.

| Builder | Standard and light | High |
|---|---|---|
| Sol | Sonnet, DeepSeek | Opus, DeepSeek |
| Sonnet or Opus UI | Sol, DeepSeek | Astra, DeepSeek |
| DeepSeek | Sonnet, Sol | Opus, Astra |
| Qwen | Sonnet, DeepSeek | Opus, DeepSeek |
| Sol and Opus UI | DeepSeek, Qwen | DeepSeek, Qwen |

For `light` Qwen work put DeepSeek first and Sonnet second when DeepSeek is available. For any mixed build use the first eligible vendors in order Sonnet, Sol, DeepSeek, Qwen (at `high`, Opus, Astra, DeepSeek, Qwen). The startup table explicitly designates DeepSeek for architecture review when both primary vendors wrote code and Qwen for the additional seat. On a high-tier PR both run the full high rubric without an effort option. Keep v14's latest implementer with vendor `unknown` for multiple vendors, including swarm finals. Adopted unknown authors retain `null` and use the Sol row with the limitation recorded. Both cases require human merge approval.

Each review round gets fresh sessions and worktrees. Paired seats launch together, blind, skipping discussion. Keep v14 finding classes, narrowing and proof. High-risk tasks, T0, interfaces and final swarm PRs use `high`. Escalate newly discovered high risk to a fresh high review. First reads per seat, replacements and the first high round cover the full PR. Later deltas follow v14.

**Conflicts and outages.** Exclude every known writer's vendor for the artifact and the other seat's vendor. Keep all used seats on new heads. Refill a seat disqualified by a new writer and retain all reviews and blockers. If a required route fails, wait or ask the human to name an eligible same-tier replacement. Log the exception. Never substitute on timeout or count two sessions as two vendors. For plans only, log `single-seat` if just one eligible vendor resolves at selection. With none, stop. Never shrink a panel after launch.

**Fix ownership.** Opus owns presentation and interaction. The chosen builder owns logic and contracts. Split disjoint files, order dependencies and name one integrated check owner. For an inseparable change the builder owns the entire task with read-only UI advice. Resume each affected file owner in plan order. The integration owner alone fixes a final swarm PR. For an already merged task use the existing follow-up or swarm repair procedure. New ownership or contracts require the architect to revise the plan and the lead to refresh approvals and handoffs first. At a stop sign the architect proposes the simpler design or scope cut. Only a later PR reviewer can close a blocker.

### E. Simple jobs

While planning, the architect looks for mechanical work that can be delivered and tested separately, such as a batch of specified test cases, internal renames or documentation fixes. Split those out and mark each candidate `Simple: yes` with its example, estimated size and check. Keep work together when it needs one atomic change. Never split to evade a gate limit. Keep all related-PR counting rules.

The lead checks candidates and quick fixes before dispatch and records the decision in the handoff. Use the enabled simple builder when all hold.

- One specified result, existing example or reproducer and no design decision. A planned candidate needs `Kind: impl`, `Risk: low` and `Stands alone: yes`.
- At most 250 added plus deleted lines across the named files, including tests and docs, excluding only handoffs. Count against the merge base with renames disabled. Unknown size or binary changes don't qualify. Check again on return. This caps rework at the first v14 size threshold without a file count limit. The gate still does its own count.
- An existing local command tests the result deterministically. Keep failing regression evidence for bugs.
- No UI, contract, concurrency, data deletion, protected path or subsystem, tripwire, dependency, swarm, revert or adopted PR.

Use the chosen builder if the simple route is off, unavailable or would leave no independent reviewer.

One attempt. Stop on a blocked or partial return, failed final verification or CI, scope or size overrun, or first PR blocker. Confirm the old writer stopped, preserve its work, recheck lane and ownership, then use `orch-dispatch` §D replacement with the chosen builder, exact head, handoff, findings and failed proof. A lost response needs a state check first. Unrecoverable work waits for the human. A design choice leaves the quick lane. Carry forward contributors, blockers and round counts.

### F. Usage and capacity

**First implementation task.** Probe real Stop hooks in both Codex and Claude, in leads and concurrent T3 children. Check whether `T3CODE_THREAD_ID` matches the expected thread, `session_id` identifies that harness session and `transcript_path` names its readable log. Compare on resume too. Record pass or missing by harness and role, without values or content. A variable in a tool shell proves nothing about the hook.

Keep the ledger shape. Log thread, role, provider instance, resolved model, vendor and effort by task, including actual lead and design work on the item. Record overrides, verdicts and exceptions. Preserve the gate's review lines. Join local measurements by thread, counting shared lead usage once.

Install one new script, `orch-usage`.

- `sample` takes existing Stop hook input before the lead-only check in configured repos and worktrees. Respect guard opt-outs. Use only proven associations and that session's regular log under the harness root. If any part of the association is unproven, skip sampling and report `unknown` for that run. Never match by recency, directory or process. No failure can change a Stop decision.
- Append cumulative samples to `ph-orch-usage.jsonl` under the Git common directory. Keep only thread, session, observation time, counts and window readings with source times. Owner-only, concurrent-safe appends. No symlinks, network, account IDs, prompt text or tracked files.
- `report <thread>…` returns JSON per thread. Count only the latest cumulative sample per session. Use Codex input and output totals. For Claude sum input and output once per assistant message ID using its last usage record. Show cache counts separately and never add reasoning tokens twice. Mark partial totals. Missing or ambiguous values, including unsupported effort, display as `unknown`.

At handback report usage per task. Before each batch the lead checks the latest window readings by logged provider instance. Show observation time, reset and remaining percentage (100 minus used percent). Treat expired windows or readings over 30 minutes old as unknown. Repeating an old reading doesn't refresh it. Claude message tokens alone leave allowance unknown.

Start outstanding reviews first. Check that an independent reviewer can run before starting a build. At **20% or less** in any current window reserve that instance for reviews and hold new non-review assignments. Zero means unavailable. Report the reset and ask whether to wait or change the route. Keep the immediate revert exception in §A. Unknown alone doesn't block work. Never switch builders for balance. Other sessions can spend allowance between readings.

### G. Project defaults

Put the defaults once in the managed `AGENTS.md` block. `orch-init` offers them on new projects. The architect reads them with `PRODUCT.md` before the grill and applies them to new projects and new parts where the stack is open.

- Standardise on **pnpm** everywhere a JavaScript package manager is used. For other managers, including deliberate Bun setups, propose a separate migration item or link the existing one. Keep current commands and lockfiles until migration. Retaining another manager needs an explicit human exception with the reason.
- Use **Astro** for web and PWAs, **React** for components, **TypeScript** for code and **Zod** for runtime validation.
- Start with **SQLite**. Propose **PostgreSQL** when the design needs writes from multiple hosts to one database or a repeatable test at the agreed concurrent write load misses the spec's latency or error target. Use **Directus** when the database needs an admin UI and authentication.

Keep existing stacks elsewhere. The lead records human-approved departures and reasons under `PRODUCT.md` Constraints. No install, migration or rewrite during setup or upgrade. Dependency, auth and schema tripwires still apply.

### H. Cost and limits

| Change | Extra cost over v14 |
|---|---|
| Startup and defaults | One batch per interactive lead. Stack choices join setup. No extra child |
| Routing and grill | One architect context per item, a relay each way per batch, one UI opinion and reconciliation per UI batch. No child for facts |
| Challenge | One fresh read per newly covered draft or substantive revision. Rejection adds a reply and, if unresolved, a human decision |
| Plan and PR | Same seat counts. Escalating to high adds a full read. Missing vendors can stall dispatch |
| Simple jobs | One handoff, worktree and review per extracted task. Failure costs one wasted attempt |
| Usage | One local sample per Stop and short report per batch. No model call or commit per sample |

Keep `template/docs/LEAD.md` plus `skills/*/SKILL.md` at **175,000 bytes or less** combined (v14 measured 178,385). Remove duplicate instructions and inline authoring paths. Count any instructions moved into other files that these roles must read.

**Constraints.** Keep the lower of ledger and spec autonomy. Preserve v14's tripwires, three-round stops, verified relays and safe removal rules. An approved spec covers work it names as an expected tripwire. Its merge still needs human approval for that PR and full SHA. Leave `orch-gate` and `orch-merge` unchanged, including size aggregation, exact-head approvals and counts, findings, CI, combined verification, records, stops and rollout stages. This kit's own merge stays with the human.

## Upgrade path

Ship through the existing installer, managed blocks and `orch-init`. Align the README, manuals, agent definitions, templates and affected skills. Add the routing nudge only on new lead startup. Keep v14's clean-tree, customisation, quote and gate-setting safeguards. The upgrade commit changes no gate settings or routes.

After that commit show saved and proposed assignments and ask §A at the first interactive opportunity. Keep every old key, pin and option. Commit `ROLES` separately only on acceptance. A decline or no answer keeps saved routing. An unattended sweep can still use it. Ask again next interactive startup. Invalid `ROLES` needs repair.

**One conversion.** In `orch-init/upgrade.sh` derive effective `ROLES` once for normal and preview rendering. Generate the `LEAD.md` routing table from it in both cases, with one row per effective role showing provider, model and options or disabled. Re-render on a routing change. Lead playbooks read only this table for routing. A stale rendering must be refreshed before dispatch. Keep pins and resolve families at launch.

- With saved `ROLES`, use §A. Map challenge and high review of OpenAI work to `ui`, high review of Anthropic work to `architect`. A changed architect needs an eligible challenger confirmed with the switch.
- Without it, project the saved provider/model/options triples in memory. Map `SPEC`, `UI`, `IMPL`, `REVIEW`, `ALT_REVIEW`, `EXTRA_REVIEW` to architect, UI, builder, reviewOpenAI, reviewAnthropic and outside respectively. Use the review opposite the spec author for challenge. Use `ARCH` for high review unless its vendor wrote the work, then `ARCH_ALT`. Lead preference, simple and reserve stay unset. Label this table legacy. Confirm replacing inline authorship before a new design assignment. Missing or conflicting targets wait for the human.
- In both cases render compatibility rows for saved v14 routes referenced by existing plan overrides and `arch` or `perf` kinds. Retain their original names and targets. Keep active assignments pinned. Never rewrite approved docs or restart work to migrate. Challenge at the next draft. Raising an older item to `item` or `e2e` without a covering review still requires reopening and fresh approval.

## Acceptance criteria

Use temporary projects, synthetic session logs and recorded T3 call sequences. Exercise the commands in the playbooks against the real kit scripts. Run the existing hook, installer, template, playbook, script and gate suites.

- [ ] **G1** — Status and a factual UI lookup launch no child. A mixed suggestion reaches the same architect and UI, the lead returns both positions, and no edit follows without authority.
- [ ] **G1** — Trace a grill through confirmation, section edits, approval, plan, fix question and restart. One writer persists. A changed owner has a written handoff. A forged direct approval and a reverted out-of-scope commit both fail handback. A quick exit keeps its key.
- [ ] **G2** — A low-risk gated draft omits an original requirement. Round one sees the request and no defence. Round two sees settled findings. Test withdrawal, continuing disagreement, silence and fresh evidence. Only unresolved rejections need a ruling. A substantive fix needs another challenge. A status-only edit doesn't.
- [ ] **G2** — A failed run, wrong blob, dirty draft or stale plan blocks. Both required plan seats approve the final blob, including at `e2e`. Just one available seat logs `single-seat`. Three unsuccessful rounds stop.
- [ ] **G3** — Compare actual and preview routing tables for fresh setup, declined upgrade and accepted upgrade twice. Preserve pins, custom text, old overrides and gate settings. Verify one prompt on a new direct request, none for child, resume or scheduled sweep. An unattended lead with no saved choice holds dispatch.
- [ ] **G3** — Exercise each applicable §D row and tier. Cover 500 and 501 lines, Qwen light work, unavailable vendor, replacement, adopted unknown and mixed swarm. Pass the resulting logs through the unchanged gate. Check vendor separation, fresh high sessions, blind pairs and mandatory human merge for multiple writers' vendors.
- [ ] **G3** — A mixed finding goes to each file owner with one integrated check. An inseparable change has one writer. Neither lead nor architect closes a PR blocker.
- [ ] **G3** — Check the byte cap with `wc -c template/docs/LEAD.md skills/*/SKILL.md` plus any relocated instructions.
- [ ] **G4** — From a larger feature extract and mark a three-file, 250-line mechanical task. Keep an atomic change together. Reject 251 lines, design choices, missing checks and protected changes. Escalate a failed attempt once with its exact head. Preserve related sizing and prior findings.
- [ ] **G5** — Supply the real hook probe results. Test missing associations, repeated Codex totals, duplicate Claude messages, concurrent children and resume. Verify exact totals or explicit unknowns, no sensitive text or tracked changes and unchanged Stop decisions on error.
- [ ] **G5** — At 21%, 20%, zero, stale and reset, check dispatch and displayed allowance. Tokens alone leave allowance unknown. Independent reviews start before competing builds.
- [ ] **G6** — New web and PWA specs use the defaults. An existing Bun repo gets a migration proposal and no file conversion. Verify a recorded exception. Test one writer within target, a breached write target, multiple writer hosts and a request for database admin UI and auth.
- [ ] **Live pilot (G1–G5)** — In a consenting project run a real planned item with Sol high as Codex lead from startup through grill, challenge, approvals, dispatch, independent PR review, gated merge and main verification. Record SessionStart, PreToolUse, PostToolUse and Stop hook evidence, usage gaps, ledger transitions, PR, reviewed SHA and gate result. Fixtures alone leave this open.

## Decisions for the human

1. Ask who leads and builds at setup only or every new interactive lead thread? **Recommend every new thread**, with saved choices shown together.
2. Use Opus and Astra on every PR or only at `high`? **Recommend high only.** Keep ordinary review on Sonnet and Sol and the light Qwen exception. Every review round pays for its model.
3. Limit simple work by size or use the mechanical checks alone? **Recommend 250 changed lines with no file cap** to bound a failed attempt.
4. How much allowance should be reserved for reviews? **Recommend a trial at 20% per reported window.** Compare with actual second-round usage.
5. Keep intentional package-manager exceptions automatically? **Recommend pnpm by default, including migrations**, with another manager only by explicit human decision and recorded reason.
