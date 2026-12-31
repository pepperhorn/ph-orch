#!/usr/bin/env bash
# The deterministic part of orch-init, for a new project and for an upgrade. Run it from the project's main checkout, on
# its main branch, after writing every value to .ph-orch.json. It never stages or commits.
#   upgrade.sh                 render the managed blocks and missing files, update what nobody changed, add the Autonomy
#                              column and the Cleanup table to an existing ledger, set kitVersion
#   upgrade.sh --render <dir>  only write every current template, rendered, to a new or empty folder outside the project
#
# Without a question, it only touches what the kit owns: the text between the ph-orch markers, files that don't exist yet,
# files that match an earlier version of their kit template, and the ledger's Autonomy column and Cleanup table. Anything
# else is reported under "customised", and the skill asks about it.
#
# Every read is checked before its result is used, and every file is read once: the new version is built from that copy,
# and it only replaces the file, by rename, while the file still equals the copy. Every file it could write to must be
# committed (.ph-orch.json aside, which the skill has just edited) and not ignored, so git can show and undo all of it. The
# config goes last, because its kitVersion says that the rest is done.
#
# Not covered: a branch switch, a folder swapped for a link, or an edit in the moment before a rename, while this runs.
#
# Prints one JSON object: outcome ("done", "refused" or "error"), from, to, written, customised, ledger ("new",
# "current" or "upgraded") and gateSettings ("looser", "stricter" or "same": .ph-orch.json against the last commit. The
# merge gate wants the human's words in a commit that makes one looser), and droppedRules ({file, lines}, or
# {file, lines:null, reason} when the old block couldn't be compared); or error, with needs or next.
# Exit: 0 done, 1 error, when files may have been written, 2 refused, with nothing written.
set +e -uo pipefail   # the checks below don't depend on the flags of the calling shell
NEXT="files may have been written: inspect git status before you run this again"
for lib in lib gate-settings; do
  . "$(dirname "$(readlink -f "$0")")/../../hooks/$lib.sh" || { echo '{"outcome":"error","error":"hooks/'"$lib"'.sh could not be loaded","next":"'"$NEXT"'"}'; exit 1; }
done
KIT="$(dirname "$(dirname "$(dirname "$(readlink -f "$0")")")")"
command -v jq >/dev/null 2>&1 || { echo '{"outcome":"error","error":"jq is not installed","next":"'"$NEXT"'"}'; exit 1; }

fail()   { ph_cli_report error 1 --arg e "$1" --arg n "$NEXT" '{outcome:"error",error:$e,next:$n}'; }
cli_known() { printf ',"next":"%s"' "$NEXT"; }   # for lib.sh, when it has to report without the above
refuse() { local e="$1"; shift; ph_cli_report refused 2 --arg e "$e" --args '{outcome:"refused",error:$e,needs:$ARGS.positional}' -- "$@"; }
cli_cleanup() { [ "${#TEMPS[@]}" -eq 0 ] || rm -f -- "${TEMPS[@]}"; }

PLANNED=() TEMPS=() CUSTOMISED=() DROPPED_RULES=() LEDGER_STATE="" RENDER_TO=""
PROJECT_HEAD="" HISTORY_LOADED="" HISTORY_INCOMPLETE=""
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

