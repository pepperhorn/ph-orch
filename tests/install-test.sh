#!/usr/bin/env bash
# Self-contained tests for what reaches a machine and a project with a release: install.sh and update.sh from kit v13, and
# the orch-init upgrade of v13, v12 and v3 projects, each judged afterwards by the real merge gate.
# Usage: bash tests/install-test.sh [part]
# Everything runs under a temp HOME, with fake claude and codex and the fake gh of tests/gate-test.sh. Old projects are
# rendered from the kit's own history, so this needs a full clone.
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PARTS="links update small off v12 v3 retry setup roles prefixed stack rollback ledger wording"; PART="${1:-}"
if [ -z "$PART" ]; then
  n=0; for p in $PARTS; do [ $((n += 1)) -le "$(nproc)" ] || wait -n; bash "$0" "$p" > "$T/$p.log" 2>&1 & done; wait
  for p in $PARTS; do cat "$T/$p.log"; done | grep -v '^TOTAL '
  for p in $PARTS; do tail -n 1 "$T/$p.log" | grep '^TOTAL ' || echo "TOTAL 0 1 (part $p stopped early)"; done |
    awk '{ p += $2; f += $3; if (NF > 3) print } END { print "---"; print p " passed, " f " failed"; exit f > 0 }'
  exit
fi
part() { [ "$PART" = "$1" ]; }
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '     got: %s\n' "${2:0:1500}"; }
same() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2"; fi; }          # <name> <got> <expected>
json() { if jq -es "length == 1 and (.[0] | $3)" <<< "$2" >/dev/null 2>&1; then ok "$1"; else bad "$1" "$2"; fi; }   # <name> <output> <jq test>

