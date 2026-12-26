#!/usr/bin/env bash
# The deterministic part of orch-init, for a new project and for an upgrade. Run it from the project's main checkout, on
# its main branch, after writing every value to .ph-orch.json. It stages what it wrote and never commits.
#   upgrade.sh                 render the managed blocks and missing files, update what nobody changed, set kitVersion
#   upgrade.sh --ledger        the same, and add the Autonomy column to an existing ledger (needs the user's OK)
#   upgrade.sh --render <dir>  only write every current template, rendered, to an empty folder outside the project
#
# Without a question, it only touches what the kit owns: the text between the ph-orch markers, files that don't exist yet,
# and files that match an earlier version of their kit template. Anything else is reported under "customised", and the
# skill asks about it.
#
# Every read is checked before its result is used, and every file is read once: the new version is built from that copy,
# and it only replaces the file, by rename, while the file still equals the copy. Uncommitted changes (other than to
# .ph-orch.json, which the skill has just edited) are refused, so the commit holds nothing but the upgrade. The config
# goes last, because its kitVersion says that the rest is done.
#
# Prints one JSON object: outcome ("done", "refused" or "error"), from, to, written, customised, ledger ("new", "current",
# "needs-column" or "upgraded") and notes; or error, and needs: what to fix first.
# Exit: 0 done, 1 error, with what was replaced before it in written, 2 refused, with nothing written.
set +e -uo pipefail   # the checks below don't depend on the flags of the calling shell
. "$(dirname "$(readlink -f "$0")")/../../hooks/lib.sh" || { echo '{"outcome":"error","error":"hooks/lib.sh could not be loaded"}'; exit 1; }
KIT="$(dirname "$(dirname "$(dirname "$(readlink -f "$0")")")")"
command -v jq >/dev/null 2>&1 || { echo '{"outcome":"error","error":"jq is not installed"}'; exit 1; }

fail()   { ph_cli_report error 1 --arg e "$1" --args '{outcome:"error",error:$e} + (if $ARGS.positional == [] then {} else {written:$ARGS.positional} end)' -- ${WRITTEN[@]+"${WRITTEN[@]}"}; }
refuse() { local e="$1"; shift; ph_cli_report refused 2 --arg e "$e" --args '{outcome:"refused",error:$e,needs:$ARGS.positional}' -- "$@"; }
cli_cleanup() { [ "${#TEMPS[@]}" -eq 0 ] || rm -f -- "${TEMPS[@]}"; }

PLANNED=() ADD=() WRITTEN=() TEMPS=() CUSTOMISED=() NOTES=() LEDGER_STATE="" ADD_COLUMN="" RENDER_TO=""
BEGIN='<!-- ph-orch:begin ' END='<!-- ph-orch:end -->'
MANAGED="AGENTS.md CLAUDE.md GEMINI.md docs/LEAD.md"
VERSION_RE='^v[0-9]+(\.[0-9]+)*$'

# older <version> <version>: is the first one older?
older() {
  local a b i
  IFS=. read -ra a <<< "${1#v}"; IFS=. read -ra b <<< "${2#v}"
  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    [ $((10#${a[$i]:-0})) -eq $((10#${b[$i]:-0})) ] || { [ $((10#${a[$i]:-0})) -lt $((10#${b[$i]:-0})) ]; return; }
  done
  return 1
}

# same <file> <file>: equal? A comparison that fails is an error, not a difference
same() { cmp -s -- "$1" "$2"; case $? in 0) return 0 ;; 1) return 1 ;; *) fail "can't compare $2" ;; esac; }

# render <template file> <config> <out>: every {{KEY}} replaced by its value in the config
render() {
  jq -Rjs --slurpfile v "$2" 'reduce ($v[0] | to_entries[]) as $e (.; split("{{" + $e.key + "}}") | join($e.value | tostring))' "$1" > "$3"
}