# Projection is ephemeral. Old templates still get the saved triples exactly as written.
PROJECTION='
  def roles: ["lead","architect","ui","builder","simple","reviewOpenAI","reviewAnthropic","outside"];
  def derived: ["challenge","final","highOpenAI","highAnthropic"];
  def optional: IN("simple","outside");
  def text: type == "string" and length > 0;
  def target:
    type == "object" and (.providerInstanceId | text) and (.model | text) and (.options | type == "object");
  def options:
    if type == "string" then try fromjson catch null else . end;
  def legacy($key): {
    providerInstanceId: .[$key + "_PROVIDER"],
    model: .[$key + "_MODEL"],
    options: (.[$key + "_OPTIONS"] | options)
  };
  def legacy_keys: {
    architect:"SPEC", ui:"UI", builder:"IMPL", reviewOpenAI:"REVIEW", reviewAnthropic:"ALT_REVIEW", outside:"EXTRA_REVIEW"
  };
  def backup_errors:
    if (has("FALLBACKS") | not) then empty
    elif (.FALLBACKS | type) != "object" then "FALLBACKS: expected an object"
    else .FALLBACKS | to_entries[] |
      select((.key as $key | (roles + derived | index($key))) == null or (.value | target | not)) |
      "FALLBACKS.\(.key): expected a known role and one target"
    end;
  def role_errors:
    if has("ROLES") then
      if (.ROLES | type) != "object" then "ROLES: expected an object"
      else
        (.ROLES | keys - roles | .[] | "ROLES.\(.): unknown role"),
        (roles[] as $key | select(
          (.ROLES[$key] | target) or (($key | optional) and .ROLES[$key] == null) | not
        ) | "ROLES.\($key): expected a target" + (if $key | optional then " or null" else "" end))
      end
    else
      . as $config | legacy_keys[] as $key | legacy($key) as $row |
      ($key == "EXTRA_REVIEW" and $row.providerInstanceId == "" and $row.model == "") as $off |
      (if $off or ($row.providerInstanceId | text) then empty else $key + "_PROVIDER" end),
      (if $off or ($row.model | text) then empty else $key + "_MODEL" end),
      (if ($row.options | type == "object") and ($off | not or $row.options == {}) then empty else $key + "_OPTIONS" end) |
      . as $setting | if $config | has($setting) then $setting + ": invalid route value" else $setting + ": missing" end
    end;
  def valid_stack:
    type == "array" and all(.[]; IN("js","web","db")) and (length == (unique | length));
  def route_errors:
    role_errors, backup_errors,
    (if has("MIXED_HIGH_SAME_VENDOR") and (.MIXED_HIGH_SAME_VENDOR | type) != "boolean"
     then "MIXED_HIGH_SAME_VENDOR: expected a boolean" else empty end);
  def setting_errors:
    route_errors,
    (if has("STACK") and (.STACK | valid_stack | not)
     then "STACK: expected distinct keys from js, web, db" else empty end),
    (["ROLE_ROWS","STACK_LINES"][] as $key | select(has($key)) | $key + ": reserved for rendering");
  def model_name: .model // "" | split("/") | (last // "") | ascii_downcase;
  def vendor:
    model_name |
    if test("^gpt-|^latest:(sol|astra)$") then "openai"
    elif test("^claude-|^latest:(opus|sonnet|fable|haiku)$") then "anthropic"
    elif startswith("deepseek-") then "deepseek"
    elif startswith("qwen") then "alibaba"
    else null end;
  def independent($writer):
    map(select(target and ((vendor) as $v | $writer != null and $v != null and $v != $writer))) | first;
  def final_opus:
    select(model_name | test("^latest:opus$|^claude-([0-9]+-)?opus(-|$)")) // null;
  def saved_roles:
    . as $config |
    (legacy_keys | with_entries(.value as $key | .value = ($config | legacy($key)))) as $saved |
    ($saved.architect | vendor) as $author |
    ([$config | legacy("ARCH"), legacy("ARCH_ALT")]) as $high |
    $saved + {
      outside: (if $saved.outside.model == "" then null else $saved.outside end),
      challenge: (if $author == "openai" then [$saved.reviewOpenAI]
        elif $author == "anthropic" then [$saved.reviewAnthropic]
        else [$saved.reviewOpenAI, $saved.reviewAnthropic] end | independent($author)),
      final: ($saved.ui | final_opus),
      highOpenAI: ($high | independent("openai")),
      highAnthropic: ($high | independent("anthropic"))
    } | with_entries(select(.value != null or .key == "outside"));
  def effective_roles:
    if has("ROLES") then
      .ROLES as $saved | ($saved.architect | vendor) as $author |
      $saved + ({
        challenge: ([$saved.ui, $saved.reviewAnthropic, $saved.reviewOpenAI, $saved.outside] | independent($author)),
        final: ($saved.ui | final_opus),
        highOpenAI: ([$saved.ui] | independent("openai")),
        highAnthropic: ([$saved.architect] | independent("anthropic"))
      } | with_entries(select(.value != null)))
    else saved_roles end;
  def cell: gsub("[|]"; "\\|") | gsub("\r"; "&#13;") | gsub("\n"; "&#10;");
  def compact: walk(if type == "object" then to_entries | sort_by(.key) | from_entries else . end) | tojson;
  def role_rows:
    .FALLBACKS as $backups | effective_roles as $routes |
    [ (roles + derived)[] as $key | $routes[$key] as $row |
      [$key, ($row.providerInstanceId // (if $routes | has($key) then "disabled" else "unset" end)),
       ($row.model // "-"), ($row.options | if . == null then "-" else compact end),
       ($backups[$key] | if . == null then "disabled" else compact end)] |
      map(cell) | "| " + join(" | ") + " |"
    ] | join("\n");
  def stack_lines:
    (if .STACK | valid_stack then .STACK else [] end) as $selected |
    [
      ["js","web","db"][] as $key | select($selected | index($key)) |
      "- Stack " + $key + " — " + ({
        js:"pnpm for JavaScript packages, TypeScript for code, Zod for validation.",
        web:"Astro for web and PWAs, React for components.",
        db:"SQLite first. Propose PostgreSQL for multi-host writes or repeatable misses of agreed concurrent-write latency or error targets. Use Directus when both a database admin UI and authentication are needed."
      }[$key]) + "\n"
    ] | if length == 0 then "" else
      "Use defaults for new or undecided parts. Keep commands and lockfiles until migration.\n" + join("")
    end;
  def project($table):
    del(.ROLE_ROWS, .STACK_LINES) | .STACK_LINES = stack_lines |
    if $table and ([route_errors] | length == 0) then .ROLE_ROWS = role_rows else . end;
  def rendered($template):
    project($template | contains("{{ROLE_ROWS}}")) as $config | $template |
    reduce ($config | to_entries[]) as $entry (.; split("{{" + $entry.key + "}}") | join($entry.value | tostring));
'
# render <template> <config stream> [<file to match>]: render each config, or emit a single matching candidate.
render() {
  local args=()
  if [ "$#" = 3 ]; then args=(--rawfile expected "$3" -e); fi
  jq -Rjs "${args[@]}" --slurpfile configs "$2" "$PROJECTION"'
    . as $template |
    if $ARGS.named | has("expected") then
      first($configs[] | rendered($template) | select(. == $ARGS.named.expected)) // false
    else $configs[] | rendered($template) end' "$1"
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

# history_blobs <repo> <ref> <path>: unique committed versions of a file, newest first.
history_blobs() {
  local blob
  local -A seen=()
  ph_look_quiet git -C "$1" log --root --full-history -m --format= --raw --no-abbrev --no-renames "$2" -- "$3" || return 1
  while read -r _ _ _ blob _; do
    ph_is_oid "$blob" && [[ "$blob" == *[1-9a-f]* ]] && [ -z "${seen[$blob]:-}" ] || continue
    seen[$blob]=1; blobs+=("$blob")
  done <<< "$GOT"
  return 0
}

# Read the config history once. A settings commit and its render may land in either order.
settings_history() {
  local blob blobs=() out="$PH_TMP/history"
  local object='try (fromjson | select(type == "object")) catch empty'
  [ -z "$HISTORY_LOADED" ] || return 0
  : > "$out" || fail "can't prepare the settings history"
  if [ -f "$PH_TMP/committed" ]; then
    jq -Rcs "$object" "$PH_TMP/committed" > "$out" || fail "can't read the settings from HEAD"
  fi
  if [ -n "$PROJECT_HEAD" ]; then
    if ! ph_look_quiet git rev-parse --is-shallow-repository || [ "$GOT" != false ]; then
      HISTORY_INCOMPLETE=1
    fi
    history_blobs "$PH_ROOT" "$PROJECT_HEAD" .ph-orch.json || HISTORY_INCOMPLETE=1
    for blob in "${blobs[@]}"; do
      if ! ph_look_blob "$blob" "$PH_TMP/historical" || ! ph_look_quiet jq -Rcs "$object" "$PH_TMP/historical"; then
        HISTORY_INCOMPLETE=1
        continue
      fi
      [ -z "$GOT" ] || printf '%s\n' "$GOT" >> "$out" || fail "can't write the settings history"
    done
  fi
  HISTORY_LOADED=1
}

# old_block_rules <template path> <version>: exact generated lines from templates with that marker.
old_block_rules() {
  local blob template header found="" blobs=()
  settings_history
  [ -e "$KIT/.git" ] && [ -s "$PH_TMP/history" ] &&
    history_blobs "$KIT" HEAD "template/$1" && : > "$PH_TMP/old.rules" || return 1
  for blob in current "${blobs[@]}"; do
    template="$KIT/template/$1"
    if [ "$blob" != current ]; then
      (cd "$KIT" && ph_look_blob "$blob" "$PH_TMP/old") || return 1
      template="$PH_TMP/old"
    fi
    IFS= read -r header < "$template" || return 1
    [[ "$header" == "$BEGIN$2 "* ]] || continue
    render "$template" "$PH_TMP/history" >> "$PH_TMP/old.rules" || return 1
    found=1
  done
  [ -n "$found" ]
}

# report_block <template path> <project path> <old version>: report lines absent from the old rendered template.
report_block() {
  local report lines="$PH_TMP/dropped" reason=""
  if [[ "$3" =~ $VERSION_RE ]] && old_block_rules "$1" "$3"; then
    LC_ALL=C grep -Fvx -f "$PH_TMP/old.rules" "$PH_TMP/block" > "$lines"
    case $? in
      0) ;;
      1) return 0 ;;
      *) fail "can't compare the old block in $2" ;;
    esac
  else
    lines=/dev/null
    reason="could not compare the old block with the kit template for $3"
  fi
  if [ -n "$HISTORY_INCOMPLETE" ]; then
    reason="${reason:+$reason. }Settings history is incomplete. Some lines may come from an earlier render."
  fi
  report="$(jq -nc --arg f "$2" --rawfile lines "$lines" --arg reason "$reason" --arg source "$lines" '
    {file:$f,lines:(if $source == "/dev/null" then null else ($lines | split("\n")[:-1]) end)} +
    (if $reason == "" then {} else {reason:$reason} end)')"
  [ -n "$report" ] || fail "can't report the old block in $2"
  DROPPED_RULES+=("$report")
}

