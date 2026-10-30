<img src="assets/icon.svg" width="64" height="64" alt="">

# ph-orch

A kit for working with several agents in T3 Code. A **lead** (Claude Opus *or* Codex) writes the spec and plan, owns the ledger, and writes back to GBrain. **Implementers** (Codex or Claude) each work in their own worktree, dispatched through T3 orchestration v2 (`delegate_task` with `isolation:"worktree"`), and open PRs. The **other model family reviews** each PR, then the lead merges it.

## Install
```bash
./install.sh   # symlinks the same skills into ~/.claude/skills and ~/.codex/skills
```
It also registers a SessionStart hook (`hooks/session-start.sh`) in `~/.claude/settings.json` and `~/.codex/hooks.json`. When you start a session in a git repo with no `.ph-orch.json`, the agent asks once whether to run `orch-init`. To stop it asking in a repo, add `.git/ph-orch-skip` (local) or `.ph-orch.skip` (committed). Codex asks you to trust the hook the first time it runs.

Claude and Codex share one copy of the skills (same `SKILL.md` format). Model-specific notes stay small: `CLAUDE.md` covers Claude, and everything shared lives in `AGENTS.md`, which both read.

## Skills
| Skill | Who | What |
|---|---|---|
| `orch-init` | lead | Scaffold or upgrade a new or existing project: AGENTS.md, CLAUDE.md, docs tree, ledger, routing, `.ph-orch.json` |
| `orch-dispatch NNNN` | lead | Handoffs → commit → `delegate_task` per task → draft PRs → cross-model PR review rounds → merge → GBrain write-back |
| `handoff` | anyone | Auto-triggers on "hand over" / "handoff to" / "park this" and writes a handoff doc |

## What a project gets
```
AGENTS.md                  # shared rules for all agents: paths, roles, routing, handoff, worktrees/PRs, GBrain
CLAUDE.md                  # @AGENTS.md + Claude-specific notes
.ph-orch.json              # your values; upgrades re-apply them
.claude/agents/orch-implementer.md, orch-reviewer.md
docs/README.md             # doc index
docs/specs/ plans/ handoffs/ decisions/   # each with _TEMPLATE.md
docs/wip/LEDGER.md         # the WIP ledger (lead is the only writer)
```

## Flow
1. You describe a feature → the lead checks GBrain, writes `specs/NNNN`, and you approve it.
2. The lead writes `plans/NNNN`, with tasks that own disjoint files.
3. `orch-dispatch NNNN` → handoffs are committed and pushed → each task goes to its own worktree and branch `orch/K-…`.
4. The implementer pushes and opens a **draft PR**, plus a return handoff.
5. The other model family reviews the PR (`gh pr review --comment` with a `Verdict:` line). Fix rounds happen in the same worktree.
6. The lead merges (`gh pr merge --squash`), updates the ledger, cleans up the worktree, and writes the outcome and decisions to GBrain.

## Rules worth knowing
- Uncommitted files never reach worktrees, so the lead commits the spec, plan, and handoffs before dispatching.
- Only the lead edits the ledger, and only on main. Code reaches main only through PRs.
- All agents share one GitHub account, which can't approve its own PR, so verdicts are posted as review comments.
- GBrain: everyone reads it, only the lead writes to it, and secrets never go in.
