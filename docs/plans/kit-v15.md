# Plan: Kit v15

- **Status:** approved by the human on 2026-12-31, through a verified Mybuddy relay (alert af8l), at blob 3a8a170
- **Spec:** [Kit v15](../specs/kit-v15.md), approved 2026-12-31
- **Base:** `main` at `0fda48b` (v14), plus the spec and this plan once approved
- **Builder:** Sol high
- **Ships as:** four PRs into `kit-v15-int`, an isolated pilot, then one human-approved release PR to `main`
- **Final check:** T4
- **Verification (whole item):** run all eight suites from a full clone on every PR, the integration tip, the release candidate against current main and merged main. No CI runs here. Cap concurrency at two suites with two workers each (`OMP_THREAD_LIMIT=2 nproc` ≤ 2).

```bash
printf '%s\n' tests/{hooks,context,scripts,template,gate,runners,playbooks,install}-test.sh |
  OMP_THREAD_LIMIT=2 GATE_TEST_JOBS=2 GATE_TEST_STRICT=1 xargs -P 2 -n 1 bash &&
  wc -c template/AGENTS.md template/docs/LEAD.md skills/*/SKILL.md
```

## Approach

Keep the decisions in the playbooks. Extend the existing renderer and startup hook. Reuse the ledger log, T3 child threads and v14 gate input. No new installed command, gate change or usage collector.

Before dispatch, get the human's approval and the required plan reviews on the current blob. The lead creates `kit-v15-int` from the agreed base including both documents. Use four successive waves, T1 → T2 → T3 → T4. All four edit the lead manual and its tests. Start each from the reviewed, merged result of the last. Only independent checks and review seats can run together.

Each PR needs a fresh high-tier review from a different vendor and both seats above 500 lines. The project-only `orch-merge` refuses `kit-v15-int`. Require passing suites and checks, `Verdict: approve` on the current head from every seat, no blockers and no unresolved threads. For each integration PR the lead confirms base `kit-v15-int` and calls `pull_request_merge({number: N, method: "squash", expectedHeadSha: "<full reviewed SHA>"})`. Confirm the merge before continuing. Keep the version at v14 until T4 and keep intermediate waves off working machines.

## Shared names (contract between tasks)

### Settings and roles

Each target in `.ph-orch.json` has two nonempty strings and an options object, e.g. `{"providerInstanceId":"codex","model":"latest:sol","options":{"reasoningEffort":"high"}}`. Use §A's families and efforts, `reasoningEffort` for Codex, `effort` for Claude and `{}` for the two named Alibaba models. Retain pinned IDs. Validate against `orchestrator_capabilities` at setup and assignment. Resolve families at assignment. Rendering uses saved values offline. Record the resolved model through fixes. The lead row is a preference for the human opening the thread.

| Key | Shape and meaning |
|---|---|
| `ROLES` | Object of targets. Render in order `lead`, `architect`, `ui`, `builder`, `simple`, `reviewOpenAI`, `reviewAnthropic`, `outside`. Only `simple` and `outside` may be disabled with JSON null. Absence of the entire object selects legacy routing. |
| `FALLBACKS` | Optional object keyed by any direct or derived role. One approved target per entry. Omitted entries have no backup. Record explicit Opus waiver with approval of a non-Opus `final` backup. |
| `MIXED_HIGH_SAME_VENDOR` | Boolean. Ask once at setup or migration. Missing means no consent. Independent of approval to merge. |
| `STACK` | Array of distinct strings from `js`, `web`, `db`. Render in that order. Missing or empty selects nothing. |

With `ROLES` append derived rows `challenge`, `final`, `highOpenAI` from `ui`, then `highAnthropic` from `architect`. Review suffixes name the **writer's** vendor. Record the different-vendor challenge assignment with an architect switch, including a backup, for that item. Invalid new settings stop routing. Never fill missing roles from an old table.

Use one managed table in `<DOCS>/LEAD.md` with this header.

```text
| Role | providerInstanceId | model | options | fallback |
```