# --- the fixture of gate-test.sh, up to the line that builds it: a temp HOME, the fake gh, PRs and reviews
unset CLAUDE_CONFIG_DIR CODEX_HOME GEMINI_CLI_HOME XDG_CACHE_HOME PH_ORCH_BIN_DIR PH_ORCH_GBRAIN_ENV PH_ORCH_TE_DIR PH_ORCH_GUARD
sed -n '/^export HOME=/,/^template$/p' "$KIT/tests/gate-test.sh" | sed '$d' > "$T/fixture.sh"
grep -q '^template()' "$T/fixture.sh" || { bad "tests/gate-test.sh has the fixture"; echo "TOTAL 0 1"; exit 1; }
. "$T/fixture.sh"
[[ "$HOME" == "$T"/* ]] || { bad "the tests have a HOME of their own"; echo "TOTAL 0 1"; exit 1; }
export PH_ORCH_TOKENECONOMIZER=0 PH_ORCH_UPDATE_INTERVAL=0
printf '#!/bin/sh\necho "$0 $*" >> "$HOME/calls"\n' > "$T/bin/claude"; cp "$T/bin/claude" "$T/bin/codex"; chmod +x "$T/bin/claude" "$T/bin/codex"
V13=2ce8206 V12=f187230 V3=a6d2c55   # the commits that released them
NEW="$(cat "$KIT/VERSION")"; COMMANDS="orch-ledger orch-gate orch-merge orch-cleanup orch-runners"

# --- a machine
linked() { local s out=""; for s in $COMMANDS; do [ "$(readlink "$HOME/.local/bin/$s")" != "$1/scripts/$s" ] || out+="$s "; done; echo "$out"; }   # <kit>
if part links; then
  mkdir -p "$HOME/.claude" "$HOME/.codex"
  o="$(bash "$KIT/install.sh" 2>&1)"; same "links: install.sh works" "$?" 0
  same "links: every command is linked" "$(linked "$KIT")" "$COMMANDS "
  for s in $COMMANDS; do
    o="$(cd "$T" && PATH="$HOME/.local/bin:$PATH" "$s" 2>/dev/null)"; json "links: $s runs through its link" "$o" 'has("error")'
  done
  o="$(PATH="/usr/bin:/bin:$T/bin" bash "$KIT/install.sh" 2>&1 | grep '^NOTE.*PATH')"; for s in $COMMANDS; do [[ "$o" == *"$s"* ]] || bad "links: the PATH note names $s" "$o"; done
  cp "$HOME/.claude/settings.json" "$T/settings"; bash "$KIT/install.sh" >/dev/null 2>&1; cmp -s "$T/settings" "$HOME/.claude/settings.json" && ok "links: a second install changes no hook" || bad "links: a second install changes no hook"
  rm "$HOME/.local/bin/orch-gate"; echo mine > "$HOME/.local/bin/orch-gate"
  o="$(bash "$KIT/install.sh" 2>&1)"; same "links: a real file in the way fails the install and stays" "$? $(cat "$HOME/.local/bin/orch-gate")" "1 mine"
  bash "$KIT/install.sh" --backup >/dev/null 2>&1; same "links: --backup moves it aside" "$? $(linked "$KIT")$(cat "$HOME"/.local/bin/orch-gate.bak.*)" "0 $COMMANDS mine"
  [ ! -e "$HOME/calls" ] && ok "links: no plugin or MCP call was needed" || bad "links: no plugin or MCP call was needed" "$(cat "$HOME/calls")"
fi
if part update; then   # a machine on v13, when the release reaches main
  C="$T/checkout"; O="$T/kit.git"; mkdir -p "$HOME/.claude" "$HOME/.codex"
  git init -q --bare -b main "$O"; git clone -q "$KIT" "$C" 2>/dev/null; git -C "$C" checkout -q -B main "$V13" 2>/dev/null; git -C "$C" remote set-url origin "$O"; git -C "$C" push -q origin main
  git -C "$C" remote set-head origin main
  bash "$C/install.sh" >/dev/null 2>&1; same "update: v13 installs three commands" "$? $(linked "$C")" "0 orch-ledger orch-merge orch-cleanup "
  up() { bash "$C/update.sh" --auto; echo "$?"; }; last() { tail -n 1 "$HOME/.cache/ph-orch/update.log" | cut -d' ' -f2-; }
  same "update: which v13 then leaves alone" "$(up) $(last)" "0 up to date at $(git -C "$C" rev-parse HEAD | cut -c1-7)"
  cp "$HOME/.claude/settings.json" "$T/claude"; cp "$HOME/.codex/hooks.json" "$T/codex"
  git clone -q "$O" "$T/release"; rm -rf "$T/release"/*   # this working tree is the release
  (cd "$KIT" && git ls-files -z --cached --others --exclude-standard | tar -c --null -T -) | tar -x -C "$T/release"; git -C "$T/release" add -A; git -C "$T/release" commit -qm release; git -C "$T/release" push -q origin main
  same "update: v13's own update.sh installs the release" "$(up) $(last) $(cat "$C/VERSION")" "0 install.sh ok $NEW"
  same "update: with every command" "$(linked "$C")" "$COMMANDS "
  cmp -s "$T/claude" "$HOME/.claude/settings.json" && cmp -s "$T/codex" "$HOME/.codex/hooks.json" && ok "update: and the hooks as they were, so Codex asks for no new trust" || bad "update: and the hooks as they were, so Codex asks for no new trust"
  same "update: once is enough" "$(up) $(last)" "0 up to date at $(git -C "$C" rev-parse HEAD | cut -c1-7)"
  # turning it off, as the README says: when the switch reaches a machine, and how to see that it has
  shown="$(sed -n '/^### Turning it off/,/^## /p' "$KIT/README.md" | grep -E '^ *grep ')"; cap() { PATH="$HOME/.local/bin:$PATH" bash -c "${shown:-false}"; }
  same "off: the README's check finds the installed cap" "$(cap)" "MAX_STAGE=full"
  sed -i 's/^MAX_STAGE=full$/MAX_STAGE=shadow/' "$T/release/scripts/orch-gate"; git -C "$T/release" commit -qam off; git -C "$T/release" push -q origin main
  same "off: a session within the hour skips the update" "$(PH_ORCH_UPDATE_INTERVAL=3600 up) $(cap)" "0 MAX_STAGE=full"
  touch "$C/.git/ph-orch-noupdate"; same "off: .git/ph-orch-noupdate stops the one at session start" "$(up) $(cap)" "0 MAX_STAGE=full"
  same "off: and ./update.sh, which says so" "$(cd "$C" && ./update.sh) $(cap)" "skip: .git/ph-orch-noupdate MAX_STAGE=full"
  rm "$C/.git/ph-orch-noupdate"; o="$(cd "$C" && PH_ORCH_UPDATE_INTERVAL=3600 ./update.sh)"; same "off: without that file, ./update.sh doesn't wait for the hour" "$? $(cap)" "0 MAX_STAGE=shadow"
  git init -q -b main "$T/p"; echo '{"kitVersion":"v13"}' > "$T/p/.ph-orch.json"
  o="$(jq -n --arg c "$T/p" '{cwd:$c,source:"startup"}' | PH_ORCH_AUTOUPDATE=0 bash "$C/hooks/session-start.sh")"
  [[ "$o" == *"set up with kit v13, and the installed kit is $NEW"*"run the orch-init skill to upgrade it"* ]] && ok "update: the next session upgrades a v13 repo" || bad "update: the next session upgrades a v13 repo" "$o"
fi

# --- a project
jq -n '{DOCS:"docs",DECISIONS:"docs/decisions",LEDGER:"docs/wip/LEDGER.md",DECISIONS_REL:"decisions",LEDGER_REL:"wip/LEDGER.md",MAIN_BRANCH:"main",
  VERIFY_CMD:"npm test",WORKTREE_SETUP:"npm ci",PORT_BASE:"5200",REMOTE:"origin",MERGE:"squash",GBRAIN_PROJECT:"projects/x",AUTO_MERGE:"small",AUTO_MERGE_MAX_LINES:"50",LEAD_HARNESS:"any",SWEEP_PRS:true}
  + ([("SPEC","IMPL","ALT","UI","UI_ALT","ARCH","ARCH_ALT","PERF","REVIEW","ALT_REVIEW","EXTRA_REVIEW") | {(. + "_PROVIDER"):"codex",(. + "_MODEL"):"latest:sol",(. + "_OPTIONS"):"{}"}] | add)' > "$T/values.json"
RELEASED="$T/released"
rendered() { # <kit commit> <config> <folder>: the templates of that kit, as the project got them
  local f; mkdir -p "$RELEASED" "$3"; git -C "$KIT" archive "$1" template | tar -x -C "$RELEASED" || bad "FIXTURE: kit $1 isn't in the history. Is this a shallow clone?"
  while IFS= read -r f; do
    mkdir -p "$3/$(dirname "$f")"; jq -Rjs --slurpfile v "$2" 'reduce ($v[0] | to_entries[]) as $e (.; split("{{" + $e.key + "}}") | join($e.value | tostring))' "$RELEASED/template/$f" > "$3/$f"
  done < <(cd "$RELEASED/template" && find . -type f | sed 's|^\./||'); rm -rf "$RELEASED"
}
add_row() { # <K> <title> <status> <waiting on> <PR>: an Active row, whatever columns the ledger has
  K="$1" TI="$2" ST="$3" WA="$4" PRS="$5" awk '{print} /^\| K \| Title \| Status/ {n = split($0, h, "|"); getline; print; row = "|"
    for (i = 2; i < n; i++) {c = h[i]; gsub(/^ +| +$/, "", c); v = c == "K" ? ENVIRON["K"] : c == "Title" ? ENVIRON["TI"] : c == "Status" ? ENVIRON["ST"] : c == "Waiting on" ? ENVIRON["WA"] : c == "Autonomy" ? "gated" : c == "PR" ? ENVIRON["PRS"] : c == "Updated" ? "2026-12-01" : ""; row = row (v == "" ? " |" : " " v " |")} print row}' "$L" > "$T/l" && cat "$T/l" > "$L"
}
project() { # <kit commit> <config>: a repo in use on that kit, with work of its own in every place an upgrade touches
  rm -rf "$R" "$W" "$T/origin.git" "$FAKE" "$T/was"; mkdir -p "$FAKE/prs" "$R"; cd "$R" || exit 1
  git init -q --bare -b main "$T/origin.git"; git init -q -b main .; git remote add origin "$T/origin.git"
  rendered "$1" "$2" "$R"; cp "$2" .ph-orch.json; mkdir -p src docs/specs docs/plans docs/decisions
  { echo '# Ours, above'; cat AGENTS.md; printf '\n## House rules\nkeep me\n'; } > a && mv a AGENTS.md; echo 'our note' >> CLAUDE.md
  echo '- our own heading' >> docs/plans/_TEMPLATE.md; echo '# ADR 1' > docs/decisions/0001-x.md; seq_lines 5 > src/app.js; echo '{"permissions":{}}' > .claude/settings.json
  printf -- '# Spec\n- **Status:** approved\n- **Autonomy:** gated\n' > docs/specs/0007-x.md; printf '## Tasks\n### T1 — x\n- **Depends on:** —\n' > docs/plans/0007-x.md
  add_row 0007 "[quick] x" in-review "review 0007-review-r1" "#1"; add_row 0005 'pipes \| in a title' blocked "human: pick one" ""
  awk '{print} /^\| K \| Title \| PR/ {getline; print; print "| 0004 | done thing | #3 | 2026-11-30 | GBrain: none |"} /^\| S \| Kind/ {getline; print; print "| 1 | stack | use x | src/app.js:1 | S | high | lead | declined: no |"}' "$L" > "$T/l" && cat "$T/l" > "$L"
  printf '%s\n' '2026-12-02 0007 dispatched→in-review — a note' '  that goes on' '2026-12-01 0004 merged→closed — x. GBrain: pending' '' '## Our notes' '' '| Module | Status |' '|---|---|' '| cleanup | open |' >> "$L"
  git add -A; git commit -qm "in use"; git push -qu origin main; cp -a "$R" "$T/was"
}
cfg() { jq "$1" "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"; }
upgrade() { O="$(cd "$R" && bash "$KIT/skills/orch-init/upgrade.sh")"; }
guard() { jq -n --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git push origin main"}}' | (cd "$R" && bash "$KIT/hooks/lead-guard.sh") | jq -r '.hookSpecificOutput.permissionDecision // empty'; }
commit() { # <message> [allowed|deny]: commit what changed on main, ask lead-guard about the push, and push
  git -C "$R" add -A; git -C "$R" commit -qm "$1"; local g; g="$(guard)"
  [ -z "${2:-}" ] || same "$NAME: lead-guard on '${1%%$'\n'*}' $([[ "$1" == *Human:* ]] && echo with || echo without) a quote" "${g:-allowed}" "$2"
  git -C "$R" push -q origin main
}
# old_ledger <file> <version>: an upgraded ledger without what the upgrade adds
old_ledger() {
  sed '/^## Cleanup$/,/^## Log/{/^## Log/!d}' "$1" | if [ "$2" = v13 ]; then cat; else
    sed -E '/^> (Autonomy|GBrain):/d' | perl -pe '$on = /^## Active/ if /^## /; s/^((?:\|(?:\\.|[^|\\])*){4})\|(?:\\.|[^|\\])*/$1/ if $on && /^\|/'; fi
}
own() { awk '/ph-orch:begin/ {on = 1; seen = 1; next} /ph-orch:end/ {on = 0; next} !on' "$1"; }   # a managed file outside the block
kept() { # <version>: everything the project wrote is still there, to the byte
  local f lost="" b="$T/was"
  while IFS= read -r f; do
    case "$f" in
      AGENTS.md|CLAUDE.md|GEMINI.md|docs/LEAD.md) cmp -s <(own "$b/$f") <(own "$R/$f") ;;
      docs/wip/LEDGER.md) cmp -s "$b/$f" <(old_ledger "$R/$f" "$1") ;;
      .ph-orch.json) jq -en --slurpfile a "$b/$f" --slurpfile b "$R/$f" --argjson but "${CHANGED:-[]}" '$a[0] | to_entries | all(.key as $k | ($k | IN("kitVersion", $but[])) or $b[0][$k] == .value)' >/dev/null ;;
      *) cmp -s "$b/$f" "$R/$f" || { [ -e "$R/$f" ] && jq -e --arg f "$f" '.written | index($f)' <<< "$O" >/dev/null && cmp -s "$T/then/$f" "$b/$f"; } ;;   # one that nobody had edited
    esac || lost+="$f "
  done < <(git -C "$b" ls-files)
  same "$NAME: nothing the project wrote is lost" "$lost" ""
}
template_section() { sed -n '/^## Cleanup$/,/^## Log$/{/^## Log$/!p}' "$KIT/template/docs/wip/LEDGER.md"; }
upgraded() { # <from>: the upgrade itself, up to a second run that changes nothing
  rendered "$2" "$T/was/.ph-orch.json" "$T/then"
  upgrade; json "$NAME: the upgrade is done, and changes no gate setting" "$O" ".outcome == \"done\" and .from == \"$1\" and .to == \"$NEW\" and .ledger == \"upgraded\" and .gateSettings == \"same\" and .customised == [\"docs/plans/_TEMPLATE.md\"]"
  kept "$1"
  same "$NAME: the ledger has the template's Cleanup table, above the Log" "$(sed -n '/^## Cleanup$/,/^## /{/^## Log/!p}' "$R/$L")$(grep -A999 '^## Cleanup' "$R/$L" | grep '^## ' | paste -sd'|')" "$(template_section)## Cleanup|## Log|## Our notes"
  same "$NAME: every file is at $NEW" "$(cat "$R/AGENTS.md" "$R/CLAUDE.md" "$R/GEMINI.md" "$R/docs/LEAD.md" | grep -c "^<!-- ph-orch:begin $NEW ")$(grep -rlE "ph-orch:begin v|\{\{" "$R" --include='*.md' | wc -l)$(jq -r .kitVersion "$R/.ph-orch.json")" "44$NEW"
  same "$NAME: the report lists what changed" "$(git -C "$R" status --porcelain -uall | cut -c4- | sort)" "$(jq -r '.written[]' <<< "$O" | sort)"
  commit "chore: upgrade ph-orch to $NEW" allowed
  upgrade; json "$NAME: a second run has nothing to do" "$O" '.outcome == "done" and .written == [] and .ledger == "current" and .gateSettings == "same"'
  same "$NAME: and changes nothing" "$(git -C "$R" status --porcelain -uall)" ""
}
# --- its first PR on the new kit, judged by the real gate. The log is written by the real orch-ledger
log() { local o; o="$(cd "$R" && "$KIT/scripts/orch-ledger" set "${2:-0007}" --log "$1")"; jq -e '.outcome == "updated"' <<< "$o" >/dev/null || bad "$NAME: orch-ledger works on the ledger" "$o"; }
first_pr() {
  git clone -q "$T/origin.git" "$W"; git -C "$W" switch -qc orch/0007-x; new_pr 1 orch/0007-x; printf '%s' "${1-$CI}" > "$FAKE/checks"; change 'seq_lines 100 109 > src/new.js'
  echo '{"key":"0007","kind":"quick","autonomy":"gated","implementer":{"vendor":"OpenAI","thread":"thread:impl"},"reviews":[]}' > "$IN"
  log "implementer thread:impl, gpt-6.3-sol, OpenAI; worktree /w"; review a 1 Anthropic
}
human_for() { check; want "$1" 2 ".outcome == \"human\" and .would == \"$2\" and ([.reasons[].code] | unique) == ($3 | sort)"; }   # <name> <would> <codes>
keep() { rm -rf "$T/kept"; mkdir "$T/kept"; cp -a "$R" "$W" "$T/origin.git" "$FAKE" "$IN" "$T/kept/"; }
back() { cd "$T" || exit 1; rm -rf "$R" "$W" "$T/origin.git" "$FAKE"; cp -a "$T/kept/." "$T/"; cd "$R" || exit 1; }
SAID=$'\n\nHuman: "no, merging deploys nothing, and yes, npm test is the real suite"'
ANSWERS='.MERGE_DEPLOYS = "no" | .VERIFY_CONFIRMED = .VERIFY_CMD | .PROTECTED_PATHS = ["billing/**"]'
NAME="$PART"

if part small || part off; then
  jq --arg m "$PART" '. + {kitVersion:"v13",REQUIRED_CHECKS:["test"],SWARM_MAX:4,AUTO_MERGE:$m,context:{claude:{}},LEAD_PATHS:["notes/*"]}' "$T/values.json" > "$T/v13.json"
  project "$V13" "$T/v13.json"; upgraded v13 "$V13"
  same "$NAME: AUTO_MERGE stays, and no stage is written" "$(jq -c '[.AUTO_MERGE, has("AUTO_MERGE_STAGE"), has("AUTO_MERGE_RESUMED"), has("MERGE_DEPLOYS")]' "$R/.ph-orch.json")" "[\"$PART\",false,false,false]"
  first_pr; OFF="$(part off && echo '"auto-merge-off",')"
  human_for "$NAME: a small approved PR waits for the human, and not for the upgrade's sake" human "[$OFF\"stage-shadow\",\"deploys-unknown\"]"; keep
  cfg "$ANSWERS"; commit "chore: confirm the merge gate settings" deny
  human_for "$NAME: answers without the human's words are unconfirmed" human "[$OFF\"stage-shadow\",\"settings-unconfirmed\"]"; back
  cfg "$ANSWERS"; commit "chore: confirm the merge gate settings$SAID" allowed
  human_for "$NAME: with them, only the stage$(part off && echo ' and AUTO_MERGE') is left" "$(part off && echo human || echo allowed)" "[$OFF\"stage-shadow\"]"
  if part small; then
    keep; cfg '.AUTO_MERGE_STAGE = "first"'; commit $'chore: stage first\n\nHuman: "move it to first"' allowed; check; want "small: until the human moves the stage up" 0 '.outcome == "allowed" and .by == "policy"'
    back; cfg '.PROTECTED_PATHS += ["src/pay/**"]'; commit "chore: protect more" allowed; human_for "small: a stricter setting needs no quote" allowed '["stage-shadow"]'
    keep; cfg '.REQUIRED_CHECKS = ["deploy"]'; commit $'chore: checks\n\nHuman: "use deploy"' allowed; input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"merge it", pr:1, sha:$s}'
    check; want "small: a job that only runs after a merge can't be required, not even with approval" 2 '.outcome == "not-ready" and ([.reasons[].code] | index("checks-pending"))'; back
    onmain "sed -i 's/\[quick\] x/x/' $L" title; input '.kind = "planned"'; human_for "small: a plan from before the upgrade has no size yet" human '["stage-shadow","size-unknown"]'
  fi
fi
if part v12; then
  jq '. + {kitVersion:"v12",SWARM_MAX:8}' "$T/values.json" > "$T/v12.json"; project "$V12" "$T/v12.json"
  upgrade; json "v12: refuses until REQUIRED_CHECKS is there" "$O" '.outcome == "refused" and (.needs | length == 1 and (.[0] | startswith("REQUIRED_CHECKS")))'; same "v12: having written nothing" "$(git -C "$R" status --porcelain -uall)" ""
  cfg '.REQUIRED_CHECKS = null'; CHANGED='["SWARM_MAX"]' upgraded v12 "$V12"; same "v12: SWARM_MAX goes from the old default to the new one" "$(jq .SWARM_MAX "$R/.ph-orch.json")" 4
  same "v12: every Active row is gated" "$(awk -F' *[|] *' '/^## /{on = /Active/} on && /^\| 0/' "$R/$L" | sed 's/\\|/!/' | awk -F' *[|] *' '{print $2, $6}' | paste -sd,)" "0005 gated,0007 gated"
  first_pr; human_for "v12: the upgrade leaves nothing unconfirmed" human '["stage-shadow","deploys-unknown"]'; keep
  cfg '.REQUIRED_CHECKS = ["test"]'; commit "chore: checks" deny; human_for "v12: naming the checks loosens, so it needs the human's words" human '["stage-shadow","deploys-unknown","settings-unconfirmed"]'; back
  cfg ".REQUIRED_CHECKS = [\"test\"] | $ANSWERS"; commit "chore: confirm the merge gate settings$SAID" allowed; human_for "v12: one quote covers the whole batch" allowed '["stage-shadow"]'
fi
if part retry; then   # an upgrade that stopped halfway, redone with the commands orch-init gives
  I="$KIT/skills/orch-init/SKILL.md"; jq '. + {kitVersion:"v12",SWARM_MAX:8}' "$T/values.json" > "$T/v12.json"; project "$V12" "$T/v12.json"; REAL_MV="$(command -v mv)"; mkdir "$T/fault"
  stops_at() { # <path>: the upgrade is killed right after it has put this file in place
    printf '#!/usr/bin/env bash\n%q "$@" || exit 1\n[ "${@: -1}" != %q ] || { kill -KILL "$PPID"; sleep 1; }\n' "$REAL_MV" "$1" > "$T/fault/mv"; chmod +x "$T/fault/mv"
    { O="$(cd "$R" && PATH="$T/fault:$PATH" bash "$KIT/skills/orch-init/upgrade.sh")"; } 2>/dev/null
  }
  redo() { # <name>: the skill's two commands, as written there
    local c="git stash push --include-untracked -m \"ph-orch interrupted upgrade <date>\"" s="git stash show --include-untracked --stat" l had
    for l in "$c" "$s"; do sed 's/^ *//' "$I" | grep -qxF -- "$l" || { bad "$1: orch-init has the command: $l"; return; }; done
    had="$( (git diff HEAD --name-only; git ls-files --others --exclude-standard) | sort)"; eval "${c/<date>/2026-12-30}" >/dev/null; STAT="$(eval "$s")"
    same "$1: everything is as committed" "$(git status --porcelain -uall)" ""
    same "$1: and all of it is in the stash" "$( (git diff --name-only 'stash@{0}^1' 'stash@{0}'; git ls-tree -r --name-only 'stash@{0}^3' 2>/dev/null) | sort)" "$had"
  }
  finished() { # <name>: commit exactly what the script lists, as orch-init says, and look at the commit
    json "$1: the redone upgrade is done" "$O" '.outcome == "done" and .from == "v12" and .gateSettings == "same" and (.written | index(".ph-orch.json"))'
    mapfile -t f < <(jq -r '.written[]' <<< "$O"); git add -- "${f[@]}"; git commit -qm "chore: upgrade ph-orch to $NEW"
    same "$1: the commit is at $NEW, settings included, with nothing left over" "$(git show HEAD:.ph-orch.json | jq -r .kitVersion) $(git show HEAD:docs/LEAD.md | grep -c "ph-orch:begin $NEW ") $(git status --porcelain -uall)" "$NEW 1 "
    CHANGED='["SWARM_MAX"]' kept v12; git reset -q --hard origin/main
  }
  rendered "$V12" "$T/was/.ph-orch.json" "$T/then"
  for at in AGENTS.md docs/LEAD.md .ph-orch.json; do
    NAME="retry, killed at $at"; cfg '.REQUIRED_CHECKS = null'; stops_at "$at"; [ -z "$O" ] && [ -n "$(git status --porcelain)" ] || bad "FIXTURE: $NAME" "$O"
    redo "$NAME"; cfg '.REQUIRED_CHECKS = null'; upgrade; finished "$NAME"
  done
  NAME="retry, a gate answer too early"; cfg '.REQUIRED_CHECKS = null | .MERGE_DEPLOYS = "no"'; upgrade; json "$NAME: it shows" "$O" '.outcome == "done" and .gateSettings == "looser"'
  redo "$NAME"; cfg '.REQUIRED_CHECKS = null'; upgrade; finished "$NAME"
  NAME="retry, a new file edited in between"; cfg '.REQUIRED_CHECKS = null'; stops_at .ph-orch.json; [ -f docs/PRODUCT.md ] && ! git ls-files --error-unmatch docs/PRODUCT.md >/dev/null 2>&1 || bad "FIXTURE: $NAME"
  echo "a note from the human" >> docs/PRODUCT.md; cp docs/PRODUCT.md "$T/edited"; n="$(git stash list | wc -l)"
  redo "$NAME"; [[ "$STAT" == *docs/PRODUCT.md* ]] && ok "$NAME: the list for the human names it" || bad "$NAME: the list for the human names it" "$STAT"
  cfg '.REQUIRED_CHECKS = null'; upgrade; finished "$NAME"; same "$NAME: the edit is still in the stash" "$(git show 'stash@{0}^3:docs/PRODUCT.md')" "$(cat "$T/edited")"; same "$NAME: one stash more" "$(git stash list | wc -l)" "$((n + 1))"
fi
if part v3; then   # tests/fixtures/v3-config.json is the config of a real project: pinned models, few routes, prose in WORKTREE_SETUP, no CI
  project "$V3" "$KIT/tests/fixtures/v3-config.json"; upgrade
  json "v3: refuses, naming each thing the config lacks" "$O" '.outcome == "refused" and ([.needs[] | split(":")[0]] | contains(["LEAD_HARNESS","SPEC_MODEL","UI_MODEL","EXTRA_REVIEW_MODEL","REQUIRED_CHECKS","WORKTREE_SETUP"]) and (index("ARCH_ALT_OPTIONS") == null and index("PERF_PROVIDER") == null))'
  same "v3: having written nothing" "$(git -C "$R" status --porcelain -uall)" ""
  # what orch-init does about it: the missing keys, and the note in WORKTREE_SETUP behind a #
  jq --slurpfile new "$T/values.json" '($new[0] | del(.AUTO_MERGE)) + . + {REQUIRED_CHECKS:null} | .WORKTREE_SETUP |= sub(" \\((?<n>the .*)\\)$"; "  # \(.n)")' "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"
  CHANGED='["WORKTREE_SETUP"]' upgraded v3 "$V3"
  same "v3: its pinned models stay" "$(jq -r '.IMPL_MODEL + " " + .REVIEW_MODEL + " " + .AUTO_MERGE_MAX_LINES' "$R/.ph-orch.json")" "gpt-6.2-sol claude-opus-5-5 50"
  first_pr ""; human_for "v3: without CI, nothing is unconfirmed by the upgrade" human '["stage-shadow","deploys-unknown","no-ci","checks-pending"]'
  cfg ".REQUIRED_CHECKS = [] | $ANSWERS"; commit "chore: confirm the merge gate settings$SAID" allowed; human_for "v3: no CI and a confirmed command would do" allowed '["stage-shadow"]'
  cfg '.VERIFY_CMD = "true"'; commit "chore: verify" deny; human_for "v3: another VERIFY_CMD cancels that" human '["stage-shadow","settings-unconfirmed","verify-unconfirmed"]'
fi
if part rollback; then
  jq '. + {kitVersion:"v14",SWARM_MAX:4,REQUIRED_CHECKS:["test"]}' "$T/values.json" > "$T/v14.json"
  project 0fda48b "$T/v14.json"
  base="$(git rev-parse HEAD)"
  upgrade
  json "rollback: upgrade v14 before taking new settings" "$O" '.outcome == "done" and .from == "v14" and .gateSettings == "same"'
  commit "upgrade to v15"
  upgrade_commit="$(git rev-parse HEAD)"
  cfg '.STACK=["js","web","db"] | .ROLES={
    lead:{providerInstanceId:"codex",model:"latest:sol",options:{}},
    architect:{providerInstanceId:"codex",model:"latest:astra",options:{}},
    ui:{providerInstanceId:"claudeAgent",model:"latest:opus",options:{}},
    builder:{providerInstanceId:"codex",model:"latest:sol",options:{}},
    reviewOpenAI:{providerInstanceId:"claudeAgent",model:"latest:sonnet",options:{}},
    reviewAnthropic:{providerInstanceId:"codex",model:"latest:sol",options:{}},
    simple:null, outside:null}'
  upgrade
  json "rollback: opt into roles and stack" "$O" '.outcome == "done" and .gateSettings == "same"'
  commit "opt into roles and stack"
  routing_commit="$(git rev-parse HEAD)"
  cfg '.REQUIRED_CHECKS=["test","lint"]'
  printf 'later project work\n' >> src/app.js
  printf 'later ledger entry\n' >> "$L"
  commit "keep later work and checks"

  git clone -q --no-local "$KIT" "$T/forward-kit"
  git -C "$T/forward-kit" restore --source=0fda48b --staged --worktree -- .
  printf 'v15.1\n' > "$T/forward-kit/VERSION"
  for f in AGENTS.md CLAUDE.md GEMINI.md docs/LEAD.md; do
    sed -i '1s/ph-orch:begin v14/ph-orch:begin v15.1/' "$T/forward-kit/template/$f"
  done
  git -C "$T/forward-kit" add -A && git -C "$T/forward-kit" commit -qm "publish v14 instructions as v15.1"
  git clone -q "$R" "$T/forward-project"
  O="$(cd "$T/forward-project" && bash "$T/forward-kit/skills/orch-init/upgrade.sh")"
  json "rollback: forward v15.1 restores v14 guidance and reports dropped v15 lines" "$O" '
    .outcome == "done" and .from == "v15" and .to == "v15.1" and .gateSettings == "same" and
    any(.droppedRules[]; .file == "AGENTS.md" and any(.lines[]; startswith("- Stack js"))) and
    any(.droppedRules[]; .file == "docs/LEAD.md" and any(.lines[]; startswith("| architect |")))'
  same "rollback: forward rollback does not restore generated v15 guidance" \
    "$(grep -c '^- Stack ' "$T/forward-project/AGENTS.md")$(grep -c '^| architect |' "$T/forward-project/docs/LEAD.md")" 00
  same "rollback: forward rollback keeps local guidance" "$(grep -xc 'keep me' "$T/forward-project/AGENTS.md")" 1
  same "rollback: forward rollback retains later gate answers" \
    "$(jq -c .REQUIRED_CHECKS "$T/forward-project/.ph-orch.json")" '["test","lint"]'

  if ! git revert --no-edit "$routing_commit" > "$T/revert.log" 2>&1; then
    same "rollback: only config needs conflict resolution" "$(git diff --name-only --diff-filter=U)" .ph-orch.json
    git show "$upgrade_commit:.ph-orch.json" | jq '.REQUIRED_CHECKS=["test","lint"]' > .ph-orch.json
    git add -- .ph-orch.json && GIT_EDITOR=true git revert --continue >> "$T/revert.log" 2>&1
  fi
  if ! git revert --no-edit "$upgrade_commit" >> "$T/revert.log" 2>&1; then
    same "rollback: only config conflicts undoing the upgrade" "$(git diff --name-only --diff-filter=U)" .ph-orch.json
    git show "$base:.ph-orch.json" | jq '.REQUIRED_CHECKS=["test","lint"]' > .ph-orch.json
    git add -- .ph-orch.json && GIT_EDITOR=true git revert --continue >> "$T/revert.log" 2>&1
  fi
  git show "$base:.ph-orch.json" | jq '.REQUIRED_CHECKS=["test","lint"]' > "$T/expected"
  same "rollback: project undo restores v14 config with later gate answers" "$(jq -S . .ph-orch.json)" "$(jq -S . "$T/expected")"
  git diff --quiet "$base" HEAD -- AGENTS.md CLAUDE.md GEMINI.md docs/LEAD.md &&
    ok "rollback: v14 blocks and local guidance return exactly" || bad "rollback: v14 blocks and local guidance return exactly"
  same "rollback: later product work and ledger history survive" \
    "$(tail -1 src/app.js), $(tail -1 "$L")" 'later project work, later ledger entry'
  printf '%s\n' v15 >> "$(git rev-parse --git-common-dir)/ph-orch-upgrade-skip"
  O="$(jq -n --arg cwd "$R" '{cwd:$cwd,source:"startup"}' | PH_ORCH_AUTOUPDATE=0 bash "$KIT/hooks/session-start.sh")"
  [[ "$O" != *"run the orch-init skill to upgrade it"* ]] &&
    ok "rollback: the skip keeps this project on v14" || bad "rollback: the skip keeps this project on v14" "$O"
