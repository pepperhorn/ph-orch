#!/usr/bin/env bash
# PreToolUse hook (Claude Code + Codex): in the lead's main checkout, deny writes to anything
# but docs / ledger / lead-managed files. Covers Edit/Write/MultiEdit/NotebookEdit, apply_patch
# (direct or via shell), and `git commit` of non-lead paths. Silent everywhere else.
# Disable for one session with PH_ORCH_GUARD=0, or per repo with .git/ph-orch-noguard.
. "$(dirname "$(readlink -f "$0")")/lib.sh" 2>/dev/null || exit 0
ph_read_input
ph_lead_context || exit 0

# Fallback when python3 is missing or the parser fails: the older regex heuristic.
legacy_commit_check() {
  local cmd all commit_args add_args t p line
  cmd="$(printf '%s' "$PH_INPUT" | jq -r '.tool_input.command | if type == "array" then join(" ") elif type == "string" then . else empty end' 2>/dev/null)"
  printf '%s' "$cmd" | grep -qE '(^|[^[:alnum:]_-])git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+commit([[:space:]]|$)' || return 0
  printf '%s' "$cmd" | grep -qE -- '(^|[[:space:]])--dry-run([[:space:]]|$)' && return 0
  while IFS= read -r p; do [ -n "$p" ] && rootpaths+=("$p"); done < <(git -C "$PH_ROOT" diff --cached --name-only 2>/dev/null)
  all=0
  commit_args="$(printf '%s' "$cmd" | sed -nE 's/.*git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+commit([^;&|]*).*/\2/p')"
  printf '%s' " $commit_args" | grep -qE '[[:space:]](--all|-[a-zA-Z]*a[a-zA-Z]*)([[:space:]]|$)' && all=1
  add_args="$(printf '%s' "$cmd" | sed -nE 's/.*git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+add[[:space:]]+([^;&|]*).*/\2/p')"
  if [ -n "$add_args" ]; then
    read -ra toks <<< "$add_args"
    for t in "${toks[@]}"; do
      t="${t%\"}"; t="${t#\"}"; t="${t%\'}"; t="${t#\'}"
      case "$t" in -A|--all|.|:/) all=2 ;; -u|--update) [ "$all" = 2 ] || all=1 ;; -*) ;; *) paths+=("$t") ;; esac
    done
  fi
  if [ "$all" = 1 ]; then   # tracked changes only (commit -a, add -u)
    while IFS= read -r p; do [ -n "$p" ] && rootpaths+=("$p"); done < <(git -C "$PH_ROOT" diff --name-only 2>/dev/null)
  elif [ "$all" = 2 ]; then # add -A: untracked too
    while IFS= read -r p; do [ -n "$p" ] && rootpaths+=("$p"); done < <(git -C "$PH_ROOT" ls-files --full-name -m -o -d --exclude-standard -- ':/' 2>/dev/null)
  fi
}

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

# apply_patch bodies: only in patch tools (any string field) or in a shell tool's command.
# Never in Edit/Write/MultiEdit/NotebookEdit content, which only writes that one file.
tl="$(printf '%s' "$tool" | tr '[:upper:]' '[:lower:]')"
patch_src=""
case "$tl" in
  edit|write|multiedit|notebookedit) ;;
  *apply_patch*|*applypatch*) patch_src='[.tool_input | .. | strings]' ;;
  *) patch_src='[.tool_input.command | if type == "array" then .[] elif type == "string" then . else empty end | strings]' ;;