Expand `{{ROLE_ROWS}}` once, one row per name, compact stable JSON for options and the entire fallback target, `disabled` for no fallback. For an inactive row put `disabled` (explicit null) or `unset` (missing choice) in the provider column and dashes in the model and options cells. Escape cell separators. T4 selects the three conditional lines in `template/AGENTS.md` by their `STACK` keys. Reserve derived placeholders for the renderer. Never read or save them as settings.

**Model vendors.** Match `latest:<family>` or pinned IDs case-insensitively, offline and at assignment. `gpt-*` and `latest:{sol,astra}` give `openai`. `claude-*` and `latest:{opus,sonnet,fable,haiku}` give `anthropic`. DeepSeek (`deepseek-*`) gives `deepseek` and Qwen (`qwen*`) gives `alibaba`. Never infer vendor from harness or provider. Keep unknown pins and render vendor-dependent choices `unset`. Recheck the actual author, writer and resolved models before assigning a seat.

**Legacy settings.** Without `ROLES`, require `_PROVIDER`, `_MODEL` and `_OPTIONS` for each of `SPEC`, `UI`, `IMPL`, `REVIEW`, `ALT_REVIEW` and `EXTRA_REVIEW`. Refuse before writing and name missing keys. Accept object or JSON-string options. Two empty strings and empty options disable the extra route. Render missing optional choices, `lead` and `simple` as `unset`. Ask about required gaps and preserve every saved value.

Use the spec's legacy mapping. Render `challenge` assuming the saved `SPEC` author. Choose `REVIEW` for an OpenAI author and `ALT_REVIEW` for Anthropic, reselecting for the actual author even if inline. An ineligible review target leaves that seat unset. For other known authors take the first independent one in that order. For each high row take the first known independent vendor from `ARCH`, `ARCH_ALT`. Derive `final` only from a saved Opus UI route.

For existing plans resolve old `Kind` and explicit `Route` names from the original triples even after opt-in. In particular `implement (alt)`, `ui (alt)`, `arch (alt)` and `perf` select `ALT`, `UI_ALT`, `ARCH_ALT` and `PERF` respectively. Preserve explicit overrides and report unresolved aliases. No alternate rows in the new table.

### Plan, handoff and log

- New plans use `Kind` of `impl` or `ui`. The plan header has one `- **Final check:** Tn`, naming the task whose PR enters main last, the integration task for a swarm. Pre-flight rejects a missing line unless the ledger or archive proves approval before the project's v15 upgrade. Earlier plans keep their review rules.
- Each task has `- **Simple:** no` or `- **Simple:** yes — <estimated changed lines> — <pattern or reproducer> — <local check>`. Copy the lead's eligibility decision and reason to the dispatch or quick handoff. The plan line alone never authorises the route.
- Append `role=<name> provider=<instance> model=<resolved id> effort=<value>` to launch logs. Use `none` for no effort option and `unknown` for missing evidence. Keep v14's thread, vendor, worktree, round, seat, coverage, head, URL and verdict fields where applicable. Keep usage readings in the report. Pass the request privately in review briefs. Preserve the exact human quotes required for gate changes.

## Verification risks and size

**Stale generated text.** A settings-only commit makes HEAD a misleading baseline for old blocks. For an apparent dropped line, compare against the exact render of the marked template using any committed version of `.ph-orch.json`. Suppress only an exact generated match. Keep genuine local rules and v14's warning on unreadable history. Gate comparisons still use HEAD.

Test both edit → render → commit and edit → commit → render, including an unrelated edit outside the block. T1 covers legacy route keys and `ROLES`, T4 covers `STACK`. T1 also tests a row edited and restored after settings changed, and a rendered file committed before its config followed by a config-first change. In each case check the fresh output, no stale row or stack line restored, `droppedRules: []`, and a clean repeat. Insert a local rule as a positive control.

Starting bytes at `0fda48b` by the command above. Skill names stand for `skills/<name>/SKILL.md`.