fi
if part prefixed; then
  jq '. + {kitVersion:"v14",SWARM_MAX:4,REQUIRED_CHECKS:["test"],
    SPEC_MODEL:"gateway/openai/gpt-astra", UI_MODEL:"anthropic/claude-opus-4-6",
    REVIEW_MODEL:"deepseek/deepseek-v4-pro", ALT_REVIEW_MODEL:"openai/gpt-sol",
    ARCH_MODEL:"anthropic/claude-opus-4-6", ARCH_ALT_MODEL:"openai/gpt-astra"}' "$T/values.json" > "$T/v14.json"
  project 0fda48b "$T/v14.json"
  upgrade
  json "prefixed: legacy upgrade has every derived route" "$O" '.outcome == "done" and .gateSettings == "same" and .unsetDerivedRoles == []'
  same "prefixed: legacy challenge resolves DeepSeek" "$(grep -Fc '| challenge | codex | deepseek/deepseek-v4-pro |' docs/LEAD.md)" 1
  same "prefixed: legacy final resolves Opus" "$(grep -Fc '| final | codex | anthropic/claude-opus-4-6 |' docs/LEAD.md)" 1
  commit "upgrade with saved review pins"
  cfg '.ROLES = (. as $saved |
    {lead:"IMPL",architect:"SPEC",ui:"UI",builder:"IMPL",reviewOpenAI:"REVIEW",reviewAnthropic:"ALT_REVIEW",outside:"EXTRA_REVIEW"} |
    with_entries(.value as $k | .value = {providerInstanceId:"opencode",model:$saved[$k+"_MODEL"],options:{}}))'
  upgrade
  json "prefixed: opting into the architect has every derived route" "$O" '.outcome == "done" and .droppedRules == [] and .unsetDerivedRoles == []'
  same "prefixed: opted-in challenger resolves Opus" "$(grep -Fc '| challenge | opencode | anthropic/claude-opus-4-6 |' docs/LEAD.md)" 1
  commit "keep pins and opt into roles"
  cfg '.ROLES.architect.model="anthropic/claude-opus-4-6"'
  upgrade
  json "prefixed: Opus architect has an independent challenger and reports the high gap" "$O" '.outcome == "done" and .unsetDerivedRoles == ["highAnthropic"]'
  same "prefixed: Opus architect gets the configured Sol reviewer" "$(grep -Fc '| challenge | opencode | openai/gpt-sol |' docs/LEAD.md)" 1
  cfg '.ROLES.architect.model="openai/unrecognised" | .ROLES.ui.model="anthropic/claude-fable-5"'
  O="$(bash "$KIT/skills/orch-init/upgrade.sh" --render "$T/prefixed-preview")"
  json "prefixed: preview reports all gaps for an unknown architect and non-Opus UI" "$O" '
    .outcome == "done" and .unsetDerivedRoles == ["challenge","final","highAnthropic"]'
  same "prefixed: prefix alone never gives an unknown pin a vendor" \
    "$(grep -Fc '| challenge | unset |' "$T/prefixed-preview/docs/LEAD.md")" 1
