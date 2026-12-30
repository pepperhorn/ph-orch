# Kit v13 — leaner context, longer autonomous runs, review committee, unified GBrain

- **Status:** approved, built. C4, D6, G1 and G4 were corrected on 2026-12-26 to match what was built; the plan's amendments record the other contract changes
- **Author:** lead (Claude) · **Date:** 2026-12-23
- **Base:** kit v12 (`c9daf14`)
- **Ships as:** branch `kit-v13`, PR on `pepperhorn/ph-orch`

## Problem

A review of kit v12 and of two adopting projects (mybuddy, wslsetup) found five problems.

1. **Bookkeeping costs too much context.** mybuddy's ledger is 52KB, of which 29KB is Log and 11KB is Done. The lead rereads it every session and `template/AGENTS.md` tells every child to read it. `AGENTS.md` is 18KB and about half of it is lead-only. Every status change is a separate edit, commit and push by the lead.
2. **Review cost is uniform and specs are unreviewed.** In mybuddy 35 first-round reviews led to 12 second rounds and 3 third rounds, each a fresh full review. Plan review is a single reviewer on gated plans only. Specs get no outside review. The extra review route has no defined job.
3. **Autonomy is vague.** "End-to-end authorisation" exists in AGENTS.md §5a but only clearly covers worktree cleanup. Implementers stop on any ambiguity. Several low-stakes asks each cost a round trip with the human.
4. **Product vision is not kept.** `orch-grill` works decisions well but starts from zero for every item.
5. **GBrain runs as three client setups** (two plugin personas at different versions, plus a bare HTTP MCP), the lead-only write rule is contradicted by the plugin's ambient writeback, and write-back is rarely done (one mention across about 35 mybuddy tasks).

Two further findings shape this release. The swarm design is untested and the lead is its serial bottleneck. Communication is hub-and-spoke through documents, which is right, but there is no way to ask a question without ending the run and no way to tell siblings something.

## Goals

- G1. Cut the context every agent loads, and the lead's tool calls per status change.
- G2. Fewer review rounds, cheaper reviews for low-risk work, and outside review of specs and gated plans by more than one vendor.
- G3. Let the human set, per item, how far the lead runs without asking, with fixed tripwires.
- G4. Keep product vision in the repo and make grills build on it.
- G5. One GBrain client surface, one access rule that briefs and tooling agree on, and write-back that is checked.
- G6. A swarm design that removes the known bottlenecks before its first trial.
- G7. Two small communication additions: a non-terminal question and an item bulletin.

## Non-goals

- Mybuddy does not become the orchestrator. It stays the independent approver. Its companion changes are listed under "Companion work" and specced in the mybuddy repo.
- No peer-to-peer messaging between implementers.
- No replacement for GBrain. The server move to coolify-hz is infra work tracked separately; this spec covers only the kit's side of it.
- No Gemini routing defaults beyond install paths and a pointer file. Gemini takes a route when an instance resolves in `orchestrator_capabilities`, as DeepSeek does today.
- No change to the one-agent-per-worktree rule, SHA-pinned reviews and merges, or the single ledger writer.

## Behaviour

### A. Context diet

**A1. Ledger archive.** A new file `LEDGER-archive.md` sits beside the ledger. `orch-ledger archive` moves Done rows and Log lines older than 30 days into it, newest first, and commits. When the ledger exceeds 20KB, `orch-sweep` reports the size and recommends it. It runs it only when the human says so, or at autonomy `e2e`. Active rows, Suggestions (including declined rows) and `Last health scan` never move. Hooks keep reading only the live ledger.

**A2. Split AGENTS.md.** `AGENTS.md` keeps what every role needs: where things live, roles, the handoff protocol, worktree and PR rules, definition of done, escalation. Target size is 8KB or less after rendering. Lead-only content moves to a new managed file `{{DOCS}}/LEAD.md`: the routing table and `latest:` resolution, review routing, ledger rules, §5a autonomy and Mybuddy relays, and GBrain write points. The SessionStart hook, in lead context, adds one line telling the lead to read `LEAD.md`. `orch-dispatch`, `orch-sweep`, `orch-swarm` and `orch-spec` §A name it in their preconditions.

**A3. Children do not read the ledger.** The "read the ledger" sentence in AGENTS.md §1 applies to the lead only. Implementers and reviewers read the docs their brief and handoff link.

