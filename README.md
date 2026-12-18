<img src="assets/icon.svg" width="64" height="64" alt="">

# ph-orch

A kit for working with several agents in T3 Code. A **lead** (Claude Opus *or* Codex) writes the spec and plan, owns the ledger, and writes back to GBrain. **Implementers** each work in their own T3 worktree and open PRs. A **reviewer** from a different vendor checks the work where available, then the lead merges it.

## Install
```bash
./install.sh   # symlinks the same skills into ~/.claude/skills and ~/.codex/skills
```
It also registers four hooks (SessionStart, PreToolUse, PostToolUse, and Stop) in `~/.claude/settings.json` and `~/.codex/hooks.json`. It's idempotent, so re-run it after pulling kit updates. Codex asks you to trust each new hook the first time it runs. See [Hooks](#hooks).

## Updates
Every machine keeps itself current. At session start (Claude or Codex) the SessionStart hook runs `update.sh --auto` in the background, at most once an hour. It fast-forwards the kit checkout from `origin` and re-runs `install.sh` if anything changed, so a merge to `main` reaches every machine on its next session. Skills are symlinks into the checkout, so a pull changes them immediately; open sessions pick up new skill text after a restart.

```bash
./update.sh            # update now
```
- Only fast-forwards, and only when the checkout is on the default branch with no tracked local changes. A dev checkout on a branch, with edits, or with unpushed commits is left alone.
- Each machine needs read access to the repo (`gh auth login` then `gh auth setup-git` for a private repo).
- New hooks need trusting again in Codex on each machine.
- Opt out on one machine with `.git/ph-orch-noupdate`; turn off the automatic run with `PH_ORCH_AUTOUPDATE=0`; change the interval with `PH_ORCH_UPDATE_INTERVAL` (seconds). Log: `~/.cache/ph-orch/update.log`.

**Kit v11** adds opt-in swarms for large plans, task routing by kind, and plan review for swarms and high-risk work. Reviews record coverage and limitations. Re-run `orch-init` to add the new settings and refresh managed blocks. Changes to existing plan and handoff templates need your OK.

**Kit v12** adds `orch-grill` and `orch-spec`: ideas are pressure-tested in rounds with the human, then specced section by section and self-reviewed, inline or in a spec session on the new `spec` route that hands back to the lead. Fix rounds now find the root cause first, stop after 3 failed fixes, and verify review findings before changing code, with room to push back. Plan reviews challenge scope, and the plan template gains a self-review checklist. Re-run `orch-init` to add the `spec` route and refresh managed blocks. The plan template change needs your OK.

**Kit v11.1** tests reviewed PRs with stale bases against current main before merging and tracks open child PRs by task branch before their numbers land in the ledger. It also clarifies review routing, plan approval, and cleanup. Re-run `orch-init` to refresh the managed blocks.

