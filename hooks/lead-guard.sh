#!/usr/bin/env bash
# PreToolUse hook (Claude Code + Codex), lead's main checkout only:
#   - deny file edits (Edit/Write/MultiEdit/NotebookEdit, apply_patch tools) outside the lead's paths
#   - deny `git push` while local commits on MAIN touch code (see ph_bad_unpushed)
#   - deny a push that would publish a looser gate setting without the human's words (see gate-settings.sh)
#   - before any shell call, snapshot the dirty code files so lead-post.sh can spot new ones
# Commits are judged after the fact from git's own state (lead-post.sh), never by parsing shell.
# Disable for one session with PH_ORCH_GUARD=0, or per repo with .git/ph-orch-noguard.
. "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null || exit 0
ph_read_input

# committed_context: ph_lead_context for a push while the working copy of .ph-orch.json is gone but git still has it
committed_context() {
  [[ "$PH_INPUT" == *push* && "${PH_ORCH_GUARD:-1}" != 0 && -n "$PH_ROOT" && ! -e "$PH_ROOT/.ph-orch.json" ]] || return 1
  PH_COMMON="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" && [ ! -e "$PH_COMMON/ph-orch-noguard" ] &&
    [ "$(git rev-parse --path-format=absolute --git-dir)" = "$PH_COMMON" ] && PH_CFG="$(mktemp)" && trap 'rm -f "$PH_CFG"' EXIT || return 1
  { git show HEAD:.ph-orch.json || git show '@{upstream}:.ph-orch.json'; } > "$PH_CFG" 2>/dev/null &&
    [ "$(git branch --show-current)" = "$(ph_cfg MAIN_BRANCH main)" ]
}
ph_lead_context || committed_context || exit 0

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

# guard_settings <command>: refuse a push of main that has an unconfirmed loosening, or that also commits a changed
# .ph-orch.json. Plain cases only, and what it can't read goes through: orch-gate checks the base branch's history too.
guard_settings() {
  local main ref line spec src tip bad tips args committed=""
  main="$(ph_cfg MAIN_BRANCH main)"; ref="$(ph_remote_main)"; [ -n "$ref" ] || return 0
  . "$(dirname "$(readlink -f "$0")")/gate-settings.sh" 2>/dev/null; declare -F ph_settings_unconfirmed >/dev/null || return 0
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*([A-Za-z_]+=[^[:space:]]*[[:space:]]+)*git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+|[[:space:]]+-[^[:space:]]+)*[[:space:]]+(commit|push)([[:space:]].*)?$ ]] || continue
    [ "${BASH_REMATCH[3]}" = push ] || { committed=1; continue; }
    [[ "$line" != *[[:space:]]-C* && "$line" != *[[:space:]]--git-dir* ]] || continue   # perhaps another checkout
    read -ra args <<< "${BASH_REMATCH[4]}"
    tips=(); set --
    for spec in "${args[@]}"; do [[ "$spec" == -* ]] || set -- "$@" "${spec#+}"; done
    [ $# -gt 1 ] || tips=(HEAD)   # no refs named, only a remote at most
    for spec in "${@:2}"; do
      src="${spec%%:*}"
      case ":${src#refs/heads/}:${spec##*:}:" in ::*) ;; *":$main:"*|*":refs/heads/$main:"*|*:HEAD:*|*:@:*) tips+=("$src") ;; esac
    done
    [ "${#tips[@]}" -gt 0 ] || continue
    [ -z "$committed" ] || [ -z "$(git -C "$PH_ROOT" status --porcelain -- .ph-orch.json 2>/dev/null)" ] ||
      deny "ph-orch: not pushing. This command commits and pushes together while .ph-orch.json has changes. Commit first, then push in a separate command, so that a looser setting can be checked for the human's instruction."
    for tip in "${tips[@]}"; do
      mapfile -t bad < <(ph_settings_unconfirmed "$ref" "$tip")
      [ "${#bad[@]}" -eq 0 ] || deny "ph-orch: not pushing. This would publish a looser merge-gate setting in .ph-orch.json without the human's instruction: $(ph_settings_names "${bad[@]}"). If the human asked for it, add a line with their exact words to that commit's message (\`git commit --amend\` for the latest, or \`git reset --soft $ref\` and commit again): Human: \"<their words>\". If they didn't, undo the change or ask them. Then push in a separate command. Making a setting stricter needs no quote."
    done
  done < <(# one command per line: quoted text becomes Q, and redirections, comments and all that follows a heredoc's first line go
    sed -zE "s/\\\\\n/ /g; s/(['\"])([^][:space:]'\"\\\\;&|<>()#]*)\1/\2/g; s/\"([^\"\\\\]|\\\\.)*\"|'[^']*'/Q/g
      s/(<<-?[[:space:]]*[A-Za-z_][^\n]*\n).*/\1/; s/(^|[[:space:]])#[^\n]*/\1/g; s/&?[0-9]*[<>]+[&|]?[[:space:]]*[^[:space:];&|<>()]*/ /g; s/[;&|()]+/\n/g" <<< "$1" 2>/dev/null)
}

bad=()
for p in "${paths[@]}"; do ph_lead_writable "$p" "$base" || bad+=("$(ph_rel "$p" "$base")"); done
if [ "${#bad[@]}" -gt 0 ]; then
  deny "ph-orch: the lead doesn't edit $(ph_list "${bad[@]}") on the main checkout. Dispatch it (orch-dispatch, or the quick lane for small fixes) to an implementer in a worktree. Set PH_ORCH_GUARD=0 only if the human explicitly asks you to edit here."
fi

if ph_is_shell_tool || ph_is_patch_tool; then
  ph_dirty_code > "$(ph_snapshot_file)" 2>/dev/null
fi

if ph_is_shell_tool; then
  cmd="$(printf '%s' "$PH_INPUT" | jq -r '.tool_input.command | if type != "array" then tostring elif (.[1] // "" | test("^-[a-z]*c$")) then .[2] else join(" ") end' 2>/dev/null)"
  if printf '%s' "$cmd" | grep -qE '(^|[^[:alnum:]_.-])git[[:space:]](.*[[:space:]])?push([[:space:]]|$)'; then
    mapfile -t up < <(ph_bad_unpushed)
    if [ "${#up[@]}" -gt 0 ]; then
      ref="$(ph_remote_main)"
      deny "ph-orch: not pushing. Local commits on $(ph_cfg MAIN_BRANCH main) touch code: $(ph_list "${up[@]}"). Undo with \`git reset --soft $ref\` (keeps your changes), then \`git restore --staged\` + \`git stash\` or \`git restore\` those files, recommit the docs alone, and dispatch the code (quick lane for small fixes). Code reaches main only through PRs."
    fi
  fi
  [[ "$cmd" != *push* ]] || guard_settings "$cmd"
fi
exit 0