**A4. Plugin overlap.** `orch-context` recommends turning the superpowers plugin off in ph-orch repos, and says why: its brainstorming, subagent-driven-development and review skills overlap `orch-grill`, `delegate_task` and `orch-review`. The user still chooses.

**A5. Managed-block upgrades without asking.** When the repo's `kitVersion` differs from the installed kit and the upgrade needs no new answer from the human, the lead re-renders the managed blocks, bumps `kitVersion`, commits, and says so in one line. It still asks for steps that touch customised files (agent definitions, existing templates).

### B. Lead scripts

Two scripts live in `scripts/` and are symlinked onto the lead's PATH by `install.sh`. `lead-guard` allows both. Each prints one JSON object and uses exit codes `0` done, `1` error, `2` refused.

**B1. `orch-ledger`**
- `orch-ledger set <K> [--status S] [--waiting W] [--pr URL] [--log "note"]` updates the row, sets Updated, prepends a Log line, commits and pushes on the main branch, all in one call. It refuses an unknown status, and refuses a status change that leaves Waiting on empty.
- `--status closed` requires `--gbrain "<slugs>" | none | pending` and writes it into the Log line (see F3).
- When `--waiting` starts with `human:` and `~/.t3/projects/mybuddy/bin/buddy` exists, it sends a `buddy notify` with the row key, title and reason. A notify failure is reported in the JSON and never fails the ledger update.
- `orch-ledger archive` as in A1.

**B2. `orch-merge <PR> --sha <reviewed sha> [--base <branch>]`** runs the deterministic part of `orch-dispatch` §F: steps 1, 3, 4, 5 and 6. It never changes readiness or CI labels; §F2 stays with the lead. It ends in exactly one outcome: `merged`, `head-moved`, `conflict`, `checks-pending`, `checks-failed`, `checks-missing`, `verify-failed` or `main-verify-failed`. Each non-merged outcome includes the evidence the lead needs for the next step (failing check names and links, conflicted paths, verify output tail). `orch-dispatch` §F is rewritten to call it and to map each outcome to a ledger change.

### C. Review

**C1. Implementer self-check.** Before opening the PR the implementer runs the "Correctness and breakage" list from `orch-review` §2 against its own diff, fixes what it finds, and records `Self-check: <n> found and fixed` in the return handoff.

**C2. Scoped later rounds.** Round 2 and later are still fresh sessions. The brief gives the previously reviewed SHA, and the reviewer audits `git diff <previous sha>..<head>` plus every unresolved finding. It widens to the full diff only if the delta touches files outside the earlier diff or changes a contract, and says so under Coverage.

**C3. Review tiers.** The lead picks a tier per task and records it in the ledger log.

| Tier | When | What changes |
|---|---|---|
| `light` | quick-lane items within `AUTO_MERGE_MAX_LINES`, no tripwire paths (D2), and CI or the handoff's Verify covers the change | cheaper review route allowed (the extra review route if set), diff and proof audit only, no independent re-run of Verify, no preview replay |
| `standard` | everything else | today's `orch-review` |
| `high` | tasks marked `Risk: high`, T0 and interfaces tasks, the final swarm PR | different-vendor `arch` reviewer, as today |

**C4. Diff before claims.** `orch-review` reads the spec, plan task and dispatch handoff first, audits the diff, and only then reads the return handoff's proof. A PR review's verdict token is `approve` or `changes-requested`, in the posted `Verdict:` line and the `REVIEW` line alike.

**C5. Spec review.** Before the human approves a spec, the author sends it to one read-only reviewer from a different vendor. It is required when the item touches a plan-review risk class (schema or migrations, auth or secrets, payments, public APIs, concurrency, data deletion) or will run at autonomy `item` or `e2e`, and optional otherwise. The reviewer checks for contradictions, untestable criteria, missing edge cases and requirements two implementers could read differently, and returns `Verdict: APPROVED | REVISE`. The author fixes factual findings inline and turns findings that need a decision into questions for the human. The verdict, reviewer vendor and spec blob SHA go in the ledger log. A spec edit after review that changes acceptance criteria, scope or a contract needs a fresh review.

**C6. Plan review committee.** For gated plans the lead starts two reviewers in parallel from two vendors, neither the author's, when two resolve. Both must return `APPROVED` for the current plan blob. When only one other vendor resolves, one reviewer satisfies the gate and the log says `single-seat`. The lead records a disposition per finding, as today. The extra review route's job is now defined: second committee seat, `light` reviews, and the deadlock opinion.

