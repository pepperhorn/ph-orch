#!/usr/bin/env bash
# Self-contained tests for the ph-orch hooks. Usage: bash tests/hooks-test.sh
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
H="$KIT/hooks"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '     got: %s\n' "$2"; }

# --- fake gh ------------------------------------------------------------------
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
[ -n "${FAKE_GH_FAIL:-}" ] && exit 1
echo '[{"number":5,"title":"tracked by hash","url":"https://github.com/o/r/pull/5"},
{"number":7,"title":"tracked by url","url":"https://github.com/o/r/pull/7"},
{"number":9,"title":"stray pr","url":"https://github.com/o/r/pull/9"},
{"number":12,"title":"prefix of 123","url":"https://github.com/o/r/pull/12"},
{"number":77,"title":"tracked in done","url":"https://github.com/o/r/pull/77"},
{"number":99,"title":"only in suggestions","url":"https://github.com/o/r/pull/99"},
{"number":100,"title":"only in suggestions by url","url":"https://github.com/o/r/pull/100"}]'
EOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH" PH_ORCH_PR_CACHE_TTL=0
unset PH_ORCH_GUARD

# --- repo -----------------------------------------------------------------------
R="$T/repo"; mkdir -p "$R/docs/wip" "$R/src"
cd "$R" || exit 1
git init -q -b main; git config user.email t@t; git config user.name t
echo '{"MAIN_BRANCH":"main","DOCS":"docs","STOP_MAX_BLOCKS":2,"LEAD_PATHS":["scripts/ci/*"]}' > .ph-orch.json
write_ledger() {
cat > docs/wip/LEDGER.md <<'EOF'
# WIP Ledger

## Active

| K | Title | Status | Waiting on | Owner | PR |
|---|---|---|---|---|---|
| 0001 | a | dispatched | child t-1 | codex | |
| 0002 | b | in-review | | codex | #5 |
| 0003 | c | ready | lead: merge it | codex | https://github.com/o/r/pull/7 |
| 0004 | d | blocked | | codex | |
| 0005 | e | merged | — | codex | |
| 0006 | f | planned | | | |
| 0007 | g | in-review | ci | codex | |
| 0008 | h | parked | lead: later | | |
| 0009 | i | changes-requested | review t-9 | | #123 |

## Done / closed

| K | Title | PR | Merged | Notes |
|---|---|---|---|---|
| 0000 | old | x | | |
| 0010 | done one | https://github.com/o/r/pull/77 | 2026-11-01 | |

## Suggestions

| S | Kind | Suggestion | Evidence | Effort (S/M/L) | Value | Source | Status |
|---|---|---|---|---|---|---|---|
| S1 | efficiency | dedupe loader | see #99 and https://github.com/o/r/pull/100 | S | M | review | new |

## Log
2026-11-02 0010 merged — see #99
EOF
}
write_ledger
echo x > src/app.js
git add -A; git commit -qm init
git worktree add -q "$T/wt" -b orch/0001-x 2>/dev/null

j() { jq -n "$@"; }
guard() { printf '%s' "$1" | bash "$H/lead-guard.sh"; }
denied() { printf '%s' "$1" | jq -e '.hookSpecificOutput.permissionDecision == "deny"' >/dev/null 2>&1; }

expect_deny()  { local o; o="$(guard "$2")"; if denied "$o"; then ok "$1"; else bad "$1" "$o"; fi; }
expect_allow() { local o; o="$(guard "$2")"; if [ -z "$o" ]; then ok "$1"; else bad "$1" "$o"; fi; }

# --- lead-guard -------------------------------------------------------------------
expect_deny  "guard: Edit src denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:($c+"/src/app.js")}}')"
expect_deny  "guard: relative Write src denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:"src/new.js"}}')"
expect_allow "guard: Edit docs allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:($c+"/docs/specs/0001-x.md")}}')"
expect_allow "guard: Edit ledger allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:($c+"/docs/wip/LEDGER.md")}}')"
expect_allow "guard: AGENTS.md allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/AGENTS.md")}}')"
expect_allow "guard: LEAD_PATHS glob allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/scripts/ci/x.sh")}}')"
expect_deny  "guard: ../ escape back into src denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/docs/../src/a.js")}}')"
expect_allow "guard: outside root allowed" "$(j --arg c "$R" --arg o "$T/scratch/n.md" '{cwd:$c,tool_name:"Write",tool_input:{file_path:$o}}')"
expect_deny  "guard: NotebookEdit denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"NotebookEdit",tool_input:{notebook_path:"nb.ipynb"}}')"
expect_allow "guard: Read ignored" "$(j --arg c "$R" '{cwd:$c,tool_name:"Read",tool_input:{file_path:"src/app.js"}}')"

