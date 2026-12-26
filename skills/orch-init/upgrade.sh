#!/usr/bin/env bash
# The deterministic part of orch-init, for a new project and for an upgrade. Run it from the project's main checkout, after
# writing every value to .ph-orch.json. It never commits.
#   upgrade.sh                 render the managed blocks and missing files, update what nobody changed, set kitVersion
#   upgrade.sh --ledger        the same, and add the Autonomy column to an existing ledger (needs the user's OK)
#   upgrade.sh --render <dir>  only write every current template, rendered, to an empty folder outside the project
#
# Without a question, it only touches what the kit owns: the text between the ph-orch markers, files that don't exist yet,
# and files that match an earlier version of their kit template. Anything else is reported under "customised", and the
# skill asks about it. Everything is checked and built before the first write.
#
# Prints one JSON object: outcome ("done", "refused" or "error"), from, to, written, customised, ledger ("new", "current",
# "needs-column" or "upgraded") and notes; or error, and needs: the settings to fix first.
# Exit: 0 done, 1 error, 2 refused, with nothing written.
set -uo pipefail
. "$(dirname "$(readlink -f "$0")")/../../hooks/lib.sh" || { echo '{"outcome":"error","error":"hooks/lib.sh could not be loaded"}'; exit 1; }
KIT="$(dirname "$(dirname "$(dirname "$(readlink -f "$0")")")")"
command -v jq >/dev/null 2>&1 || { echo '{"outcome":"error","error":"jq is not installed"}'; exit 1; }

fail()   { ph_cli_report error 1 --arg e "$1" --args '{outcome:"error",error:$e} + (if $ARGS.positional == [] then {} else {written:$ARGS.positional} end)' -- ${WRITTEN[@]+"${WRITTEN[@]}"}; }
refuse() { local e="$1"; shift; ph_cli_report refused 2 --arg e "$e" --args '{outcome:"refused",error:$e,needs:$ARGS.positional}' -- "$@"; }

WRITTEN=() CUSTOMISED=() NOTES=() LEDGER_STATE="" ADD_COLUMN="" RENDER_TO=""
BEGIN='<!-- ph-orch:begin ' END='<!-- ph-orch:end -->'
MANAGED="AGENTS.md CLAUDE.md GEMINI.md docs/LEAD.md"

# render <template file> <out>: every {{KEY}} replaced by its value in the new config
render() {
  jq -Rjs --slurpfile v "$PH_TMP/config" 'reduce ($v[0] | to_entries[]) as $e (.; split("{{" + $e.key + "}}") | join($e.value | tostring))' "$1" > "$2"
}