esac
if [ -n "$patch_src" ]; then
  while IFS= read -r p; do
    p="${p%$'\r'}"; p="${p%"${p##*[![:space:]]}"}"
    [ -n "$p" ] && paths+=("$p")
  done < <(printf '%s' "$PH_INPUT" | jq -r "$patch_src | map(select(contains(\"*** Begin Patch\"))) | .[]" 2>/dev/null |
    sed -nE 's/^\*\*\* (Add|Update|Delete) File: (.*)$/\2/p; s/^\*\*\* Move to: (.*)$/\1/p')
fi

# git commit (shell tools): check exactly what each commit would record.
root_real="$(realpath -m "$PH_ROOT" 2>/dev/null || printf '%s' "$PH_ROOT")"
gitl() { git -C "$1" "${@:2}" 2>/dev/null; }

# commit_files <json from git-commit-parse.py> → repo-relative paths that commit would record
commit_files() {
  local c="$1" d top head=1 ps=() a ad
  d="$(printf '%s' "$c" | jq -r .dir)"
  top="$(gitl "$d" rev-parse --show-toplevel)" || return 0
  [ "$(realpath -m "$top")" = "$root_real" ] || return 0   # -C outside this checkout: not ours
  gitl "$d" rev-parse -q --verify HEAD >/dev/null || head=0
  mapfile -t ps < <(printf '%s' "$c" | jq -r '.pathspecs[]')
  pdiff() {  # changes under the pathspecs, index and worktree (what --only would take)
    gitl "$d" diff --cached --name-only -- "${ps[@]}"
    if [ "$head" = 1 ]; then gitl "$d" diff --name-only HEAD -- "${ps[@]}"; else gitl "$d" diff --name-only -- "${ps[@]}"; fi
  }
  if [ "$(printf '%s' "$c" | jq -r .pfile)" = true ]; then
    gitl "$d" diff --cached --name-only; gitl "$d" diff --name-only
    gitl "$d" ls-files --full-name -o --exclude-standard -- ':/'
    return 0
  fi
  if [ "${#ps[@]}" -gt 0 ] && [ "$(printf '%s' "$c" | jq -r .include)" != true ]; then
    pdiff; return 0     # --only semantics: just the pathspecs
  fi
  gitl "$d" diff --cached --name-only
  [ "${#ps[@]}" -gt 0 ] && pdiff
  [ "$(printf '%s' "$c" | jq -r .all)" = true ] && gitl "$d" diff --name-only   # tracked only
  # `git add` earlier in the same command line
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    ad="$(printf '%s' "$a" | jq -r .dir)"
    if [ "$(printf '%s' "$a" | jq -r .all)" = true ]; then
      gitl "$ad" ls-files --full-name -m -o -d --exclude-standard -- ':/'
    elif [ "$(printf '%s' "$a" | jq -r .update)" = true ] && [ "$(printf '%s' "$a" | jq -r '.paths | length')" = 0 ]; then
      gitl "$ad" ls-files --full-name -m -d -- ':/'
    else
      mapfile -t aps < <(printf '%s' "$a" | jq -r '.paths[]')
      [ "${#aps[@]}" -gt 0 ] && gitl "$ad" ls-files --full-name -m -o -d --exclude-standard -- "${aps[@]}"
    fi
  done < <(printf '%s' "$c" | jq -c '.adds[]')
}

cmdjson="$(printf '%s' "$PH_INPUT" | jq -c '.tool_input.command // empty' 2>/dev/null)"
case "$tl" in edit|write|multiedit|notebookedit) cmdjson="" ;; esac
if [ -n "$cmdjson" ] && printf '%s' "$cmdjson" | grep -q 'commit'; then
  parsed=""; prc=1
  if [ "${PH_ORCH_PARSER:-}" != legacy ] && command -v python3 >/dev/null 2>&1; then
    parsed="$(python3 -I "$(dirname "$(readlink -f "$0")")/git-commit-parse.py" "$cmdjson" "$base" 2>/dev/null)"; prc=$?
  fi
  if [ "$prc" = 0 ]; then
    while IFS= read -r c; do
      [ -n "$c" ] || continue
      while IFS= read -r p; do [ -n "$p" ] && rootpaths+=("$p"); done < <(commit_files "$c")
    done <<< "$parsed"
  else
    legacy_commit_check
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
