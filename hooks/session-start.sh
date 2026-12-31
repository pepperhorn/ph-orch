#!/usr/bin/env bash
# SessionStart hook (Claude Code + Codex). Never fails the session, and leaves out whatever it couldn't read.
# - Configured repo, main checkout: tell the lead harness to read LEAD.md, and nudge it to sweep outstanding items,
#   closed rows that still owe a GBrain write-back included.
#   On a new thread, have the agent run the orch-init upgrade, without asking, when kitVersion is older than VERSION.
# - Unconfigured git repo: tell the agent to offer orch-init (startup only).
#   Opt a repo out with `.ph-orch.skip` at the root (committed) or `.git/ph-orch-skip` (local only).
set +e +u +o pipefail   # each read is checked where it happens, whatever flags the hook was started with
trap 'exit 0' EXIT
input="$(cat 2>/dev/null)" || exit 0
cwd="$(printf '%s' "$input" | jq -r '.cwd // empty' 2>/dev/null)" || exit 0
source="$(printf '%s' "$input" | jq -r '.source // "startup"' 2>/dev/null)" || exit 0
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)" || exit 0
# Keep the kit current: throttled, detached, never blocks or fails the session (see update.sh).
[ "$source" = "startup" ] && [ -f "$KIT/update.sh" ] && { d=(); command -v setsid >/dev/null && d=(setsid); (nohup "${d[@]}" bash "$KIT/update.sh" --auto </dev/null >/dev/null 2>&1 &); }
cd "${cwd:-$PWD}" 2>/dev/null || exit 0
root="$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" && [ -n "$common" ] || exit 0
{ [ "$root" = "$KIT" ] || [ -e "$root/skills/orch-init/SKILL.md" ]; } && exit 0   # the kit itself, incl. its worktrees
[ "$root" = "$HOME" ] && exit 0

say() { jq -n --arg m "$1" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$m}}' 2>/dev/null; }

