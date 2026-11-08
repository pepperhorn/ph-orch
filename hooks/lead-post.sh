#!/usr/bin/env bash
# PostToolUse / PostToolUseFailure hook (Claude Code + Codex), lead's main checkout only, after shell / apply_patch calls.
# Judges what actually happened from git state, so no shell parsing:
#   (a) local commits on MAIN (not on the remote) touch code → block with undo steps
#   (b) tracked code files became dirty during this call → block, revert and dispatch
. "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null || exit 0
ph_read_input
ph_lead_context || exit 0
ph_is_shell_tool || ph_is_patch_tool || exit 0

snap="$(ph_snapshot_file)"
# A failed call (Claude's PostToolUseFailure) can't be blocked; report it as additional context instead.
block() {
  rm -f "$snap" 2>/dev/null
  if [ "$(ph_in .hook_event_name)" = PostToolUseFailure ]; then
    jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PostToolUseFailure",additionalContext:$r}}'
  else
    jq -n --arg r "$1" '{decision:"block",reason:$r}'
  fi
  exit 0
}
main="$(ph_cfg MAIN_BRANCH main)"

mapfile -t up < <(ph_bad_unpushed)
if [ "${#up[@]}" -gt 0 ]; then
  block "ph-orch: you committed $(ph_list "${up[@]}") on $main in the lead checkout. Undo with git reset --soft $(ph_remote_main) (keeps your changes), then git stash or git restore those files and dispatch the work (quick lane for small fixes). Code reaches $main only through PRs."
fi

if [ -f "$snap" ]; then
  mapfile -t new < <(ph_dirty_code | comm -23 - <(sort -u "$snap" 2>/dev/null))
  if [ "${#new[@]}" -gt 0 ]; then
    block "ph-orch: that command changed code in the lead checkout: $(ph_list "${new[@]}"). Revert it (git restore / git stash) and dispatch the change instead (orch-dispatch, or the quick lane for small fixes)."
  fi
fi
rm -f "$snap" 2>/dev/null
exit 0
