#!/usr/bin/env bash
# SessionStart hook (Claude Code + Codex): if this git repo isn't set up for ph-orch,
# tell the agent to offer orch-init. Silent otherwise. Never fails the session.
# Opt a repo out with `.ph-orch.skip` at the root (committed) or `.git/ph-orch-skip` (local only).
input="$(cat 2>/dev/null || true)"
cwd="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)"
source="$(printf '%s' "$input" | jq -r '.source // "startup"' 2>/dev/null)"
[ "$source" = "startup" ] || exit 0
cd "${cwd:-$PWD}" 2>/dev/null || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
{ [ "$root" = "$KIT" ] || [ -e "$root/skills/orch-init/SKILL.md" ]; } && exit 0   # the kit itself, incl. its worktrees
[ "$root" = "$HOME" ] && exit 0
[ -e "$root/.ph-orch.json" ] && exit 0
[ -e "$root/.ph-orch.skip" ] && exit 0
[ -n "$common" ] && [ -e "$common/ph-orch-skip" ] && exit 0
msg="ph-orch: this repo ($root) has no .ph-orch.json, so it isn't set up for ph-orch orchestration. Before starting other work, ask the user once whether to run the orch-init skill here. If they say yes, run orch-init. If they say no or not now, carry on with their request. If they say never for this repo, create \`$common/ph-orch-skip\` (local, not committed) so this prompt stops; for a committed opt-out, create \`.ph-orch.skip\` at the repo root instead."
jq -n --arg m "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$m}}'