P_SRC=$'*** Begin Patch\n*** Update File: src/app.js\n@@\n-x\n+y\n*** End Patch'
P_DOC=$'*** Begin Patch\n*** Add File: docs/notes.md\n+hi\n*** End Patch'
P_MOVE=$'*** Begin Patch\n*** Update File: docs/a.md\n*** Move to: src/a.md\n*** End Patch'
P_REL=$'*** Begin Patch\n*** Add File: notes.md\n+hi\n*** End Patch'
expect_deny  "guard: codex apply_patch array src denied" "$(j --arg c "$R" --arg p "$P_SRC" '{cwd:$c,tool_name:"apply_patch",tool_input:{command:["apply_patch",$p]}}')"
expect_allow "guard: codex apply_patch docs allowed" "$(j --arg c "$R" --arg p "$P_DOC" '{cwd:$c,tool_name:"apply_patch",tool_input:{command:["apply_patch",$p]}}')"
expect_deny  "guard: apply_patch input field src denied" "$(j --arg c "$R" --arg p "$P_SRC" '{cwd:$c,tool_name:"apply_patch",tool_input:{input:$p}}')"
expect_deny  "guard: apply_patch move into src denied" "$(j --arg c "$R" --arg p "$P_MOVE" '{cwd:$c,tool_name:"apply_patch",tool_input:{patch:$p}}')"
expect_allow "guard: patch relative to docs workdir allowed" "$(j --arg c "$R" --arg w "$R/docs" --arg p "$P_REL" '{cwd:$c,tool_name:"apply_patch",tool_input:{command:["apply_patch",$p],workdir:$w}}')"
expect_deny  "guard: patch relative to root workdir denied" "$(j --arg c "$R" --arg w "$R" --arg p "$P_REL" '{cwd:$c,tool_name:"apply_patch",tool_input:{command:["apply_patch",$p],workdir:$w}}')"
expect_deny  "guard: bash heredoc apply_patch src denied" "$(j --arg c "$R" --arg p "apply_patch <<'EOF'"$'\n'"$P_SRC"$'\nEOF' '{cwd:$c,tool_name:"Bash",tool_input:{command:$p}}')"
expect_allow "guard: plain bash ignored" "$(j --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"npm test && git status"}}')"

echo y > src/app.js; git add src/app.js
expect_deny  "guard: git commit with staged src denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git commit -m wip"}}')"
expect_deny  "guard: codex exec array git commit denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"exec_command",tool_input:{command:["bash","-lc","git commit -m wip"]}}')"
expect_allow "guard: git commit --dry-run allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git commit --dry-run -m wip"}}')"
git reset -q
mkdir -p docs/specs; echo s > docs/specs/a.md; git add docs/specs/a.md
expect_allow "guard: git commit docs-only allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git commit -m docs"}}')"
expect_deny  "guard: git commit -am with dirty src denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git commit -am docs"}}')"
expect_deny  "guard: git add -A && commit denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git add -A && git commit -m all"}}')"
expect_deny  "guard: git add src && commit denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git add src/app.js && git commit -m x"}}')"
expect_allow "guard: git add docs && commit allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git add docs/specs/a.md && git commit -m x"}}')"
git reset -q; git checkout -q -- src/app.js; rm -rf docs/specs