| File | Bytes | File | Bytes |
|---|---:|---|---:|
| `template/AGENTS.md` | 7,964 | `template/docs/LEAD.md` | 23,098 |
| `handoff` | 3,203 | `orch-context` | 6,275 |
| `orch-deslop` | 2,510 | `orch-dispatch` | 33,085 |
| `orch-fix` | 8,290 | `orch-grill` | 10,144 |
| `orch-init` | 24,970 | `orch-review` | 17,641 |
| `orch-spec` | 15,890 | `orch-swarm` | 16,809 |
| `orch-sweep` | 16,470 | **Total** | **186,349** |

T1 enforces 186,349 bytes in `tests/template-test.sh`, including relocated required text. Use §A defaults, Sol builder, Qwen simple, `codex`, `claudeAgent`, `claudeAgent_alibaba`, latest families except Alibaba, no fallbacks. With one space per cell edge, compact JSON and LF, charge 864 bytes above `{{ROLE_ROWS}}` with LF (12 rows 878, table 959). Test populated fallbacks separately.

The v14 AGENTS fixture renders to 8,057 bytes, only 135 below 8,192. T2 shortens the role and ledger text. T4 checks all three stack lines with the same long setup fixture.

### Passages to replace

Inclusive lines at `0fda48b`, measured with newlines. Short names below omit `orch-`. Removal counts the whole old passage. The replacement budget includes every retained instruction in that passage. No passage is credited twice.

| Task | Old passages and bytes | Rules to carry forward |
|---|---|---|
| T1 | LEAD 17–35 (1,903). Init 12,14,32,88 (1,406), 62–84 (2,703), 170 (339), 176–192 (2,531) | Replace alternate offers and repeated setup advice. Keep clean upgrades, saved pins, capability and cost checks, batched consent, gate quotes and stage warnings. |
| T2 | Spec 3,8–25 (5,265), 28,38–50 (3,353), 52–66,79–86 (3,901). Dispatch 30–49 (3,050). LEAD 37 (589). AGENTS 12–14,28–35,60–62 (1,484). Grill 111–116 (1,287) | Unify inline and separate author paths and share the challenge procedure. Keep handoffs, linear history and path checks, actual human authority, quick row reuse, gate-readable `Status` and `Autonomy` values, approval and blob checks, plan triggers and seats, safe cleanup and lead-only records. |
| T3 | LEAD 39–57 (2,118). Dispatch 117,128,134,136–151 (2,964). Review 8–22 (1,308). Swarm 61,112 (955). Sweep 52 (451) | State routing once. Keep tiers, blind sessions, coverage, gate fields, verdict format, adoption and recovery, swarm sizing and escalation. |
| T4 | Init 127–132 (954). Dispatch 220–228 (1,191) | Combine version notices and quick handoff instructions. Keep older upgrade advice, quick exclusions, row reuse, gated autonomy and normal review. Leave immediate reverts intact. |

### Byte forecast

Estimate additions from the full spec passages plus the table, retained rules and other edits. Before each merge measure the net change from the previous wave. Stop if the measured total plus the remaining forecast exceeds 186,349. Otherwise record the difference and continue. Keep safeguards intact. Only the human can change the cap.

T2 relies most on consolidation. A v14 sizing sample of handback, approvals, review, roles and exits totals 8,177 bytes against 9,300 beyond §§B–C (Spec 14,17,19,21–22,25,41–43,48,59–61,66,79. Dispatch 31–33,37–39,49. AGENTS 12–14,30–33. Grill 111,114–115). Keep one shared challenge brief.

| Task | Removed | Added | Net | Basis for additions |
|---|---:|---:|---:|---|
| T1 | 8,882 | 8,489 | −393 | §A and Upgrade path 4,230, table 959, validation and aliases 1,200, setup and commits 1,100, recap 1,000 |
| T2 | 18,929 | 13,393 | −5,536 | §§B–C 4,093, launch and handback 3,000, review gates and briefs 3,400, roles and grill exits 1,500, other edits 1,400 |
| T3 | 7,796 | 9,489 | +1,693 | §D and Capacity 3,589, tiers 1,200, dispatch and brief 2,500, reviewer, swarm, adoption and logging 2,200 |
| T4 | 2,145 | 5,511 | +3,366 | Simple work and §F 2,611, release and quick instructions 1,700, size command, examples and other edits 1,200 |
| **Total** | **37,752** | **36,882** | **−870** | **185,479 projected** |