fi
if part stack; then
  jq '. + {kitVersion:"v14",SWARM_MAX:4,REQUIRED_CHECKS:["test"]}' "$T/values.json" > "$T/v14.json"
  project 0fda48b "$T/v14.json"
  mkdir "$T/v14-kit"
  git -C "$KIT" archive 0fda48b | tar -x -C "$T/v14-kit"
  O="$(bash "$T/v14-kit/skills/orch-init/upgrade.sh")"
  json "stack: fixture matches the real v14 renderer" "$O" '.outcome == "done" and .to == "v14" and .written == []'
  git clone -q --depth 1 "file://$R" "$T/shallow"
  mkdir "$T/no-history"
  cp -a "$KIT"/{VERSION,template,hooks,skills} "$T/no-history/"
  O="$(cd "$T/shallow" && bash "$T/no-history/skills/orch-init/upgrade.sh")"
  json "stack: incomplete kit and project history both reported" "$O" '
    .outcome == "done" and (.droppedRules | length == 4 and all(.[];
      .lines == null and (.reason | contains("kit template") and contains("history is incomplete"))))'

  upgrade
  json "stack: real v14 upgrade without a stack" "$O" '
    .from == "v14" and .to == "v15" and .droppedRules == [] and .gateSettings == "same"'
  same "stack: absent STACK selects nothing" "$(grep -c '^- Stack ' AGENTS.md)" 0
  same "stack: an absent stack renders no defaults notice" "$(grep -cF 'Use defaults for new or undecided parts.' AGENTS.md)" 0
  commit "upgrade to v15" allowed

  for order in render-first config-first; do
    for choice in '["js"]' '["web"]' '["db"]' '["db","web","js"]' '[]'; do
      cfg ".STACK=$choice | .IMPL_MODEL=\"gpt-stack-$order-$(jq -r length <<< "$choice")\""
      if [ "$order" = config-first ]; then commit "save $choice" allowed; fi
      rm -rf "$T/preview"
      O="$(bash "$KIT/skills/orch-init/upgrade.sh" --render "$T/preview")"
      json "stack: preview $choice ($order)" "$O" '.outcome == "done"'
      upgrade
      json "stack: clean render $choice ($order)" "$O" '.outcome == "done" and .gateSettings == "same" and .droppedRules == []'
      same "stack: canonical selected lines ($order $choice)" "$(sed -n 's/^- Stack \([a-z]*\) — .*/\1/p' AGENTS.md)" \
        "$(jq -r '["js","web","db"][] as $k | select(index($k) != null) | $k' <<< "$choice")"
      same "stack: selected defaults preserve existing workflows ($order $choice)" \
        "$(grep -cFx 'Use defaults for new or undecided parts. Keep commands and lockfiles until migration.' AGENTS.md)" \
        "$(jq -r 'if length == 0 then 0 else 1 end' <<< "$choice")"
      same "stack: preview agrees with installed AGENTS ($order $choice)" \
        "$(sed -n '/^<!-- ph-orch:begin/,/^<!-- ph-orch:end/p' AGENTS.md)" "$(cat "$T/preview/AGENTS.md")"
      same "stack: preview agrees with installed LEAD ($order $choice)" "$(cat docs/LEAD.md)" "$(cat "$T/preview/docs/LEAD.md")"
      same "stack: one current builder row ($order $choice)" \
        "$(grep -Fc "| builder | codex | $(jq -r .IMPL_MODEL .ph-orch.json) |" docs/LEAD.md)" 1
      same "stack: local text survives ($order $choice)" "$(own AGENTS.md)" "$(own "$T/was/AGENTS.md")"
      commit "render $choice" allowed
      upgrade
      json "stack: clean repeat ($order $choice)" "$O" '.written == [] and .droppedRules == [] and .gateSettings == "same"'
      same "stack: clean checkout ($order $choice)" "$(git status --porcelain -uall)" ""
    done
  done
  sed -i '/^<!-- ph-orch:end/i Keep a genuine local rule.' AGENTS.md
  commit "local rule" allowed
  upgrade
  json "stack: genuine local rule is still surfaced" "$O" '
    .droppedRules == [{file:"AGENTS.md",lines:["Keep a genuine local rule."]}]'
  O="$(bash "$T/v14-kit/skills/orch-init/upgrade.sh")"
  json "stack: old renderer refuses downgrade" "$O" '.outcome == "refused" and (.error | contains("v15"))'
  O="$(printf '{"source":"startup","cwd":"%s"}' "$R" |
    PH_ORCH_AUTOUPDATE=0 bash "$T/v14-kit/hooks/session-start.sh")"
  [[ "$O" == *v15* && "$O" == *v14* ]] && ok "stack: old hook names both versions" || bad "stack: old hook names both versions" "$O"