# block <template path> <project path>: put it in the file's managed block, or on top if the file has none
block() {
  local new="$PH_TMP/out/$1" version="" path="$2" cur="$PH_TMP/cur/$2" line begin_count=0 e=0 on="" imported="" import='^@(\./)?AGENTS\.md[[:space:]]*$'
  local fresh=() before=() after=() inside=()
  if [ ! -e "$cur" ]; then plan "$new" "$path"; return; fi
  read_lines "$cur"
  for line in ${LINES[@]+"${LINES[@]}"}; do
    if [[ "$line" == "$BEGIN"* ]]; then
      begin_count=$((begin_count + 1)); [ "$e" = 0 ] || on=wrong; on="${on:-1}"
      read -r version _ <<< "${line#"$BEGIN"}"
      continue
    fi
    if [ "${line%$'\n'}" = "$END" ]; then e=$((e + 1)); [ "$on" = 1 ] && on="" || on=wrong; continue; fi
    [ -z "$on" ] || { inside+=("$line"); continue; }
    ! [[ "${line%$'\n'}" =~ $import ]] || imported=1
    if [ "$e" = 0 ]; then before+=("$line"); else after+=("$line"); fi
  done
  [ "$begin_count $e" = "0 0" ] || [ "$begin_count $e" = "1 1" ] || refuse "$path has $begin_count ph-orch:begin and $e ph-orch:end lines; leave exactly one block" "$path"
  [ -z "$on" ] || refuse "the ph-orch markers in $path are out of order" "$path"
  if [ "$begin_count" = 1 ]; then
    printf '%s' "${inside[@]}" > "$PH_TMP/block" || fail "can't read the old block in $path"
    report_block "$1" "$path" "${version:-unknown}"
  fi
  read_lines "$new"
  for line in "${LINES[@]}"; do   # an import the project already has outside the block isn't repeated inside it
    [ -n "$imported" ] && [[ "${line%$'\n'}" =~ $import ]] || fresh+=("$line")
  done
  [ "$begin_count" = 1 ] || { after=($'\n' ${before[@]+"${before[@]}"}); before=(); }
  printf '%s' ${before[@]+"${before[@]}"} "${fresh[@]}" ${after[@]+"${after[@]}"} > "$PH_TMP/merged" || fail "can't merge $path"
  plan "$PH_TMP/merged" "$path"
}

