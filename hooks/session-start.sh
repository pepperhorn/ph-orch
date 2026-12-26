#!/usr/bin/env bash
# SessionStart hook (Claude Code + Codex). Never fails the session.
# - Configured repo, main checkout: tell the lead harness to read LEAD.md, and nudge it to sweep outstanding items,
#   closed rows that still owe a GBrain write-back included.
#   On a new thread, have the agent run the orch-init upgrade, without asking, when kitVersion is older than VERSION.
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
  # New thread, and the repo was set up with an older kit: upgrade it (skipped for a version named in the skip file).
  upgrade=""
  kitv="$(cat "$KIT/VERSION" 2>/dev/null)"; repov="$(jq -r '.kitVersion // "unknown"' "$root/.ph-orch.json" 2>/dev/null)"
  if [ "$source" = "startup" ] && [ -n "$kitv" ] && [ "$repov" != "$kitv" ]; then
    if [[ "$repov" == v[0-9]* ]] && [ "$(printf '%s\n' "$repov" "$kitv" | sort -V | tail -n 1)" = "$repov" ]; then
      # Another machine upgraded the repo first. Upgrading from here would take it back to the older kit.
      upgrade="ph-orch: this repo was set up with kit ${repov}, but this machine still has ${kitv}. Run \`$KIT/update.sh\` and start a new session. Don't run orch-init from this kit."
    elif ! grep -qx "$kitv" "$common/ph-orch-upgrade-skip" 2>/dev/null; then
      upgrade="ph-orch: this repo was set up with kit ${repov}, and the installed kit is ${kitv}. Before starting other work, run the orch-init skill to upgrade it. Don't ask whether to: do it, and say so in one line. The skill asks before the steps that need the user's OK. If the user wants to stay on ${repov}, append ${kitv} as a line to \`$common/ph-orch-upgrade-skip\` (local, not committed)."
    fi
  fi
  items="" prs="" lead="" owed=""
  if ph_lead_harness_matches; then
    doc="$(ph_docs)/LEAD.md"
    [ -f "$root/$doc" ] && lead="ph-orch lead: read \`$doc\` before acting as lead in this checkout."   # absent until orch-init upgrades the repo
    items="$(ph_ledger_needs_lead)"
    prs="$(ph_untracked_prs | cut -f1)"
    # Keys whose newest GBrain note in the Log is pending, the same rule as orch-sweep's "Owed write-backs"
    owed="$(awk '/^## /{on = tolower($2) == "log"} on && /GBrain:/ {sub(/^[-*] /, ""); sub(/,$/, "", $2); if (!seen[$2]++ && /GBrain: *pending/) print $2}' "$root/$(ph_ledger)" 2>/dev/null)"
  fi
  parts=()
  if [ -n "$items" ]; then
    parts+=("$(printf '%s\n' "$items" | grep -c .) ledger item(s) need you ($(printf '%s\n' "$items" | paste -sd';' | sed 's/;/; /g'))")
  fi
  if [ -n "$prs" ]; then
    parts+=("$(printf '%s\n' "$prs" | grep -c .) open PR(s) not in the ledger ($(printf '%s\n' "$prs" | paste -sd',' | sed 's/,/, /g'))")
  fi
  if [ -n "$owed" ]; then
    parts+=("$(printf '%s\n' "$owed" | grep -c .) closed row(s) owe a GBrain write-back ($(printf '%s\n' "$owed" | paste -sd',' | sed 's/,/, /g'))")
  fi
  sweep=""
  [ "${#parts[@]}" -gt 0 ] && sweep="ph-orch lead: $(printf '%s; ' "${parts[@]}" | sed 's/; $//'). Run the orch-sweep skill before other work unless the user's request says otherwise."
  msg="$(printf '%s\n' "$upgrade" "$lead" "$sweep" | sed '/^$/d')"
  [ -n "$msg" ] && jq -n --arg m "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$m}}'
  exit 0
fi

[ "$source" = "startup" ] || exit 0
[ -e "$root/.ph-orch.skip" ] && exit 0
[ -n "$common" ] && [ -e "$common/ph-orch-skip" ] && exit 0
msg="ph-orch: this repo ($root) has no .ph-orch.json, so it isn't set up for ph-orch orchestration. Before starting other work, ask the user once whether to run the orch-init skill here. If they say yes, run orch-init. If they say no or not now, carry on with their request. If they say never for this repo, create \`$common/ph-orch-skip\` (local, not committed) so this prompt stops; for a committed opt-out, create \`.ph-orch.skip\` at the repo root instead."
jq -n --arg m "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$m}}'
