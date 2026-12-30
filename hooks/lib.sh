# shellcheck shell=bash
# Shared helpers for the ph-orch hooks (Claude Code + Codex) and lead scripts. Sourced, never executed.
# Every helper fails soft: hooks must never break a session.

PH_INPUT=""
PH_ROOT=""
PH_COMMON=""
PH_CFG=""

ph_read_input() { PH_INPUT="$(cat 2>/dev/null || true)"; }

# ph_in <jq path> → value from the hook input JSON, or empty
ph_in() { printf '%s' "$PH_INPUT" | jq -r "($1) // empty" 2>/dev/null; }

# ph_cfg <KEY> [default] → value from .ph-orch.json (false/0 kept), else default
ph_cfg() {
  local v
  v="$(jq -r --arg k "$1" 'if has($k) and .[$k] != null then .[$k] | tostring else empty end' "$PH_CFG" 2>/dev/null)"
  printf '%s' "${v:-${2:-}}"
}

_ph_trim_path() { local p="${1#./}"; printf '%s' "${p%/}"; }
ph_docs()      { _ph_trim_path "$(ph_cfg DOCS docs)"; }
ph_decisions() { _ph_trim_path "$(ph_cfg DECISIONS "$(ph_docs)/decisions")"; }
ph_ledger()    { _ph_trim_path "$(ph_cfg LEDGER "$(ph_docs)/wip/LEDGER.md")"; }
ph_ledger_archive() { _ph_archive_beside "$(ph_ledger)"; }
_ph_archive_beside() { case "$1" in */*) printf '%s/LEDGER-archive.md' "${1%/*}" ;; *) printf LEDGER-archive.md ;; esac; }

# ph_main_checkout [dir]: cd there and return 0 only in the lead's checkout: configured repo,
# main checkout (not a linked worktree), on MAIN_BRANCH. Sets PH_ROOT, PH_COMMON, PH_CFG.
ph_main_checkout() {
  command -v jq >/dev/null 2>&1 || return 1
  local gd main
  cd "${1:-$PWD}" 2>/dev/null || return 1
  PH_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || return 1
  [ -f "$PH_ROOT/.ph-orch.json" ] || return 1
  PH_CFG="$PH_ROOT/.ph-orch.json"
  gd="$(git rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 1
  PH_COMMON="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  [ "$gd" = "$PH_COMMON" ] || return 1
  main="$(ph_cfg MAIN_BRANCH main)"
  [ "$(git branch --show-current 2>/dev/null)" = "$main" ]
}

# ph_lead_context: ph_main_checkout for the hook's cwd, unless the guard is disabled
ph_lead_context() {
  [ "${PH_ORCH_GUARD:-1}" = 0 ] && return 1
  ph_main_checkout "$(ph_in .cwd)" || return 1
  [ ! -e "$PH_COMMON/ph-orch-noguard" ]
}

# Prefer the hook payload's transcript path under the harness's config dir.
# Fall back to CLAUDE_PROJECT_DIR, which Claude Code exports to command hooks.
ph_harness() {
  case "$(ph_in .transcript_path)" in
    "${CODEX_HOME:-$HOME/.codex}"/*) printf codex ;;
    "${CLAUDE_CONFIG_DIR:-$HOME/.claude}"/*) printf claude ;;
    *) [ -z "${CLAUDE_PROJECT_DIR:-}" ] || printf claude ;;
  esac
}

# Only a known mismatch skips the sweep nudge and Stop block.
ph_lead_harness_matches() {
  local lead harness
  lead="$(ph_cfg LEAD_HARNESS any)"
  case "$lead" in claude|codex) ;; *) return 0 ;; esac
  harness="$(ph_harness)"
  [ -z "$harness" ] || [ "$harness" = "$lead" ]
}

# ph_ledger_table [file] → the Active and Done tables, one record per header or data row, fields separated by \x1f:
#   <line number> <active|done> <head|row> <cell>…
# Every reader and editor of the ledger goes through this. A row is a header when a separator row (dashes) follows it
# or when it's the first table row in its section, so blank lines inside a table and several tables in one section are
# fine. An escaped pipe (\|) stays inside its cell.
ph_ledger_table() {
  local f="${1:-$PH_ROOT/$(ph_ledger)}"
  [ -f "$f" ] || return 0
  awk '
    function trim(s) { gsub(/^[ \t]+|[ \t\r]+$/, "", s); return s }
    function cells(l, c,   m, i) {
      sub(/^[ \t]*\|/, "", l); gsub(/\\\|/, "\001", l); sub(/\|[ \t\r]*$/, "", l)
      m = split(l, c, "|")
      for (i = 1; i <= m; i++) { c[i] = trim(c[i]); gsub(/\001/, "\\|", c[i]) }
      return m
    }
    function isdiv(c, m,   i) { for (i = 1; i <= m; i++) if (c[i] !~ /^:?-+:?$/) return 0; return 1 }
    function isblank(c, m,   i) { for (i = 1; i <= m; i++) if (c[i] !~ /^[ \t:-]*$/) return 0; return 1 }
    function emit(kind,   i) {
      printf "%d\037%s\037%s", at, sec, kind
      for (i = 1; i <= n; i++) printf "\037%s", row[i]
      print ""; have = 0; headed = 1
    }
    function flush() {
      if (have && !isblank(row, n)) emit(headed ? "row" : "head")
      have = 0
    }
    /^##[ \t]/ {
      flush(); h = tolower($0); headed = 0
      sec = (h ~ /^##[ \t]+active([^a-z]|$)/) ? "active" : (h ~ /^##[ \t]+done([^a-z]|$)/) ? "done" : ""
      next
    }
    !sec { next }
    /^[ \t]*\|/ {
      m = cells($0, next_row)
      if (have && m == n && isdiv(next_row, m)) { emit("head"); next }
      flush(); n = m; at = NR; have = 1
      for (i = 1; i <= m; i++) row[i] = next_row[i]
      next
    }
    { flush() }
    END { flush() }
  ' "$f" 2>/dev/null
}

# ph_ledger_needs_lead [outside PR refs] → one line per Active row that needs the lead: "K (status): waiting"
ph_ledger_needs_lead() {
  ph_ledger_table | awk -F'\037' -v outside="${1:-}" '
    BEGIN {
      split(outside, refs, "\n")
      for (i in refs) skip[refs[i]] = 1
    }
    function outside_only(cell, ref, found) {
      while (match(cell, /(#|\/pull\/)[0-9]+([^0-9A-Za-z_]|$)/)) {
        ref = substr(cell, RSTART, RLENGTH)
        cell = substr(cell, RSTART + RLENGTH - 1)
        sub(/^\/pull\//, "#", ref)
        sub(/[^0-9]$/, "", ref)
        if (!(ref in skip)) return 0
        found = 1
      }
      return found
    }
    $2 != "active" { next }
    $3 == "head" {
      ki = si = wi = pi = 0
      for (i = 4; i <= NF; i++) {
        h = tolower($i)
        if (h == "k" || h == "id") ki = i
        else if (h == "status") si = i
        else if (h == "waiting on") wi = i
        else if (h == "pr") pi = i
      }
      next
    }
    !si { next }
    outside != "" && pi && outside_only($pi) { next }
    {
      k = ki ? $ki : "?"
      st = tolower($si); sub(/[ \t].*/, "", st)
      w = wi ? $wi : ""
      if (k == "" && st == "") next
      if (st == "blocked" || st == "parked") next
      empty = (w == "" || w == "-" || w == "—" || w == "–")
      if (tolower(w) ~ /^lead/) need = 1
      else if (empty && st ~ /^(dispatched|in-review|changes-requested|ready|merged)$/) need = 1
      else need = 0
      if (need) printf "%s (%s): %s\n", k, st, (empty ? "no Waiting on recorded" : w)
    }
  ' 2>/dev/null
}