# from_kit <template path> <file>: does the file match an earlier version of its template? A kit without history has none
from_kit() {
  local blob configs blobs=()
  [ -e "$KIT/.git" ] || return 1
  history_blobs "$KIT" HEAD "template/$1" || fail "can't read the kit's history of $1"
  configs="$PH_TMP/empty-config"
  settings_history
  if [ -s "$PH_TMP/history" ]; then configs="$PH_TMP/history"; fi
  for blob in "${blobs[@]}"; do
    (cd "$KIT" && ph_look_blob "$blob" "$PH_TMP/old") || fail "can't read an earlier version of $1"
    render "$PH_TMP/old" "$configs" "$2" > "$PH_TMP/old.out"
    case $? in
      0) if same "$PH_TMP/old.out" "$2"; then return 0; fi ;;  # jq can normalise invalid UTF-8
      1) ;;
      *) fail "can't render an earlier version of $1" ;;
    esac
  done
  return 1
}

# ledger <path>: give every Active table an Autonomy column after Waiting on, with gated in each row, and add the Cleanup
# table. Nothing else changes
ledger() {
  local path="$1" cur="$PH_TMP/cur/$1" rec f i k w="" need="" added="" active="" lines legend n=0 div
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
  cleanup_table "$path"
  if [ -z "$need$added" ]; then LEDGER_STATE=current; return; fi
  for legend in ${need:+Autonomy GBrain}; do   # the template explains both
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
# cleanup_table <path>: in ledger's lines, add the template's Cleanup section above the Log, or at the end without one, and
# set added. The sweep edits the rows under any heading that starts with Cleanup, so another section of that name has to
# be renamed first
cleanup_table() {
  local i line on="" have="" at="" columns='|ID|Module|Finding|Evidence|PR|Date|Deferred|Status|'
  for i in "${!lines[@]}"; do
    line="${lines[$i]%$'\r'}"
    case "$line" in
      "## Cleanup") on=1; have="${have:-other}" ;;
      "## Cleanup"*) have=other; break ;;
      "## "*) on=""; [ -n "$at" ] || ! [[ "${line,,}" =~ ^\#\#[[:space:]]+log[[:space:]]*$ ]] || at="$i" ;;
      "|"*) [ -z "$on" ] || [ "${line//[[:space:]]/}" != "$columns" ] || have=kit ;;
    esac
  done
  [ "$have" != other ] || refuse "$1 already has a Cleanup section that isn't the kit's table; rename its heading first" "$1"
  [ -z "$have" ] || return 0
  ph_look sed -n '/^## Cleanup$/,/^## Log$/{/^## Log$/!p}' "$KIT/template/docs/wip/LEDGER.md" && [[ "${GOT//[[:space:]]/}" == "##Cleanup"*"$columns"* ]] || fail "can't read the Cleanup table in the ledger template"
  at="${at:-${#lines[@]}}"
  [ "$at" = 0 ] || [[ "${lines[at - 1]}" =~ ^[[:space:]]*$ ]] || GOT=$'\n'"$GOT"
  [ "$at" = "${#lines[@]}" ] || GOT+=$'\n\n'"${lines[$at]}"
  lines[at]="$GOT"; added=1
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
     else "REQUIRED_CHECKS: an array of check names that must pass, null for every reported check, or [] once the user has confirmed there is no CI of any kind" end),
    (if .SWARM_MAX | (type == "number" and . >= 0 and . == floor) or (type == "string" and test("^[0-9]+$")) then empty
     else "SWARM_MAX: a whole number" end),
    (if .WORKTREE_SETUP | type == "string" or . == null then empty else "WORKTREE_SETUP: a string" end)'
  ph_look jq -r "$PROJECTION"'setting_errors' "$PH_TMP/next" || fail "can't check routing and stack settings"
  [ -z "$GOT" ] || mapfile -t needs <<< "$GOT"
  jq -e "$PROJECTION"'project(true)' "$PH_TMP/next" > "$PH_TMP/projected" || fail "can't project .ph-orch.json"
  ph_look jq -Rrs --slurpfile v "$PH_TMP/projected" '[scan("\\{\\{([A-Z_]+)\\}\\}") | .[0]] | unique[] | select($v[0][.] == null) | . + ": missing"' "${FILES[@]/#/$KIT/template/}" || fail "can't read the templates"
  while IFS= read -r line; do
    [ -z "$line" ] || [ "$line" = "ROLE_ROWS: missing" ] || needs+=("$line")
  done <<< "$GOT"
  ph_look jq -r "$why" "$PH_TMP/next" || fail "can't check .ph-orch.json"
  while IFS= read -r line; do [ -z "$line" ] || needs+=("$line"); done <<< "$GOT"
  jq -r '.WORKTREE_SETUP // "" | tostring' "$PH_TMP/next" > "$PH_TMP/setup" || fail "can't read WORKTREE_SETUP"
  if ! bash -n "$PH_TMP/setup" 2> "$PH_TMP/syntax"; then
    needs+=("WORKTREE_SETUP: not valid shell, move notes after a #: $(tail -n 1 "$PH_TMP/syntax" | sed "s|^$PH_TMP/setup: ||")")
  fi
  [ "${#needs[@]}" -eq 0 ] || refuse "set these in .ph-orch.json first" "${needs[@]}"
}