**C7. Costly review routes.** `orch-init` warns once when a review route resolves to a model tier above the kit default and keeps the user's choice.

### D. Autonomy

**D1. Autonomy level per item.** The spec header gains `Autonomy: gated | item | e2e`. The human sets it at spec approval; the grill's last question asks for it with a recommendation. The default is `gated`. The lead copies it to a new `Autonomy` ledger column and logs it. A recorded level is the explicit instruction §5a requires, for that item only.

| Level | The lead may, without asking |
|---|---|
| `gated` | what v12 allows (`AUTO_MERGE` limits) |
| `item` | merge every PR of the item when the verdict is approve for the current head and all checks pass, with no line limit; clean up the item's worktrees and branches; dispatch quick-lane follow-ups that come out of the item's reviews |
| `e2e` | everything in `item`; write the plan and dispatch without a plan sign-off from the human (review gates C5 and C6 still apply); invoke `orch-swarm` when its criteria hold (G5) |

Quick-lane items stay under `AUTO_MERGE`.

**D2. Tripwires.** At any level the lead stops and asks when a change:
- migrates or deletes production data or changes its schema;
- touches auth, permissions or secrets;
- changes CI, infra or deploy configuration;
- adds a runtime dependency or raises one by a major version;
- changes an existing public API with consumers outside the item;
- grows scope beyond the approved spec.

It also stops on a third review round without approval, and when verify fails on the main branch after a merge. A tripwire named in the approved spec as expected work for the item is covered by the approval and does not stop the lead.

**D3. Assume and flag.** AGENTS.md §7 changes. An implementer facing an ambiguity that is reversible and inside its scope picks the reading that best fits the spec, records it as `Assumed: <choice> — <why>` under "Decisions made", and continues. It still stops with `Blocked:` for scope growth, files it does not own, a contract change, anything irreversible, or a reading that contradicts the spec. Reviewers check each assumption. The lead lists assumptions in its report.

**D4. Fewer asks.**
- Worktree cleanup needs no question at any level (D6).
- Kit upgrades follow A5.
- Specs are written inline unless the human asks for a spec session; the lead does not ask.
- The swarm suggestion still waits for an answer at `gated` and `item`.

**D5. Tell the human at once.** Setting Waiting on to `human: …` notifies through `orch-ledger` (B1). A question to the human carries a recommendation, and for reversible choices a stated default the lead will take if work would otherwise stall.

**D6. Delete worktrees as soon as they are done.** Disk use stays low because no finished worktree waits for the item to close.
- **Implementer worktrees** go when the task's PR merges. On `merged`, `orch-merge` removes every worktree whose HEAD is the merged head or an ancestor of it on the task's branches (`orch/K-<slug>` and any `-rN` replacement), deletes those local branches and the `t3/…` branch the worktree started on, and deletes the PR's remote branch once it has confirmed the merge and the reviewed SHA contains the remote tip. That proof is needed because a squash merge leaves the branch unmerged in git's eyes. A worktree with commits beyond the reviewed SHA, or with uncommitted or hidden changes, is left in place and reported.
- **Reviewer and plan-review worktrees** go when the review returns, since each round is a fresh session. The lead removes the worktree after recording the verdict, with `orch-cleanup`.
- **Other remote branches.** `orch-cleanup` deletes a remote branch only when its work is in the main branch. The remote branch of a closed, unmerged PR, or one left behind after a squash or rebase merge, is the human's to delete: `orch-sweep` lists them. GitHub's "Automatically delete head branches" setting keeps the remote tidy.
- **Scratch worktrees** from `orch-merge` are removed before it exits, on every outcome.
- **Spec-session worktrees** go when the lead merges the spec branch, as today.
- `orch-sweep` removes any `orch/` or review worktree whose PR is merged or closed and whose row is Done, and reports what it freed.
- `orch-merge` reports each removed path and any it kept, with the reason.

### E. Grill and product vision

**E1. `{{DOCS}}/PRODUCT.md`.** New template with: users and their jobs, the problem and status quo, what success looks like and how it is measured, anti-goals, taste and quality bar, constraints, and open bets. `orch-init` offers a vision grill to fill it. The lead is its only writer. A spec author proposes changes in its return handoff. The lead mirrors a short summary to the GBrain project page.

