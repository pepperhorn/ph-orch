#!/usr/bin/env bash
# PreToolUse hook (Claude Code + Codex), lead's main checkout only:
#   - deny file edits (Edit/Write/MultiEdit/NotebookEdit, apply_patch tools) outside the lead's paths
#   - deny `git push` while local commits on MAIN touch code (see ph_bad_unpushed)
#   - before any shell call, snapshot the dirty code files so lead-post.sh can spot new ones
# Commits are judged after the fact from git's own state (lead-post.sh), never by parsing shell.
# Disable for one session with PH_ORCH_GUARD=0, or per repo with .git/ph-orch-noguard.
. "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null || exit 0
ph_read_input
ph_lead_context || exit 0

deny() { jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'; exit 0; }

base="$(ph_in '.tool_input.cwd // .tool_input.workdir')"
case "$base" in /*) ;; "") base="$PWD" ;; *) base="$PWD/$base" ;; esac
paths=()

case "$(ph_in .tool_name)" in
  Edit|Write|MultiEdit|NotebookEdit)
    p="$(ph_in '.tool_input.file_path // .tool_input.notebook_path')"
    [ -n "$p" ] && paths+=("$p")
    ;;
esac

# apply_patch tools only: the patch body names the files it writes
if ph_is_patch_tool; then
  while IFS= read -r p; do
    p="${p%$'\r'}"; p="${p%"${p##*[![:space:]]}"}"
    [ -n "$p" ] && paths+=("$p")
  done < <(printf '%s' "$PH_INPUT" | jq -r '[.tool_input | .. | strings | select(contains("*** Begin Patch"))] | .[]' 2>/dev/null |
    sed -nE 's/^\*\*\* (Add|Update|Delete) File: (.*)$/\2/p; s/^\*\*\* Move to: (.*)$/\1/p')
fi

bad=()
for p in "${paths[@]}"; do ph_lead_writable "$p" "$base" || bad+=("$(ph_rel "$p" "$base")"); done
if [ "${#bad[@]}" -gt 0 ]; then
  deny "ph-orch: the lead doesn't edit $(ph_list "${bad[@]}") on the main checkout. Dispatch it (orch-dispatch, or the quick lane for small fixes) to an implementer in a worktree. Set PH_ORCH_GUARD=0 only if the human explicitly asks you to edit here."
fi

if ph_is_shell_tool || ph_is_patch_tool; then
  ph_dirty_code > "$(ph_snapshot_file)" 2>/dev/null
fi

if ph_is_shell_tool; then
  cmd="$(printf '%s' "$PH_INPUT" | jq -r '.tool_input.command | if type == "array" then join(" ") else tostring end' 2>/dev/null)"
  if printf '%s' "$cmd" | grep -qE '(^|[^[:alnum:]_.-])git[[:space:]](.*[[:space:]])?push([[:space:]]|$)'; then
    mapfile -t up < <(ph_bad_unpushed)
    if [ "${#up[@]}" -gt 0 ]; then
      ref="$(ph_remote_main)"
      deny "ph-orch: not pushing. Local commits on $(ph_cfg MAIN_BRANCH main) touch code: $(ph_list "${up[@]}"). Undo with \`git reset --soft $ref\` (keeps your changes), then \`git restore --staged\` + \`git stash\` or \`git restore\` those files, recommit the docs alone, and dispatch the code (quick lane for small fixes). Code reaches main only through PRs."
    fi
  fi
fi
exit 0