# targets <root> → TARGETS, for each of FILES a path under the root: a regular file or absent, reached without a link, and
# neither named twice nor the folder of another one
targets() {
  local f to p bad=(); local -A seen=([.ph-orch.json]=1)
  TARGETS=()
  for f in "${FILES[@]}"; do
    to="$(target "$f")"; TARGETS+=("$to")
    ph_look realpath -m -- "$1/$to" || fail "can't resolve $to"
    if [ "$GOT" != "$1/$to" ] || [[ "$to" == .git/* ]]; then bad+=("$to: a link, or not a plain path inside $1"); continue; fi
    [ -z "${seen[$to]:-}" ] || bad+=("$to: used for two files, check DOCS, DECISIONS and LEDGER")
    seen[$to]=1
    [ ! -e "$1/$to" ] || [ -f "$1/$to" ] || bad+=("$to: not a regular file")
  done
  for to in "${TARGETS[@]}"; do
    p="$to"
    while [[ "$p" == */* ]]; do
      p="${p%/*}"
      [ -z "${seen[$p]:-}" ] || bad+=("$p: used for a file and for the folder of $to")
      [ ! -e "$1/$p" ] || [ -d "$1/$p" ] || bad+=("$p: not a folder")
    done
  done
  [ "${#bad[@]}" -eq 0 ] || refuse "the kit can't manage these paths; nothing was changed" "${bad[@]}"
}