fi
if part roles; then
  jq '. + {kitVersion:"v14",SWARM_MAX:4,REQUIRED_CHECKS:["test"],SPEC_MODEL:"claude-opus-4-6",
    IMPL_MODEL:"gpt-6.2-sol",UI_MODEL:"claude-opus-4-6",ARCH_MODEL:"latest:astra",
    ARCH_ALT_MODEL:"latest:opus",EXTRA_REVIEW_PROVIDER:"",EXTRA_REVIEW_MODEL:""}' "$T/values.json" > "$T/v14.json"
  project 0fda48b "$T/v14.json"
  upgrade; json "roles: released v14 upgrades with no false dropped rules" "$O" '.outcome == "done" and .droppedRules == [] and .gateSettings == "same"'
  same "roles: config and pins stay byte-for-byte except the release marker" "$(cat .ph-orch.json)" "$(sed "s/\"v14\"/\"$NEW\"/" "$T/v14.json")"
  for expectation in '| challenge | codex | latest:sol |' '| highOpenAI | codex | latest:opus |' \
    '| highAnthropic | codex | latest:astra |' '| final | codex | claude-opus-4-6 |'; do
    same "roles: legacy projection $expectation" "$(grep -Fc "$expectation" docs/LEAD.md)" 1
  done
  commit 'render legacy routes' allowed
  cfg '.ARCH_MODEL="latest:opus" | .ARCH_ALT_MODEL="latest:astra" | .SPEC_MODEL="gpt-6.3-astra" | .REVIEW_MODEL="latest:sonnet"'
  commit 'swap saved routes and change the spec author' allowed
  upgrade; json "roles: route swaps after a settings commit preserve local text" "$O" '.outcome == "done" and .droppedRules == []'
  for expectation in '| challenge | codex | latest:sonnet |' '| highOpenAI | codex | latest:opus |' '| highAnthropic | codex | latest:astra |'; do
    same "roles: swapped projection $expectation" "$(grep -Fc "$expectation" docs/LEAD.md)" 1
  done
  commit 'render swapped routes' allowed
  cfg '.SPEC_MODEL="unknown-pin" | .UI_MODEL="unknown-ui"'; commit 'save pins' allowed
  upgrade; json "roles: unknown pins render without discarding a rule" "$O" '.outcome == "done" and .droppedRules == []'
  for key in challenge final; do same "roles: unknown pins leave $key unset" "$(grep -Fc "| $key | unset |" docs/LEAD.md)" 1; done
  commit 'render saved pins' allowed
  cfg 'del(.SPEC_MODEL, .EXTRA_REVIEW_OPTIONS)'; commit 'missing settings fixture' allowed
  upgrade; json "roles: missing required triples are named before writes" "$O" '.outcome == "refused" and (.needs | sort) == ["EXTRA_REVIEW_OPTIONS: missing","SPEC_MODEL: missing"]'
  same "roles: refusal makes no changes" "$(git status --porcelain -uall)" ""
  cfg '.SPEC_MODEL="unknown-pin" | .EXTRA_REVIEW_OPTIONS={} |
    .ROLES=(["lead","architect","ui","builder","reviewOpenAI","reviewAnthropic"] |
      map({key:.,value:{providerInstanceId:"codex",model:"latest:sol",options:{reasoningEffort:"high"}}}) | from_entries) |
    .ROLES.ui={providerInstanceId:"claudeAgent",model:"latest:opus",options:{effort:"high"}} |
    .MIXED_HIGH_SAME_VENDOR=false'
  cp .ph-orch.json "$T/consent"
  upgrade; json "roles: consent changes the table and leaves the gate alone" "$O" '.outcome == "done" and .droppedRules == [] and .gateSettings == "same" and .written == ["docs/LEAD.md"]'
  same "roles: opted-in challenge uses UI" "$(grep -Fc '| challenge | claudeAgent | latest:opus |' docs/LEAD.md)" 1
  same "roles: consent keeps legacy pins and alias settings" "$(cat .ph-orch.json)" "$(cat "$T/consent")"
  commit 'save consent and render' allowed
  upgrade; json "roles: consent and render commit is idempotent" "$O" '.outcome == "done" and .written == [] and .droppedRules == []'
