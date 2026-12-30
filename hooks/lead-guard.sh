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

# without_text <command> → the command without heredoc bodies and commit messages, so words in them aren't read as commands.
# A heredoc fed to a shell stays, and so does anything that isn't closed.
without_text() {
  printf '%s\n' "${1//$'\\\n'/ }" | awk '
    { line[NR] = $0 }
    END {
      for (i = 1; i <= NR; i++) {
        s = s line[i] "\n"
        if (line[i] ~ /<<</ || !match(line[i], /<<-?[ \t]*["\047\\]?[A-Za-z_][A-Za-z0-9_]*/)) continue
        tag = substr(line[i], RSTART, RLENGTH); sub(/^<<-?[ \t]*["\047\\]?/, "", tag)
        if (line[i] ~ /(^|[^A-Za-z0-9_.-])(ba|da|z|k)?sh([ \t]|$)/) continue
        for (j = i + 1; j <= NR; j++) { t = line[j]; gsub(/^[ \t]+|[ \t\r]+$/, "", t); if (t == tag) { i = j; break } }
      }
      while (match(s, /[ \t\n](-[A-Za-z]*m|--message)[= \t]*("([^"\\]|\\.)*"|\047[^\047]*\047|\\.)+/)) s = substr(s, 1, RSTART - 1) " MESSAGE" substr(s, RSTART + RLENGTH)
      printf "%s", s
    }' 2>/dev/null
}

# runs <git subcommands, as a regex> <command text>
runs() { grep -qE "(^|[^[:alnum:]_.-])git[[:space:]]([^;|&]*[[:space:]])?($1)([][:space:];|&)\"'\`]|$)" <<< "$2"; }

# Pushes and the gate settings. Only the commits can say whether the human agreed, so they have to exist first: a command
# that makes or rewrites one and pushes it is refused when the settings are at stake.
guard_settings() { # <command>
  local text ref sha bad=() why="" split tips=(HEAD)
  text="$(without_text "$1")"; [ -n "$text" ] || text="$1"
  text="$(sed -E 's/stash[[:space:]]+push/stash/g' <<< "$text")"
  runs push "$text" || return 0
  . "$(dirname "$(readlink -f "$0")")/gate-settings.sh" 2>/dev/null
  if ! declare -F ph_settings_unconfirmed >/dev/null; then
    [ -z "$(git -C "$PH_ROOT" log -1 --format=%h "$(ph_remote_main || echo HEAD)..HEAD" -- .ph-orch.json 2>/dev/null)" ] ||
      deny "ph-orch: not pushing. Unpushed commits change .ph-orch.json, and the kit's hooks/gate-settings.sh, which checks them, can't be loaded. Run the kit's install.sh again."
    return 0
  fi
  ref="$(ph_remote_main)"

  # The commits the command names, in a refspec or for a merge, are published too.
  while read -r sha; do tips+=("$sha"); done < <(tr -s "[:space:];|&()\"'\`:+" '\n' <<< "$text" | sed 's/\.\.\.*/\n/g' | sed -n '/^[^-]/s/$/^{commit}/p' | sort -u |
    git -C "$PH_ROOT" cat-file --batch-check='%(objectname) %(objecttype)' 2>/dev/null | sed -n 's/ commit$//p' | sort -u)
  mapfile -t bad < <(ph_settings_unconfirmed "$ref" "${tips[@]}")
  if [ "${#bad[@]}" -gt 0 ]; then
    deny "ph-orch: not pushing. This would publish a looser merge-gate setting in .ph-orch.json without the human's instruction: $(ph_settings_names "${bad[@]}"). If the human asked for it, add a line with their exact words to that commit's message (\`git commit --amend\` for the latest, or \`git reset --soft ${ref:-<base>}\` and commit again): Human: \"<their words>\". If they didn't, undo the change or ask them. Then push in a separate command. Making a setting stricter needs no quote."
  fi

  split="Commit first, then push in a separate command, so that a looser setting can be checked for the human's instruction."
  if runs 'commit|commit-tree' "$text"; then
    if ! why="$(git -C "$PH_ROOT" status --porcelain --untracked-files=all -- .ph-orch.json 2>/dev/null)" || [ -n "$why" ]; then
      deny "ph-orch: not pushing. This command commits and pushes together while .ph-orch.json has changes. $split"
    elif [[ "$text" == *ph-orch.json* ]]; then
      deny "ph-orch: not pushing. This command names .ph-orch.json, and it commits and pushes together. $split"
    elif [[ "$text" =~ (--amend|--fixup|--squash|[[:space:]]reset[[:space:]]) ]] && [ -n "$(ph_settings_touched "$ref" HEAD)" ]; then
      deny "ph-orch: not pushing. This command rewrites unpushed commits that change .ph-orch.json, and pushes them. $split"
    fi
  fi
  if runs am "$text"; then
    deny "ph-orch: not pushing. This command applies patches and pushes them together. $split"
  elif runs 'revert|cherry-pick' "$text"; then
    if [[ "$text" =~ [^[:space:]/]\.\.[^[:space:]/] ]] || { [ "${#tips[@]}" -gt 1 ] &&
      [ -n "$(git -C "$PH_ROOT" show -m --format= --name-only "${tips[@]:1}" -- .ph-orch.json 2>/dev/null)" ]; }; then
      deny "ph-orch: not pushing. This command reverts or copies commits that may change .ph-orch.json, and pushes the result. $split"
    fi
  fi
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
  cmd="$(printf '%s' "$PH_INPUT" | jq -r '.tool_input.command | if type == "array" then join(" ") else tostring end' 2>/dev/null)"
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