# target <path under template/> → its path in the project
target() {
  case "$1" in
    docs/wip/LEDGER.md) ph_ledger ;;
    docs/wip/LEDGER-archive.md) ph_ledger_archive ;;
    docs/decisions/*) printf '%s/%s' "$(ph_decisions)" "${1#docs/decisions/}" ;;
    docs/*) printf '%s/%s' "$(ph_docs)" "${1#docs/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# stage <file> <path>: write it to the project at the end, unless it's already the same
stage() {
  cmp -s "$1" "$2" && return 0
  mkdir -p "$PH_TMP/new/$(dirname "$2")" && cp "$1" "$PH_TMP/new/$2" && WRITTEN+=("$2") || fail "can't stage $2"
}

# block <rendered template> <path>: put it in the file's managed block, or on top if the file has none
block() {
  local new="$1" path="$2" b e
  if [ ! -e "$path" ]; then stage "$new" "$path"; return; fi
  b="$(grep -c "^$BEGIN" "$path")"; e="$(grep -cxF -- "$END" "$path")"
  [ "$b $e" = "0 0" ] || [ "$b $e" = "1 1" ] || refuse "$path has $b ph-orch:begin and $e ph-orch:end lines; leave exactly one block" "$path"
  # An import that the project already has outside the block isn't repeated inside it.
  awk -v b="$BEGIN" -v e="$END" 'index($0, b) == 1 { on = 1 } !on { print } $0 == e { on = 0 }' "$path" > "$PH_TMP/outside" || fail "can't read $path"
  if grep -qE '^@(\./)?AGENTS\.md[[:space:]]*$' "$PH_TMP/outside"; then
    grep -vE '^@(\./)?AGENTS\.md[[:space:]]*$' "$new" > "$new.once"; new="$new.once"
  fi
  if [ "$b" = 0 ]; then { cat "$new"; echo; cat "$path"; } > "$PH_TMP/merged"
  else
    awk -v b="$BEGIN" -v e="$END" -v new="$new" '
      index($0, b) == 1 { on = 1; while ((getline line < new) > 0) print line }
      !on { print }
      $0 == e { on = 0; closed = 1 }
      END { exit !closed || on }' "$path" > "$PH_TMP/merged" || refuse "the ph-orch markers in $path are out of order" "$path"
  fi
  stage "$PH_TMP/merged" "$path"
}

# from_kit <template path> <file>: does the file match an earlier version of its template? Without the kit's history, no
from_kit() {
  local sha
  while read -r sha; do
    git -C "$KIT" show "$sha:template/$1" > "$PH_TMP/old" 2>/dev/null && render "$PH_TMP/old" "$PH_TMP/old.out" && cmp -s "$PH_TMP/old.out" "$2" && return 0
  done < <(git -C "$KIT" log --format=%H -- "template/$1" 2>/dev/null)
  return 1
}

# ledger <path>: say whether the Active tables have an Autonomy column and, with --ledger, add it after Waiting on
ledger() {
  local path="$1" rec f i w="" need="" active="" lines legend n=0
  ph_ledger_table "$path" > "$PH_TMP/table" || fail "can't parse $path"
  mapfile -t lines < "$path" || fail "can't read $path"
  while IFS= read -r rec; do
    IFS=$'\x1f' read -ra f <<< "$rec"$'\x1f'
    [ "${f[1]}" = active ] || continue
    active=1; i=$((f[0] - 1))
    if [ "${f[2]}" = head ]; then
      w="" n=$((${#f[@]} - 3))
      [[ $'\x1f'"${rec,,}"$'\x1f' != *$'\x1f'autonomy$'\x1f'* ]] || continue
      for ((k = 3; k < ${#f[@]}; k++)); do [ "${f[$k],,}" != "waiting on" ] || w=$k; done
      [ -n "$w" ] || refuse "$path has no 'Waiting on' column in an Active table; add that first (orch-init, ledger upgrade from v2)" "$path"
      need=1
      lines[i]="$(row "$w" Autonomy "$n" "${f[@]:3}")"
      if [[ "${lines[i + 1]:-}" =~ ^[[:space:]]*\|[[:space:]:|-]+$ ]]; then lines[i + 1]="|$(printf -- '---|%.0s' $(seq $((n + 1))))"; fi
    elif [ -n "$w" ]; then
      [ $((${#f[@]} - 3)) -le "$n" ] || refuse "row ${f[3]} in $path has more cells than its header; escape any | in it as \\|" "$path"
      lines[i]="$(row "$w" gated "$n" "${f[@]:3}")"
    fi
  done < "$PH_TMP/table"
  [ -n "$active" ] || refuse "$path has no Active table" "$path"
  if [ -z "$need" ]; then LEDGER_STATE=current; return; fi
  if [ -z "$ADD_COLUMN" ]; then LEDGER_STATE=needs-column; return; fi
  for legend in Autonomy GBrain; do   # the template explains both
    grep -q "^> $legend:" "$path" && continue
    for i in "${!lines[@]}"; do
      [[ "${lines[$i]}" == "> Waiting on:"* ]] || continue
      lines[i]+=$'\n'"$(grep "^> $legend:" "$KIT/template/docs/wip/LEDGER.md")"; break
    done
  done
  printf '%s\n' "${lines[@]}" > "$PH_TMP/ledger" && stage "$PH_TMP/ledger" "$path" && LEDGER_STATE=upgraded
}
row() { # <index in the record of Waiting on> <new cell> <columns> <cell>… → the row with the new cell after it
  local w=$(($1 - 3)) new="$2" n="$3" i out="|"; shift 3
  local cells=("$@")
  for ((i = 0; i < n; i++)); do
    out+=" ${cells[$i]:+${cells[$i]} }|"
    [ "$i" != "$w" ] || out+=" $new |"
  done
  printf '%s' "$out"
}

# settings: check what the scripts and templates rely on → the settings that need a value, in NEEDS
settings() {
  local err; NEEDS=()
  mapfile -t NEEDS < <(grep -rohE '\{\{[A-Z_]+\}\}' "$KIT/template" | tr -d '{}' | sort -u |
    jq -Rr --slurpfile v "$PH_TMP/config" 'select($v[0][.] == null) | . + ": missing"')
  jq -e 'has("REQUIRED_CHECKS") and (.REQUIRED_CHECKS | . == null or (type == "array" and all(.[]; type == "string" and . != "")))' "$PH_TMP/config" >/dev/null ||
    NEEDS+=("REQUIRED_CHECKS: an array of check names that must pass, [] for no CI, or null for every reported check")
  if ! err="$(jq -r '.WORKTREE_SETUP // ""' "$PH_TMP/config" | bash -n 2>&1)"; then
    NEEDS+=("WORKTREE_SETUP: not valid shell, move notes after a #: $(tail -n 1 <<< "$err")")
  fi
}

ph_cli_start
case "${1:-}" in
  "") ;;
  --ledger) ADD_COLUMN=1 ;;
  --render) RENDER_TO="${2:-}"; [[ "$RENDER_TO" == /* ]] || fail "usage: upgrade.sh --render <absolute path of an empty folder>" ;;
  *) fail "usage: upgrade.sh [--ledger | --render <dir>]" ;;
esac
PH_STEP="checking the project"
PH_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" && cd "$PH_ROOT" || fail "not in a git repo"
[ "$PH_ROOT" != "$KIT" ] || refuse "this is the kit itself"
[ "$(git rev-parse --path-format=absolute --git-dir)" = "$(git rev-parse --path-format=absolute --git-common-dir)" ] || refuse "run this in the main checkout, not a worktree"
PH_CFG="$PH_ROOT/.ph-orch.json"
jq -e 'type == "object"' "$PH_CFG" >/dev/null 2>&1 || refuse "write a valid .ph-orch.json first" ".ph-orch.json"
TO="$(cat "$KIT/VERSION")" && FROM="$(ph_cfg kitVersion none)" || fail "can't read the versions"
if [[ "$FROM" == v[0-9]* ]] && [ "$(printf '%s\n' "$FROM" "$TO" | sort -V | tail -n 1)" != "$TO" ]; then
  refuse "this project is at kit $FROM and the kit here is $TO; update the kit with $KIT/update.sh"
fi

# SWARM_MAX counted all children before v13, with a default of 8. It now counts implementers, with a default of 4.
OLD=false; [ "$(printf '%s\n' "${FROM/none/v0}" v13 | sort -V | head -n 1)" = v13 ] || OLD=true
jq --arg to "$TO" --argjson old "$OLD" '
  if .SWARM_MAX == null or ($old and .SWARM_MAX == 8) then .SWARM_MAX = 4 elif $old and .SWARM_MAX == "8" then .SWARM_MAX = "4" else . end
  | .kitVersion = $to' "$PH_CFG" > "$PH_TMP/config" || fail "can't edit .ph-orch.json"
settings
[ "${#NEEDS[@]}" -eq 0 ] || refuse "set these in .ph-orch.json first" "${NEEDS[@]}"

PH_STEP="rendering the templates"
mapfile -t FILES < <(cd "$KIT/template" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
[ "${#FILES[@]}" -gt 0 ] || fail "$KIT/template is empty"
for f in "${FILES[@]}"; do
  mkdir -p "$PH_TMP/out/$(dirname "$f")" && render "$KIT/template/$f" "$PH_TMP/out/$f" || fail "can't render $f"
done
if [ -n "$RENDER_TO" ]; then
  mkdir -p "$RENDER_TO" && [ -z "$(ls -A "$RENDER_TO")" ] || refuse "$RENDER_TO isn't an empty folder"
  for f in "${FILES[@]}"; do
    mkdir -p "$RENDER_TO/$(dirname "$(target "$f")")" && cp "$PH_TMP/out/$f" "$RENDER_TO/$(target "$f")" || fail "can't write to $RENDER_TO"
  done
  ph_cli_report done 0 --arg d "$RENDER_TO" '{outcome:"done",rendered:$d}'
fi

for f in "${FILES[@]}"; do
  to="$(target "$f")"
  if [ -L "$to" ]; then NOTES+=("$to is a symlink, left alone"); continue; fi
  case " $MANAGED " in *" $f "*) block "$PH_TMP/out/$f" "$to"; continue ;; esac
  case "$f" in
    # orch-ledger makes the archive itself, with the ledger's own columns
    docs/wip/LEDGER-archive.md) [ -e "$(ph_ledger)" ] || [ -e "$to" ] || stage "$PH_TMP/out/$f" "$to"; continue ;;
    docs/wip/LEDGER.md) if [ -e "$to" ]; then ledger "$to"; else stage "$PH_TMP/out/$f" "$to"; LEDGER_STATE=new; fi; continue ;;
    docs/PRODUCT.md) [ -e "$to" ] || stage "$PH_TMP/out/$f" "$to"; continue ;;
  esac
  if [ ! -e "$to" ] || cmp -s "$PH_TMP/out/$f" "$to" || from_kit "$f" "$to"; then stage "$PH_TMP/out/$f" "$to"
  else CUSTOMISED+=("$to"); fi
done
if [ "$(jq -S . "$PH_TMP/config")" != "$(jq -S . "$PH_CFG")" ]; then stage "$PH_TMP/config" .ph-orch.json; fi   # last: kitVersion says the rest is done

PH_STEP="writing the files"
planned=(${WRITTEN[@]+"${WRITTEN[@]}"}); WRITTEN=()
for f in ${planned[@]+"${planned[@]}"}; do
  mkdir -p "$(dirname "$f")" && cat "$PH_TMP/new/$f" > "$f" || fail "can't write $f"
  WRITTEN+=("$f")
done
ph_cli_report done 0 --arg from "$FROM" --arg to "$TO" --arg l "$LEDGER_STATE" \
  --argjson w "$(jq -nc '$ARGS.positional' --args -- ${WRITTEN[@]+"${WRITTEN[@]}"})" \
  --argjson c "$(jq -nc '$ARGS.positional' --args -- ${CUSTOMISED[@]+"${CUSTOMISED[@]}"})" \
  --argjson n "$(jq -nc '$ARGS.positional' --args -- ${NOTES[@]+"${NOTES[@]}"})" \
  '{outcome:"done",from:$from,to:$to,written:$w,customised:$c,ledger:$l,notes:$n}'