# review r1 regressions: git global options, message text, pathspecs, --only, -a vs untracked
echo d > docs/a.md; git add docs/a.md; git commit -qm 'docs a'
cmd() { j --arg c "$R" --arg x "$1" '{cwd:$c,tool_name:"Bash",tool_input:{command:$x}}'; }
echo y > src/app.js; git add src/app.js
expect_deny  "guard: git -c k=v commit with staged src denied" "$(cmd 'git -c core.hooksPath=/dev/null commit -m fix')"
expect_deny  "guard: --dry-run inside message text still denied" "$(cmd "git commit -m 'document --dry-run behavior'")"
expect_deny  "guard: --git-dir/--work-tree commit denied" "$(cmd "git --no-pager --git-dir=.git --work-tree . commit -m x")"
expect_deny  "guard: env-prefixed commit denied" "$(cmd 'GIT_AUTHOR_NAME=x git commit -m x')"
expect_deny  "guard: bash -c nested commit denied" "$(cmd "bash -c 'git commit -m x'")"
echo e > docs/a.md
expect_allow "guard: commit --only docs pathspec with src staged allowed" "$(cmd 'git commit --only -m docs -- docs/a.md')"
expect_allow "guard: commit docs pathspec (implicit --only) allowed" "$(cmd 'git commit -m docs docs/a.md')"
expect_deny  "guard: commit --include docs pathspec with src staged denied" "$(cmd 'git commit -i -m docs -- docs/a.md')"
o="$(guard "$(j --arg c "$R" --arg u "$U" '{cwd:$c,tool_name:"Bash",tool_input:{command:("git -C "+$u+" commit -m x")}}')")"
[ -z "$o" ] && ok "guard: git -C another repo ignored" || bad "guard: git -C another repo ignored" "$o"
git reset -q
expect_deny  "guard: commit -- src pathspec with empty index denied" "$(cmd 'git commit -m fix -- src/app.js')"
expect_deny  "guard: cd src && commit relative pathspec denied" "$(cmd 'cd src && git commit -m fix -- app.js')"
expect_deny  "guard: multi-line command commit denied" "$(cmd $'npm test\ngit commit -am fix')"
git checkout -q -- src/app.js
echo u > src/untracked.js
expect_allow "guard: commit -am docs ignores untracked src" "$(cmd 'git commit -am docs')"
expect_deny  "guard: add -A && commit picks up untracked src" "$(cmd 'git add -A && git commit -m all')"
expect_allow "guard: add -u && commit ignores untracked src" "$(cmd 'git add -u && git commit -m docs')"
rm -f src/untracked.js; git checkout -q -- docs/a.md

echo y > src/app.js; git add src/app.js
o="$(PH_ORCH_PARSER=legacy guard "$(cmd 'git -c a=b commit -m x')")"; denied "$o" && ok "guard: legacy fallback denies staged src" || bad "guard: legacy fallback denies staged src" "$o"
o="$(PH_ORCH_PARSER=legacy guard "$(cmd 'git commit --dry-run -m x')")"; [ -z "$o" ] && ok "guard: legacy fallback allows --dry-run" || bad "guard: legacy fallback allows --dry-run" "$o"
git reset -q; git checkout -q -- src/app.js

# review r1: patch text inside written content is not a patch
expect_allow "guard: Write docs containing a patch example allowed" "$(j --arg c "$R" --arg p "$P_SRC" '{cwd:$c,tool_name:"Write",tool_input:{file_path:"docs/a.md",content:$p}}')"
expect_allow "guard: Edit docs with patch in new_string allowed" "$(j --arg c "$R" --arg p "$P_SRC" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"docs/a.md",old_string:"d",new_string:$p}}')"
expect_allow "guard: MultiEdit docs with patch text allowed" "$(j --arg c "$R" --arg p "$P_SRC" '{cwd:$c,tool_name:"MultiEdit",tool_input:{file_path:"docs/a.md",edits:[{old_string:"d",new_string:$p}]}}')"

# unborn HEAD repo
R2="$T/repo2"; mkdir -p "$R2/docs" "$R2/src"; git -C "$R2" init -q -b main
echo '{"MAIN_BRANCH":"main"}' > "$R2/.ph-orch.json"; echo s > "$R2/src/a.js"; echo d > "$R2/docs/a.md"
git -C "$R2" add src/a.js docs/a.md
expect_deny  "guard: unborn HEAD commit with staged src denied" "$(j --arg c "$R2" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git commit -m init"}}')"
expect_allow "guard: unborn HEAD docs pathspec allowed" "$(j --arg c "$R2" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git commit -m d -- docs/a.md"}}')"