## Tasks

Braces list the exact files owned. Each PR includes its tests. All four change shared contracts or rollout behaviour and depend on the rest of the release. None qualifies as simple work. AC numbers follow the spec's seven checkboxes in order.

### T1: Role settings, startup and upgrades

- **Depends on:** —
- **Stands alone:** no, with T2, T3, T4
- **Kind:** impl
- **Risk:** high
- **Simple:** no
- **Owns:** `skills/orch-init/{SKILL.md,upgrade.sh}`, `hooks/session-start.sh`, `template/docs/LEAD.md`, `tests/{hooks,template,install}-test.sh`
- **Acceptance:** AC1–2, AC4–5 and §A. Use one projection for placeholder validation, normal render, `--render`, `old_block_rules` and `from_kit`. Historical templates see committed settings and their original keys. Test default and swapped `ARCH`/`ARCH_ALT`, inline authors, pinned and unknown models, and missing legacy keys in both template and install suites. Preserve v14 refusal, partial-write recovery, pin, customisation and gate checks. Test new setup, legacy, consent, decline, silence, invalid settings and outages. Run both commit orders above through the real renderer. Require identical preview and installed rows exactly once.
- **Verify:** `printf '%s\n' tests/*-test.sh | OMP_THREAD_LIMIT=2 GATE_TEST_JOBS=2 GATE_TEST_STRICT=1 xargs -P 2 -n 1 bash`
- **Notes:** Emit the lead startup reminder before harness filtering. The lead identifies the first direct request, batches §A's questions, saves confirmed changes and runs a missed sweep. Preserve saved routes when unattended and hold missing decisions at `human: routing`. Test Codex against a Claude-only setting, correction, sweep and Stop, resume, clear, child worktrees and unattended starts. Keep guard scope and immediate reverts intact.

### T2: Architect, grill and challenge

- **Depends on:** T1
- **Stands alone:** no, with T1, T3, T4
- **Kind:** impl
- **Risk:** high
- **Simple:** no
- **Owns:** `template/{AGENTS,CLAUDE}.md`, `template/docs/LEAD.md`, `template/docs/{plans,specs}/_TEMPLATE.md`, `skills/orch-{init,grill,spec,dispatch,sweep,swarm}/SKILL.md`, `tests/{template,playbooks}-test.sh`
- **Acceptance:** AC4–5 and §§B–C. Apply §B to facts, pure UI, suggestions, mixed requests and quick exits. Confirm the move from inline authorship. Start one `delegate_task` with `role:"design"` and `isolation:"worktree"`, reuse it with `t3_thread_send` and relay one batch each way unless the human opts into direct conversation. Update both plan examples and the spec author field. Define “spec author” as architect in AGENTS. This covers `handoff` without editing the skill. Test missing `Final check` with and without proof of earlier approval. Preserve branch history and path checks, evidence of actual human decisions, plan review triggers and freshness. Exercise a lost architect, deliberate switch, lost challenger, withdrawal, disputed rejection, human ruling, confirmation round and stale plan.
- **Verify:** `printf '%s\n' tests/*-test.sh | OMP_THREAD_LIMIT=2 GATE_TEST_JOBS=2 GATE_TEST_STRICT=1 xargs -P 2 -n 1 bash`
- **Notes:** The lead launches reviews. The architect owns all plan edits, including swarm revisions. Test the actual briefs and ledger commands. Even a low-risk gated feature gets a challenge with the original request and ordered corrections. Check blind replies before reconciliation and the narrow wording exception for plan sign-off. Check normal cleanup and sweep recovery both keep the architect through closure or quick exit and challengers through reconciliation.

### T3: Reviewing, fixing and reporting capacity