# target <path under template/> → its path in the project
target() {
  case "$1" in
    docs/wip/LEDGER.md) printf '%s' "$LEDGER" ;;
    docs/wip/LEDGER-archive.md) _ph_archive_beside "$LEDGER" ;;
    docs/decisions/*) printf '%s/%s' "$DECISIONS" "${1#docs/decisions/}" ;;
    docs/*) printf '%s/%s' "$DOCS" "${1#docs/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

# plan <file> <path>: replace the path with this file at the end, unless it's already the same
plan() {
  if [ -e "$PH_TMP/cur/$2" ] && same "$1" "$PH_TMP/cur/$2"; then return 0; fi
  mkdir -p "$PH_TMP/new/$(dirname "$2")" && cp -- "$1" "$PH_TMP/new/$2" || fail "can't build $2"
  PLANNED+=("$2")
}

# read_lines <file> → LINES, each with its newline; what was read must add up to the file
read_lines() { mapfile LINES < "$1" && printf '%s' ${LINES[@]+"${LINES[@]}"} | cmp -s - "$1" || fail "can't read ${1#"$PH_TMP"/*/} as text"; }

# block <rendered template> <path>: put it in the file's managed block, or on top if the file has none
block() {
  local new="$1" path="$2" cur="$PH_TMP/cur/$2" line b=0 e=0 on="" imported="" import='^@(\./)?AGENTS\.md[[:space:]]*$'
  local fresh=() before=() after=()
  if [ ! -e "$cur" ]; then plan "$new" "$path"; return; fi
  read_lines "$cur"
  for line in ${LINES[@]+"${LINES[@]}"}; do
    if [[ "$line" == "$BEGIN"* ]]; then b=$((b + 1)); [ "$e" = 0 ] || on=wrong; on="${on:-1}"; continue; fi
    if [ "${line%$'\n'}" = "$END" ]; then e=$((e + 1)); [ "$on" = 1 ] && on="" || on=wrong; continue; fi
    [ -z "$on" ] || continue
    ! [[ "${line%$'\n'}" =~ $import ]] || imported=1
    if [ "$e" = 0 ]; then before+=("$line"); else after+=("$line"); fi
  done
  [ "$b $e" = "0 0" ] || [ "$b $e" = "1 1" ] || refuse "$path has $b ph-orch:begin and $e ph-orch:end lines; leave exactly one block" "$path"
  [ -z "$on" ] || refuse "the ph-orch markers in $path are out of order" "$path"
  read_lines "$new"
  for line in "${LINES[@]}"; do   # an import the project already has outside the block isn't repeated inside it
    [ -n "$imported" ] && [[ "${line%$'\n'}" =~ $import ]] || fresh+=("$line")
  done
  [ "$b" = 1 ] || { after=($'\n' ${before[@]+"${before[@]}"}); before=(); }
  printf '%s' ${before[@]+"${before[@]}"} "${fresh[@]}" ${after[@]+"${after[@]}"} > "$PH_TMP/merged" || fail "can't merge $path"
  plan "$PH_TMP/merged" "$path"
}

# from_kit <template path> <file>: does the file match an earlier version of its template? A kit without history has none
from_kit() {
  local line blobs=()
  [ -e "$KIT/.git" ] || return 1
  ph_look git -C "$KIT" log --format= --raw --no-abbrev --no-renames -- "template/$1" || fail "can't read the kit's history of $1"
  while read -r _ _ _ line _; do blobs+=("$line"); done <<< "$GOT"
  for line in ${blobs[@]+"${blobs[@]}"}; do
    [[ "$line" == *[1-9a-f]* ]] || continue   # all zeros: deleted in that commit
    (cd "$KIT" && ph_look_blob "$line" "$PH_TMP/old") && render "$PH_TMP/old" "$PH_TMP/config" "$PH_TMP/old.out" || fail "can't read an earlier version of $1"
    if same "$PH_TMP/old.out" "$2"; then return 0; fi
  done
  return 1
}