expect_allow "guard: linked worktree silent" "$(j --arg c "$T/wt" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:($c+"/src/app.js")}}')"
o="$(PH_ORCH_GUARD=0 guard "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"src/app.js"}}')")"
[ -z "$o" ] && ok "guard: PH_ORCH_GUARD=0 silent" || bad "guard: PH_ORCH_GUARD=0 silent" "$o"
touch .git/ph-orch-noguard
expect_allow "guard: .git/ph-orch-noguard silent" "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"src/app.js"}}')"
rm .git/ph-orch-noguard
git switch -q -c side
expect_allow "guard: non-main branch silent" "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"src/app.js"}}')"
git switch -q main
U="$T/plain"; mkdir -p "$U"; git -C "$U" init -q -b main
expect_allow "guard: unconfigured repo silent" "$(j --arg c "$U" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"x.js"}}')"
o="$(printf 'not json' | bash "$H/lead-guard.sh"; echo "rc=$?")"
[ "$o" = "rc=0" ] && ok "guard: garbage input exits 0 silently" || bad "guard: garbage input exits 0 silently" "$o"

# --- lead-stop --------------------------------------------------------------------
stop() { printf '%s' "$(j --arg c "${2:-$R}" --arg s "$1" '{cwd:$c,session_id:$s,stop_hook_active:false}')" | bash "$H/lead-stop.sh"; }
o="$(stop s1)"; r="$(printf '%s' "$o" | jq -r '.reason // empty' 2>/dev/null)"
if printf '%s' "$o" | jq -e '.decision == "block"' >/dev/null 2>&1; then ok "stop: blocks with outstanding work"; else bad "stop: blocks with outstanding work" "$o"; fi
for k in "0002 (in-review)" "0003 (ready): lead: merge it" "0005 (merged)" "PR #9 not in the ledger: stray pr" "PR #12 not in the ledger" "PR #99 not in the ledger" "PR #100 not in the ledger"; do
  case "$r" in *"$k"*) ok "stop: lists $k" ;; *) bad "stop: lists $k" "$r" ;; esac
done
for k in "0001" "0004" "0006" "0007" "0008" "0009" "PR #5 " "PR #7 " "PR #77 " "S1"; do
  case "$r" in *"$k"*) bad "stop: omits $k" "$r" ;; *) ok "stop: omits $k" ;; esac
done
o="$(stop s1)"; printf '%s' "$o" | jq -e '.decision == "block"' >/dev/null 2>&1 && ok "stop: 2nd identical block" || bad "stop: 2nd identical block" "$o"
o="$(stop s1)"; if printf '%s' "$o" | jq -e '(.decision == null) and (.systemMessage | test("released after 2"))' >/dev/null 2>&1; then ok "stop: releases after STOP_MAX_BLOCKS"; else bad "stop: releases after STOP_MAX_BLOCKS" "$o"; fi
o="$(stop s1)"; [ -z "$o" ] && ok "stop: stays quiet after release while unchanged" || bad "stop: stays quiet after release while unchanged" "$o"
o="$(stop s2)"; printf '%s' "$o" | jq -e '.decision == "block"' >/dev/null 2>&1 && ok "stop: other session counted separately" || bad "stop: other session counted separately" "$o"
sed -i 's/| 0005 | e | merged | — |/| 0005 | e | merged | human: confirm deploy |/' docs/wip/LEDGER.md
o="$(stop s1)"; r="$(printf '%s' "$o" | jq -r '.reason // empty')"
if printf '%s' "$o" | jq -e '.decision == "block"' >/dev/null 2>&1 && [[ "$r" != *0005* ]]; then ok "stop: progress resets count and drops human row"; else bad "stop: progress resets count and drops human row" "$o"; fi
o="$(stop s1)"; printf '%s' "$o" | jq -e '.decision == "block"' >/dev/null 2>&1 && ok "stop: new digest blocks twice" || bad "stop: new digest blocks twice" "$o"

o="$(FAKE_GH_FAIL=1 stop s3)"; r="$(printf '%s' "$o" | jq -r '.reason // empty')"
if [[ "$r" == *0002* && "$r" != *"PR #"* ]]; then ok "stop: gh failure skips PR sweep"; else bad "stop: gh failure skips PR sweep" "$o"; fi

