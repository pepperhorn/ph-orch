#!/usr/bin/env bash
# PreToolUse hook (Claude Code + Codex): in the lead's main checkout, deny writes to anything
# but docs / ledger / lead-managed files. Covers Edit/Write/MultiEdit/NotebookEdit, apply_patch
# (direct or via shell), and `git commit` of non-lead paths. Silent everywhere else.
# Disable for one session with PH_ORCH_GUARD=0, or per repo with .git/ph-orch-noguard.
. "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null || exit 0
ph_read_input
ph_lead_context || exit 0

base="$(ph_in '.tool_input.cwd // .tool_input.workdir')"
case "$base" in /*) ;; "") base="$PWD" ;; *) base="$PWD/$base" ;; esac
tool="$(ph_in .tool_name)"
paths=()     # relative to $base unless absolute
rootpaths=() # relative to the repo root

case "$tool" in
  Edit|Write|MultiEdit|NotebookEdit)
    p="$(ph_in '.tool_input.file_path // .tool_input.notebook_path')"
    [ -n "$p" ] && paths+=("$p")
    ;;
esac

# apply_patch bodies anywhere in tool_input (Codex apply_patch, or a heredoc in a shell command)
while IFS= read -r p; do
  p="${p%$'\r'}"; p="${p%"${p##*[![:space:]]}"}"
  [ -n "$p" ] && paths+=("$p")
done < <(printf '%s' "$PH_INPUT" | jq -r '[.tool_input | .. | strings | select(contains("*** Begin Patch"))] | .[]' 2>/dev/null |
  sed -nE 's/^\*\*\* (Add|Update|Delete) File: (.*)$/\2/p; s/^\*\*\* Move to: (.*)$/\1/p')

# git commit (shell tools): check what would be committed
cmd="$(printf '%s' "$PH_INPUT" | jq -r '.tool_input.command | if type == "array" then join(" ") elif type == "string" then . else empty end' 2>/dev/null)"
if [ -n "$cmd" ] && printf '%s' "$cmd" | grep -qE '(^|[^[:alnum:]_-])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit([[:space:]]|$)' \
   && ! printf '%s' "$cmd" | grep -qE -- '--dry-run'; then
  while IFS= read -r p; do [ -n "$p" ] && rootpaths+=("$p"); done < <(git -C "$PH_ROOT" diff --cached --name-only 2>/dev/null)
  all=0
  commit_args="$(printf '%s' "$cmd" | sed -nE 's/.*git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit([^;&|]*).*/\2/p')"
  printf '%s' " $commit_args" | grep -qE '[[:space:]](--all|-[a-zA-Z]*a[a-zA-Z]*)([[:space:]]|$)' && all=1
  add_args="$(printf '%s' "$cmd" | sed -nE 's/.*git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+add[[:space:]]+([^;&|]*).*/\2/p')"
  if [ -n "$add_args" ]; then
    read -ra toks <<< "$add_args"
    for t in "${toks[@]}"; do
      t="${t%\"}"; t="${t#\"}"; t="${t%\'}"; t="${t#\'}"
      case "$t" in
        -A|--all|.|:/|-u|--update) all=1 ;;
        -*) ;;
        *) paths+=("$t") ;;
      esac
    done
  fi
  if [ "$all" = 1 ]; then
    while IFS= read -r line; do
      p="${line:3}"; p="${p##* -> }"; p="${p%\"}"; p="${p#\"}"
      [ -n "$p" ] && rootpaths+=("$p")
    done < <(git -C "$PH_ROOT" status --porcelain 2>/dev/null)
  fi
fi

bad=()
for p in "${paths[@]}"; do ph_lead_writable "$p" "$base" || bad+=("$(ph_rel "$p" "$base")"); done
for p in "${rootpaths[@]}"; do ph_lead_writable "$p" "$PH_ROOT" || bad+=("$p"); done
[ "${#bad[@]}" -eq 0 ] && exit 0

shown="${bad[*]:0:3}"; [ "${#bad[@]}" -gt 3 ] && shown="$shown (+$(( ${#bad[@]} - 3 )) more)"
reason="ph-orch: the lead doesn't edit $shown on the main checkout. Dispatch it (orch-dispatch, or the quick lane for small fixes) to an implementer in a worktree. Set PH_ORCH_GUARD=0 only if the human explicitly asks you to edit here."
jq -n --arg r "$reason" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
exit 0
