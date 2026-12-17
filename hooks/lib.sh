# shellcheck shell=bash
# Shared helpers for ph-orch hooks (Claude Code + Codex). Sourced, never executed.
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

# ph_lead_context: cd to the hook's cwd and return 0 only in the guarded checkout:
# configured repo, main checkout (not a linked worktree), on MAIN_BRANCH, guard not disabled.
# Sets PH_ROOT, PH_COMMON, PH_CFG.
ph_lead_context() {
  [ "${PH_ORCH_GUARD:-1}" = 0 ] && return 1
  command -v jq >/dev/null 2>&1 || return 1
  local cwd gd main
  cwd="$(ph_in .cwd)"
  cd "${cwd:-$PWD}" 2>/dev/null || return 1
  PH_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || return 1
  [ -f "$PH_ROOT/.ph-orch.json" ] || return 1
  PH_CFG="$PH_ROOT/.ph-orch.json"
  gd="$(git rev-parse --path-format=absolute --git-dir 2>/dev/null)" || return 1
  PH_COMMON="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  [ "$gd" = "$PH_COMMON" ] || return 1
  [ -e "$PH_COMMON/ph-orch-noguard" ] && return 1
  main="$(ph_cfg MAIN_BRANCH main)"
  [ "$(git branch --show-current 2>/dev/null)" = "$main" ] || return 1
  return 0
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

# ph_ledger_needs_lead → one line per Active row that needs the lead: "K (status): waiting"
ph_ledger_needs_lead() {
  local f="$PH_ROOT/$(ph_ledger)"
  [ -f "$f" ] || return 0
  awk '
    function trim(s) { gsub(/^[ \t]+|[ \t\r]+$/, "", s); return s }
    /^##[ \t]/ { active = ($0 ~ /^##[ \t]+Active[ \t]*$/); hdr = 0; next }
    !active { next }
    /^[ \t]*\|/ {
      line = $0; sub(/^[ \t]*\|/, "", line); sub(/\|[ \t\r]*$/, "", line)
      n = split(line, c, "|")
      if (!hdr) {
        hdr = 1; ki = si = wi = 0
        for (i = 1; i <= n; i++) {
          h = tolower(trim(c[i]))
          if (h == "k" || h == "id") ki = i
          else if (h == "status") si = i
          else if (h == "waiting on") wi = i
        }
        next
      }
      if (line ~ /^[ \t:|-]*$/) next
      if (!si) next
      k = ki ? trim(c[ki]) : "?"
      st = tolower(trim(c[si])); sub(/[ \t].*/, "", st)
      w = wi ? trim(c[wi]) : ""
      if (k == "" && st == "") next
      if (st == "blocked" || st == "parked") next
      wl = tolower(w)
      empty = (w == "" || w == "-" || w == "—" || w == "–")
      if (wl ~ /^lead/) need = 1
      else if (empty && st ~ /^(dispatched|in-review|changes-requested|ready|merged)$/) need = 1
      else need = 0
      if (need) printf "%s (%s): %s\n", k, st, (empty ? "no Waiting on recorded" : w)
    }
  ' "$f" 2>/dev/null
}

# ph_ledger_pr_refs → PR cells from Active and Done, plus task keys from Active.
# A row is a header when a separator row (dashes) follows it, so blank lines inside a table (or several tables in one
# section) are fine; a prose line ends the current table.
ph_ledger_pr_refs() {
  local f="$PH_ROOT/$(ph_ledger)"
  [ -f "$f" ] || return 0
  awk '
    function trim(s) { gsub(/^[ \t]+|[ \t\r]+$/, "", s); return s }
    function isdiv(l, nh,   d, n, i) { n = split(l, d, "|"); if (n != nh) return 0
      for (i = 1; i <= n; i++) if (d[i] !~ /^[ \t]*:?-+:?[ \t\r]*$/) return 0
      return 1 }
    function flush() {
      if (have && (pi || ki)) {
        split(buf, c, "|")
        if (pi) print "pr:" trim(c[pi])
        if (ki && trim(c[ki]) != "") print "key:" trim(c[ki])
      }
      have = 0
    }
    /^##[ \t]/ {
      flush(); h = tolower($0); sec = (h ~ /^##[ \t]+(active|done)/)
      active = (h ~ /^##[ \t]+active[ \t\r]*$/); pi = ki = 0; next
    }
    !sec { next }
    /^[ \t]*\|/ {
      line = $0; sub(/^[ \t]*\|/, "", line); sub(/\|[ \t\r]*$/, "", line)
      if (have && isdiv(line, n = split(buf, c, "|"))) {
        pi = ki = 0
        for (i = 1; i <= n; i++) {
          h = tolower(trim(c[i]))
          if (h == "pr") pi = i
          else if (active && (h == "k" || h == "id")) ki = i
        }
        have = 0; next
      }
      flush(); buf = line; have = 1; next
    }
    /^[ \t\r]*$/ { next }
    { flush(); pi = ki = 0 }
    END { flush() }
  ' "$f" 2>/dev/null
}

# ph_untracked_prs → "#n<TAB>title" for open PRs with no matching ledger PR number or Active task key
ph_untracked_prs() {
  [ "$(ph_cfg SWEEP_PRS true)" = false ] && return 0
  command -v gh >/dev/null 2>&1 || return 0
  local cache="$PH_COMMON/ph-orch-prs.json" ttl="${PH_ORCH_PR_CACHE_TTL:-300}" json="" age ledger n head t
  if [ -f "$cache" ]; then
    age=$(( $(date +%s) - $(stat -c %Y "$cache" 2>/dev/null || echo 0) ))
    [ "$age" -lt "$ttl" ] && json="$(cat "$cache" 2>/dev/null)"
  fi
  if ! printf '%s' "$json" | jq -e 'type == "array" and all(.[]; has("headRefName"))' >/dev/null 2>&1; then
    json="$(cd "$PH_ROOT" && timeout 3 gh pr list --state open --json number,headRefName,title --limit 50 2>/dev/null)" || return 0
    printf '%s' "$json" | jq -e 'type == "array"' >/dev/null 2>&1 || return 0
    printf '%s' "$json" > "$cache.tmp.$$" 2>/dev/null && mv -f "$cache.tmp.$$" "$cache" 2>/dev/null
  fi
  ledger="$(ph_ledger_pr_refs)"
  printf '%s' "$json" | jq -r '.[] | "\(.number)\t\(.headRefName // "-")\t\(.title)"' 2>/dev/null |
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
    .ph-orch.json|AGENTS.md|CLAUDE.md|.gitignore|.git/*|.claude/settings.json|.codex/config.toml|.claude/agents/orch-implementer.md|.claude/agents/orch-reviewer.md) return 0 ;;
  esac
  if [ -z "${_PH_LW_INIT:-}" ]; then   # look the config up once per hook run
    _PH_LW_INIT=1; _PH_LW_LEDGER="$(ph_ledger)"; _PH_LW_DOCS="$(ph_docs)"; _PH_LW_DEC="$(ph_decisions)"
    mapfile -t _PH_LW_GLOBS < <(jq -r '.LEAD_PATHS[]? // empty' "$PH_CFG" 2>/dev/null)
  fi
  [ "$rel" = "$_PH_LW_LEDGER" ] && return 0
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
ph_bad_unpushed() {
  local ref; ref="$(ph_remote_main)"; [ -n "$ref" ] || return 0
  git -C "$PH_ROOT" -c core.quotepath=off log --no-renames --name-only --format= "$ref..HEAD" 2>/dev/null | ph_code_only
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