**E2. `orch-grill` changes.**
- Read `PRODUCT.md` first. Ask only what it does not answer or what the idea would change, and propose the edits to it at the end.
- Depth: `quick` (premises only, for ambiguous quick-lane items), `standard` (today), `deep` (adds vision questions). The lead picks and says which.
- New questions where `PRODUCT.md` is silent: who the user is and what they do today, how success is measured, the first 60 seconds of use, what failure would look like, and scope mode (expand, hold or reduce).
- Each round includes at least one open question with no recommendation attached, when the frontier has a question about goals or taste.
- The final question sets the autonomy level (D1).

### F. GBrain

**F1. One client.** Every box, the brain host included, connects with the HTTP MCP server named `gbrain`, registered by `install.sh` from `~/.config/ph-orch/gbrain.env`. `orch-context` recommends turning the gbrain plugins off in ph-orch repos so tool names match across Claude and Codex. `share-gbrain.sh` and the README take the server URL from `GBRAIN_SHARED_URL` with no make-1 default baked into prose, so the move to coolify-hz is one env change per box.

**F2. Lead-only access.** Only the lead reads and writes GBrain. `delegate_task` has no option to give a child a narrower MCP set than its parent, so this is a rule carried by the briefs and agent definitions, not a technical block; reviewers flag a child that wrote to GBrain as a scope breach. The lead searches once in pre-flight and puts what matters under "Known gotchas" in each handoff. Implementers and reviewers do not call GBrain; AGENTS.md §8 and both agent definitions say so, and the "cite GBrain pages" and `GBrain: unavailable` lines for children are removed. Implementers still fill "For GBrain (lead to promote)". Spec authors read GBrain, since they work with the human directly, and do not write.

**F3. Checked write-back.** Closing a row needs `GBrain: <page slugs>`, `GBrain: none` (nothing worth keeping) or `GBrain: pending` (unreachable) in the Log line; `orch-ledger` enforces it. The SessionStart summary lists rows closed with `pending` until the lead writes them back and logs the slugs.

### G. Swarm

**G1. Integration branch.** A swarm item gets `orch/NNNN-int`, created from the main branch at dispatch. T0 and every shard open their PRs against it. The lead merges them with `orch-merge --base orch/NNNN-int`. A shard merge needs an approving review for the current head and the shard's Verify passing on the merged candidate; it skips `VERIFY_CMD` and required check names, though a reported check that is pending or failed still stops it. Accepting the swarm, or autonomy `e2e`, authorises these merges. The lead runs each wave's Verify list, which the plan names, on the integration branch: a wave passes only when every shard in it is merged and its whole list passes, and only then does the next wave start. The integration task runs last, writes the end-to-end tests and runs the full item verify. One final PR takes the integration branch to the main branch with a `high` tier review, one CI run, and a merge under the item's autonomy level.

**G2. T0 does more.** T0 installs every dependency the shards need, since only it owns manifests and lockfiles, and ships contract tests or stubs that each shard's Verify runs.

**G3. Limits and order.** `SWARM_MAX` counts running implementers only and defaults to 4. Reviewers are not counted. Approved shards in the same wave merge in the order they are approved; plan order applies only across dependencies.

**G4. Shard reviews.** A shard marked `Risk: high` gets the `high` tier, and other shards `light` or `standard`. T0, later interfaces tasks and the final PR use `high`.

**G5. When to swarm.** The lead recommends a swarm only when all hold: six or more tasks ready at once with disjoint Owns; T0 can be written with confidence; each shard is large enough to outweigh its fixed overhead; verify runs in a few minutes; wall-clock time matters for the item. It is a poor fit for coupled logic, uncertain design, refactors through shared files, ordered migrations, or a total under about 1,500 changed lines. The lead invokes it unasked only at autonomy `e2e`.

**G6. First trial.** The first swarm logs wall-clock time, lead tool calls, review rounds per shard, contract blocks and CI runs in the ledger, so the design can be judged.

### H. Communication

The shape stays hub and spoke: the lead briefs through committed handoffs, children answer through return handoffs and PRs, and nothing a child says counts as authorisation.