# older <version> <version>: is the first one older?
older() {
  local a b i
  IFS=. read -ra a <<< "${1#v}"; IFS=. read -ra b <<< "${2#v}"
  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    [ $((10#${a[$i]:-0})) -eq $((10#${b[$i]:-0})) ] || { [ $((10#${a[$i]:-0})) -lt $((10#${b[$i]:-0})) ]; return; }
  done
  return 1
}

# upgrade_line → what to say about the kit version, if anything
upgrade_line() {
  local kitv repov version='^v[0-9]+(\.[0-9]+)*$' skip="$common/ph-orch-upgrade-skip"
  kitv="$(cat "$KIT/VERSION" 2>/dev/null)" && [[ "$kitv" =~ $version ]] || return
  repov="${CONF[kitVersion]:-unknown}"   # a repo from before kitVersion has none
  if [ "$repov" != unknown ]; then
    [[ "$repov" =~ $version ]] || return
    if older "$kitv" "$repov"; then
      # Another machine upgraded the repo first. Upgrading from here would take it back to the older kit.
      printf '%s' "ph-orch: this repo was set up with kit ${repov}, but this machine still has ${kitv}. Run \`$KIT/update.sh\` and start a new session. Don't run orch-init from this kit."
      return
    fi
    older "$repov" "$kitv" || return
  fi
  if [ -e "$skip" ]; then
    grep -qxF -- "$kitv" "$skip" 2>/dev/null
    [ $? = 1 ] || return   # 0: skipped, 2: can't tell
  fi
  printf '%s' "ph-orch: this repo was set up with kit ${repov}, and the installed kit is ${kitv}. Before starting other work, run the orch-init skill to upgrade it. Don't ask whether to: do it, and say so in one line. The skill asks before the steps that need the user's OK. If the user wants to stay on ${repov}, append ${kitv} as a line to \`$skip\` (local, not committed)."
}

# owed_rows <ledger> → keys whose newest GBrain note in the Log is exactly "pending", as orch-ledger reads it
owed_rows() {
  local text line key on="" seen=" " dated='^([-*] )?[0-9]{4}-[0-9]{2}-[0-9]{2} +([^ ,]+)' note='GBrain: *([[:alnum:]/_-]+)'
  text="$(cat "$1" 2>/dev/null)" || return 1
  while IFS= read -r line; do
    case "$line" in "## "*) on=""; [[ "${line,,}" =~ ^\#\#\ +log([^a-z]|$) ]] && on=1; continue ;; esac
    [ -n "$on" ] && [[ "$line" =~ $dated ]] || continue
    key="${BASH_REMATCH[2]}"
    [[ "$seen" != *" $key "* && "$line" =~ $note ]] || continue
    seen+="$key "
    [ "${BASH_REMATCH[1]}" != pending ] || printf '%s\n' "$key"
  done <<< "$text"
}

# part <text> <separator> <lines>: add "<count> <text> (<lines joined>)" to PARTS, if there are any
part() {
  local lines joined
  [ -n "$3" ] || return
  mapfile -t lines <<< "$3"
  joined="$(printf "%s$2 " "${lines[@]}")"
  PARTS+=("${#lines[@]} $1 (${joined%"$2 "})")
}

if [ -e "$root/.ph-orch.json" ]; then
  case "$source" in startup|resume|clear) ;; *) exit 0 ;; esac
  . "$KIT/hooks/lib.sh" 2>/dev/null || exit 0
  # The settings are read once, here. A config that isn't exactly one JSON object says nothing about this repo, so the
  # hook says nothing.
  declare -A CONF
  conf="$(jq -rs 'if length == 1 and (.[0] | type == "object") then .[0] | to_entries[] | select(.value != null) | [.key, (.value | tostring)] | @tsv else error("not one object") end' "$root/.ph-orch.json" 2>/dev/null)" || exit 0
  while IFS=$'\t' read -r key value; do [ -z "$key" ] || CONF[$key]="$value"; done <<< "$conf"
  ph_cfg() { local v="${CONF[$1]:-}"; printf '%s' "${v:-${2:-}}"; }   # lib.sh reads the file again for every setting
  # shellcheck disable=SC2034 # read by lib.sh
  PH_INPUT="$input"
  ph_lead_context || exit 0
  matches=false
  if ph_lead_harness_matches; then matches=true; fi
  [ "$source" = startup ] || "$matches" || exit 0
  msg=""
  [ "$source" != startup ] || msg="$(upgrade_line)"
  if "$matches"; then
    doc="$(ph_docs)/LEAD.md"
    [ ! -f "$root/$doc" ] || msg+="${msg:+$'\n'}ph-orch lead: read \`$doc\` before acting as lead in this checkout."
    if [ "$source" = startup ]; then
      msg+="${msg:+$'\n'}ph-orch lead: confirm routing on the first direct human request. Until then use saved choices for unattended work and hold assignments needing a decision."
    fi
    PARTS=() ledger="$root/$(ph_ledger)"
    ph_open_prs
    [ -z "$PH_PR_WARNING" ] || msg+="${msg:+$'\n'}$PH_PR_WARNING"
    outside="$(ph_outside_prs <<< "$PH_OPEN_PRS")"
    part "outside PR(s)" "," "$outside"
    [ "${#PARTS[@]}" -eq 0 ] || msg+="${msg:+$'\n'}ph-orch lead: ${PARTS[0]} left alone."
    PARTS=()
    # Each section is dropped if its scan fails. Without a readable ledger, every open PR would look untracked.
    if [ ! -e "$ledger" ] || ph_ledger_table "$ledger" >/dev/null; then
      if items="$(set -o pipefail; ph_ledger_needs_lead "$outside")"; then part "ledger item(s) need you" ";" "$items"; fi
      if prs="$(ph_untracked_prs <<< "$PH_OPEN_PRS")" && prs="$(cut -f1 <<< "$prs" 2>/dev/null)"; then part "open PR(s) not in the ledger" "," "$prs"; fi
      if [ -e "$ledger" ] && owed="$(owed_rows "$ledger")"; then part "closed row(s) owe a GBrain write-back" "," "$owed"; fi
    fi
    if [ "${#PARTS[@]}" -gt 0 ]; then
      sweep="$(printf '%s; ' "${PARTS[@]}")"
      msg+="${msg:+$'\n'}ph-orch lead: ${sweep%; }. Run the orch-sweep skill before other work unless the user's request says otherwise."
    fi
  else
    msg+="${msg:+$'\n'}ph-orch: LEAD_HARNESS excludes this harness. Offer \`$(ph_harness)\` or \`any\` in the startup batch. Run the missed sweep after a confirmed correction."
  fi
  [ -z "$msg" ] || say "$msg"
  exit 0
fi

[ "$source" = "startup" ] || exit 0
[ -e "$root/.ph-orch.skip" ] && exit 0
[ -e "$common/ph-orch-skip" ] && exit 0
say "ph-orch: this repo ($root) has no .ph-orch.json, so it isn't set up for ph-orch orchestration. Before starting other work, ask the user once whether to run the orch-init skill here. If they say yes, run orch-init. If they say no or not now, carry on with their request. If they say never for this repo, create \`$common/ph-orch-skip\` (local, not committed) so this prompt stops; for a committed opt-out, create \`.ph-orch.skip\` at the repo root instead."
exit 0