# ph_ledger_pr_refs → PR cells from Active and Done, plus task keys from Active.
ph_ledger_pr_refs() {
  ph_ledger_table | awk -F'\037' '
    $3 == "head" {
      pi = ki = 0
      for (i = 4; i <= NF; i++) {
        h = tolower($i)
        if (h == "pr") pi = i
        else if ($2 == "active" && (h == "k" || h == "id")) ki = i
      }
      next
    }
    pi { print "pr:" $pi }
    ki && $ki != "" { print "key:" $ki }
  ' 2>/dev/null
}

# ph_open_prs → PH_OPEN_PRS (cached JSON list), PH_PR_WARNING (a one-line diagnostic).
# shellcheck disable=SC2034
ph_open_prs() {
  PH_OPEN_PRS="" PH_PR_WARNING=""
  [ "$(ph_cfg SWEEP_PRS true)" = false ] && return 0
  command -v gh >/dev/null 2>&1 || return 0
  local limit=250 cache="$PH_COMMON/ph-orch-prs.v2.json" ttl="${PH_ORCH_PR_CACHE_TTL:-300}" json="" age err count
  if [ -f "$cache" ]; then
    age=$(( $(date +%s) - $(stat -c %Y "$cache" 2>/dev/null || echo 0) ))
    [ "$age" -lt "$ttl" ] && json="$(cat "$cache" 2>/dev/null)"
  fi
  if ! count="$(jq -er 'arrays | select(all(.[]; has("headRefName") and has("isCrossRepository"))) | length' <<< "$json" 2>/dev/null)"; then
    err="$(mktemp)" || return 0
    if ! json="$(cd "$PH_ROOT" && timeout 3 gh pr list --state open --json number,headRefName,title,isCrossRepository --limit "$limit" 2>"$err")"; then
      if grep -q '^Unknown JSON field:' "$err"; then PH_PR_WARNING="ph-orch: open PRs couldn't be checked. Update gh."; fi
      rm -f "$err"
      return 0
    fi
    rm -f "$err"
    count="$(jq -er 'arrays | length' <<< "$json" 2>/dev/null)" || return 0
    printf '%s' "$json" > "$cache.tmp.$$" 2>/dev/null && mv -f "$cache.tmp.$$" "$cache" 2>/dev/null
  fi
  if [ "$count" -ge "$limit" ]; then PH_PR_WARNING="ph-orch: the open PR list may be incomplete (reached $limit PRs)."; fi
  PH_OPEN_PRS="$json"
}

# ph_outside_prs (stdin: open PRs) → "#n" for each outside PR
ph_outside_prs() {
  jq -r '.[] | objects | select(.isCrossRepository != false and (.number | type == "number")) | "#\(.number)"' 2>/dev/null
}

# ph_untracked_prs (stdin: open PRs) → "#n<TAB>title" for same-repo PRs with no matching ledger PR number or Active task key
ph_untracked_prs() {
  local ledger n head t
  ledger="$(ph_ledger_pr_refs)"
  jq -r '.[] | objects | select(.isCrossRepository == false) | "\(.number)\t\(.headRefName // "-")\t\(.title)"' 2>/dev/null |
    while IFS=$'\t' read -r n head t; do
      [ -n "$n" ] || continue
      if printf '%s\n' "$ledger" | grep -qE "^pr:.*(#${n}|/pull/${n})([^0-9A-Za-z_]|$)" 2>/dev/null; then continue; fi
      if [[ "$head" =~ ^orch/(([0-9]{4})(-t[0-9]+)?)-[^/]+$ ]] &&
        printf '%s\n' "$ledger" | grep -qxF -e "key:${BASH_REMATCH[1]}" -e "key:${BASH_REMATCH[2]}"; then continue; fi
      printf '#%s\t%s\n' "$n" "$t"
    done
}

