#!/usr/bin/env bash
# SessionStart hook (Claude Code + Codex). Never fails the session.
# - Configured repo, lead's main checkout: if ledger items need the lead or open PRs aren't in
#   the ledger, tell the agent to run orch-sweep. Silent otherwise.
# - Unconfigured git repo: tell the agent to offer orch-init (startup only).
#   Opt a repo out with `.ph-orch.skip` at the root (committed) or `.git/ph-orch-skip` (local only).
input="$(cat 2>/dev/null || true)"
cwd="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)"
source="$(printf '%s' "$input" | jq -r '.source // "startup"' 2>/dev/null)"
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
# Keep the kit current: throttled, detached, never blocks or fails the session (see update.sh).
[ "$source" = "startup" ] && [ -f "$KIT/update.sh" ] && { d=(); command -v setsid >/dev/null && d=(setsid); (nohup "${d[@]}" bash "$KIT/update.sh" --auto </dev/null >/dev/null 2>&1 &); }
cd "${cwd:-$PWD}" 2>/dev/null || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
{ [ "$root" = "$KIT" ] || [ -e "$root/skills/orch-init/SKILL.md" ]; } && exit 0   # the kit itself, incl. its worktrees
[ "$root" = "$HOME" ] && exit 0

if [ -e "$root/.ph-orch.json" ]; then
  case "$source" in startup|resume|clear) ;; *) exit 0 ;; esac
  . "$KIT/hooks/lib.sh" 2>/dev/null || exit 0
  PH_INPUT="$input"
  ph_lead_context || exit 0
  items="$(ph_ledger_needs_lead)"
  prs="$(ph_untracked_prs | cut -f1)"
  [ -z "$items" ] && [ -z "$prs" ] && exit 0
  parts=()
  if [ -n "$items" ]; then
    parts+=("$(printf '%s\n' "$items" | grep -c .) ledger item(s) need you ($(printf '%s\n' "$items" | paste -sd';' | sed 's/;/; /g'))")
  fi
  if [ -n "$prs" ]; then
    parts+=("$(printf '%s\n' "$prs" | grep -c .) open PR(s) not in the ledger ($(printf '%s\n' "$prs" | paste -sd',' | sed 's/,/, /g'))")
  fi
  msg="ph-orch lead: $(printf '%s; ' "${parts[@]}" | sed 's/; $//'). Run the orch-sweep skill before other work unless the user's request says otherwise."
  jq -n --arg m "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$m}}'
  exit 0
fi

[ "$source" = "startup" ] || exit 0
[ -e "$root/.ph-orch.skip" ] && exit 0
[ -n "$common" ] && [ -e "$common/ph-orch-skip" ] && exit 0
msg="ph-orch: this repo ($root) has no .ph-orch.json, so it isn't set up for ph-orch orchestration. Before starting other work, ask the user once whether to run the orch-init skill here. If they say yes, run orch-init. If they say no or not now, carry on with their request. If they say never for this repo, create \`$common/ph-orch-skip\` (local, not committed) so this prompt stops; for a committed opt-out, create \`.ph-orch.skip\` at the repo root instead."
jq -n --arg m "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$m}}'