- **Depends on:** T2
- **Stands alone:** no, with T1, T2, T4
- **Kind:** impl
- **Risk:** high
- **Simple:** no
- **Owns:** `template/docs/LEAD.md`, `template/.claude/agents/orch-reviewer.md`, `skills/orch-{dispatch,review,fix,sweep,swarm,spec}/SKILL.md`, `tests/{gate,template,playbooks}-test.sh`
- **Acceptance:** AC3–5, §D and §E capacity. Check every writer row, light order, high and final seats, legacy exception, mixed opt-in and refusal, a mixed outage, logged backups and one-vendor exits. Run the real gate against fake PRs of 500 and 501 effective lines. Prove valid approvals work, mixed heads require human approval and even that cannot waive required seats, stale reviews or open blockers. Keep mixed implementer vendor `unknown` and actual writers in the log.
- **Verify:** `printf '%s\n' tests/*-test.sh | OMP_THREAD_LIMIT=2 GATE_TEST_JOBS=2 GATE_TEST_STRICT=1 xargs -P 2 -n 1 bash`
- **Notes:** Read T2's `Final check` header. Hold the last PR until all earlier tasks land and the required check clears. Test an unmet requirement in merged work, one writer for mixed fixes, a separate Opus assessment with no posted review or seat, per-ID answers after the blind read, rejected blockers, and reruns on moved heads. Reserve capacity for reviews. Check usage gaps, expired windows, remaining percentage and reset, unknown Claude allowance, the 20% boundary and weekly warnings without stopping or switching builders.

### T4: Stack defaults, simple jobs and release candidate

- **Depends on:** T3
- **Stands alone:** no, with T1, T2, T3
- **Kind:** impl
- **Risk:** high
- **Simple:** no
- **Owns:** `skills/orch-init/upgrade.sh`, `skills/orch-{init,spec,dispatch,fix,review,sweep}/SKILL.md`, `template/{AGENTS,CLAUDE,GEMINI}.md`, `template/docs/LEAD.md`, `template/docs/{plans,handoffs}/_TEMPLATE.md`, `README.md`, `VERSION`, `tests/{template,install,playbooks}-test.sh`
- **Acceptance:** AC1, AC4, AC6 and integrated checks for AC7. Complete §§E–F and update the release and recovery instructions in the README. Test no stack, each selection and all three, a route and stack change together, preview equality, clean repeat and preserved custom lines. Cover pnpm examples, recorded exceptions, no project conversion, database thresholds and all four combinations of admin UI and authentication. Update all four managed markers and release wording together. Test a real v14 fixture at `0fda48b`, an older machine and rollback.
- **Verify:** `printf '%s\n' tests/*-test.sh | OMP_THREAD_LIMIT=2 GATE_TEST_JOBS=2 GATE_TEST_STRICT=1 xargs -P 2 -n 1 bash`
- **Notes:** Put the size command in `orch-dispatch` and execute that example in temporary Git histories. Measure additions plus deletions from the merge base with renames off, excluding only handoffs. Accept a qualifying 250-line estimate and reject 251. Test renames, binary and unreadable results, protected paths, quick eligibility and atomic work. Exercise a passing oversized return at its actual size, and a failed attempt from closure through a clean restart. Restart from the base on a new branch and PR, retaining evidence but no code. Check the new writer, full review and PR-local IDs, with earlier rounds still counting towards escalation.

## Pilot and release

The human waived the isolated pilot before the v15 release. AC7 remains unmet. Watch each project's first planned item instead. Keep the gate at `shadow` until it closes. If the stage is higher, get human approval to lower it first. Verify one architect thread or logged recovery, challenge findings before the author responds, human approval turns, and final clearance at the last PR's exact head. Stop on an unexplained architect switch or a wait on a child that has already finished.

Original isolated pilot procedure:

