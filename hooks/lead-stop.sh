#!/usr/bin/env bash
# Stop hook (Claude Code + Codex): while the lead has outstanding ledger work or untracked open
# same-repo PRs, block the stop and list them. Releases after STOP_MAX_BLOCKS identical blocks so it can't wedge.
. "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null || exit 0
ph_read_input
ph_lead_context || exit 0
ph_lead_harness_matches || exit 0

sid="$(ph_in .session_id)"; sid="${sid:-default}"
state="$PH_COMMON/ph-orch-stop-state.json"
cur="$(cat "$state" 2>/dev/null)"
printf '%s' "$cur" | jq -e 'type == "object"' >/dev/null 2>&1 || cur='{}'
save() { printf '%s' "$cur" | jq "$@" > "$state.tmp.$$" 2>/dev/null && mv -f "$state.tmp.$$" "$state" 2>/dev/null; }

ph_open_prs
warn_pr_lookup() { [ -z "$PH_PR_WARNING" ] || jq -n --arg m "$PH_PR_WARNING" '{systemMessage:$m}'; }
outside="$(ph_outside_prs <<< "$PH_OPEN_PRS")"
items="$(ph_ledger_needs_lead "$outside")"
mapfile -t up < <(ph_bad_unpushed)
if [ "${#up[@]}" -gt 0 ]; then
  items="code commits on $(ph_cfg MAIN_BRANCH main) not on $(ph_remote_main): $(ph_list "${up[@]}"). Undo with git reset --soft $(ph_remote_main) and dispatch the code${items:+
$items}"
fi
prs="$(ph_untracked_prs <<< "$PH_OPEN_PRS")"
if [ -z "$items" ] && [ -z "$prs" ]; then
  [ -f "$state" ] && save --arg s "$sid" 'del(.[$s])'
  warn_pr_lookup
  exit 0
fi

list=""
while IFS= read -r l; do [ -n "$l" ] && list+="- $l"$'\n'; done <<< "$items"
while IFS=$'\t' read -r n t; do [ -n "$n" ] && list+="- PR $n not in the ledger: $t"$'\n'; done <<< "$prs"
reason="ph-orch: outstanding lead work before you stop:
${list}Act on each now (orch-dispatch: dispatch / review / merge / close; orch-sweep: triage untracked PRs). Dispatch every ready item in this turn before stopping. If an item truly waits on the human, set its Waiting on to \`human: <why>\` in the ledger, commit and push, and say so in your reply."

digest="$(printf '%s' "$reason" | sha256sum | cut -c1-16)"
max="$(ph_cfg STOP_MAX_BLOCKS 3)"; case "$max" in ''|*[!0-9]*) max=3 ;; esac
prev="$(printf '%s' "$cur" | jq -r --arg s "$sid" --arg d "$digest" 'if .[$s].digest == $d then .[$s].blocks else 0 end' 2>/dev/null)"
case "$prev" in ''|*[!0-9]*) prev=0 ;; esac
# Already released for this exact set of outstanding items: stay quiet until it changes.
released="$(printf '%s' "$cur" | jq -r --arg s "$sid" --arg d "$digest" '.[$s].digest == $d and .[$s].released == true' 2>/dev/null)"
[ "$released" = true ] && { warn_pr_lookup; exit 0; }

if [ "$prev" -ge "$max" ]; then
  save --arg s "$sid" --arg d "$digest" --argjson b "$prev" '.[$s] = {digest:$d, blocks:$b, released:true}'
  jq -n --arg m "ph-orch: stop guard released after $prev unchanged blocks; outstanding:
${list%$'\n'}${PH_PR_WARNING:+$'\n'$PH_PR_WARNING}" '{systemMessage:$m}'
  exit 0
fi
save --arg s "$sid" --arg d "$digest" --argjson b "$((prev + 1))" '.[$s] = {digest:$d, blocks:$b}'
jq -n --arg r "$reason" --arg m "$PH_PR_WARNING" '{decision:"block", reason:$r} + (if $m == "" then {} else {systemMessage:$m} end)'
exit 0