## TokenEconomizer
`install.sh` also installs [TokenEconomizer](https://github.com/microsoft/TokenEconomizer) (Microsoft Research: per-repo micro-skills, tool pruning, failure-loop guard) as a user-scope Claude Code and Codex plugin, so it runs in every repo on the machine. It clones to `~/TokenEconomizer` (override with `PH_ORCH_TE_DIR`) and pulls it on each install. Needs Python 3.10+. Problems only warn, they never fail the kit install. Skip it with `PH_ORCH_TOKENECONOMIZER=0`.
- Codex asks you to trust its hooks once. In Claude, run `/tokeneconomizer:toolprune refresh-catalog` once per machine.

## Project context profiles

Run `/orch-context` in Claude or `$orch-context` in Codex. On setup or upgrade, `orch-init` offers it if `.ph-orch.json` has no `context` key. It inventories MCP servers, Claude connectors, plugins, and skills, estimates startup cost, and asks which to keep. Commit the approved profile and settings so new worktrees inherit them.

Claude can prune plugins, skills, MCP servers, and signed-in claude.ai connectors (project `deniedMcpServers` removes them). In a trusted Codex project, MCP and plugin overrides work. Standalone Codex skills are inventory-only: Codex 0.166.0 loaded project skill overrides but still included the disabled fixture skill in its model prompt. The helper uses Bash, jq, and Python 3.11+ for TOML. See [the verification notes](tests/context-verification.md).

## Shared GBrain
One brain serves every box. make-1 runs `gbrain serve --http` as the systemd user service `gbrain-http` (bound to `127.0.0.1:3131`), and `tailscale serve` exposes it tailnet-only at `https://make-1.piranha-bitterling.ts.net:8448/mcp`. The brain's pages still sync to the private repo `pepperhorn/personal-brain`.

To add a box, run this on make-1:
```bash
./share-gbrain.sh user@host      # mints a read+write token, writes ~/.config/ph-orch/gbrain.env there, runs install.sh
```
`install.sh` then registers the `gbrain` MCP server for Claude (user scope) and Codex (`[mcp_servers.gbrain]`). A box without that env file is left alone. Revoke a box with `gbrain auth revoke ph-orch-<host>`.

Claude and Codex share one copy of the skills (same `SKILL.md` format). Model-specific notes stay small: `CLAUDE.md` covers Claude, and everything shared lives in `AGENTS.md`, which both read.

## Skills
| Skill | Who | What |
|---|---|---|
| `orch-init` | lead | Scaffold or upgrade a new or existing project: AGENTS.md, CLAUDE.md, docs tree, ledger, routing, `.ph-orch.json` |
| `orch-context` | lead | Inventory and choose a committed per-project context profile |
| `orch-grill` | lead, spec author | Pressure-tests an idea in rounds before anyone specs it: premises, the open decisions with recommended answers, required alternatives, and a complexity check. Ends on a confirmed shared understanding |
| `orch-spec NNNN` | lead, spec author | Grills, then writes and self-reviews the spec with the human section by section. The lead can open it as a spec session on the `spec` route, which hands back with `spec NNNN ready` |
| `orch-dispatch NNNN` | lead | Plan review when required, handoffs, dispatch, draft PRs, review, merge, GBrain write-back |
| `orch-swarm NNNN` | lead | Opt-in dispatch in waves after a shared interfaces task merges. Requires plan approval |
| `orch-sweep` | lead | Finds and acts on outstanding work: ledger rows waiting on the lead, open PRs not in the ledger (adopt → review → merge), and small issues or follow-ups (quick lane) |
| `handoff` | anyone | Auto-triggers on "hand over" / "handoff to" / "park this" and writes a handoff doc |
| `orch-review` | reviewer | The review rubric: correctness, breakage, security, devex and feature leaks, then maintainability. Audits before reading the PR discussion, calibrates severity, posts one `--comment` review with a `Verdict:` line |
| `orch-deslop` | implementer | Before pushing: strips AI slop from the code diff and from the PR body, handoff and commit messages, then re-runs verify |
| `orch-fix` | implementer | Fix rounds: failing PR checks and bugs (root cause first, failing test, one hypothesis at a time, stop after 3 failed fixes), review findings (verify, then fix or push back with evidence) and merge conflicts (merge main, regenerate lockfiles, verify) |

`orch-review`, `orch-deslop` and `orch-fix` are adapted from [pstack-claude](https://github.com/michael-denyer/pstack-claude) (MIT). Upstream licenses are in [`licenses/`](licenses/).

`orch-grill` draws on [Matt Pocock's skills](https://github.com/mattpocock/skills) and [gstack](https://github.com/garrytan/gstack). `orch-spec` and parts of `orch-fix` draw on [superpowers](https://github.com/obra/superpowers). All MIT.

Plan review, blind opinions, and tie-breaks draw on [Council](https://github.com/chaseai-yt/council) (MIT).

## What a project gets
```
AGENTS.md                  # shared rules for all agents: paths, roles, routing, handoff, worktrees/PRs, GBrain
CLAUDE.md                  # @AGENTS.md + Claude-specific notes
.ph-orch.json              # your values, routing and optional context profile
.claude/agents/orch-implementer.md, orch-reviewer.md
docs/README.md             # doc index
docs/specs/ plans/ handoffs/ decisions/   # each with _TEMPLATE.md
docs/wip/LEDGER.md         # the WIP ledger (lead is the only writer; Waiting on says who moves next)
```

## Flow
1. You describe a feature → it's grilled and specced with you (`orch-grill`, `orch-spec`), by the lead or in a spec session on the `spec` route, after a GBrain check. You approve `specs/NNNN`.
2. The lead writes `plans/NNNN` with tasks that own disjoint files. High-risk and swarm plans need review before dispatch. Approval applies to the reviewed plan blob.
3. `orch-dispatch NNNN` → handoffs are committed and pushed → each task goes to its own worktree and branch `orch/K-…`.
4. The implementer pushes and opens a **draft PR**, plus a return handoff.
5. The reviewer posts a PR comment with a `Verdict:` line, Coverage, and Limitations. Fix rounds happen in the same worktree.
6. The lead merges (`gh pr merge --squash`), updates the ledger, cleans up the worktree, and writes the outcome and decisions to GBrain.

For a consequential fix, name what must not break and show the focused check failing for the expected reason before it passes on the candidate. For an important boundary between tasks, assign one owner for the integrated check. If one unknown could invalidate the plan, test a small slice before wider dispatch. Use the project's existing tools. The fail-then-pass practice draws on [100x's prove-it skill](https://github.com/DeadInternetStudios/100x-engineer-skill/blob/db57003588b2dd3804b77534eeb21252738b9e93/standalone/prove-it/SKILL.md).

## Hooks
The checkout guards and lead reminders run only in a configured repo's main checkout on its main branch.

| Hook | Event | What it does |
|---|---|---|
| `session-start.sh` | SessionStart | Starts the throttled background kit update (see [Updates](#updates)). In a repo without `.ph-orch.json`: asks once whether to run `orch-init` (opt out with `.git/ph-orch-skip` or a committed `.ph-orch.skip`). In the main checkout, on a new thread: if `kitVersion` differs from the kit's `VERSION`, offers an `orch-init` upgrade (opt out for that version via `.git/ph-orch-upgrade-skip`). Only asks the lead harness to run `orch-sweep` for ledger rows waiting on the lead or open PRs not in the ledger |
| `lead-guard.sh` | PreToolUse | Denies file edits (edit tools and `apply_patch`) outside the docs, ADRs, ledger, `.ph-orch.json`, `AGENTS.md`, `CLAUDE.md`, `.claude/settings.json`, `.codex/config.toml`, `.claude/agents/orch-{implementer,reviewer}.md`, `.gitignore`, and any `LEAD_PATHS` globs, and denies `git push` while local commits on main touch code. Code changes have to be dispatched |
| `lead-post.sh` | PostToolUse (+ PostToolUseFailure in Claude) | After each shell or `apply_patch` call, checks git's actual state rather than parsing the command: blocks with undo steps if a local commit on main touches code, or if the call changed tracked code files (renames count both paths). After a failed call it reports the same as added context |
| `lead-stop.sh` | Stop | Blocks the lead harness from ending its turn while a ledger row waits on the lead or an open PR is untracked. Tracks PRs by number in the PR column of Active or Done rows, or by head branch matching an Active task key. Lets the turn end after `STOP_MAX_BLOCKS` (default 3) identical blocks |

Set `LEAD_HARNESS` in `.ph-orch.json` to `claude` or `codex` to limit sweep nudges and Stop blocks to that harness. The default `any` and unknown sessions keep the old behaviour. Kit updates, upgrade offers, and both checkout guards ignore this setting.

Turn the guard hooks off for one repo with `.git/ph-orch-noguard`, or for one session with `PH_ORCH_GUARD=0`.

## Quick lane and autonomy
- **Quick lane**: small, single-concern fixes skip the spec and plan. They get a `[quick]` ledger row and a short handoff, then go through the usual draft PR, review, and merge. The lead never fixes things in the main checkout.
- **Proactive sweep**: `orch-sweep` runs at session start (prompted by the hook) and whenever nothing is in flight.
- **Suggestions**: the lead keeps a Suggestions table in the ledger (next steps, improvements, code efficiencies, stack, risks), each with evidence. Reviewers add non-blocking suggestions, `orch-sweep` runs a read-only health scan every `SCAN_DAYS` (default 7), and reports end with up to 3 next steps. Nothing beyond a quick-lane fix gets built without your OK.
- **Merging without asking**: allowed only when `AUTO_MERGE` is `small`, the review approves, checks are green on the reviewed head, and the diff is at most `AUTO_MERGE_MAX_LINES` (default 50) lines. The lead asks before changes to schema, existing public APIs that have consumers, dependencies, CI or infra, or auth.

## Rules worth knowing
- Uncommitted files never reach worktrees, so the lead commits the spec, plan, and handoffs before dispatching.
- Only the lead edits the ledger, and only on main. Code reaches main only through PRs.
- All agents share one GitHub account, which can't approve its own PR, so verdicts are posted as review comments.
- GBrain: everyone reads it, only the lead writes to it, and secrets never go in.
- Routing lives in `.ph-orch.json` and AGENTS.md §2. `Kind` picks `impl`, `ui`, `arch`, or `perf`, and an explicit `Route` takes precedence. The lead resolves `latest:<family>` against `orchestrator_capabilities` and records the model id. Pinned ids and saved routing still work. Default review routes use Sonnet for OpenAI work and Sol for Anthropic work, both at high effort. Use `EXTRA_REVIEW_*` to add another vendor.
- Swarms run only on request or with your OK. `SWARM_MAX` caps running children at 8 by default.