# ph_lead_writable <path> <base dir> → 0 if the lead may write it
ph_lead_writable() {
  local p="$1" base="$2" root rel g
  case "$p" in
    /*) ;;
    "~"|"~/"*) p="$HOME${p#\~}" ;;
    *) p="$base/$p" ;;
  esac
  p="$(realpath -m "$p" 2>/dev/null || printf '%s' "$p")"
  root="$(realpath -m "$PH_ROOT" 2>/dev/null || printf '%s' "$PH_ROOT")"
  case "$p" in
    "$root"/*) rel="${p#"$root"/}" ;;
    *) return 0 ;;   # outside the repo (scratchpad, memory, …)
  esac
  _ph_rel_writable "$rel"
}

# _ph_rel_writable <normalised repo-relative path> → 0 if the lead may write it (no subprocesses
# after the first call, so it's cheap to run over many paths)
_ph_rel_writable() {
  local rel="$1" g
  case "$rel" in
    .ph-orch.json|AGENTS.md|CLAUDE.md|GEMINI.md|.gitignore|.git/*|.claude/settings.json|.codex/config.toml|.claude/agents/orch-implementer.md|.claude/agents/orch-reviewer.md) return 0 ;;
  esac
  if [ -z "${_PH_LW_INIT:-}" ]; then   # look the config up once per hook run
    _PH_LW_INIT=1; _PH_LW_LEDGER="$(ph_ledger)"; _PH_LW_ARCHIVE="$(ph_ledger_archive)"; _PH_LW_DOCS="$(ph_docs)"; _PH_LW_DEC="$(ph_decisions)"
    mapfile -t _PH_LW_GLOBS < <(jq -r '.LEAD_PATHS[]? // empty' "$PH_CFG" 2>/dev/null)
  fi
  case "$rel" in "$_PH_LW_LEDGER"|"$_PH_LW_ARCHIVE") return 0 ;; esac
  case "$rel" in "$_PH_LW_DOCS"/*|"$_PH_LW_DEC"/*) return 0 ;; esac
  for g in "${_PH_LW_GLOBS[@]}"; do
    [ -n "$g" ] || continue
    # shellcheck disable=SC2254
    case "$rel" in $g) return 0 ;; esac
  done
  return 1
}

# ph_rel <path> <base> → repo-relative display form
ph_rel() {
  local p="$1"; case "$p" in /*) ;; *) p="$2/$p" ;; esac
  p="$(realpath -m "$p" 2>/dev/null || printf '%s' "$p")"
  printf '%s' "${p#"$(realpath -m "$PH_ROOT")"/}"
}

# ph_code_only (stdin: repo-relative paths) → the ones the lead may not write, sorted, unique
ph_code_only() {
  local p
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    _ph_rel_writable "$p" || printf '%s\n' "$p"   # git emits normalised root-relative paths
  done | sort -u
}

# ph_remote_main → "<REMOTE>/<MAIN>" when that remote-tracking ref exists, else nothing
ph_remote_main() {
  local r m
  r="$(ph_cfg REMOTE origin)"; m="$(ph_cfg MAIN_BRANCH main)"
  git -C "$PH_ROOT" rev-parse -q --verify "refs/remotes/$r/$m" >/dev/null 2>&1 && printf '%s/%s' "$r" "$m"
}

# ph_bad_unpushed → non-lead paths touched by local commits on MAIN that the remote doesn't have.
# Reads what git actually recorded, so it needs no parsing of the shell command that made them.
# -c also lists files a merge commit changed relative to every parent.
ph_bad_unpushed() {
  local ref; ref="$(ph_remote_main)"; [ -n "$ref" ] || return 0
  git -C "$PH_ROOT" -c core.quotepath=off log -c --no-renames --name-only --format= "$ref..HEAD" 2>/dev/null | ph_code_only
}

# ph_dirty_code → tracked non-lead paths with uncommitted changes (worktree or index)
ph_dirty_code() {
  if git -C "$PH_ROOT" rev-parse -q --verify HEAD >/dev/null 2>&1; then
    git -C "$PH_ROOT" -c core.quotepath=off diff --no-renames --name-only HEAD 2>/dev/null
    git -C "$PH_ROOT" -c core.quotepath=off diff --no-renames --cached --name-only 2>/dev/null
  else
    git -C "$PH_ROOT" -c core.quotepath=off ls-files --cached 2>/dev/null
  fi | ph_code_only
}

# ph_snapshot_file → per-session file holding the dirty-code snapshot taken before a shell call
ph_snapshot_file() {
  local sid; sid="$(ph_in .session_id)"; sid="$(printf '%s' "$sid" | tr -c 'A-Za-z0-9_.-' '_')"
  printf '%s/ph-orch-dirty.%s' "$PH_COMMON" "${sid:-default}"
}

# ph_is_shell_tool / ph_is_patch_tool: classify the current tool call
ph_is_patch_tool() { case "$(ph_in .tool_name | tr '[:upper:]' '[:lower:]')" in *apply_patch*|*applypatch*) return 0 ;; esac; return 1; }
ph_is_shell_tool() {
  case "$(ph_in .tool_name | tr '[:upper:]' '[:lower:]')" in edit|write|multiedit|notebookedit) return 1 ;; esac
  printf '%s' "$PH_INPUT" | jq -e '.tool_input.command != null' >/dev/null 2>&1
}

# ph_list <paths…> → "a, b, c (+N more)"
ph_list() {
  local n=$# s
  s="$(printf '%s, ' "${@:1:3}")"; s="${s%, }"
  [ "$n" -gt 3 ] && s="$s (+$((n - 3)) more)"
  printf '%s' "$s"
}

# --- lead scripts (orch-ledger, orch-gate, orch-merge, orch-cleanup) ---
# Each prints exactly one JSON object, whatever happens. The script defines fail <message>, which reports an error,
# and may define cli_cleanup, and cli_known, which prints what it has written so far as JSON members, each after a
# comma, without needing jq. PH_STEP says what it is doing, for messages about an interruption.
PH_TMP="" PH_REPORTED="" PH_CHILD="" PH_STEP=starting

ph_cli_start() {
  trap ph_cli_end EXIT
  trap ph_cli_signal INT TERM HUP
  PH_TMP="$(mktemp -d)" && PH_TMP="$(realpath "$PH_TMP")" || fail "can't create a temp folder"
}

# ph_cli_report <outcome> <exit code> <jq args…>: print the object the jq program builds, then exit.
# If it can't be built, a plain object with the outcome and cli_known still goes out.
ph_cli_report() {
  local outcome="$1" code="$2" out; shift 2
  trap '' INT TERM HUP
  if out="$(jq -cn "$@" 2>/dev/null)" && [ -n "$out" ]; then printf '%s\n' "$out"
  else _ph_cli_plain "$outcome" "the full report could not be built"; fi
  PH_REPORTED=1
  exit "$code"
}

_ph_cli_plain() { # <outcome> <error, without quotes>
  printf '{"outcome":"%s"%s,"error":"%s"}\n' "$1" "$(if declare -F cli_known >/dev/null; then cli_known; fi)" "$2"
}

ph_cli_signal() {
  [ -z "$PH_CHILD" ] || kill -TERM -- "-$PH_CHILD" 2>/dev/null
  fail "interrupted while $PH_STEP"
}

ph_cli_end() {
  local rc=$?
  trap '' INT TERM HUP
  [ -n "$PH_REPORTED" ] || { rc=1; _ph_cli_plain error "stopped unexpectedly while $PH_STEP"; }
  if declare -F cli_cleanup >/dev/null; then cli_cleanup; fi
  [ -z "$PH_TMP" ] || rm -rf "$PH_TMP"
  exit "$rc"
}

# ph_look <command…> → its exit status, with what it printed in GOT and its errors in $PH_TMP/err.
# The rule these scripts follow: a command that inspects something has its status checked before its output is used, so a
# failed inspection never reads as an empty answer. Look with this, or check the status of a redirect to a file.
ph_look() {
  GOT=""
  "$@" >"$PH_TMP/look" 2>"$PH_TMP/err" 8>&- || return $?   # in a trap handler, a bare return gives the status from before the trap
  GOT="$(<"$PH_TMP/look")"
}
ph_look_quiet() { ph_look "$@" && [ ! -s "$PH_TMP/err" ]; }   # the same for one that only warns about what it couldn't read
ph_is_oid() { [[ "$1" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; }
ph_look_oid() { ph_look "$@" && ph_is_oid "$GOT"; }   # the same for a command that must print one object id

# ph_look_hidden <dir> [path…] → 0 with GOT set to the tracked files there that git status can't see edits in
# (assume-unchanged, skip-worktree or unmerged), one per line; other statuses mean it couldn't tell. The flagged listing
# must match a plain one record for record, so one that is cut short doesn't pass.
ph_look_hidden() {
  local dir="$1" i hidden="" paths flagged; shift
  ph_look_quiet git -C "$dir" ls-files -- "$@" || return 1
  mapfile -t paths <<< "$GOT"
  ph_look_quiet git -C "$dir" ls-files -v -- "$@" || return 1
  mapfile -t flagged <<< "$GOT"
  GOT=""
  [ "${#paths[@]}" -eq "${#flagged[@]}" ] || return 1
  [ "${#paths[@]}" -gt 1 ] || [ -n "${paths[0]}${flagged[0]}" ] || return 0   # nothing tracked
  for i in "${!paths[@]}"; do
    [ -n "${paths[$i]}" ] && [ "${flagged[$i]:1}" = " ${paths[$i]}" ] || return 1
    [ "${flagged[$i]:0:1}" = H ] || hidden+="${hidden:+$'\n'}${paths[$i]}"
  done
  GOT="$hidden"
}

# ph_look_blob <oid> <file>: copy the blob to <file>; non-zero if it can't be read or what arrived isn't that blob
ph_look_blob() {
  git cat-file blob "$1" > "$2" 2>"$PH_TMP/err" && ph_look_oid git hash-object --stdin < "$2" && [ "$GOT" = "$1" ]
}

# ph_cli_checkout: ph_main_checkout for the lead scripts, with every read checked → PH_ROOT, PH_COMMON, MAIN, REMOTE
ph_cli_checkout() {
  WHY="run this in the lead's main checkout of a ph-orch repo, on its main branch"
  ph_look git rev-parse --show-toplevel && [[ "$GOT" == /* ]] && cd "$GOT" || return 1
  PH_ROOT="$GOT"
  ph_look git rev-parse --path-format=absolute --git-common-dir && [[ "$GOT" == /* ]] || return 1
  PH_COMMON="$GOT"
  ph_look git rev-parse --path-format=absolute --git-dir && [ "$GOT" = "$PH_COMMON" ] && [ -f .ph-orch.json ] || return 1
  cat .ph-orch.json > "$PH_TMP/config" && _ph_cli_config_valid || { WHY="can't read a valid .ph-orch.json"; return 1; }
  ph_cli_cfg MAIN_BRANCH main || return 1; MAIN="$GOT"
  ph_cli_cfg REMOTE origin || return 1; REMOTE="$GOT"
  WHY="run this on $MAIN, in the lead's main checkout"
  ph_look git symbolic-ref -q HEAD && [ "$GOT" = "refs/heads/$MAIN" ]
}
_ph_cli_config_valid() { ph_look jq -es 'length == 1 and (.[0] | type == "object")' "$PH_TMP/config"; }

# ph_cli_tracking <branch>: may git write its remote-tracking ref? 1 and WHY if that is symbolic, as git would write
# through it to another ref, or if it can't be inspected
ph_cli_tracking() {
  local ref="refs/remotes/$REMOTE/$1"
  git symbolic-ref -q "$ref" >/dev/null 2>&1
  case $? in
    1) return 0 ;;
    0) WHY="$ref is a symbolic ref, so updating it would change another ref; remove it first" ;;
    *) WHY="can't inspect $ref" ;;
  esac
  return 1
}

# _ph_cli_one_row <ref>: judge the output of the ls-remote that was just looked at. 0 and GOT, the commit, if it is
# exactly one line, "<commit><tab><ref>"; 3 if it is empty to the byte, so there is no such ref; 1 for anything else
_ph_cli_one_row() {
  local raw=""
  [ -r "$PH_TMP/look" ] && ! IFS= read -r -d '' raw < "$PH_TMP/look" || return 1   # every byte, and no NUL
  [ -n "$raw" ] || return 3
  GOT="${raw%%$'\t'*}"
  ph_is_oid "$GOT" && [ "$raw" = "$GOT"$'\t'"$1"$'\n' ]
}

# ph_cli_live <branch> → GOT, its tip on the remote right now; or 1 and WHY
ph_cli_live() {
  local ref="refs/heads/$1"
  WHY="can't read $1 on $REMOTE"
  ph_look git ls-remote "$REMOTE" "$ref" || { WHY+=": $(ph_said "$PH_TMP/err")"; return 1; }
  _ph_cli_one_row "$ref" || return 1
}

# ph_cli_fetch <branch> → GOT, its live tip, with the commit available here; or 1 and WHY. The answer never comes from
# the tracking ref, which another process may move. Call ph_cli_tracking first.
ph_cli_fetch() {
  local tip
  ph_cli_live "$1" || return 1
  tip="$GOT"
  WHY="can't fetch $1"
  ph_look git fetch -q --no-tags --refmap= "$REMOTE" "+refs/heads/$1:refs/remotes/$REMOTE/$1" &&
    ph_look_oid git rev-parse -q --verify "$tip^{commit}" && [ "$GOT" = "$tip" ] || { WHY+=": $(ph_said "$PH_TMP/err")"; return 1; }
}

# ph_cli_config <commit>: read .ph-orch.json as committed there. 1 and WHY if that fails, or if its main branch or
# remote aren't the MAIN and REMOTE in use. ph_cli_cfg then reads from it.
ph_cli_config() {
  WHY="can't read a valid .ph-orch.json at $1"
  ph_look_oid git rev-parse -q --verify "$1:.ph-orch.json" && ph_look_blob "$GOT" "$PH_TMP/config" && _ph_cli_config_valid || return 1
  ph_cli_cfg MAIN_BRANCH main && [ "$GOT" = "$MAIN" ] || { WHY="MAIN_BRANCH here is '$MAIN', but not in the committed .ph-orch.json"; return 1; }
  ph_cli_cfg REMOTE origin && [ "$GOT" = "$REMOTE" ] || { WHY="REMOTE here is '$REMOTE', but not in the committed .ph-orch.json"; return 1; }
}
# ph_cli_cfg <KEY> [default] → GOT, from the config read last; 1 and WHY if it can't be read or isn't a string
ph_cli_cfg() {
  WHY="$1 in .ph-orch.json can't be read as a string"
  ph_look jq -r --arg k "$1" '.[$k] | if . == null then "" elif type == "string" then . else error("not a string") end' "$PH_TMP/config" || return 1
  GOT="${GOT:-${2:-}}"
}

# ph_cli_pr <number>: read the PR → URL, STATE, DRAFT, FORK, BRANCH, PR_HEAD, PR_BASE, MERGEABLE, MERGE_STATE, MERGED_AS; or
# 1 with the reason in $PH_TMP/err
ph_cli_pr() {
  ph_look gh pr view "$1" --json number,url,state,isDraft,isCrossRepository,headRefName,headRefOid,baseRefName,mergeable,mergeStateStatus,mergeCommit || return 1
  echo "unexpected output from gh pr view" > "$PH_TMP/said"
  ph_look jq -ers --argjson n "$1" '
    def text: type == "string" and . != "" and (test("[[:cntrl:]]") | not);
    select(length == 1) | .[0] |
    select(.number == $n and all(.url, .headRefName, .baseRefName; text) and (.headRefOid | text and test("^[0-9a-f]{40}$"))
      and (.state | IN("OPEN", "CLOSED", "MERGED")) and (.isDraft | type == "boolean")
      and all(.mergeable, .mergeStateStatus; . == null or type == "string")
      and (.mergeCommit | . == null or (type == "object" and (.oid | text)))) |
    [.url, .state, (.isDraft | tostring), ((.isCrossRepository != false) | tostring), .headRefName, .headRefOid, .baseRefName,
      .mergeable // "", .mergeStateStatus // "", .mergeCommit.oid // ""] | join("\u001f")' <<< "$GOT" ||
    { mv "$PH_TMP/said" "$PH_TMP/err"; return 1; }
  # shellcheck disable=SC2034
  IFS=$'\x1f' read -r URL STATE DRAFT FORK BRANCH PR_HEAD PR_BASE MERGEABLE MERGE_STATE MERGED_AS <<< "$GOT"
}

# ph_cli_checks <PR> → $PH_TMP/checks, a validated array; or 1 and WHY. gh exits 0 with any checks when asked for JSON,
# but documents 1 for failed and 8 for pending ones. An exit status its output doesn't explain is an error.
ph_cli_checks() {
  local rc
  gh pr checks "$1" --json name,bucket,link,workflow >"$PH_TMP/checks" 2>"$PH_TMP/err"; rc=$?
  if [ "$rc" -eq 1 ] && [ ! -s "$PH_TMP/checks" ] && [[ "$(ph_said "$PH_TMP/err")" == "no checks reported on "* ]]; then
    echo '[]' > "$PH_TMP/checks"; rc=0
  fi
  [ -s "$PH_TMP/checks" ] || { WHY="can't read the checks (gh exit $rc): $(ph_said "$PH_TMP/err")"; return 1; }
  ph_look jq -es --argjson rc "$rc" '
    length == 1 and (.[0] | type == "array"
      and all(.[]; type == "object" and (.name | type == "string" and . != "") and all(.link, .workflow; . == null or type == "string")
        and (.bucket | IN("pass", "fail", "cancel", "pending", "skipping")))
      and ($rc == 0 or ($rc == 1 and any(.[]; .bucket | IN("fail", "cancel", "pending"))) or ($rc == 8 and any(.[]; .bucket == "pending"))))
    ' "$PH_TMP/checks" || { WHY="gh pr checks exited $rc with output that doesn't match: $(head -c 300 "$PH_TMP/checks" | tr -d '\000')"; return 1; }
}

# ph_cli_judge_checks <REQUIRED_CHECKS as JSON> → GOT, the verdict on $PH_TMP/checks (checks-failed, checks-pending,
# checks-missing or ok), with the evidence in $PH_TMP/verdict
ph_cli_judge_checks() {
  jq -c --argjson names "$1" '
    . as $all |
    def short: {name,workflow,link};
    [$all[] | select(.bucket == "fail" or .bucket == "cancel") | short] as $failed |
    [$all[] | select(.bucket == "pending") | short] as $pending |
    [$all[] | select(.bucket == "skipping") | short] as $skipped |
    (if $names == null then (if $all == [] then ["(no checks reported)"] else [$skipped[].name] end)
     else [$names[] | . as $n | select([$all[] | select(.name == $n) | .bucket == "pass"] | (length > 0 and all) | not)] end) as $missing |
    {outcome: (if $failed != [] then "checks-failed" elif $pending != [] then "checks-pending" elif $missing != [] then "checks-missing" else "ok" end),
     evidence: ({failed:$failed,pending:$pending,skipped:$skipped,missing:$missing} | map_values(select(. != [])) + {requiredChecks:$names})}
  ' "$PH_TMP/checks" > "$PH_TMP/verdict" 2>/dev/null && ph_look jq -er '.outcome' "$PH_TMP/verdict"
}

# ph_gate_settings (stdin: .ph-orch.json) → {"parsed":{…},"invalid":[…]}, the gate settings as docs/plans/kit-v14.md
# defines them. A key that is present but invalid parses to null and is listed. hooks/gate-settings.sh compares the
# same values.
ph_gate_settings() {
  jq -ec '
    def whole: if type == "string" and test("^[0-9]{1,9}$") then tonumber elif type == "number" and . >= 0 and . == floor then . else null end;
    def oneof($words): if type == "string" and IN($words[]) then . else null end;
    def list(f): if type == "array" then map(f) | if any(. == null) then null else . end else null end;
    def name: if type == "string" and . != "" then . else null end;
    def key($k; $default; f): if has($k) then (.[$k] | f) as $p | {parsed:{($k):$p}} + (if $p == null then {invalid:$k} else {} end)
      else {parsed:{($k):$default}} end;
    def text($k): .[$k] as $v | if $v == null or $v == "" then {parsed:{($k):null}} else key($k; null; name) end;
    if type != "object" then error("not an object") else . end |
    [key("AUTO_MERGE"; "off"; oneof(["off", "small", "policy"])),
     key("AUTO_MERGE_MAX_LINES"; 50; whole | if . == null then . else [., 250] | min end),
     key("AUTO_MERGE_STAGE"; "shadow"; oneof(["shadow", "first", "full"])),
     key("AUTO_MERGE_RESUMED"; []; list(whole)),
     key("MERGE_DEPLOYS"; "unknown"; oneof(["no", "yes", "unknown"])),
     key("PROTECTED_PATHS"; []; list(name)), text("VERIFY_CONFIRMED"), text("VERIFY_CMD"),
     if .REQUIRED_CHECKS == null then {parsed:{REQUIRED_CHECKS:null}} else key("REQUIRED_CHECKS"; null; list(name)) end] |
    {parsed:(map(.parsed) | add), invalid:map(.invalid // empty)}'
}

# ph_said <file> → the end of a command's output, short enough to pass as an argument
ph_said() { tail -c 2000 "$1" 2>/dev/null | tr -d '\000'; }

# --- removing finished worktrees and branches (orch-merge, orch-cleanup) ---
# Nothing is removed unless every fact it depends on was read and understood. The three ph_cli_drop_ functions return 0
# if the thing is gone because of them, 3 if it didn't exist, and otherwise 1, with the reason in WHY.
SAFE=() SAFE_NAME=""   # the script sets these: the commits that keep the work reachable, and how to call them
PH_LOCKS=()   # the lock files held in a worktree
PH_GOING=()   # the removal under way: worktree <path> <its git folder>, branch <name> or remote <name>

# ph_cli_lock: take the one cleanup lock of this repository and hold it until the script exits; 1 and WHY if that takes
# too long. Take it before any proof is read and before any lock in a worktree, so that no other run can remove what this
# one relies on. Commands that can leave a process behind (a credential helper, git gc) get 8>&-, or that would hold it.
ph_cli_lock() {
  WHY="can't take the cleanup lock: flock is not installed"
  command -v flock >/dev/null 2>&1 || return 1
  WHY="can't open the cleanup lock"
  { exec 8>> "$PH_COMMON/ph-orch-cleanup.lock"; } 2>/dev/null || return 1
  WHY="another orch-cleanup or orch-merge run holds the cleanup lock; run this again"
  flock -w "${PH_ORCH_LOCK_WAIT:-30}" 8 2>/dev/null
}

# ph_cli_contained <commit>: is it part of a commit in SAFE? If not, or if git can't tell, 1 and WHY
ph_cli_contained() {
  local c
  WHY="has commits beyond $SAFE_NAME ($1)"
  for c in ${SAFE[@]+"${SAFE[@]}"}; do
    git merge-base --is-ancestor "$1" "$c" 2>/dev/null
    case $? in 0) return 0 ;; 1) ;; *) WHY="can't be compared with $SAFE_NAME ($1)"; return 1 ;; esac
  done
  return 1
}

# _ph_cli_is_branch <name>: is it the full, well-formed name of a branch?
_ph_cli_is_branch() { [[ "$1" == refs/heads/?* && "$1" != *$'\n'* ]] && git check-ref-format "$1" 2>/dev/null; }

# ph_cli_worktrees → WT_PATHS and, at the same index, WT_BRANCHES (empty if detached or bare). 1 and WHY unless every
# registered worktree is listed and known to be on a branch, detached at a commit or bare: one that isn't could be on
# any branch. Git lists a worktree whose HEAD it can't read with exit 0 and neither line, and leaves out one whose
# registration it can't read.
ph_cli_worktrees() {
  local rec="" line path branch dirs=() oid='([0-9a-f]{40}|[0-9a-f]{64})'
  local known=$'^worktree ([^\n]+)\n(bare|HEAD '"$oid"$'\n(branch refs/heads/([^\n]+)|detached))\n((locked|prunable)( [^\n]*)?\n)*$'
  WT_PATHS=() WT_BRANCHES=()
  WHY="can't list the worktrees"
  ph_look git worktree list --porcelain || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    if [ -n "$line" ]; then rec+="$line"$'\n'; continue; fi
    [[ "$rec" =~ $known ]] && [[ "${BASH_REMATCH[4]}" != detached || "${BASH_REMATCH[3]}" == *[1-9a-f]* ]] || break
    path="${BASH_REMATCH[1]}" branch="${BASH_REMATCH[5]}"
    [ -z "$branch" ] || _ph_cli_is_branch "refs/heads/$branch" || break
    WT_PATHS+=("$path"); WT_BRANCHES+=("$branch"); rec=""
  done < "$PH_TMP/look"
  [ -z "$rec" ] || { WHY="can't tell what is checked out in ${rec%%$'\n'*}, so every branch counts as in use"; return 1; }
  if [ -e "$PH_COMMON/worktrees" ]; then
    ph_look find "$PH_COMMON/worktrees/" -mindepth 1 -maxdepth 1 || return 1
    [ -z "$GOT" ] || mapfile -t dirs <<< "$GOT"
  fi
  [ "${#WT_PATHS[@]}" -eq $((${#dirs[@]} + 1)) ] ||
    { WHY="git lists ${#WT_PATHS[@]} worktrees but ${#dirs[@]} are registered besides the main one, so every branch counts as in use"; return 1; }
}

# _ph_cli_busy <git folder> → BUSY, the full names of the branches a rebase or bisect there is using; or 1 and WHY if a
# record of one can't be read or doesn't have the shape git gives it
_ph_cli_busy() {
  local op i lines
  BUSY=()
  for op in "$1/rebase-merge" "$1/rebase-apply"; do
    [ -e "$op" ] || continue
    WHY="can't tell what is being rebased in $1"
    ph_look ls -A "$op" || return 1
    if [ ! -e "$op/head-name" ] && [ -e "$op/applying" ]; then continue; fi   # git am, which is on a listed branch
    ph_look cat "$op/head-name" || return 1
    if [ "$GOT" != "detached HEAD" ]; then _ph_cli_is_branch "$GOT" || return 1; BUSY+=("$GOT"); fi
    [ -s "$op/update-refs" ] || continue
    ph_look cat "$op/update-refs" || return 1
    mapfile -t lines <<< "$GOT"   # for each branch: its name, its old and its new commit
    [ $((${#lines[@]} % 3)) -eq 0 ] || return 1
    for ((i = 0; i < ${#lines[@]}; i += 3)); do
      _ph_cli_is_branch "${lines[$i]}" && ph_is_oid "${lines[$((i + 1))]}" && ph_is_oid "${lines[$((i + 2))]}" || return 1
      BUSY+=("${lines[$i]}")
    done
  done
  [ -e "$1/BISECT_START" ] || return 0
  WHY="can't tell what is being bisected in $1"
  ph_look cat "$1/BISECT_START" || return 1
  ph_is_oid "$GOT" || { GOT="refs/heads/${GOT#refs/heads/}"; _ph_cli_is_branch "$GOT" || return 1; BUSY+=("$GOT"); }
}

# ph_cli_in_use <branch>: 0 and WHY if a worktree has it checked out or is rebasing or bisecting it, or if that can't be
# read
ph_cli_in_use() {
  local b dir used=()
  ph_cli_worktrees || return 0
  for b in "${WT_BRANCHES[@]}"; do used+=("refs/heads/$b"); done
  for dir in "$PH_COMMON" "$PH_COMMON"/worktrees/*; do
    _ph_cli_busy "$dir" || return 0
    used+=(${BUSY[@]+"${BUSY[@]}"})
  done
  WHY="in use in a worktree"
  for b in "${used[@]}"; do [ "$b" != "refs/heads/$1" ] || return 0; done
  return 1
}

# _ph_cli_head <dir> → GOT, "<commit> <branch>", with an empty branch if HEAD is detached
_ph_cli_head() {
  local oid
  ph_look_oid git -C "$1" rev-parse -q --verify HEAD || return 1
  oid="$GOT"
  ph_look git -C "$1" symbolic-ref -q HEAD
  case $? in 0) [[ "$GOT" == refs/heads/?* ]] || return 1 ;; 1) GOT="" ;; *) return 1 ;; esac
  GOT="$oid ${GOT#refs/heads/}"
}

# ph_cli_drop_worktree <path> <check>: remove a linked worktree with nothing unsaved in it and its HEAD in SAFE. <check>
# is the script's own test. It reads WT_BRANCH (empty if detached) and WT_LOG, HEAD's reflog messages, newest first, and
# returns 1 with WHY to keep the worktree.
# From inspection to removal it holds the locks git itself takes to stage, commit or switch there, so neither git nor
# another run of these scripts can change what was inspected.
ph_cli_drop_worktree() {
  local path dir lock head i said at="" unread="can't be inspected"
  [ -e "$1" ] || { WHY="$unread: there is no such folder"; return 1; }
  WHY="$unread"
  ph_look realpath -e "$1" || return 1; path="$GOT"
  ph_look git -C "$path" rev-parse --show-toplevel && [ "$GOT" = "$path" ] || return 1
  ph_look realpath -e "$PH_COMMON" || return 1; dir="$GOT/worktrees"
  ph_look git -C "$path" rev-parse --absolute-git-dir || return 1
  [[ "$GOT" == "$dir"/* ]] || { WHY="isn't a linked worktree of this repo"; return 1; }
  dir="$GOT"
  for lock in "$dir/index.lock" "$dir/HEAD.lock"; do
    (set -C; : > "$lock") 2>/dev/null || { WHY="in use: ${lock##*/} exists"; return 1; }
    PH_LOCKS+=("$lock")
  done
  ph_cli_worktrees || return 1
  WHY="$unread"
  _ph_cli_head "$path" || return 1
  head="$GOT" WT_BRANCH="${GOT#* }"
  for i in "${!WT_PATHS[@]}"; do
    [ "${WT_PATHS[$i]}" != "$path" ] || at="$i"
    [[ "${WT_PATHS[$i]}" != "$path"/* ]] || { WHY="has another worktree inside it: ${WT_PATHS[$i]}"; return 1; }
  done
  [ -n "$at" ] && [ "${WT_BRANCHES[$at]}" = "$WT_BRANCH" ] || return 1
  ph_look git -C "$path" reflog show --format=%gs HEAD || return 1
  mapfile -t WT_LOG <<< "$GOT"
  "$2" || return 1
  for i in rebase-merge rebase-apply sequencer BISECT_START MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
    [ ! -e "$dir/$i" ] || { WHY="is in the middle of a rebase, merge, bisect or similar ($i exists)"; return 1; }
  done
  ph_cli_contained "${head% *}" || return 1
  WHY="$unread"
  ph_look_quiet git -C "$path" status --porcelain --untracked-files=normal --ignore-submodules=none || return 1
  [ -z "$GOT" ] || { WHY="has uncommitted or untracked files: ${GOT:0:300}"; return 1; }
  ph_look_hidden "$path" || return 1
  [ -z "$GOT" ] || { WHY="has files hidden from git status (assume-unchanged or skip-worktree): ${GOT:0:300}"; return 1; }
  _ph_cli_head "$path" || return 1
  [ "$GOT" = "$head" ] || { WHY="changed while it was inspected"; return 1; }
  # no --force: git checks for modified and untracked files again itself
  PH_GOING=(worktree "$path" "$dir")
  if ! git -c status.showUntrackedFiles=normal worktree remove "$path" >/dev/null 2>"$PH_TMP/err"; then
    said="$(ph_said "$PH_TMP/err")"; said="${said:-git worktree remove failed}"
    ph_cli_went
    case $? in 0) ;; 1) WHY="$said"; return 1 ;; *) WHY+=": $said"; return 1 ;; esac
  fi
  PH_LOCKS=()   # they went with it
}
ph_cli_unlock() { [ "${#PH_LOCKS[@]}" -eq 0 ] || rm -f "${PH_LOCKS[@]}"; PH_LOCKS=(); }

# ph_cli_went → 0 if what PH_GOING names is gone, 1 if it is still there, 2 and WHY if only part of it is or if git can't
# tell. For a removal that failed or was interrupted: it may have done its work all the same.
ph_cli_went() {
  local rc
  case "${PH_GOING[0]}" in
    worktree)
      if [ -e "${PH_GOING[1]}" ] && [ -e "${PH_GOING[2]}" ]; then return 1; fi
      if [ -e "${PH_GOING[1]}" ] || [ -e "${PH_GOING[2]}" ]; then WHY="was removed only in part"; return 2; fi
      return 0 ;;
    branch) _ph_cli_tip "refs/heads/${PH_GOING[1]}"; rc=$? ;;
    remote) _ph_cli_remote_tip "${PH_GOING[1]}"; rc=$? ;;
  esac
  case $rc in 3) return 0 ;; 0) return 1 ;; *) WHY="can't tell whether it was removed"; return 2 ;; esac
}

# _ph_cli_tip <ref> → 0 and GOT, the commit it points at; 3 and WHY if there is no such ref; 1 if that can't be read
_ph_cli_tip() {
  local ref oid tip=""
  ph_look_quiet git for-each-ref --format='%(refname) %(objectname)' "$1" || return 1   # it only warns about a broken ref
  while read -r ref oid; do [ "$ref" != "$1" ] || tip+="$oid"; done <<< "$GOT"   # it also lists the refs below that name
  [ -n "$tip" ] || { WHY="doesn't exist"; return 3; }
  GOT="$tip"; ph_is_oid "$tip"
}

# ph_cli_drop_branch <name>: delete a local branch that is in SAFE and not in use, at the tip that was inspected
ph_cli_drop_branch() {
  local ref="refs/heads/$1" tip said
  WHY="can't be inspected"
  git symbolic-ref -q "$ref" >/dev/null 2>&1
  case $? in 0) WHY="is a symbolic ref"; return 1 ;; 1) ;; *) return 1 ;; esac
  _ph_cli_tip "$ref" || return
  tip="$GOT"
  ! ph_cli_in_use "$1" && ph_cli_contained "$tip" || return 1
  PH_GOING=(branch "$1")
  if ! git update-ref --no-deref -d "$ref" "$tip" 2>"$PH_TMP/err"; then
    said="$(ph_said "$PH_TMP/err")"
    ph_cli_went || { WHY="${said:-git update-ref failed}"; return 1; }
  fi
  git config --remove-section "branch.$1" 2>/dev/null || :   # it may have none
}

# _ph_cli_remote_tip <branch> → the same as _ph_cli_tip, for a branch on the remote. A symbolic ref is given a second
# line there, and counts as unreadable: deleting it would delete the branch it points at.
_ph_cli_remote_tip() {
  local ref="refs/heads/$1"
  WHY="can't be inspected"
  ph_look git -c protocol.version=2 ls-remote --symref "$REMOTE" "$ref" || { WHY+=": $(ph_said "$PH_TMP/err")"; return 1; }
  [[ "$GOT" != "ref: "* ]] || { WHY="is a symbolic ref on $REMOTE"; return 1; }
  _ph_cli_one_row "$ref"
  case $? in 0) return 0 ;; 3) WHY="doesn't exist"; return 3 ;; *) return 1 ;; esac
}

# ph_cli_drop_remote_branch <name>: the same for a branch on the remote, where the lease makes the remote compare the
# tip. The script has to know that SAFE is merged: nothing here checks what else keeps it. The branch may be in use in a
# worktree, but not while there is one that can't be identified. 3 (the remote answered, and has no such branch) goes in
# the report's "absent", not in "kept": there is nothing to look at. The push also deletes the local ref that the
# remote's fetch mapping gives the branch, whatever that ref holds.
ph_cli_drop_remote_branch() {
  local ref="refs/heads/$1" url tip said
  _ph_cli_remote_tip "$1" || return
  tip="$GOT"
  WHY="can't tell where $REMOTE pushes to"
  ph_look git remote get-url "$REMOTE" && [ -n "$GOT" ] || return 1
  url="$GOT"
  ph_look git remote get-url --push --all "$REMOTE" || return 1
  [ "$GOT" = "$url" ] || { WHY="$REMOTE doesn't push to exactly the one repository it fetches from"; return 1; }
  ph_cli_worktrees && ph_cli_contained "$tip" && ph_cli_tracking "$1" || return 1
  PH_GOING=(remote "$1")
  if ! git push -q --no-follow-tags --force-with-lease="$ref:$tip" "$REMOTE" ":$ref" >/dev/null 2>"$PH_TMP/err" 8>&-; then
    said="$(ph_said "$PH_TMP/err")"
    ph_cli_went || { WHY="${said:-the push to delete it failed}"; return 1; }
  fi
}