1. The human chooses a real v14 project with an isolated GitHub remote, a working verification command, no deployment on merge and permission to use the selected providers. Prefer a small, reversible planned feature with an independent mechanical task and a final Sol task. Use a disposable machine with its own home, T3 environment and harness settings. Check every pilot role and option there with `orchestrator_capabilities`. Record the project base, current v14 kit SHA and a machine snapshot.
2. In a separate full kit clone, fetch `origin/kit-v15-int` and record its full SHA as `TIP`. Run `touch .git/ph-orch-noupdate`, `git switch --detach "$TIP"`, then `PH_ORCH_TOKENECONOMIZER=0 ./install.sh`. Keep `PH_ORCH_AUTOUPDATE=0` in the harness environment too. Restart, trust the hooks and verify the installed links point here. Confirm `./update.sh` reports the opt-out and `git rev-parse HEAD` still equals `TIP`.
3. Start a fresh Sol high Codex lead and upgrade the pilot as below. Capture SessionStart, PreToolUse, PostToolUse and Stop firing during normal work. Confirm roles and stack once. Ask for a readable fact (no child) and pure UI advice (Opus alone). During the grill, send a planning suggestion and confirm it reaches the same Astra child.
4. Finish the grill and section sign-offs. Run the independent challenge and reconciliation, get spec and autonomy approval together, then write and review the plan. Get plan sign-off. Dispatch the simple job and final Sol task, verify the real review seats including final Opus, use the project's gate and obtain required approvals. Merge each approved head and verify main after each merge. The lead records the pinned kit SHA, selected lines, hooks, actual T3 calls, roles, efforts, usage gaps, first findings before any answer, revision order, gate evidence, merged SHA and verify result privately.
5. On a gap stop, fix through the owning task with review, repin, reinstall as in step 2 and rerun all suites. Even at v15 → v15, run `bash "$KIT/skills/orch-init/upgrade.sh"` in the clean project with `KIT` pointing to that clone. Review and commit changes as below, start a fresh lead and repeat affected steps. Set a lower byte target from the measurements.
6. Open `kit-v15-int` → `main` after the release checks. The waiver removes the AC7 prerequisite for v15. T4 owns integration proof. At the exact release head, fresh Opus checks the whole release against the request. DeepSeek reviews independently in parallel. Repeat affected checks and reviews after changes. Only the human approves the release merge at that head. Verify main again and report the actual rollout state.

## Upgrade and rollback

- **Project on v14.** Require a clean checkout, fast-forward, recheck the version and record the pre-upgrade commit. Run `orch-init` with a full kit history. Review the upgrade report, preserve local rules, require unchanged gate settings, and commit the upgrade separately. Ask about migration and stack afterwards. Render confirmed answers, inspect and commit config and generated changes together. Include the changed config even when `written` lists only generated files. Limit the config-only answer commit in `orch-init` §5 to gate settings and keep its quote rules. Preserve pins, existing plans and assignments. Repeat and expect no writes.
- **v14 machine, v15 project.** Stop project orchestration. The old startup hook warns and the old renderer refuses a downgrade. Update the kit with `./update.sh` after release, verify `VERSION` and installed links, restart and recheck. If pinned or still behind, use an updated machine or wait.
- **Undo.** Pause work, save evidence and reconcile active v15 assignments first. With human approval, undo only the project's routing, stack and upgrade changes in reverse order, preserving subsequent edits, ledger history, product commits and all gate settings. Check the resulting v14 config and managed blocks against the recorded base. Prevent immediate re-upgrade on each checkout with a `v15` line in `.git/ph-orch-upgrade-skip`. Pin the recorded v14 kit in an isolated clone with updates disabled, rerun its installer, restart and verify the links, hooks and project checks. For the pilot restore the machine snapshot after preserving the evidence. A snapshot does not undo remote commits. Fix a released kit through a reviewed follow-up version.

## Self-review against the spec

| Criterion in order | Owner and evidence |
|---|---|
| AC1 · setup and upgrades | T1 render and history fixtures, T4 combined stack edit and full suite |
| AC2 · startup | T1 harness, sweep, Stop and negative cases |
| AC3 · review combinations | T3 gate fixtures and routing briefs |
| AC4 · byte cap | T1 test, every PR's measurement, T4 final count and pilot target |
| AC5 · ownership and challenge | T1 outages, T2 briefs and disputes, T3 review and capacity cases |
| AC6 · extraction and defaults | T4 templates, examples and Git fixtures |
| AC7 · live workflow | T4 integration, lead's pilot record and release review |