fi
if part setup; then   # a new project
  for m in off small; do
    NAME="setup, $m"; rm -rf "$R" "$W" "$T/origin.git" "$FAKE"; mkdir -p "$FAKE/prs" "$R/src"; cd "$R" || exit 1
    git init -q --bare -b main "$T/origin.git"; git init -q -b main .; git remote add origin "$T/origin.git"; seq_lines 5 > src/app.js
    [ "$m" = off ] || { git add -A; git commit -qm first; git push -qu origin main; }   # and one without any commit
    jq --arg m "$m" '. + {AUTO_MERGE:$m,REQUIRED_CHECKS:["test"]}' "$T/values.json" > .ph-orch.json; upgrade
    json "$NAME: every file is new, and the commit needs the human's words" "$O" '.outcome == "done" and .from == "none" and .ledger == "new" and .gateSettings == "looser"'
    same "$NAME: the ledger has one Cleanup table" "$(grep -c '^## Cleanup' "$L")" 1
    keep 2>/dev/null; OFF="$([ "$m" = small ] || echo '"auto-merge-off",')"
    for q in "" $'\n\nHuman: "yes, set it up like that"'; do
      [ -z "$q" ] || back; git add -A; git commit -qm "chore: set up ph-orch agent orchestration$q"; g="$(guard)"
      [ "$m" = off ] || same "$NAME: lead-guard on the setup commit $([ -n "$q" ] && echo with || echo without) a quote" "$g" "$([ -n "$q" ] || echo deny)"
      git push -qu origin main; add_row 0007 "[quick] x" in-review review "#1"; onmain : row; first_pr
      human_for "$NAME: $([ -n "$q" ] && echo 'with the quote, nothing is unconfirmed' || echo 'without it, every merge waits')" human "[$OFF$([ -n "$q" ] || echo '"settings-unconfirmed",')\"stage-shadow\",\"deploys-unknown\"]"
    done
  done
