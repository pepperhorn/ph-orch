# shellcheck shell=bash
# The gate settings in .ph-orch.json: is a change to them looser, stricter or neither? Sourced, never executed, by
# lead-guard, lead-post and orch-gate. docs/plans/kit-v14.md, "Settings", has the keys and what they mean.

PH_SETTINGS=.ph-orch.json

# ph_settings_change <before> <after> → prints looser, stricter or same, comparing the parsed values of two JSON files.
# A file that doesn't exist means no settings. Looser wins if any key is looser. A key that is present but invalid sends
# every merge to the human, so making one invalid is stricter and repairing it is looser. A file that isn't one JSON
# object makes every key invalid. Returns 1, printing nothing, if it can't compare them: never read that as "same".
ph_settings_change() {
  local before="$1" after="$2" no_before="" no_after="" out
  [ -e "$before" ] || { before=/dev/null; no_before=1; }
  [ -e "$after" ] || { after=/dev/null; no_after=1; }
  out="$(jq -nr --rawfile b "$before" --rawfile a "$after" --arg nb "$no_before" --arg na "$no_after" '
    # Each reader gives {v: value}, or null for an invalid one.
    def key($k; $missing; read): if has($k) then .[$k] | read else {v: $missing} end;
    def rank($words): . as $v | [range($words | length) | select($words[.] == $v)] | if length == 1 then {v: .[0]} else null end;
    def whole: if type == "string" and test("^[0-9]+$") then tonumber else . end
      | if type == "number" and . >= 0 and . == floor then . else null end;
    def list(item): if type == "array" then map(item) | if any(.[]; . == null) then null else {v: unique} end else null end;
    def name: if type == "string" and . != "" then . else null end;
    def text: if . == null or . == "" then {v: null} elif type == "string" then {v: .} else null end;
    def settings: {
      merge:     key("AUTO_MERGE"; 0; rank(["off", "small", "policy"])),
      lines:     key("AUTO_MERGE_MAX_LINES"; 50; whole | if . == null then null else {v: ([., 250] | min)} end),
      stage:     key("AUTO_MERGE_STAGE"; 0; rank(["shadow", "first", "full"])),
      resumed:   key("AUTO_MERGE_RESUMED"; []; list(whole)),
      deploys:   key("MERGE_DEPLOYS"; 0; rank(["unknown", "yes", "no"])),
      confirmed: key("VERIFY_CONFIRMED"; null; text),
      verify:    key("VERIFY_CMD"; null; text),
      paths:     key("PROTECTED_PATHS"; []; list(name)),
      checks:    key("REQUIRED_CHECKS"; null; if . == null then {v: null} else list(name) end)
    };
    def read($missing): if $missing != "" then {} else try fromjson catch null end
      | if type == "object" then settings else {} end;

    def more($x; $y): if $y > $x then "looser" else "stricter" end;
    def lost($x; $y): if ($x - $y) != [] then "looser" else "stricter" end;   # a list where each entry adds a limit
    def change($k; differs): .[0][$k] as $x | .[1][$k] as $y |
      if $x == $y then "same" elif $x == null then "looser" elif $y == null then "stricter"
      else [$x.v, $y.v] | differs end;
    [$b, $a] as $raw | [($raw[0] | read($nb)), ($raw[1] | read($na))] |
    [ change("merge", "lines", "stage", "deploys"; more(.[0]; .[1])),
      change("resumed"; lost(.[1]; .[0])),              # each entry lifts a stop
      change("paths"; lost(.[0]; .[1])),
      change("verify"; "looser"),                       # nobody has said the new command is as good as the old one
      change("confirmed"; if .[1] == null then "stricter" else "looser" end),
      # null: every reported check must pass. A list ignores the checks it leaves out, and [] needs none at all.
      change("checks"; if .[0] == null then "looser" elif .[1] == null then (if .[0] == [] then "stricter" else "looser" end)
        else lost(.[0]; .[1]) end)
    ] | if index("looser") then "looser" elif index("stricter") then "stricter" else "same" end' 2>/dev/null)" || return 1
  case "$out" in looser|stricter|same) printf '%s\n' "$out" ;; *) return 1 ;; esac
}

_ph_settings_git() { git -C "$PH_ROOT" "$@" 2>/dev/null; }

# _ph_settings_at <commit or tree> <file>: write that version there, or remove the file if it has none. 1 if unreadable
_ph_settings_at() {
  local entry; rm -f "$2"
  entry="$(_ph_settings_git ls-tree --full-tree "$1" -- "$PH_SETTINGS")" || return 1
  [ -n "$entry" ] || return 0
  entry="${entry%%$'\t'*}"
  _ph_settings_git cat-file blob "${entry##* }" > "$2"
}

# _ph_settings_looser <commit or ""> <commit> <temp folder>: 0 if the second one's settings are known to be looser
_ph_settings_looser() {
  rm -f "$3/before"
  { [ -z "$1" ] || _ph_settings_at "$1" "$3/before"; } && _ph_settings_at "$2" "$3/after" &&
    [ "$(ph_settings_change "$3/before" "$3/after")" = looser ]
}

# ph_settings_quoted <commit>: does its message have a line  Human: "<quote>"
ph_settings_quoted() { _ph_settings_git log -1 --format=%B "$1" | grep -qE '^Human: ".*[^[:space:]"].*"[[:space:]]*$'; }

# ph_settings_unconfirmed <remote ref> <commit> → the commits up to that one, not yet on the remote, that loosen a gate
# setting without the human's words. One that is undone again by then doesn't count, nor does a merge that is no looser
# than one of its parents, or anything that can't be compared: orch-gate checks what reaches the base branch.
ph_settings_unconfirmed() {
  local c p tmp
  tmp="$(mktemp -d 2>/dev/null)" || return 0
  while IFS= read -r c; do
    ph_settings_quoted "$c" && continue
    while IFS= read -r p; do
      _ph_settings_looser "$p" "$c" "$tmp" && _ph_settings_looser "$p" "$2" "$tmp" || continue 2
    done <<< "$(_ph_settings_git rev-parse "$c^@")"
    printf '%s\n' "$c"
  done < <(_ph_settings_git rev-list --reverse "$2" --not "$1" -- "$PH_SETTINGS")
  rm -rf "$tmp"
}

# ph_settings_names <commit…> → abc1234 "subject", …
ph_settings_names() {
  local c names=()
  for c in "$@"; do names+=("$(_ph_settings_git log -1 --format='%h "%s"' "$c")"); done
  ph_list "${names[@]}"
}