# clean: refuse unless git can show, undo and commit everything this could write
clean() {
  local bad=() line f tracked
  [ ! -L .ph-orch.json ] || bad+=(".ph-orch.json: a link")
  ph_look_quiet git status --porcelain --no-renames --untracked-files=no || fail "can't read git status"
  while IFS= read -r line; do [ -z "$line" ] || [ "${line:3}" = .ph-orch.json ] || bad+=("${line:3}"); done <<< "$GOT"
  ph_look_quiet git --literal-pathspecs -c core.quotepath=off ls-files -- "${TARGETS[@]}" || fail "can't list the committed files"
  tracked=$'\n'"$GOT"$'\n'
  for f in "${TARGETS[@]}"; do [ ! -e "$f" ] || [[ "$tracked" == *$'\n'"$f"$'\n'* ]] || bad+=("$f: not committed"); done
  ph_look_hidden "$PH_ROOT" "${TARGETS[@]}" .ph-orch.json || fail "can't tell whether git hides changes to the kit's files"
  while IFS= read -r line; do [ -z "$line" ] || bad+=("$line: git status can't see changes to it"); done <<< "$GOT"
  ph_look_quiet git -c core.quotepath=off check-ignore -- "${TARGETS[@]}" .ph-orch.json   # tracked files don't count as ignored
  case $? in 0) while IFS= read -r line; do bad+=("$line: ignored by git"); done <<< "$GOT" ;; 1) [ ! -s "$PH_TMP/err" ] ;; *) false ;; esac ||
    fail "can't tell which files git ignores"
  [ "${#bad[@]}" -eq 0 ] || refuse "commit, set aside or stop ignoring these first; nothing was changed" "${bad[@]}"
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
    mv -f -- "${TEMPS[$i]}" "$f" || fail "can't replace $f"
  done
}