fi
if part ledger; then   # ledgers that have, lack or misplace something
  jq '. + {kitVersion:"v13",REQUIRED_CHECKS:["test"],SWARM_MAX:4}' "$T/values.json" > "$T/v13.json"; project "$V13" "$T/v13.json"; cp "$L" "$T/usual"
  with() { git reset -q --hard; cat "$T/usual" > "$L"; eval "$1"; cfg '.kitVersion = "v13"'; git add -A; git commit -qm case; cp "$L" "$T/before"; upgrade; }   # <shell>
  added() { # <name>: the table is there once, between blank lines, and nothing else changed but for those
    json "$1" "$O" '.outcome == "done" and .ledger == "upgraded"'
    same "$1: the template's table, once" "$(sed -n '/^## Cleanup$/,/^## /{/^## [^C]/!p}' "$L")" "$(template_section)"
    cmp -s <(grep -v '^$' "$T/before") <(sed '/^## Cleanup$/,/^## [^C]/{/^## [^C]/!d}' "$L" | grep -v '^$') && ok "$1: nothing else changes" || bad "$1: nothing else changes" "$(diff "$T/before" "$L")"
    same "$1: with a blank line on either side" "$(awk '(/^## Cleanup$/ || (seen && /^## /)) && last !~ /^\r?$/ {print} /^## Cleanup$/ {seen = 1} {last = $0}' "$L")" ""
  }
  untouched() { json "$1" "$O" '.outcome == "done" and .ledger == "current"'; same "$1: so it stays as it is" "$(cmp "$T/before" "$L" && echo same)" same; }
  refused() { json "$1" "$O" ".outcome == \"refused\" and .needs == [\"$L\"] and (.error | contains(\"Cleanup\"))"; same "$1: and nothing is written" "$(git status --porcelain -uall)" ""; }
  with "sed -i 's/^## Log/## log/' $L"; added "ledger: another spelling of Log"
  with "sed -i -z 's/\n\n## Log/\n## Log/' $L"; added "ledger: no blank line above the Log"
  with "sed -i '/^## Log/,\$d' $L; sed -i '\$d' $L"; added "ledger: no Log, so the table goes at the end"
  with "sed -i 's/\$/\r/' $L"; added "ledger: Windows line ends"; git add -A; git commit -qm x; upgrade; json "ledger: and only once" "$O" '.written == []'
  row='| 9/R1a-1 | app | x | src/app.js:1 | #9 | 2026-12-01 | 1 | open |'
  with "sed -n '/^## Cleanup/,\$p' '$KIT/template/docs/wip/LEDGER.md' | sed '/^## Log/,\$d; /^|---/a $row' > $T/s; sed -i -e '/^## Our notes/{r $T/s' -e 'N}' $L"; grep -qxF "$row" "$L" || bad "FIXTURE: a Cleanup table with a row"; untouched "ledger: a Cleanup table with rows, wherever it is"
  with "printf '\n## Cleanup\n\n- tidy the shed\n' >> $L"; refused "ledger: a section of ours with that name"
  with "printf '\n## Cleanup\n\n| Module | Status |\n|---|---|\n| a | open |\n' >> $L"; refused "ledger: or another table"
  with "printf '\n## Cleanup ideas\n\n- x\n' >> $L"; refused "ledger: or a longer name, which the sweep would take for it"
  with "sed -i 's/^## Cleanup ideas/## Ideas/; s/^## Our notes/## Cleaning/' $L"; added "ledger: once it has another name"