# ledger <path>: say whether the Active tables have an Autonomy column and, with --ledger, add it after Waiting on
ledger() {
  local path="$1" cur="$PH_TMP/cur/$1" rec f i k w="" need="" active="" lines legend n=0 div
  ph_ledger_table "$cur" > "$PH_TMP/table" || fail "can't parse $path"
  read_lines "$cur"; lines=("${LINES[@]%$'\n'}")
  while IFS= read -r rec; do
    IFS=$'\x1f' read -ra f <<< "$rec"$'\x1f'
    [ "${f[1]}" = active ] || continue
    active=1; i=$((f[0] - 1))
    if [ "${f[2]}" = head ]; then
      w="" n=$((${#f[@]} - 3))
      [[ $'\x1f'"${rec,,}"$'\x1f' != *$'\x1f'autonomy$'\x1f'* ]] || continue
      for ((k = 3; k < ${#f[@]}; k++)); do [ "${f[$k],,}" != "waiting on" ] || w=$k; done
      [ -n "$w" ] || refuse "$path has no 'Waiting on' column in an Active table; add that first (orch-init, Older projects)" "$path"
      need=1
      lines[i]="$(row "$w" Autonomy "$n" "${f[@]:3}")"
      if [[ "${lines[i + 1]:-}" =~ ^[[:space:]]*\|[[:space:]:|-]+$ ]]; then
        div="|"; for ((k = 0; k <= n; k++)); do div+="---|"; done
        lines[i + 1]="$div"
      fi
    elif [ -n "$w" ]; then
      [ $((${#f[@]} - 3)) -le "$n" ] || refuse "row ${f[3]} in $path has more cells than its header; escape any | in it as \\|" "$path"
      lines[i]="$(row "$w" gated "$n" "${f[@]:3}")"
    fi
  done < "$PH_TMP/table"
  [ -n "$active" ] || refuse "$path has no Active table" "$path"
  if [ -z "$need" ]; then LEDGER_STATE=current; return; fi
  if [ -z "$ADD_COLUMN" ]; then LEDGER_STATE=needs-column; return; fi
  for legend in Autonomy GBrain; do   # the template explains both
    k=""
    for i in "${!lines[@]}"; do
      case "${lines[$i]}" in "> $legend:"*) k=""; break ;; "> Waiting on:"*) k="${k:-$i}" ;; esac
    done
    [ -n "$k" ] || continue
    ph_look grep "^> $legend:" "$KIT/template/docs/wip/LEDGER.md" || fail "can't read the ledger template"
    lines[k]+=$'\n'"$GOT"
  done
  printf '%s\n' "${lines[@]}" > "$PH_TMP/ledger" || fail "can't build $path"
  plan "$PH_TMP/ledger" "$path"; LEDGER_STATE=upgraded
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

# settings: refuse unless the config has everything the templates and scripts rely on
settings() {
  local needs=() why='
    (if has("REQUIRED_CHECKS") and (.REQUIRED_CHECKS | . == null or (type == "array" and all(.[]; type == "string" and . != ""))) then empty
     else "REQUIRED_CHECKS: an array of check names that must pass, [] for no CI, or null for every reported check" end),
    (if .SWARM_MAX | (type == "number" and . >= 0 and . == floor) or (type == "string" and test("^[0-9]+$")) then empty
     else "SWARM_MAX: a whole number" end),
    (if .WORKTREE_SETUP | type == "string" or . == null then empty else "WORKTREE_SETUP: a string" end)'
  ph_look jq -Rrs --slurpfile v "$PH_TMP/next" '[scan("\\{\\{([A-Z_]+)\\}\\}") | .[0]] | unique[] | select($v[0][.] == null) | . + ": missing"' "${FILES[@]/#/$KIT/template/}" || fail "can't read the templates"
  [ -z "$GOT" ] || mapfile -t needs <<< "$GOT"
  ph_look jq -r "$why" "$PH_TMP/next" || fail "can't check .ph-orch.json"
  while IFS= read -r line; do [ -z "$line" ] || needs+=("$line"); done <<< "$GOT"
  jq -r '.WORKTREE_SETUP // "" | tostring' "$PH_TMP/next" > "$PH_TMP/setup" || fail "can't read WORKTREE_SETUP"
  if ! bash -n "$PH_TMP/setup" 2> "$PH_TMP/syntax"; then
    needs+=("WORKTREE_SETUP: not valid shell, move notes after a #: $(tail -n 1 "$PH_TMP/syntax" | sed "s|^$PH_TMP/setup: ||")")
  fi
  [ "${#needs[@]}" -eq 0 ] || refuse "set these in .ph-orch.json first" "${needs[@]}"
}

# targets → TARGETS, each a regular file or absent, inside the repository, reached without a link, and only named once
targets() {
  local f to p bad=() line; local -A seen=([.ph-orch.json]=1)
  TARGETS=()
  for f in "${FILES[@]}"; do
    to="$(target "$f")"
    ph_look realpath -m -- "$PH_ROOT/$to" || fail "can't resolve $to"
    if [ "$GOT" != "$PH_ROOT/$to" ] || [[ "$to" == .git/* ]]; then bad+=("$to: a link, or not a plain path inside the repository"); continue; fi
    [ -z "${seen[$to]:-}" ] || { bad+=("$to: used for two files, check DOCS, DECISIONS and LEDGER"); continue; }
    seen[$to]=1; TARGETS+=("$to")
    p="$to"; while [[ "$p" == */* ]]; do p="${p%/*}"; [ ! -e "$p" ] || [ -d "$p" ] || bad+=("$p: not a folder"); done
    [ ! -e "$to" ] || [ -f "$to" ] || bad+=("$to: not a regular file")
  done
  [ ! -L .ph-orch.json ] || bad+=(".ph-orch.json: a link")
  [ "${#bad[@]}" -eq 0 ] || refuse "the kit can't manage these paths; nothing was changed" "${bad[@]}"
}

# clean: refuse if the commit after this could pick up work that isn't the upgrade's
clean() {
  local dirty=() line
  ph_look_quiet git status --porcelain --no-renames --untracked-files=no || fail "can't read git status"
  while IFS= read -r line; do [ -z "$line" ] || [ "${line:3}" = .ph-orch.json ] || dirty+=("${line:3}"); done <<< "$GOT"
  ph_look_quiet git --literal-pathspecs status --porcelain --no-renames --untracked-files=all -- "${TARGETS[@]}" || fail "can't read git status"
  while IFS= read -r line; do [[ "$line" != '?? '* ]] || dirty+=("${line:3}"); done <<< "$GOT"
  ph_look_hidden "$PH_ROOT" "${TARGETS[@]}" .ph-orch.json || fail "can't tell whether git hides changes to the kit's files"
  while IFS= read -r line; do [ -z "$line" ] || dirty+=("$line (git status can't see changes to it)"); done <<< "$GOT"
  [ "${#dirty[@]}" -eq 0 ] || refuse "commit or set aside these changes first" "${dirty[@]}"
}

# unchanged <path>: is it still what was read at the start?
unchanged() {
  if [ -e "$PH_TMP/cur/$1" ]; then [ -f "$1" ] && [ ! -L "$1" ] && cmp -s -- "$PH_TMP/cur/$1" "$1"
  else [ ! -e "$1" ] && [ ! -L "$1" ]; fi
}

# publish: write every planned file beside its target, then rename them into place, the config last
publish() {
  local f tmp i
  for f in ${PLANNED[@]+"${PLANNED[@]}"}; do
    tmp=".ph-orch-upgrade.$$.${f##*/}"; [[ "$f" != */* ]] || tmp="${f%/*}/$tmp"
    mkdir -p "$(dirname "$f")" && [ ! -e "$tmp" ] || fail "can't write beside $f"
    TEMPS+=("$tmp")
    (set -C; cat -- "$PH_TMP/new/$f" > "$tmp") && cmp -s -- "$PH_TMP/new/$f" "$tmp" || fail "can't write $f"
    [ ! -e "$f" ] || chmod --reference="$f" -- "$tmp" || fail "can't keep the mode of $f"
  done
  for f in "${TARGETS[@]}" .ph-orch.json; do unchanged "$f" || fail "$f changed while this ran; run it again"; done
  for i in "${!PLANNED[@]}"; do
    f="${PLANNED[$i]}"
    unchanged "$f" || fail "$f changed while this ran"
    WRITTEN+=("$f")
    mv -f -- "${TEMPS[$i]}" "$f" || { unset 'WRITTEN[-1]'; fail "can't replace $f"; }
  done
}

# to_stage → ADD, the planned files that git add will take
to_stage() {
  local f; local -A ignored=()
  ADD=()
  [ "${#PLANNED[@]}" -gt 0 ] || return 0
  ph_look git -c core.quotepath=off check-ignore -- "${PLANNED[@]}"
  case $? in 0) ;; 1) GOT="" ;; *) fail "can't tell which files git ignores" ;; esac
  while IFS= read -r f; do [ -z "$f" ] || { ignored[$f]=1; NOTES+=("$f is ignored by git, so it isn't staged"); }; done <<< "$GOT"
  for f in "${PLANNED[@]}"; do [ -n "${ignored[$f]:-}" ] || ADD+=("$f"); done
}

ph_cli_start
case "$#:${1:-}" in
  0:) ;;
  1:--ledger) ADD_COLUMN=1 ;;
  2:--render) RENDER_TO="$2"; [[ "$RENDER_TO" == /* ]] || fail "usage: upgrade.sh --render <absolute path of an empty folder>" ;;
  *) fail "usage: upgrade.sh [--ledger | --render <dir>]" ;;
esac
PH_STEP="checking the project"
ph_cli_checkout || refuse "$WHY"   # leaves a copy of .ph-orch.json in $PH_TMP/config, which every setting is read from
[ "$PH_ROOT" != "$KIT" ] || refuse "this is the kit itself"
ph_look cat "$KIT/VERSION" && TO="$GOT" && [[ "$TO" =~ $VERSION_RE ]] || fail "can't read the kit's version"
ph_cli_cfg kitVersion none || refuse "$WHY" kitVersion; FROM="$GOT"
if [ "$FROM" = none ]; then OLD=true
else
  [[ "$FROM" =~ $VERSION_RE ]] || refuse "kitVersion in .ph-orch.json isn't a kit version" kitVersion
  if older "$TO" "$FROM"; then refuse "this project is at kit $FROM and the kit here is $TO; update the kit with $KIT/update.sh"; fi
  if older "$FROM" v13; then OLD=true; else OLD=false; fi
fi
ph_cli_cfg DOCS docs || refuse "$WHY" DOCS; DOCS="$(_ph_trim_path "$GOT")"
ph_cli_cfg DECISIONS "$DOCS/decisions" || refuse "$WHY" DECISIONS; DECISIONS="$(_ph_trim_path "$GOT")"
ph_cli_cfg LEDGER "$DOCS/wip/LEDGER.md" || refuse "$WHY" LEDGER; LEDGER="$(_ph_trim_path "$GOT")"

# SWARM_MAX counted all children before v13, with a default of 8. It now counts implementers, with a default of 4.
jq --arg to "$TO" --argjson old "$OLD" '
  if has("SWARM_MAX") | not then .SWARM_MAX = 4
  elif $old and .SWARM_MAX == 8 then .SWARM_MAX = 4
  elif $old and .SWARM_MAX == "8" then .SWARM_MAX = "4" else . end
  | .kitVersion = $to' "$PH_TMP/config" > "$PH_TMP/next" && [ -s "$PH_TMP/next" ] || fail "can't edit .ph-orch.json"

PH_STEP="rendering the templates"
cd "$KIT/template" && ph_look_quiet find . -type f && LC_ALL=C ph_look sort <<< "$GOT" && cd "$PH_ROOT" || fail "can't list the templates"
mapfile -t FILES <<< "$GOT"; FILES=("${FILES[@]#./}")
for f in $MANAGED docs/PRODUCT.md docs/wip/LEDGER.md docs/wip/LEDGER-archive.md; do
  [[ $'\n'"$GOT"$'\n' == *$'\n'"./$f"$'\n'* ]] || fail "the kit has no template for $f"
done
settings
for f in "${FILES[@]}"; do
  mkdir -p "$PH_TMP/out/$(dirname "$f")" && render "$KIT/template/$f" "$PH_TMP/next" "$PH_TMP/out/$f" && [ -s "$PH_TMP/out/$f" ] || fail "can't render $f"
  ph_look grep -noE '\{\{[A-Z_]+\}\}' "$PH_TMP/out/$f"
  case $? in 1) ;; 0) refuse "$f still has a placeholder after rendering" "$GOT" ;; *) fail "can't check $f" ;; esac
done
if [ -n "$RENDER_TO" ]; then
  mkdir -p "$RENDER_TO" && ph_look_quiet ls -A "$RENDER_TO" || fail "can't look into $RENDER_TO"
  [ -z "$GOT" ] || refuse "$RENDER_TO isn't an empty folder"
  for f in "${FILES[@]}"; do
    to="$RENDER_TO/$(target "$f")"
    mkdir -p "$(dirname "$to")" && cp -- "$PH_TMP/out/$f" "$to" || fail "can't write to $RENDER_TO"
  done
  ph_cli_report done 0 --arg d "$RENDER_TO" '{outcome:"done",rendered:$d}'
fi

PH_STEP="reading the project's files"
targets
clean
mkdir -p "$PH_TMP/cur" && cp -- "$PH_TMP/config" "$PH_TMP/cur/.ph-orch.json" || fail "can't copy .ph-orch.json"
for f in "${TARGETS[@]}"; do
  [ -e "$f" ] || continue
  mkdir -p "$PH_TMP/cur/$(dirname "$f")" && cat -- "$f" > "$PH_TMP/cur/$f" || fail "can't read $f"
done
for f in "${FILES[@]}"; do
  to="$(target "$f")"
  case " $MANAGED " in *" $f "*) block "$PH_TMP/out/$f" "$to"; continue ;; esac
  case "$f" in
    # orch-ledger makes the archive itself, with the ledger's own columns
    docs/wip/LEDGER-archive.md) [ -e "$PH_TMP/cur/$LEDGER" ] || [ -e "$PH_TMP/cur/$to" ] || plan "$PH_TMP/out/$f" "$to"; continue ;;
    docs/wip/LEDGER.md) if [ -e "$PH_TMP/cur/$to" ]; then ledger "$to"; else plan "$PH_TMP/out/$f" "$to"; LEDGER_STATE=new; fi; continue ;;
    docs/PRODUCT.md) [ -e "$PH_TMP/cur/$to" ] || plan "$PH_TMP/out/$f" "$to"; continue ;;
  esac
  if [ ! -e "$PH_TMP/cur/$to" ] || same "$PH_TMP/out/$f" "$PH_TMP/cur/$to" || from_kit "$f" "$PH_TMP/cur/$to"; then plan "$PH_TMP/out/$f" "$to"
  else CUSTOMISED+=("$to"); fi
done
ph_look jq -n --slurpfile a "$PH_TMP/config" --slurpfile b "$PH_TMP/next" '$a == $b' || fail "can't compare the settings"
[ "$GOT" = true ] || plan "$PH_TMP/next" .ph-orch.json

to_stage

PH_STEP="writing the files"
publish
[ "${#ADD[@]}" -eq 0 ] || ph_look git --literal-pathspecs add -- "${ADD[@]}" || fail "everything is written, but git add failed: $(ph_said "$PH_TMP/err")"
lists="$(jq -nc --args '$ARGS.positional' -- ${WRITTEN[@]+"${WRITTEN[@]}"} &&
  jq -nc --args '$ARGS.positional' -- ${CUSTOMISED[@]+"${CUSTOMISED[@]}"} &&
  jq -nc --args '$ARGS.positional' -- ${NOTES[@]+"${NOTES[@]}"})" || fail "everything is written, but the report could not be built"
mapfile -t lists <<< "$lists"
ph_cli_report done 0 --arg from "$FROM" --arg to "$TO" --arg l "$LEDGER_STATE" --argjson w "${lists[0]}" --argjson c "${lists[1]}" --argjson n "${lists[2]}" \
  '{outcome:"done",from:$from,to:$to,written:$w,customised:$c,ledger:$l,notes:$n}'