cat > docs/wip/LEDGER.md <<'EOF'
## Active
| K | Status | Waiting on |
|---|---|---|
| 0001 | dispatched | child t-1 |
| 0002 | in-review | review t-2 |
| 0003 | ready | ci |
EOF
jq '.SWEEP_PRS=false' .ph-orch.json > .p && mv .p .ph-orch.json
o="$(stop s1)"; [ -z "$o" ] && ok "stop: silent when everything waits on others" || bad "stop: silent when everything waits on others" "$o"
[ "$(jq -r 'has("s1")' .git/ph-orch-stop-state.json)" = false ] && ok "stop: clears session state when clean" || bad "stop: clears session state when clean" "$(cat .git/ph-orch-stop-state.json)"

cat > docs/wip/LEDGER.md <<'EOF'
## Active
| K | Title | Status |
|---|---|---|
| 0001 | old ledger | dispatched |
| 0002 | old ledger | planned |
EOF
o="$(stop s4)"; r="$(printf '%s' "$o" | jq -r '.reason // empty')"
if [[ "$r" == *"0001 (dispatched): no Waiting on recorded"* && "$r" != *0002* ]]; then ok "stop: ledger without Waiting on column"; else bad "stop: ledger without Waiting on column" "$o"; fi
o="$(stop s5 "$T/wt")"; [ -z "$o" ] && ok "stop: linked worktree silent" || bad "stop: linked worktree silent" "$o"

# --- session-start ---------------------------------------------------------------
write_ledger; jq '.SWEEP_PRS=true' .ph-orch.json > .p && mv .p .ph-orch.json
ss() { printf '%s' "$(j --arg c "$1" --arg s "$2" '{cwd:$c,source:$s}')" | bash "$H/session-start.sh"; }
o="$(ss "$R" startup)"; m="$(printf '%s' "$o" | jq -r '.hookSpecificOutput.additionalContext // empty')"
if [[ "$m" == *"3 ledger item(s) need you"* && "$m" == *"4 open PR(s) not in the ledger (#9, #12, #99, #100)"* && "$m" == *orch-sweep* ]]; then ok "session: lead status summary"; else bad "session: lead status summary" "$o"; fi
o="$(ss "$R" resume)"; [ -n "$o" ] && ok "session: resume also reports" || bad "session: resume also reports" "$o"
o="$(ss "$R" compact)"; [ -z "$o" ] && ok "session: compact silent" || bad "session: compact silent" "$o"
o="$(ss "$T/wt" startup)"; [ -z "$o" ] && ok "session: worktree silent" || bad "session: worktree silent" "$o"
o="$(ss "$U" startup)"; [[ "$o" == *"no .ph-orch.json"* ]] && ok "session: unconfigured repo offers orch-init" || bad "session: unconfigured repo offers orch-init" "$o"
o="$(ss "$U" resume)"; [ -z "$o" ] && ok "session: unconfigured resume silent" || bad "session: unconfigured resume silent" "$o"
touch "$U/.git/ph-orch-skip"
o="$(ss "$U" startup)"; [ -z "$o" ] && ok "session: ph-orch-skip silent" || bad "session: ph-orch-skip silent" "$o"
o="$(ss "$KIT" startup)"; [ -z "$o" ] && ok "session: kit itself silent" || bad "session: kit itself silent" "$o"

# --- install.sh (fake HOME) -----------------------------------------------------
FH="$T/home"; mkdir -p "$FH/.codex"
echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"other"}]}]}}' > "$FH/.codex/hooks.json"
HOME="$FH" bash "$KIT/install.sh" >/dev/null 2>&1; HOME="$FH" bash "$KIT/install.sh" >/dev/null 2>&1
for f in "$FH/.claude/settings.json" "$FH/.codex/hooks.json"; do
  n="$(jq '[.hooks.SessionStart[], .hooks.PreToolUse[], .hooks.Stop[] | .hooks[].command | select(test("ph-orch|hooks/(session-start|lead-guard|lead-stop)"))] | length' "$f" 2>/dev/null)"
  [ "$n" = 3 ] && ok "install: 3 hooks once in ${f#"$FH"/}" || bad "install: 3 hooks once in ${f#"$FH"/}" "$n"
done
[ "$(jq -r '.hooks.Stop[0].hooks[0].command' "$FH/.codex/hooks.json")" = other ] && ok "install: existing Codex hook kept first" || bad "install: existing Codex hook kept first"
[ -L "$FH/.claude/skills/orch-sweep" ] && [ -L "$FH/.codex/skills/orch-sweep" ] && ok "install: orch-sweep linked" || bad "install: orch-sweep linked"

echo "---"; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