**H1. Non-terminal question.** The implementer brief includes the lead's thread id. An implementer that needs an answer but can keep working sends one line with `t3_thread_send`: `QUESTION <K>: <question> | default: <what I will do> | blocks: <what waits on this>`. It continues on its default or on other parts of the task. The lead answers with `t3_thread_send` to the child thread only when the default is wrong; the message queues and the child reads it when its current turn ends. Reversible ambiguity uses D3 and sends nothing. A child that cannot proceed at all still returns `Blocked:`.

**H2. Item bulletin.** `{{DOCS}}/handoffs/NNNN-notes.md`, written only by the lead on the main branch, holds what every agent on the item should know after dispatch: contract changes, answers to questions, gotchas a sibling found. Children read it when they start and again before opening the PR, with `git fetch` and `git show <remote>/<main>:<path>`. The lead appends to it when a return handoff or question has something siblings need.

**H3. Structured final line.** Every child ends its final message with one parseable line.
- Implementer: `RESULT <K> outcome=<done|partial|blocked> pr=<url|none> head=<sha> handoff=<path> assumptions=<n>`
- Reviewer: `REVIEW <K> verdict=<approve|changes-requested|APPROVED|REVISE|BLOCKED> sha=<sha> url=<url|none>`

**H4. Human channel.** Covered by D5.

### I. Harness coverage

`install.sh` installs skills for Gemini CLI when `~/.gemini` exists, and `orch-init` writes a `GEMINI.md` that points at `AGENTS.md`. No hooks are wired for Gemini in this release.

## Upgrade

`orch-init` gains a v13 step: render `LEAD.md` and `PRODUCT.md` (the latter empty, with the vision-grill offer), re-render the managed blocks, add the `Autonomy` ledger column (default `gated` for Active rows; required and lossless, so it is not asked about, and `kitVersion` moves to v13 only with it), refuse a ledger path that `orch-ledger` would refuse, set `REQUIRED_CHECKS` to `[]` only when the human confirms the repo has no CI of any kind, set `SWARM_MAX` to 4 only where it still holds the old default, run `orch-ledger archive` with the user's OK, and offer the context changes in A4 and F1. Existing specs without an `Autonomy` field are `gated`.

## Constraints

- Bash scripts with `jq`, in the style of `hooks/lib.sh`. No new runtime dependency.
- Scripts and hooks never print secret values. GBrain tokens stay in the env file.
- Behaviour is the same under Claude and Codex. Codex has no PostToolUseFailure event.
- `tests/hooks-test.sh` and `tests/context-test.sh` keep passing, and new behaviour gets tests in the same style.
- Adopted text keeps its licence notes under `licenses/`.

## Acceptance criteria

- [ ] AC1 — Rendered `AGENTS.md` from the template is 8KB or less and contains no routing table, §5a text or Mybuddy relay text. `LEAD.md` contains them.
- [ ] AC2 — In a lead context the SessionStart hook output names `LEAD.md`. In a worktree it does not.
- [ ] AC3 — `orch-ledger set` changes row, Updated and Log, and produces exactly one pushed commit. It exits `2` on an unknown status, on an empty Waiting on, and on `closed` without `--gbrain`.
- [ ] AC4 — `orch-ledger archive` on a fixture ledger moves only Done rows and Log lines older than 30 days, and the hooks' view of Active rows is unchanged.
- [ ] AC5 — `orch-ledger set --waiting "human: x"` calls `buddy notify` when the binary exists, and succeeds with a reported warning when the call fails or the binary is absent.
- [ ] AC6 — `orch-merge` returns each of its eight outcomes on fixture repos, merges only with `--match-head-commit` on the reviewed SHA, and never edits PR readiness or labels.
- [ ] AC6a — On `merged`, `orch-merge` removes the task's worktrees and local and remote branches when their HEAD is contained in the reviewed SHA, keeps and reports one that has later commits, and always removes its scratch worktree. `orch-dispatch` §E removes each review worktree once the verdict is recorded.
- [ ] AC7 — `lead-guard` allows `orch-ledger` and `orch-merge` in the main checkout and still denies code edits and pushes of code commits.
- [ ] AC8 — `orch-review` orders the diff audit before the return handoff, defines the `light` tier, and defines scoped rounds with the previous SHA. The review brief in `orch-dispatch` carries tier and previous SHA.
- [ ] AC9 — `orch-spec` requires a different-vendor spec review for the listed risk classes and for autonomy `item` or `e2e`, and logs verdict, vendor and blob SHA.
- [ ] AC10 — `orch-dispatch` plan review starts two reviewers from two non-author vendors when two resolve, requires both approvals, and logs `single-seat` otherwise.
- [ ] AC11 — The spec template has `Autonomy`, the ledger template has the column, and `LEAD.md` holds the level table and the tripwire list. `orch-dispatch` merge and cleanup steps follow the level.
- [ ] AC12 — AGENTS.md §7 and both agent definitions describe assume-and-flag and the cases that still block. The handoff template's Return section has `Assumed:` and `Self-check:`.
- [ ] AC13 — `PRODUCT.md` template exists. `orch-grill` reads it first, has the three depths, the new questions, the open-question rule and the autonomy question.
- [ ] AC14 — AGENTS.md §8, the handoff template and both agent definitions state lead-only GBrain access. No kit text tells an implementer or reviewer to search GBrain.
- [ ] AC15 — `install.sh` registers the HTTP `gbrain` server on a box that has the env file, including the brain host, and no kit file hard-codes the make-1 URL outside a default that `GBRAIN_SHARED_URL` overrides.
- [ ] AC16 — `orch-swarm` describes the integration branch, T0's dependency and contract-test duties, `SWARM_MAX` as implementers only with default 4, approval-order merges within a wave, the recommendation criteria, and the trial metrics.
- [ ] AC17 — Implementer and reviewer briefs include the lead thread id, the bulletin path and the structured final line. `orch-dispatch` §D reads the `RESULT` line.
- [ ] AC18 — `orch-init` upgrades a v12 fixture repo to v13 with no placeholder left, one managed block per file, and customisations outside the blocks intact. With no step needing consent it does so without a question.
- [ ] AC19 — `VERSION` is `v13`, the README describes the new flow, and both test suites pass.