ph_cli_start
case "$#:${1:-}" in
  0:) ;;
  2:--render) RENDER_TO="$2"; [[ "$RENDER_TO" == /* ]] || fail "usage: upgrade.sh --render <absolute path of an empty folder>" ;;
  *) fail "usage: upgrade.sh [--render <dir>]" ;;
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
ph_look jq -c "$PROJECTION"'effective_roles as $seats | [derived[] | select($seats[.] == null)]' "$PH_TMP/next" ||
  fail "can't report unset derived roles"
UNSET_DERIVED="$GOT"
for f in "${FILES[@]}"; do
  mkdir -p "$PH_TMP/out/$(dirname "$f")" && render "$KIT/template/$f" "$PH_TMP/next" > "$PH_TMP/out/$f" && [ -s "$PH_TMP/out/$f" ] || fail "can't render $f"
  ph_look grep -noE '\{\{[A-Z_]+\}\}' "$PH_TMP/out/$f"
  case $? in 1) ;; 0) refuse "$f still has a placeholder after rendering" "$GOT" ;; *) fail "can't check $f" ;; esac
done
if [ -n "$RENDER_TO" ]; then
  ph_look realpath -m -- "$RENDER_TO" || fail "can't resolve $RENDER_TO"
  RENDER_TO="$GOT"
  [[ "$RENDER_TO/" != "$PH_ROOT/"* ]] || refuse "$RENDER_TO is inside the project"
  if [ -e "$RENDER_TO" ]; then
    ph_look_quiet ls -A -- "$RENDER_TO" || fail "can't look into $RENDER_TO"
    [ -d "$RENDER_TO" ] && [ -z "$GOT" ] || refuse "$RENDER_TO isn't an empty folder"
  fi
  targets "$RENDER_TO"
  for i in "${!FILES[@]}"; do
    to="$RENDER_TO/${TARGETS[$i]}"
    mkdir -p "$(dirname "$to")" && (set -C; cat -- "$PH_TMP/out/${FILES[$i]}" > "$to") || fail "can't write $to"
  done
  ph_cli_report "done" 0 --arg d "$RENDER_TO" --argjson unset "$UNSET_DERIVED" '{outcome:"done",rendered:$d,unsetDerivedRoles:$unset}'
fi

PH_STEP="reading the project's files"
printf '{}\n' > "$PH_TMP/empty-config" || fail "can't prepare the historical comparison"
targets "$PH_ROOT"
# the rule orch-ledger applies on every call: a ledger outside it could never be updated again
[[ "$LEDGER" == "$DOCS"/?* && ! "/$LEDGER/" =~ //|/\.\.?/ ]] ||
  refuse "orch-ledger only works on a ledger inside DOCS, so nothing was changed. Move the ledger there and update LEDGER first" "LEDGER: $LEDGER isn't inside $DOCS/"
clean
mkdir -p "$PH_TMP/cur" && cp -- "$PH_TMP/config" "$PH_TMP/cur/.ph-orch.json" || fail "can't copy .ph-orch.json"
for f in "${TARGETS[@]}"; do
  [ -e "$f" ] || continue
  mkdir -p "$PH_TMP/cur/$(dirname "$f")" && cat -- "$f" > "$PH_TMP/cur/$f" || fail "can't read $f"
done
# Gate settings always compare against HEAD, independently of the rendering history.
if ph_look_quiet git rev-parse -q --verify HEAD; then
  PROJECT_HEAD="$GOT"; _ph_settings_at "$PROJECT_HEAD" "$PH_TMP/committed"
else
  [ $? = 1 ] && [ ! -s "$PH_TMP/err" ]
fi &&
  GATE="$(ph_settings_change "$PH_TMP/committed" "$PH_TMP/next")" || fail "can't compare the gate settings with the last commit"
for f in "${FILES[@]}"; do
  to="$(target "$f")"
  case " $MANAGED " in *" $f "*) block "$f" "$to"; continue ;; esac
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

printf '%s\n' "${DROPPED_RULES[@]}" | jq -cs . > "$PH_TMP/dropped.json" || fail "can't build the dropped rules report"
# shellcheck disable=SC2034 # used by lib.sh
PH_STEP="writing the files"
publish
lists="$(jq -nc --args '$ARGS.positional' -- ${PLANNED[@]+"${PLANNED[@]}"} &&
  jq -nc --args '$ARGS.positional' -- ${CUSTOMISED[@]+"${CUSTOMISED[@]}"})" || fail "everything is written, but the report could not be built"
mapfile -t lists <<< "$lists"
ph_cli_report "done" 0 --arg from "$FROM" --arg to "$TO" --arg l "$LEDGER_STATE" --arg g "$GATE" --argjson unset "$UNSET_DERIVED" --argjson w "${lists[0]}" --argjson c "${lists[1]}" --slurpfile d "$PH_TMP/dropped.json" \
  '{outcome:"done",from:$from,to:$to,written:$w,customised:$c,ledger:$l,gateSettings:$g,droppedRules:$d[0],unsetDerivedRoles:$unset}'