fi
if part wording; then
  I="$KIT/skills/orch-init/SKILL.md"; says() { local part; for part in "${@:3}"; do grep -qF -- "$part" "$2" || { bad "$1" "missing: $part"; return; }; done; ok "$1"; }
  same "wording: one version everywhere" "$(grep -ohE 'ph-orch:begin v[0-9.]+' -r "$KIT/template" | sort | uniq -c | xargs) $(grep -oE 'VERSION. \(v[0-9.]+\)|upgrade ph-orch to v[0-9.]+' "$I" | grep -oE 'v[0-9.]+' | sort -u) $(grep -oE '^\*\*Kit v[0-9.]+\*\*$' "$KIT/README.md" | head -1)" "4 ph-orch:begin $NEW $NEW **Kit $NEW**"
  rule() { # <key> <phrase>…: the one line of orch-init on that key has all of them
    local l p out=""; l="$(grep -E "^ +- (\*\*)?\`$1\`(\*\*)?: " "$I")"; [ "$(grep -c . <<< "$l")" = 1 ] || out="not one line; "
    for p in "${@:2}"; do [[ "$l" == *"$p"* ]] || out+="missing: $p; "; done; same "wording: orch-init asks for $1, and says what to do without an answer" "$out" ""
  }
  rule MERGE_DEPLOYS 'then ask with what you found' "Finding nothing doesn't show there is none" "Leave the key out if the user doesn't know" 'low-risk PRs up to 250 lines still merge, and so deploy, without asking'
  rule VERIFY_CONFIRMED "ask whether it runs the project's real tests" 'On a yes, write exactly the text of `VERIFY_CMD`' 'On anything else, leave the key out' 'the only test before the lead merges without asking'
  rule PROTECTED_PATHS 'propose globs' 'write the ones the user picks' 'Leave the key out if there are none'
  rule REQUIRED_CHECKS 'write `null` and settle it with the user' "List only checks that can report on a PR's head" 'have the user confirm the list' 'Name jobs that only run after a merge separately' 'Never put one in the list'
  says "wording: orch-init answers none of them itself" "$I" "Never write one without the user's answer, whatever you found."
  says "wording: only post-merge jobs are for the human to decide" "$I" '**If post-merge jobs are all there is**, leave `null`, which refuses every merge as well, and ask the user to decide on CI'
  says "wording: a redo never discards someone's change" "$I" "If the tree had changes before you started, or you don't know, stop and ask the user."
  says "wording: without a stash, a redo stops" "$I" "If it can't stash, as in a repo without a commit, stop and ask the user."
  says "wording: the stash is the human's" "$I" "Tell the user that the stash exists and what is in it. Never drop or pop it yourself."
  o="$(sed -n '/\*\*Redo the upgrade\*\* from/,/^3\. /p' "$I" | grep -E 'git (restore|checkout|clean|reset)|(^| )rm ')"; same "wording: a redo deletes nothing" "$o" ""
  says "wording: the README says what [] means" "$KIT/README.md" "\`[]\` means you decided that no checks are required on the PR's head"
  for w in 'at stage `full` the lead may still merge low-risk PRs up to 250 lines without asking, and each one deploys' 'from stage `first` on, once you set `REQUIRED_CHECKS` to `[]` and confirmed that `VERIFY_CMD` runs real tests' 'only low-risk PRs up to 250 lines, and only with `MERGE_DEPLOYS: no`'; do says "wording: the README tells what the gate allows: ${w:0:60}…" "$KIT/README.md" "$w"; done
  says "wording: orch-init leaves AUTO_MERGE" "$I" 'Leave `AUTO_MERGE` as it is'
  says "wording: orch-init never moves the stage" "$I" '**Never write `AUTO_MERGE_STAGE` or `AUTO_MERGE_RESUMED`** unless the user tells you to.'
  says "wording: orch-init says that every merge waits" "$I" '**every merge now waits for the user, small PRs included, until they move `AUTO_MERGE_STAGE` up**'
  says "wording: orch-init runs the runner check" "$I" '"$KIT/scripts/orch-runners"'; says "wording: and doesn't change CI" "$I" "and don't change CI yourself"
  o=""; for s in $COMMANDS; do grep -q "^| \`$s" "$KIT/README.md" && grep -qF "\`$s\`" "$I" || o+="$s "; done; same "wording: the README and orch-init know every command" "$o" ""
  lead="$KIT/template/docs/LEAD.md"
  says "wording: only the first direct request prompts routing" "$lead" "first direct human request" "explicit answers"
  says "wording: unattended work keeps saved routes" "$lead" "hooks, schedules, relays, agent messages and completions" "human: routing" "Immediate reverts"
  says "wording: routing holds require a missing or pending required choice" "$lead" "required choice" 'Unset legacy `lead` and `simple` allow work.'
  says "wording: opted-in plans use the builder and UI roles" "$lead" 'New opted-in plans use `builder` for `impl` and `ui` for `ui`.'
  says "wording: setup points to the kit template before rendering" "$I" '$KIT/template/docs/LEAD.md'
  says "wording: incomplete history needs review before restoring lines" "$I" 'Confirm which lines are local when history is incomplete.'
  says "wording: a missed sweep follows confirmed harness correction" "$lead" "missed sweep" "LEAD_HARNESS"
  says "wording: challenge checks the actual author even when inline" "$lead" "Check the actual author, including inline."
  says "wording: backups need approval and a confirmed outage" "$lead" "explicit approval" "confirmed unavailability or exhaustion" "lost reply or low balance"
  says "wording: independence is rechecked and exceptions are logged" "$lead" "Recheck independence" "single-seat" "human merge approval"
  says "wording: migration follows the upgrade and needs consent" "$I" "After the upgrade commit" "Decline or silence keeps saved routes"
  says "wording: routing edits are committed with their render" "$I" "config and generated files together" "gate settings"
  says "stack wording: applicable keys and blank default" "$I" 'Offer applicable `STACK` keys `js`, `web`, `db` (offer `js` with `web`).' 'Missing or empty selects none.' 'Show the guidance in `upgrade.sh` under `stack_lines` before consent.'
  says "stack wording: post-upgrade choice and no conversion" "$I" 'On upgrade ask after the upgrade commit.' 'Apply defaults to new projects and undecided parts.' 'Setup and upgrades never convert a stack.'
  says "stack wording: intentional managers and exceptions" "$I" 'including Bun, propose a separate pnpm migration unless tracked or explicitly excepted.' 'Keep existing commands and lockfiles until migration.' 'Record approved exceptions and reasons under PRODUCT.md constraints.'
  says "stack wording: architect reads selected defaults before design" "$KIT/skills/orch-spec/SKILL.md" 'Read the selected stack lines in AGENTS.md with PRODUCT.md' 'Extract independently testable mechanical tasks using dispatch §S.'
  says "stack wording: pnpm examples" "$I" '`pnpm lint && pnpm test && pnpm build`' 'pnpm install --frozen-lockfile'
  says "stack wording: active decisions and undo" "$KIT/README.md" 'keeps pins, active assignments and approved plans' 'later product commits, local rules, ledger history and gate settings survive' 'git revert <commit SHA>' 'git-common-dir)/ph-orch-upgrade-skip' 'touch .git/ph-orch-noupdate'
  says "wording: record or recover the previous kit SHA" "$KIT/README.md" 'Before updating, record the v14 kit’s full SHA.' 'git -C "$KIT" reflog'
  says "wording: undo stack and routing in reverse order" "$KIT/README.md" 'revert every routing and stack commit, newest first, then the upgrade commit' 'Drop the v15 keys and keep the gate answers.'
  says "wording: Alibaba routes are optional" "$KIT/README.md" 'Qwen Max and DeepSeek need an Alibaba provider configured in T3 Code.' 'use the normal task owner and the remaining independent reviewers'
  says "wording: settle derived routes before saving" "$I" '`unsetDerivedRoles`' 'Resolve required gaps with the human before saving.' 'A non-Opus UI leaves final unset.'
  says "wording: forward rollback" "$KIT/README.md" 'higher `VERSION`' 'v15.1' 'generated v15 lines in `droppedRules`' 'Bump `VERSION` for any later fix that changes rendered text.'
  says "wording: setup keeps shadow until closure" "$I" 'Keep it until the first planned item closes.'
  says "wording: waived pilot and first item" "$KIT/docs/plans/kit-v15.md" 'waived the isolated pilot' 'AC7 remains unmet' 'first planned item' 'at `shadow` until it closes'
  says "stack wording: older upgrade notices" "$I" 'v14 adds `orch-gate` records, door and risk ratings and the Cleanup table.' 'Add missing `Stands alone` lines to pre-v14 plans' 'v13 moves lead rules to LEAD.md, adds ledger Autonomy (missing spec level means `gated`) and creates empty PRODUCT.md.' 'Offer a deep vision grill and write the result.'
  same "wording: the README has nothing v14 replaced" "$(grep -nE 'calibrates severity|under the `AUTO_MERGE` limits|whatever its size' "$KIT/README.md")" ""
fi
echo "TOTAL $pass $fail"