## Suggested task split

| Task | Covers | Depends on | Kind |
|---|---|---|---|
| T1 | B1, B2, D6, AC3–AC7 | — | impl |
| T2 | A1–A3, `LEAD.md`, hook line, AC1, AC2 | — | impl |
| T3 | C1–C7, AC8–AC10 | T2 | impl |
| T4 | D1–D5, AC11, AC12 | T1, T2 | impl |
| T5 | E1, E2, AC13 | T2 | impl |
| T6 | F1–F3, A4, AC14, AC15 | T1, T2 | impl |
| T7 | G1–G6, AC16 | T1, T3, T4 | impl |
| T8 | H1–H3, I, AC17 | T2, T4 | impl |
| T9 | Upgrade step, README, VERSION, AC18, AC19 | all | impl |

T1 and T2 can run in parallel. T3 to T8 share `template/AGENTS.md`, `skills/orch-dispatch/SKILL.md` and the handoff template, so they run in sequence or the plan assigns each shared file to one task.

## Companion work (other repos)

- **mybuddy:** read an item's autonomy level from the ledger column and apply it to merge limits; add policy-answerable classes for the swarm choice and other routine prompts; nudge an idle lead thread whose ledger has rows waiting on it to run `orch-sweep`.
- **infra:** move the GBrain server and Postgres to coolify-hz with scheduled backups. The host is on the tailnet, and the Coolify project needs a Tailscale sidecar container so the service is reachable tailnet-only and never published; re-issue tokens; retire `gbrain-http` on make-1 after a week.

## Risks

- **Assume-and-flag hides wrong guesses.** Mitigated by reviewers checking each assumption and the lead reporting them.
- **Lead-only GBrain loses gotchas a child would have found.** Mitigated by the pre-flight search and the bulletin. Revisit if blocked returns cite missing context.
- **`item` autonomy merges large diffs unseen.** Mitigated by required spec review at that level, tripwires, and Mybuddy as a separate gate where it runs.
- **The split loses a rule.** A rule moved to `LEAD.md` that a child needed would silently drop. T2 checks every moved paragraph against both agent definitions.

## Open questions

None. Settled on 2026-12-23:
- A message to a running child queues (H1).
- Lead-only GBrain is a rule in the briefs, since `delegate_task` cannot narrow a child's MCP set (F2).
- coolify-hz is on the tailnet; the brain needs a Tailscale sidecar in its Coolify project (Companion work).
- Defaults confirmed: 30 days and 20KB for the archive, `SWARM_MAX` 4, default autonomy `gated`, spec review required at `item` and `e2e`.
