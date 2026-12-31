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
case "${FAKE_GH_FAIL:-}" in
  old) printf 'Unknown JSON field: "isCrossRepository"\nAvailable fields:\n' >&2; exit 1 ;;
  network) echo 'error connecting to github.com' >&2; exit 1 ;;
  ?*) exit 1 ;;
esac
if [ -n "${FAKE_GH_CROWD:-}" ]; then
  jq -n --argjson limit "${@: -1}" --argjson size "$FAKE_GH_CROWD" '
    [range(1; $size + 1) | {number:., headRefName:"fix/pr", title:"a PR", isCrossRepository:(. != 51)}] | .[:$limit]'
  exit
fi
[[ "$*" == *headRefName* ]] || exit 1
[ -z "${FAKE_GH_PR:-}" ] || { echo "$FAKE_GH_PR"; exit; }
jq 'map(.isCrossRepository = false)' <<'JSON'
[{"number":5,"title":"tracked by hash","headRefName":"fix/hash"},
{"number":7,"title":"tracked by url","headRefName":"fix/url"},
{"number":9,"title":"stray pr","headRefName":"orch/0001-t10-stray"},
{"number":12,"title":"prefix of 123","headRefName":"fix/prefix"},
{"number":20,"title":"tracked by exact task key","headRefName":"orch/0001-t1-x"},
{"number":21,"title":"tracked by branch only","headRefName":"orch/0011-t2-shard"},
{"number":22,"title":"tracked replacement branch","headRefName":"orch/0011-t3-shard-r2"},
{"number":23,"title":"tracked by bare item key","headRefName":"orch/0007-t2-cache"},
{"number":77,"title":"tracked in done","headRefName":"fix/done"},
{"number":99,"title":"only in suggestions","headRefName":"fix/suggested"},
{"number":100,"title":"only in suggestions by url","headRefName":"fix/suggested-url"},
{"number":101,"title":"branch matches only a done row","headRefName":"orch/0010-done"}]
JSON
EOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH" PH_ORCH_PR_CACHE_TTL=0 PH_ORCH_AUTOUPDATE=0   # no real kit updates from the session tests
export PH_ORCH_TOKENECONOMIZER=0   # install.sh tests use a fake TokenEconomizer below
unset PH_ORCH_GUARD CLAUDE_PROJECT_DIR CLAUDE_CONFIG_DIR CODEX_HOME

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
| 0001-t1 | a | dispatched | child 0001-t1-impl-r1 | codex | |
| 0002 | b | in-review | | codex | #5 |
| 0003 | c | ready | lead: merge it | codex | https://github.com/o/r/pull/7 |
| 0004 | d | blocked | | codex | |
| 0005 | e | merged | — | codex | |
| 0006 | f | planned | | | |
| 0007 | g | in-review | ci | codex | |
| 0008 | h | parked | lead: later | | |
| 0009 | i | changes-requested | review t-9 | | #123 |
| 0011-t2 | shard | dispatched | child 0011-t2-impl-r1 | codex | |
| 0011-t3 | shard | in-review | review 0011-t3-review-r1 | codex | |
| 0011-t4 | integration | dispatched | deps: t2 child 0011-t2-impl-r1, t3 review 0011-t3-review-r1 | | |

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
echo x > src/app.js; echo o > src/other.js; echo d > docs/a.md
git add -A; git commit -qm init
git init -q --bare "$T/origin.git"; git remote add origin "$T/origin.git"; git push -q -u origin main 2>/dev/null
git worktree add -q "$T/wt" -b orch/0001-x 2>/dev/null
U="$T/plain"; mkdir -p "$U"; git -C "$U" init -q -b main
{ [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] && [ -d "$T/wt/src" ] && [ -d "$U/.git" ]; } \
  && ok "fixture: repo, origin, worktree, plain repo built" || { bad "fixture: repo, origin, worktree, plain repo built"; exit 1; }

j() { jq -n "$@"; }
stop() { j --arg c "${2:-$R}" --arg s "$1" --arg t "${3:-}" '{cwd:$c,session_id:$s,stop_hook_active:false,transcript_path:$t}' | bash "$H/lead-stop.sh"; }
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
expect_allow "guard: GEMINI.md allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/GEMINI.md")}}')"
expect_deny  "guard: nested GEMINI.md denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/src/GEMINI.md")}}')"
cp .ph-orch.json .cfg; jq '.LEDGER="wip/LEDGER.md"' .cfg > .ph-orch.json   # a ledger outside DOCS
expect_allow "guard: archive beside the ledger allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:($c+"/wip/LEDGER-archive.md")}}')"
mv .cfg .ph-orch.json
expect_allow "guard: kit agent file allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/.claude/agents/orch-reviewer.md")}}')"
expect_allow "guard: project Claude settings allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/.claude/settings.json")}}')"
expect_allow "guard: project Codex config allowed" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/.codex/config.toml")}}')"
expect_deny "guard: local Claude settings stay outside lead scope" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/.claude/settings.local.json")}}')"

expect_deny  "guard: other agent file denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/.claude/agents/custom.md")}}')"
expect_deny  "guard: other orch- agent file denied" "$(j --arg c "$R" '{cwd:$c,tool_name:"Write",tool_input:{file_path:($c+"/.claude/agents/orch-custom.md")}}')"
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
expect_allow "guard: shell heredoc patch not parsed (lead-post judges the result)" "$(j --arg c "$R" --arg p "apply_patch <<'EOF'"$'\n'"$P_SRC"$'\nEOF' '{cwd:$c,tool_name:"Bash",tool_input:{command:$p}}')"
expect_allow "guard: plain bash ignored" "$(j --arg c "$R" '{cwd:$c,tool_name:"Bash",tool_input:{command:"npm test && git status"}}')"

# --- lead-post + push guard: run real commands, judge git's actual state ------------
cmd() { j --arg c "${2:-$R}" --arg x "$1" --arg s "${3:-sp}" '{cwd:$c,session_id:$s,tool_name:"Bash",tool_input:{command:$x}}'; }
post() { printf '%s' "$1" | bash "$H/lead-post.sh"; }
blocked() { printf '%s' "$1" | jq -e '.decision == "block"' >/dev/null 2>&1; }
fresh() { git -C "$R" reset -q --hard origin/main; git -C "$R" clean -qfd; rm -f "$R"/.git/ph-orch-dirty.*; }
# shellrun <name> <expect: block|quiet> <command>: pre-hook, run it for real in $R, post-hook
shellrun() {
  local name="$1" want="$2" c="$3" in pre o touched
  in="$(cmd "$c")"
  pre="$(guard "$in")"
  if denied "$pre"; then bad "$name (pre-hook denied)" "$pre"; return; fi
  (cd "$R" && bash -c "$c") >/dev/null 2>&1
  o="$(post "$in")"
  touched="$(git -C "$R" log --no-renames --name-only --format= origin/main..HEAD -- src | sort -u | tr '\n' ' ')"
  if [ "$want" = block ]; then
    if blocked "$o" && [ -n "$touched" ]; then ok "$name"; else bad "$name" "post=$o touched=$touched"; fi
  else
    if [ -z "$o" ] && [ -z "$touched" ]; then ok "$name"; else bad "$name" "post=$o touched=$touched"; fi
  fi
}

# review r1/r2 cases, each executed for real
fresh; echo e > docs/a.md; git add docs/a.md; echo y > src/app.js
shellrun "post: commit -m ';' -- src/app.js blocks" block "git commit -m ';' -- src/app.js"
fresh; echo y > src/app.js; git add src/app.js
shellrun "post: line-continued git -c … commit blocks" block $'git -c core.hooksPath=/dev/null \\\ncommit -m fix'
fresh; echo y > src/app.js; git add src/app.js
shellrun "post: --dry-run inside the message still blocks" block "git commit -m 'document --dry-run behavior'"
fresh; echo y > src/app.js; git add src/app.js; echo e > docs/a.md
shellrun "post: --only docs with src staged is quiet" quiet "git commit --only -m docs -- docs/a.md"
fresh; echo u > src/new.js; echo e > docs/a.md
shellrun "post: -am with untracked src is quiet" quiet "git commit -am docs"
fresh; echo e > docs/a.md; git add docs/a.md; echo y > src/app.js
shellrun "post: heredoc message mentioning commit -am is quiet" quiet $'git commit -F - <<\'EOF\'\ngit commit -am example\nEOF'
fresh; echo y > src/app.js; git add src/app.js; echo e > docs/a.md; echo docs/a.md > docs/paths.txt
shellrun "post: --pathspec-from-file docs is quiet" quiet "git commit -m docs --pathspec-from-file=docs/paths.txt"
fresh; echo e > docs/a.md; git commit -qam docs; echo y > src/app.js; git add src/app.js
shellrun "post: --amend --only -m (message only) is quiet" quiet "git commit --amend --only -m renamed"
fresh; echo y > src/app.js; git add src/app.js
shellrun "post: add -A && commit with src blocks" block "git add -A && git commit -m all"
fresh; echo e > docs/a.md
shellrun "post: docs-only commit is quiet" quiet "git commit -am docs"
fresh
shellrun "post: git mv src→docs + commit blocks (rename source counted)" block "git mv src/app.js docs/example.js && git commit -qm archive"
fresh; in="$(cmd "git mv src/app.js docs/example.js")"; guard "$in" >/dev/null; git mv src/app.js docs/example.js; o="$(post "$in")"
blocked "$o" && ok "post: staged rename out of src flagged" || bad "post: staged rename out of src flagged" "$o"
fresh; echo e > docs/a.md; git commit -qam docs
shellrun "post: docs→docs rename is quiet" quiet "git mv docs/a.md docs/b.md && git commit -qm mv"
# Claude PostToolUseFailure: failed command that changed code still reported
fresh; in="$(cmd "printf 'drift\\n' > src/app.js; false")"; guard "$in" >/dev/null; printf 'drift\n' > src/app.js
o="$(post "$(printf '%s' "$in" | jq -c '. + {hook_event_name:"PostToolUseFailure"}')")"
if printf '%s' "$o" | jq -e '.hookSpecificOutput.hookEventName == "PostToolUseFailure" and (.hookSpecificOutput.additionalContext | test("src/app.js")) and (.decision == null)' >/dev/null 2>&1; then ok "post: failure event reports via additionalContext"; else bad "post: failure event reports via additionalContext" "$o"; fi

# push guard
fresh; echo y > src/app.js; git commit -qam code
o="$(guard "$(cmd 'git push origin main')")"; denied "$o" && ok "guard: push denied with code commits on main" || bad "guard: push denied with code commits on main" "$o"
o="$(guard "$(cmd 'git -C . push')")"; denied "$o" && ok "guard: git -C . push denied too" || bad "guard: git -C . push denied too" "$o"
case "$o" in *"git reset --soft origin/main"*) ok "guard: push denial gives undo step" ;; *) bad "guard: push denial gives undo step" "$o" ;; esac
o="$(stop sbad)"; case "$(printf '%s' "$o" | jq -r '.reason // empty')" in *"code commits on main not on origin/main: src/app.js"*) ok "stop: lists code commits on main" ;; *) bad "stop: lists code commits on main" "$o" ;; esac
o="$(post "$(cmd 'git status')")"; blocked "$o" && ok "post: any later shell call still blocks while code commits remain" || bad "post: any later shell call still blocks while code commits remain" "$o"
git reset -q --soft origin/main; git restore -q --staged src/app.js; git checkout -q -- src/app.js
git switch -qc m1; echo m > docs/m.md; git add docs; git commit -qm m; git switch -q main; git merge -q --no-ff --no-commit m1 2>/dev/null; echo sneaky > src/app.js; git add src; git commit -qm merge
o="$(guard "$(cmd 'git push')")"; [[ "$o" == *src/app.js* ]] && denied "$o" && ok "guard: code changed only in a merge commit is denied" || bad "guard: code changed only in a merge commit is denied" "$o"
fresh; git branch -qD m1
echo e > docs/a.md; git commit -qam docs
o="$(guard "$(cmd 'git push origin main')")"; [ -z "$o" ] && ok "guard: push allowed for docs-only commits" || bad "guard: push allowed for docs-only commits" "$o"
git push -q origin main 2>/dev/null
o="$(guard "$(cmd 'git log | grep push')")"; [ -z "$o" ] && ok "guard: push-looking command allowed when clean" || bad "guard: push-looking command allowed when clean" "$o"

# lead scripts: allowed by the guard, quiet afterwards, and no way around the push rule
sed -i 's/| Owner | PR |/| Owner | PR | Updated |/; s/^|---|---|---|---|---|---|$/|---|---|---|---|---|---|---|/' docs/wip/LEDGER.md; git commit -qam ledger; git push -q origin main 2>/dev/null
shellrun "lead scripts: orch-ledger set passes guard and post" quiet "'$KIT/scripts/orch-ledger' set 0002 --status ready --waiting 'lead: merge' --log 'then git push'"
[ "$(git log -1 --format=%s origin/main)" = "docs(ledger): 0002 in-review→ready" ] && ok "lead scripts: orch-ledger pushed its commit" || bad "lead scripts: orch-ledger pushed its commit" "$(git log -1 --format=%s origin/main)"
expect_allow "lead scripts: orch-merge allowed" "$(cmd "orch-merge 5 --sha $(git rev-parse HEAD)")"
echo y > src/app.js; git commit -qam code; before="$(git rev-parse origin/main)"
expect_deny "lead scripts: a chained git push of code is still denied" "$(cmd "orch-ledger set 0002 --log x && git push")"
o="$("$KIT/scripts/orch-ledger" set 0002 --log x)"; rc=$?
[ "$rc" = 2 ] && [[ "$o" == *src/app.js* ]] && [ "$(git ls-remote origin refs/heads/main | cut -f1)" = "$before" ] \
  && ok "lead scripts: orch-ledger refuses to push code commits" || bad "lead scripts: orch-ledger refuses to push code commits" "rc=$rc $o"
o="$(FAKE_GH_PR='{"number":5,"url":"https://x/pull/5","state":"OPEN","isDraft":false,"isCrossRepository":false,"headRefName":"orch/0002-x","headRefOid":"'"$before"'","baseRefName":"main"}' \
  "$KIT/scripts/orch-merge" 5 --sha "$before")"; rc=$?
[ "$rc" = 2 ] && [[ "$o" == *"unpushed commits"* ]] && ok "lead scripts: orch-merge refuses with code commits on main" || bad "lead scripts: orch-merge refuses with code commits on main" "rc=$rc $o"
fresh; write_ledger; git commit -qam "ledger back"; git push -q origin main 2>/dev/null

# shell edits of code
fresh; echo y > src/app.js   # already dirty before the call
in="$(cmd "sed -i s/d/e/ docs/a.md")"; guard "$in" >/dev/null; sed -i s/d/e/ docs/a.md; o="$(post "$in")"
[ -z "$o" ] && ok "post: pre-existing dirty src not re-flagged" || bad "post: pre-existing dirty src not re-flagged" "$o"
in="$(cmd "sed -i s/o/p/ src/other.js")"; guard "$in" >/dev/null; sed -i s/o/p/ src/other.js; o="$(post "$in")"
r="$(printf '%s' "$o" | jq -r '.reason // empty')"
if blocked "$o" && [[ "$r" == *src/other.js* && "$r" != *src/app.js* ]]; then ok "post: sed -i on src flagged (only the new file)"; else bad "post: sed -i on src flagged (only the new file)" "$o"; fi
[ ! -e .git/ph-orch-dirty.sp ] && ok "post: snapshot removed" || bad "post: snapshot removed"
o="$(post "$(j --arg c "$R" '{cwd:$c,session_id:"sp",tool_name:"Edit",tool_input:{file_path:"docs/a.md"}}')")"
[ -z "$o" ] && ok "post: edit tools ignored" || bad "post: edit tools ignored" "$o"
guard "$(cmd 'true' "$R" 'weird/../id')" >/dev/null
[ -f .git/ph-orch-dirty.weird_.._id ] && [ ! -e .git/id ] && ok "guard: session id sanitised in snapshot path" || bad "guard: session id sanitised in snapshot path" "$(ls .git | grep dirty)"
rm -f .git/ph-orch-dirty.*

# silence outside the lead context
fresh
(cd "$T/wt" && echo z > src/app.js && git commit -qam wt)
o="$(post "$(cmd 'git commit -am wt' "$T/wt")")"; [ -z "$o" ] && ok "post: linked worktree silent" || bad "post: linked worktree silent" "$o"
git switch -q -c side2; echo z > src/app.js; git commit -qam side
o="$(post "$(cmd 'git commit -am side')")"; [ -z "$o" ] && ok "post: non-main branch silent" || bad "post: non-main branch silent" "$o"
git switch -q main
echo y > src/app.js; git commit -qam code
o="$(PH_ORCH_GUARD=0 post "$(cmd 'git commit')")"; [ -z "$o" ] && ok "post: PH_ORCH_GUARD=0 silent" || bad "post: PH_ORCH_GUARD=0 silent" "$o"
o="$(PH_ORCH_GUARD=0 guard "$(cmd 'git push')")"; [ -z "$o" ] && ok "guard: PH_ORCH_GUARD=0 push silent" || bad "guard: PH_ORCH_GUARD=0 push silent" "$o"
fresh

# no remote (and unborn HEAD at first)
R2="$T/repo2"; mkdir -p "$R2/docs" "$R2/src"; git -C "$R2" init -q -b main
git -C "$R2" config user.email t@t; git -C "$R2" config user.name t
echo '{"MAIN_BRANCH":"main"}' > "$R2/.ph-orch.json"; echo s > "$R2/src/a.js"; git -C "$R2" add src/a.js
in="$(cmd 'git commit -m init' "$R2")"; guard "$in" >/dev/null; git -C "$R2" commit -qm init; o="$(post "$in")"
[ -z "$o" ] && ok "post: no remote + unborn HEAD silent" || bad "post: no remote + unborn HEAD silent" "$o"
in="$(cmd 'git push' "$R2")"; o="$(guard "$in")"; [ -z "$o" ] && ok "guard: push with no remote silent" || bad "guard: push with no remote silent" "$o"
in="$(cmd 'sed' "$R2")"; guard "$in" >/dev/null; echo t > "$R2/src/a.js"; o="$(post "$in")"
blocked "$o" && ok "post: no remote still flags shell code edits" || bad "post: no remote still flags shell code edits" "$o"

# --- gate settings (.ph-orch.json) ------------------------------------------------
. "$H/gate-settings.sh"; . "$H/lib.sh"
S="$T/settings"; mkdir -p "$S"; n=0; wrong=""
while IFS= read -r c; do
  jq .before <<< "$c" > "$S/b"; jq .after <<< "$c" > "$S/a"; n=$((n + 1))
  o="$(ph_settings_change "$S/b" "$S/a")"; [ "$o" = "$(jq -r .change <<< "$c")" ] || wrong+="$(jq -r .name <<< "$c"): $o; "
done < <(jq -c '.cases[]' "$KIT/tests/fixtures/gate-settings.json")
[ "$n" -gt 0 ] && [ "$n" = "$(jq '.cases | length' "$KIT/tests/fixtures/gate-settings.json")" ] && [ -z "$wrong" ] \
  && ok "settings: all $n shared cases" || bad "settings: all shared cases" "$n run; $wrong"
change() { # <name> <want> <before JSON, or - for no file> <after JSON, or ->
  local o; rm -f "$S/b" "$S/a"
  [ "$3" = - ] || printf '%s' "$3" > "$S/b"; [ "$4" = - ] || printf '%s' "$4" > "$S/a"
  o="$(ph_settings_change "$S/b" "$S/a")"; [ "$o" = "$2" ] && ok "settings: $1" || bad "settings: $1" "$o"
}
change "a new file that allows merges is looser" looser - '{"AUTO_MERGE":"small"}'
change "a new file with the defaults is the same" same - '{"DOCS":"docs","AUTO_MERGE":"off"}'
change "deleting a file with a low limit is looser" looser '{"AUTO_MERGE_MAX_LINES":20}' -
change "two missing files are the same" same - -
change "breaking the file is stricter" stricter '{"AUTO_MERGE":"policy"}' '{"AUTO_MERGE":'
change "repairing the file is looser" looser '{"AUTO_MERGE":' '{}'
change "an empty file is broken" stricter '{}' ''
change "an array is broken" stricter '{}' '[]'
change "two broken files are the same" same '{' 'nope'
change "null isn't a merge level" stricter '{"AUTO_MERGE":"small"}' '{"AUTO_MERGE":null}'
change "a fraction isn't a line limit" stricter '{"AUTO_MERGE_MAX_LINES":20}' '{"AUTO_MERGE_MAX_LINES":20.5}'
change "changing the verify command is looser" looser '{"VERIFY_CMD":"npm test"}' '{"VERIFY_CMD":"npm run lint"}'
change "swapping a required check is looser" looser '{"REQUIRED_CHECKS":["a"]}' '{"REQUIRED_CHECKS":["b"]}'
change "no CI back to null is stricter" stricter '{"REQUIRED_CHECKS":[]}' '{"REQUIRED_CHECKS":null}'
change "a list with an empty name is invalid" stricter '{"PROTECTED_PATHS":["a"]}' '{"PROTECTED_PATHS":["a",""]}'
o="$(PATH=/nonexistent; ph_settings_change "$S/a" "$S/a")"; rc=$?
[ "$rc" = 1 ] && [ -z "$o" ] && ok "settings: a failed comparison isn't an answer" || bad "settings: a failed comparison isn't an answer" "rc=$rc $o"

# Real commits and pushes: the command runs only if the guard allows it, then the remote is checked.
edits=0; edit_doc() { edits=$((edits + 1)); echo "edit $edits" > docs/a.md; }
remote_at() { git -C "$T/origin.git" rev-parse "refs/heads/${1:-main}" 2>/dev/null; }
conf() { jq "$1" .ph-orch.json > .p && mv .p .ph-orch.json; }
conf_commit() { conf "$1"; git commit -q "${@:3}" -m "$2" -- .ph-orch.json; }
back() { git switch -q main; git reset -q --hard "$SETBASE"; git push -q -f origin main 2>/dev/null; git clean -qfd; rm -f .git/ph-orch-dirty.*; }
pushrun() { # <name> <deny|allow> <command> [text the refusal must have]
  local o before; before="$(remote_at)"
  o="$(guard "$(cmd "$3")")"
  if [ "$2" = deny ]; then
    denied "$o" || (cd "$R" && bash -c "$3") >/dev/null 2>&1
    if denied "$o" && [ "$(remote_at)" = "$before" ] && [[ "$o" == *"${4:-settings}"* || "$o" == *"${4:-.ph-orch.json}"* ]]; then ok "$1"; else bad "$1" "$o"; fi
  else
    [ -n "$o" ] || (cd "$R" && bash -c "$3") >/dev/null 2>&1
    if [ -z "$o" ] && [ "$(remote_at)" != "$before" ] && [ "$(remote_at)" = "$(git rev-parse main)" ]; then ok "$1"; else bad "$1" "$o"; fi
  fi
}
SETBASE="$(git rev-parse HEAD)"; LOOSE='.AUTO_MERGE="policy"'; QUOTE='Human: "yes, turn it on"'

conf_commit "$LOOSE" "settings"
pushrun "settings: unconfirmed loosening isn't pushed" deny "git push origin main" "$(git rev-parse --short HEAD)"
pushrun "settings: push followed by a semicolon is still a push" deny "git push; true"
pushrun "settings: line-continued push refused" deny $'git -c core.pager=cat \\\n push'
pushrun "settings: a redirection right after push refused" deny "git push>'$T/push.log' 2>&1"
pushrun "settings: push of HEAD by refspec refused" deny "git push -q origin +HEAD:refs/heads/main"
pushrun "settings: push of @ refused" deny "git push 2>&1 origin @ | tail -1"
o="$(guard "$(j --arg c "$R" '{cwd:$c,session_id:"sp",tool_name:"shell",tool_input:{command:["bash","-lc","git push origin main"]}}')")"; denied "$o" && ok "settings: a Codex argument list is read too" || bad "settings: a Codex argument list is read too" "$o"
expect_allow "settings: a push from another checkout with -C goes through" "$(cmd "git -C '$T/wt' push")"
expect_allow "settings: … and with --git-dir" "$(cmd "git --git-dir='$T/wt/.git' push")"
o="$(post "$(cmd 'git commit -m settings')")"; blocked "$o" && [[ "$o" == *Human:* ]] && ok "settings: post-hook asks for the quote right after the commit" || bad "settings: post-hook asks for the quote right after the commit" "$o"
o="$(post "$(cmd 'npm test')")"; [ -z "$o" ] && ok "settings: post-hook ignores other commands" || bad "settings: post-hook ignores other commands" "$o"
AMEND=$'git commit -q --amend -F - <<\'EOF\'\nsettings: before the first git push of the day\n\n'"$QUOTE"$'\nEOF'
expect_allow "settings: amending in the quote is allowed, whatever the message says" "$(cmd "$AMEND")"
expect_allow "settings: so is git commit -m with the word push" "$(cmd "git commit --amend -m \"let's push this\" -m '$QUOTE'")"
bash -c "$AMEND"
o="$(post "$(cmd "$AMEND")")"; [ -z "$o" ] && ok "settings: post-hook accepts the quote" || bad "settings: post-hook accepts the quote" "$o"
pushrun "settings: confirmed loosening is pushed" allow "git push origin main"

back; conf_commit "$LOOSE" "settings" -m "$QUOTE"
git commit -q --amend -m "new message"
pushrun "settings: an amended commit is judged as it is now" deny "git push"
for m in 'Human: ""' 'Human: "  "' 'Human: yes' 'the Human: "yes"'; do
  git commit -q --amend -m "x" -m "$m"; expect_deny "settings: not a quote: $m" "$(cmd 'git push')"
done

back; conf_commit '.AUTO_MERGE="off" | .PROTECTED_PATHS=["billing/**"]' "stricter"
pushrun "settings: tightening needs no quote" allow "git push origin main"
back; conf_commit '.SCAN_DAYS=14' "other key"
pushrun "settings: another key needs no quote" allow "git push origin main"
back; git rm -q .ph-orch.json; git commit -qm "remove"; git revert --no-edit HEAD >/dev/null
pushrun "settings: removing and restoring a file with default settings is fine" allow "git push origin main"

back; conf_commit '.AUTO_MERGE="small"' "one" -m "$QUOTE"; edit_doc; git commit -qam docs; conf_commit "$LOOSE" "two"; two="$(git rev-parse --short HEAD)"; edit_doc; git commit -qam docs2
pushrun "settings: every unpushed commit is checked" deny "git push" "$two"
o="$(guard "$(cmd 'git push')")"; [[ "$o" != *'"one"'* ]] && ok "settings: only the unconfirmed one is named" || bad "settings: only the unconfirmed one is named" "$o"
back; conf_commit "$LOOSE" "loosen"; conf_commit '.AUTO_MERGE="off"' "and back"
pushrun "settings: a loosening undone by a later commit is fine, as in the gate" allow "git push"
back; conf_commit "$LOOSE" "loosen"; conf_commit '.AUTO_MERGE="small"' "half back"
pushrun "settings: … unless it's only partly undone" deny "git push"
undone() { back; conf_commit '.REQUIRED_CHECKS=["a","b"]' checks; git push -q origin main 2>/dev/null; conf_commit '.REQUIRED_CHECKS=["a"]' drop; git revert --no-edit HEAD >/dev/null; }
undone; conf_commit '.REQUIRED_CHECKS=["a"]' "drop again" -m 'Human: "Drop build"'
pushrun "settings: loosened, reverted, then loosened with a quote is pushed" allow "git push origin main"
undone; conf_commit '.AUTO_MERGE_MAX_LINES=100' "another setting" -m 'Human: "100 lines"'
pushrun "settings: … also when the quoted change is to another setting" allow "git push"
undone; conf_commit '.REQUIRED_CHECKS=["a"]' "again, unquoted"; again="$(git rev-parse --short HEAD)"
pushrun "settings: … but not when the second one has no quote" deny "git push" "$again"
o="$(guard "$(cmd 'git push')")"; [[ "$o" != *'"drop"'* ]] && ok "settings: … and only that one is named" || bad "settings: … and only that one is named" "$o"
back; conf_commit . "one key per line, so the branches don't conflict"; git push -q origin main 2>/dev/null
git switch -qc other; git switch -q main; conf_commit "$LOOSE" "loosen"
git switch -q other; GIT_COMMITTER_DATE="$(date -d '+1 hour' -R)" conf_commit '.STOP_MAX_BLOCKS=3' "beside it"; git switch -q main; git merge -q --no-edit other
[ "$(jq -r '"\(.AUTO_MERGE) \(.STOP_MAX_BLOCKS)"' .ph-orch.json)" = "policy 3" ] || bad "fixture: parallel settings commits merged"
pushrun "settings: a commit on a parallel branch undoes nothing" deny "git push"
back; git branch -qD other

# the command makes the commit itself
back; conf "$LOOSE"
pushrun "settings: commit and push together refused with unstaged changes" deny "git commit -am settings && git push"
git add .ph-orch.json
pushrun "settings: … with staged changes" deny "git commit -m settings && git push origin main"
pushrun "settings: … on separate lines" deny $'git commit -m settings\ngit push'
pushrun "settings: … with a heredoc message" deny $'git commit -m "$(cat <<\'EOF\'\nsettings\n\nHuman: "do it"\nEOF\n)" && git push'
pushrun "settings: … even with a quote, which can't be read yet" deny "git commit -m settings -m '$QUOTE' && git push" "separate command"
expect_allow "settings: the commit alone is allowed" "$(cmd "git commit -m 'explain the push rules'")"
for m in 'git commit -m push' 'git commit -m "x; git push"' "git commit -m 'git push'" $'git commit -F - <<EOF\ngit push\nEOF' 'git commit -m x # git push' 'git commit -m x; echo git push' 'git commit -m x && git log --grep push' 'git commit -m x && git push-notes'; do
  expect_allow "settings: not a push: ${m//$'\n'/ }" "$(cmd "$m")"
done
expect_allow "settings: committing and pushing a named feature branch allowed" "$(cmd "git commit -m settings && git push -u origin feature/docs")"
expect_allow "settings: stash push isn't a push" "$(cmd "git stash push -- docs && git commit -m settings")"
back; edit_doc
pushrun "settings: commit and push of docs alone still allowed" allow "git commit -am 'docs: push notes' && git push origin main"
back; conf "$LOOSE"; edit_doc; git add docs/a.md; git commit -qm docs
pushrun "settings: uncommitted changes don't stop a plain push" allow "git push origin main"

# commits that come from elsewhere
back; git switch -qc other; conf_commit "$LOOSE" "on a branch"; git switch -q main; edit_doc; git commit -qam docs
pushrun "settings: pushing another branch to main refused" deny "git push -f origin other:main"
expect_deny "settings: pushing another commit to main refused" "$(cmd "git push origin +$(git rev-parse other):refs/heads/main")"
git merge -q --no-edit other
pushrun "settings: … and once that branch is merged" deny "git push"
git switch -q other; git commit -q --amend -m "on a branch" -m "$QUOTE"; git switch -q main; git reset -q --hard HEAD~1; git merge -q --no-edit other
pushrun "settings: merging a confirmed branch needs no second quote" allow "git push"
back; git branch -qD other; git switch -qc other; echo z > docs/z.md; git add docs; git commit -qm z; git switch -q main
edit_doc; git commit -qam docs; git merge -q --no-ff --no-commit other >/dev/null; conf "$LOOSE"; git add .ph-orch.json; git commit -qm "merge other"
pushrun "settings: a loosening made in the merge commit itself is caught" deny "git push"
back; git branch -qD other; git switch -qc other; echo z > docs/z.md; git add docs; git commit -qm z; git switch -q main; conf_commit '.MERGE_DEPLOYS="yes"' yes -m "$QUOTE"; conf_commit '.MERGE_DEPLOYS="unknown"' "stricter"; git push -q origin main 2>/dev/null
git switch -q other; conf_commit '.MERGE_DEPLOYS="yes"' "yes" -m "$QUOTE"; git switch -q main
git merge -q -s ours --no-edit other
pushrun "settings: a merge that keeps ours is fine" allow "git push"
back; git branch -qD other; conf_commit '.REQUIRED_CHECKS=["a","b"]' checks; git push -q origin main 2>/dev/null
# only main has the unconfirmed change; a feature branch and the remote's other branches aren't its business
git switch -qc feature/docs; edit_doc; git commit -qam feature; git switch -q main; conf_commit '.REQUIRED_CHECKS=["a"]' "drop a check"
branchrun() { # <name> <command> <branch> <commit it must be at on the remote, or "">
  local o before; before="$(remote_at)"; o="$(guard "$(cmd "$2")")"
  [ -n "$o" ] || (cd "$R" && bash -c "$2") >/dev/null 2>&1
  [ -z "$o" ] && [ "$(remote_at)" = "$before" ] && [ "$(git ls-remote origin "refs/heads/$3" | cut -f1)" = "$4" ] && ok "$1" || bad "$1" "$o"
}
branchrun "settings: a clean feature branch is pushed past an unconfirmed main" "git push origin feature/docs" feature/docs "$(git rev-parse feature/docs)"
branchrun "settings: … and deleted, with --delete" "git push origin --delete feature/docs" feature/docs ""
git push -q origin feature/docs 2>/dev/null
branchrun "settings: … and with an empty source" "git push origin :feature/docs" feature/docs ""
pushrun "settings: main among other refs refused" deny "git push origin feature/docs main"
pushrun "settings: main pushed under another name refused" deny "git push origin main:backup"
pushrun "settings: main is still refused" deny "git push>'$T/push.log' 2>&1"
git branch -qD feature/docs

# .ph-orch.json gone from the working folder, but not from git
rm .ph-orch.json
pushrun "settings: deleting the working copy doesn't lift the guard" deny "git push origin main"
expect_allow "settings: … nor touch other commands" "$(cmd 'git status')"
touch .git/ph-orch-noguard; expect_allow "settings: … and ph-orch-noguard still counts" "$(cmd 'git push')"; rm .git/ph-orch-noguard
git checkout -q -- .ph-orch.json; git reset -q --hard origin/main; conf_commit '.AUTO_MERGE_MAX_LINES=20' low; git push -q origin main 2>/dev/null
git rm -q .ph-orch.json; git commit -qm "remove the settings"
pushrun "settings: a commit that removes a stricter file is checked against main's" deny "git push"
git reset -q --hard origin/main
expect_allow "settings: a repo that never had the file stays silent" "$(cmd 'git push origin main' "$U")"

# what the guard can't read, and what it leaves alone
back; conf_commit "$LOOSE" "settings"
o="$(TMPDIR=/nonexistent guard "$(cmd 'git push')")"; [ -z "$o" ] && ok "settings: a comparison that can't run doesn't block" || bad "settings: a comparison that can't run doesn't block" "$o"
K2="$T/kit-part"; mkdir -p "$K2"; cp "$H/lib.sh" "$H/lead-guard.sh" "$H/lead-post.sh" "$K2/"
o="$(printf '%s' "$(cmd 'git push')" | bash "$K2/lead-guard.sh" 2>&1)"; [ -z "$o" ] && ok "settings: nor does a missing gate-settings.sh" || bad "settings: nor does a missing gate-settings.sh" "$o"
o="$(printf '%s' "$(cmd 'git commit')" | bash "$K2/lead-post.sh" 2>&1)"; [ -z "$o" ] && ok "settings: post-hook stays quiet without it" || bad "settings: post-hook stays quiet without it" "$o"
o="$(PH_ORCH_GUARD=0 guard "$(cmd 'git push')")"; [ -z "$o" ] && ok "settings: PH_ORCH_GUARD=0 silent" || bad "settings: PH_ORCH_GUARD=0 silent" "$o"
back
echo '{"MAIN_BRANCH":"main","AUTO_MERGE":"small"}' > "$R2/.ph-orch.json"; git -C "$R2" add .ph-orch.json; git -C "$R2" commit -qm config 2>/dev/null
expect_allow "settings: nothing to compare with before the first push" "$(cmd 'git push' "$R2")"

# patch text inside written content is not a patch (review r1)
expect_allow "guard: Write docs containing a patch example allowed" "$(j --arg c "$R" --arg p "$P_SRC" '{cwd:$c,tool_name:"Write",tool_input:{file_path:"docs/a.md",content:$p}}')"
expect_allow "guard: Edit docs with patch in new_string allowed" "$(j --arg c "$R" --arg p "$P_SRC" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"docs/a.md",old_string:"d",new_string:$p}}')"
expect_allow "guard: MultiEdit docs with patch text allowed" "$(j --arg c "$R" --arg p "$P_SRC" '{cwd:$c,tool_name:"MultiEdit",tool_input:{file_path:"docs/a.md",edits:[{old_string:"d",new_string:$p}]}}')"

expect_allow "guard: linked worktree silent" "$(j --arg c "$T/wt" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:($c+"/src/app.js")}}')"
o="$(PH_ORCH_GUARD=0 guard "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"src/app.js"}}')")"
[ -z "$o" ] && ok "guard: PH_ORCH_GUARD=0 silent" || bad "guard: PH_ORCH_GUARD=0 silent" "$o"
touch .git/ph-orch-noguard
expect_allow "guard: .git/ph-orch-noguard silent" "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"src/app.js"}}')"
rm .git/ph-orch-noguard
git switch -q -c side
expect_allow "guard: non-main branch silent" "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"src/app.js"}}')"
git switch -q main
expect_allow "guard: unconfigured repo silent" "$(j --arg c "$U" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"x.js"}}')"
o="$(printf 'not json' | bash "$H/lead-guard.sh"; echo "rc=$?")"
[ "$o" = "rc=0" ] && ok "guard: garbage input exits 0 silently" || bad "guard: garbage input exits 0 silently" "$o"

# --- lead-stop --------------------------------------------------------------------
o="$(stop s1)"; r="$(printf '%s' "$o" | jq -r '.reason // empty' 2>/dev/null)"
if printf '%s' "$o" | jq -e '.decision == "block"' >/dev/null 2>&1; then ok "stop: blocks with outstanding work"; else bad "stop: blocks with outstanding work" "$o"; fi
for k in "0002 (in-review)" "0003 (ready): lead: merge it" "0005 (merged)" "PR #9 not in the ledger: stray pr" "PR #12 not in the ledger" "PR #99 not in the ledger" "PR #100 not in the ledger" "PR #101 not in the ledger"; do
  case "$r" in *"$k"*) ok "stop: lists $k" ;; *) bad "stop: lists $k" "$r" ;; esac
done
for k in "0001-t1 (" "0004" "0006" "0007" "0008" "0009" "0011-t4" "PR #5 " "PR #7 " "PR #20 " "PR #21 " "PR #22 " "PR #23 " "PR #77 " "S1"; do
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
ss() { j --arg c "$1" --arg s "$2" --arg t "${3:-}" '{cwd:$c,source:$s,transcript_path:$t}' | bash "$H/session-start.sh"; }
outside='[{"number":31,"headRefName":"fix/outside","isCrossRepository":true,"title":"OUTSIDE TITLE"},
{"number":32,"headRefName":"fix/missing","title":"MISSING FIELD TITLE"},
{"number":33,"headRefName":"fix/invalid","isCrossRepository":"false","title":"INVALID FIELD TITLE"}]'
inside='{"number":34,"headRefName":"fix/inside","isCrossRepository":false,"title":"same repo title"}'
cp docs/wip/LEDGER.md "$T/ledger-before-pr-test"
: > docs/wip/LEDGER.md
o="$(FAKE_GH_PR="$outside" stop outside)"
[ -z "$o" ] && ok "stop: outside and unknown PRs leave the lead free to stop" || bad "stop: outside and unknown PRs leave the lead free to stop" "$o"
cat > docs/wip/LEDGER.md <<'EOF'
## Active
| K | Status | Waiting on | PR |
|---|---|---|---|
| 0001 | in-review | lead: review | https://github.com/o/r/pull/31 |
EOF
o="$(FAKE_GH_PR="$outside" stop outside)"
[ -z "$o" ] && ok "stop: a previously adopted outside PR leaves the lead free to stop" || bad "stop: a previously adopted outside PR leaves the lead free to stop" "$o"
o="$(FAKE_GH_PR="$outside" ss "$R" startup)"
if [[ "$o" == *"3 outside PR(s) (#31, #32, #33)"* && "$o" != *TITLE* && "$o" != *orch-sweep* ]]; then
  ok "session: reports outside PRs by number without titles or a sweep nudge"
else bad "session: reports outside PRs by number without titles or a sweep nudge" "$o"; fi
: > docs/wip/LEDGER.md
mixed="$(jq --argjson inside "$inside" '. + [$inside]' <<< "$outside")"
o="$(FAKE_GH_PR="$mixed" stop outside)"
if jq -e '.decision == "block" and (.reason | contains("PR #34 not in the ledger: same repo title"))' <<< "$o" >/dev/null && [[ "$o" != *TITLE* && "$o" != *"#31"* && "$o" != *"#32"* && "$o" != *"#33"* ]]; then
  ok "stop: only the untracked same-repo PR blocks"
else bad "stop: only the untracked same-repo PR blocks" "$o"; fi
cat > docs/wip/LEDGER.md <<'EOF'
## Active
| K | Status | Waiting on | PR |
|---|---|---|---|
| 0001 | in-review | lead: review | #31, #34 |
EOF
o="$(FAKE_GH_PR="$mixed" stop outside)"
jq -e '.decision == "block" and (.reason | contains("0001 (in-review): lead: review"))' <<< "$o" >/dev/null &&
  ok "stop: a ledger row with same-repo work still blocks" || bad "stop: a ledger row with same-repo work still blocks" "$o"
: > docs/wip/LEDGER.md
o="$(FAKE_GH_CROWD=51 stop crowd)"
jq -e '.decision == "block" and (.reason | contains("PR #51 not in the ledger"))' <<< "$o" >/dev/null &&
  ok "stop: same-repo PR behind 50 outside PRs is found" || bad "stop: same-repo PR behind 50 outside PRs is found" "$o"
o="$(FAKE_GH_CROWD=601 ss "$R" resume)"
[[ "$o" == *"open PR list may be incomplete"* && "$o" == *"not in the ledger (#51)"* ]] &&
  ok "session: warns if the PR lookup hits its cap" || bad "session: warns if the PR lookup hits its cap" "${o:0:400}"
o="$(FAKE_GH_FAIL=old ss "$R" resume)"
[[ "$o" == *"open PRs couldn't be checked. Update gh."* ]] &&
  ok "session: old gh is reported" || bad "session: old gh is reported" "$o"
o="$(FAKE_GH_FAIL=old stop old)"
jq -e '.decision == null and (.systemMessage | contains("open PRs couldn\u0027t be checked. Update gh."))' <<< "$o" >/dev/null &&
  ok "stop: old gh is reported without blocking" || bad "stop: old gh is reported without blocking" "$o"
o="$(FAKE_GH_FAIL=network stop network)"
[ -z "$o" ] && ok "stop: network errors stay quiet" || bad "stop: network errors stay quiet" "$o"
mv "$T/ledger-before-pr-test" docs/wip/LEDGER.md
o="$(ss "$R" startup)"; m="$(printf '%s' "$o" | jq -r '.hookSpecificOutput.additionalContext // empty')"
if [[ "$m" == *"3 ledger item(s) need you"* && "$m" != *0011-t4* && "$m" == *"5 open PR(s) not in the ledger (#9, #12, #99, #100, #101)"* && "$m" == *orch-sweep* ]]; then ok "session: lead status summary"; else bad "session: lead status summary" "$o"; fi
printf '%s\n' '[{"number":21,"title":"tracked by branch only"}]' > .git/ph-orch-prs.v2.json
o="$(PH_ORCH_PR_CACHE_TTL=300 ss "$R" resume)"
[[ "$o" == *"#9, #12, #99, #100, #101"* ]] && ok "session: refreshes PR cache without head branches" || bad "session: refreshes PR cache without head branches" "$o"
printf '%s\n' '[{"number":31,"title":"OLD CACHE TITLE","headRefName":"fix/outside"}]' > .git/ph-orch-prs.v2.json
o="$(FAKE_GH_PR="$mixed" PH_ORCH_PR_CACHE_TTL=300 ss "$R" resume)"
[[ "$o" == *"3 outside PR(s) (#31, #32, #33)"* && "$o" == *"open PR(s) not in the ledger (#34)"* && "$o" != *TITLE* ]] &&
  ok "session: refreshes PR cache without source classification" || bad "session: refreshes PR cache without source classification" "$o"
o="$(ss "$R" resume)"; [ -n "$o" ] && ok "session: resume also reports" || bad "session: resume also reports" "$o"
[[ "$m" == *"set up with kit unknown"*"orch-init"* ]] && ok "session: old kitVersion offers upgrade" || bad "session: old kitVersion offers upgrade" "$m"
[[ "$(ss "$R" resume)" != *"set up with kit"* ]] && ok "session: upgrade offer only on startup" || bad "session: upgrade offer only on startup"
KV="$(cat "$KIT/VERSION")"
for doc in AGENTS.md CLAUDE.md; do
  grep -qF "<!-- ph-orch:begin $KV —" "$KIT/template/$doc" && ok "template: $doc matches kit version" || bad "template: $doc matches kit version"
done
grep -qF "\`\$KIT/VERSION\` ($KV)" "$KIT/skills/orch-init/SKILL.md" && ok "orch-init: version note matches kit version" || bad "orch-init: version note matches kit version"
# The relay text may sit in LEAD.md or in AGENTS.md §5a.
relay_cmd() { # <file> <section heading regex>: does that section hold the exact command, at any indent?
  [ -f "$1" ] && awk -v head="$2" '$0 ~ head { in_section=1; next } /^## / { in_section=0 } in_section { sub(/^[ \t]+/, ""); print }' "$1" |
    grep -Fx "~/.t3/projects/mybuddy/bin/buddy-verify --marker '[mybuddy #<id>]' --thread '<your own T3 thread id>'" >/dev/null
}
relay_ok() { relay_cmd "$1/docs/LEAD.md" '^## Mybuddy relays' || relay_cmd "$1/AGENTS.md" '^## 5a[.]'; }
relay_ok "$KIT/template" && ok "template: lead autonomy includes the exact Mybuddy verifier command" || bad "template: lead autonomy includes the exact Mybuddy verifier command"
RT="$T/relay"; mkdir -p "$RT/docs"
printf "## 5a. Autonomy\n  ~/.t3/projects/mybuddy/bin/buddy-verify --marker '[mybuddy #<id>]' --thread '<your own T3 thread id>'\n## 6\n" > "$RT/AGENTS.md"
echo '## Mybuddy relays' > "$RT/docs/LEAD.md"
relay_ok "$RT" && ok "template: verifier found in AGENTS.md when LEAD.md lacks it" || bad "template: verifier found in AGENTS.md when LEAD.md lacks it"
sed -i 's/--thread/--threads/' "$RT/AGENTS.md"
relay_ok "$RT" && bad "template: a changed verifier command is caught" || ok "template: a changed verifier command is caught"
echo "$KV" > "$R/.git/ph-orch-upgrade-skip"
[[ "$(ss "$R" startup)" != *"set up with kit"* ]] && ok "session: upgrade-skip silences this version" || bad "session: upgrade-skip silences this version"
rm "$R/.git/ph-orch-upgrade-skip"; jq --arg v "$KV" '.kitVersion=$v' .ph-orch.json > .p && mv .p .ph-orch.json
o="$(ss "$R" startup)"; [[ "$o" != *"set up with kit"* && "$o" == *orch-sweep* ]] && ok "session: current kitVersion no upgrade offer" || bad "session: current kitVersion no upgrade offer" "$o"
o="$(ss "$R" compact)"; [ -z "$o" ] && ok "session: compact silent" || bad "session: compact silent" "$o"
o="$(ss "$T/wt" startup)"; [ -z "$o" ] && ok "session: worktree silent" || bad "session: worktree silent" "$o"
o="$(ss "$U" startup)"; [[ "$o" == *"no .ph-orch.json"* ]] && ok "session: unconfigured repo offers orch-init" || bad "session: unconfigured repo offers orch-init" "$o"
o="$(ss "$U" resume)"; [ -z "$o" ] && ok "session: unconfigured resume silent" || bad "session: unconfigured resume silent" "$o"
touch "$U/.git/ph-orch-skip"
o="$(ss "$U" startup)"; [ -z "$o" ] && ok "session: ph-orch-skip silent" || bad "session: ph-orch-skip silent" "$o"
o="$(ss "$KIT" startup)"; [ -z "$o" ] && ok "session: kit itself silent" || bad "session: kit itself silent" "$o"

# Blank lines inside the Active and Done tables (and a second table under Done) don't hide later rows.
sed -e '/^| 0002 /i\\' -e '/^| 0010 /i\\' docs/wip/LEDGER.md > .l
printf '\n| PR | Note |\n|---|---|\n| #12 | split table |\n| | |\n| #9 | after an empty row |\n| | - |\n| #5 | after a dash row |\n' > .t
awk -v t="$(cat .t)" '/^## Suggestions/{print t; print ""} {print}' .l > docs/wip/LEDGER.md; rm .l .t
m="$(ss "$R" startup | jq -r '.hookSpecificOutput.additionalContext // empty')"
[[ "$m" == *"3 open PR(s) not in the ledger (#99, #100, #101)"* ]] && ok "session: ledger tables survive blank lines" || bad "session: ledger tables survive blank lines" "$m"
write_ledger

# --- lead harness ----------------------------------------------------------------
cp .ph-orch.json .cfg
codex_log="$HOME/.codex/sessions/rollout-test.jsonl"
claude_log="$HOME/.claude/projects/test/session.jsonl"
o="$(CLAUDE_PROJECT_DIR="$R" ss "$R" startup)"
[[ "$o" == *orch-sweep* ]] && blocked "$(CLAUDE_PROJECT_DIR="$R" stop harness-unset)" && ok "harness: unset keeps Claude sweep and Stop" || bad "harness: unset keeps Claude sweep and Stop" "$o"
jq '.LEAD_HARNESS="codex" | .kitVersion="v7"' .cfg > .ph-orch.json
o="$(CLAUDE_PROJECT_DIR="$R" ss "$R" startup)"
[[ "$o" == *orch-init* && "$o" != *orch-sweep* ]] && ok "harness: Claude still gets upgrade offer, not sweep" || bad "harness: Claude still gets upgrade offer, not sweep" "$o"
o="$(ss "$R" resume "$claude_log")"
[ -z "$o" ] && ok "harness: Claude transcript alone skips sweep" || bad "harness: Claude transcript alone skips sweep" "$o"
o="$(CLAUDE_PROJECT_DIR="$R" stop harness-claude)"
[ -z "$o" ] && ok "harness: Claude Stop stays quiet for Codex lead" || bad "harness: Claude Stop stays quiet for Codex lead" "$o"
CLAUDE_PROJECT_DIR="$R" expect_deny "harness: Claude guard still denies code edits" "$(j --arg c "$R" '{cwd:$c,tool_name:"Edit",tool_input:{file_path:"src/app.js"}}')"
in="$(cmd 'edit source' "$R" harness-post)"; CLAUDE_PROJECT_DIR="$R" guard "$in" >/dev/null
echo y > src/app.js
o="$(CLAUDE_PROJECT_DIR="$R" post "$in")"
blocked "$o" && ok "harness: Claude post-hook still flags code edits" || bad "harness: Claude post-hook still flags code edits" "$o"
git restore -- src/app.js
o="$(CLAUDE_PROJECT_DIR="$R" ss "$R" startup "$codex_log")"
[[ "$o" == *orch-sweep* ]] && ok "harness: Codex transcript wins over inherited Claude env" || bad "harness: Codex transcript wins over inherited Claude env" "$o"
o="$(stop harness-codex "$R" "$codex_log")"
blocked "$o" && ok "harness: Codex Stop still blocks for Codex lead" || bad "harness: Codex Stop still blocks for Codex lead" "$o"
o="$(ss "$R" resume)"
[[ "$o" == *orch-sweep* ]] && blocked "$(stop harness-unknown)" && ok "harness: unknown keeps sweep and Stop" || bad "harness: unknown keeps sweep and Stop" "$o"
jq '.LEAD_HARNESS="claude"' .cfg > .ph-orch.json
o="$(CLAUDE_PROJECT_DIR="$R" CODEX_HOME="$T/codex-data" ss "$R" startup "$T/codex-data/sessions/rollout-test.jsonl")"
[[ "$o" == *"LEAD_HARNESS excludes this harness"*'`codex` or `any`'* && "$o" != *"first direct human request"* &&
    "$o" != *"before acting as lead"* && "$o" != *orch-sweep* ]] &&
  [ -z "$(stop harness-claude-lead "$R" "$codex_log")" ] &&
  ok "harness: Codex startup offers routing correction while sweep and Stop stay filtered" ||
  bad "harness: Codex startup offers routing correction while sweep and Stop stay filtered" "$o"
jq '.LEAD_HARNESS="codex"' .cfg > .ph-orch.json
for source in resume clear; do
  o="$(ss "$R" "$source" "$codex_log")"
  [[ "$o" == *orch-sweep* && "$o" != *"first direct human request"* ]] &&
    blocked "$(stop "harness-corrected-$source" "$R" "$codex_log")" &&
    ok "harness: $source after correction runs sweep and Stop without routing prompt" ||
    bad "harness: $source after correction runs sweep and Stop without routing prompt" "$o"
done
o="$(ss "$R" compact "$codex_log")"
[ -z "$o" ] && ok "harness: other start sources get no routing prompt" || bad "harness: other start sources get no routing prompt" "$o"
jq '.LEAD_HARNESS="any"' .cfg > .ph-orch.json
o="$(ss "$R" resume "$claude_log")"
[[ "$o" == *orch-sweep* ]] && blocked "$(stop harness-any "$R" "$codex_log")" && ok "harness: any keeps sweep and Stop in both harnesses" || bad "harness: any keeps sweep and Stop in both harnesses" "$o"
mv .cfg .ph-orch.json

# --- install.sh (fake HOME) -----------------------------------------------------
FH="$T/home"; mkdir -p "$FH/.codex"
echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"other"}]}]}}' > "$FH/.codex/hooks.json"
HOME="$FH" bash "$KIT/install.sh" >/dev/null 2>&1; HOME="$FH" bash "$KIT/install.sh" >/dev/null 2>&1
[ "$(readlink "$FH/.claude/skills/orch-context")" = "$KIT/skills/orch-context" ] &&
  [ "$(readlink "$FH/.codex/skills/orch-context")" = "$KIT/skills/orch-context" ] &&
  ok "install: orch-context linked for both harnesses" || bad "install: orch-context linked for both harnesses"

for f in "$FH/.claude/settings.json" "$FH/.codex/hooks.json"; do
  n="$(jq '[.hooks.SessionStart[], .hooks.PreToolUse[], .hooks.PostToolUse[], .hooks.Stop[] | .hooks[].command | select(test("hooks/(session-start|lead-guard|lead-post|lead-stop)"))] | length' "$f" 2>/dev/null)"
  [ "$n" = 4 ] && ok "install: 4 hooks once in ${f#"$FH"/}" || bad "install: 4 hooks once in ${f#"$FH"/}" "$n"
done
[ "$(jq '[.hooks.PostToolUseFailure[]?.hooks[].command | select(test("lead-post"))] | length' "$FH/.claude/settings.json")" = 1 ] && ok "install: Claude PostToolUseFailure once" || bad "install: Claude PostToolUseFailure once"
[ "$(jq '.hooks.PostToolUseFailure // [] | length' "$FH/.codex/hooks.json")" = 0 ] && ok "install: no PostToolUseFailure for Codex" || bad "install: no PostToolUseFailure for Codex"
[ "$(jq -r '.hooks.Stop[0].hooks[0].command' "$FH/.codex/hooks.json")" = other ] && ok "install: existing Codex hook kept first" || bad "install: existing Codex hook kept first"
# Another kit checkout's (or a deleted one's) registrations are replaced; unrelated hooks with the same script name stay.
# Unrecorded missing paths and relative paths are not proof of ownership.
OK2="$T/kit2"; mkdir -p "$OK2/skills/orch-init"; touch "$OK2/skills/orch-init/SKILL.md"; NK="$T/notkit"; mkdir -p "$NK/hooks"
echo "$T/gone" >> "$FH/.config/ph-orch/kits"
jq --arg a "bash '$OK2/hooks/session-start.sh'" --arg b "bash '$T/gone/hooks/lead-stop.sh'" --arg c "bash '$NK/hooks/session-start.sh'" \
   --arg d "bash '$T/unknown/hooks/lead-stop.sh'" --arg r "bash 'other tool/hooks/session-start.sh'" \
  '.hooks.SessionStart += [{hooks:[{type:"command",command:$a}]},{hooks:[{type:"command",command:$c},{type:"command",command:$r}]}] | .hooks.Stop += [{hooks:[{type:"command",command:$b}]},{hooks:[{type:"command",command:$d}]}]' \
  "$FH/.claude/settings.json" > "$T/s.json" && mv "$T/s.json" "$FH/.claude/settings.json"
HOME="$FH" bash "$KIT/install.sh" >/dev/null 2>&1
c="$(jq -c '[.hooks.SessionStart[], .hooks.Stop[] | .hooks[].command]' "$FH/.claude/settings.json")"
[[ "$c" != *kit2* && "$c" != *gone* && "$c" == *notkit* && "$c" == *unknown* && "$c" == *"other tool"* && "$c" == *"$KIT/hooks/session-start.sh"* && "$c" == *"$KIT/hooks/lead-stop.sh"* ]] \
  && ok "install: drops other kit checkouts' hooks, keeps unproven ones" || bad "install: drops other kit checkouts' hooks, keeps unproven ones" "$c"
# Codex: a stale kit hook ahead of an approved hook is rewritten in place, so no (group, handler) index shifts.
CX="$T/cx"; mkdir -p "$CX/.codex" "$CX/.config/ph-orch"
jq -n --arg a "bash '$OK2/hooks/session-start.sh'" '{hooks:{SessionStart:[{hooks:[{type:"command",command:$a}]},{hooks:[{type:"command",command:"approved"}]}]}}' > "$CX/.codex/hooks.json"
HOME="$CX" bash "$KIT/install.sh" >/dev/null 2>&1
c="$(jq -c '[.hooks.SessionStart[].hooks[].command]' "$CX/.codex/hooks.json")"
[ "$c" = "$(jq -nc --arg k "bash '$KIT/hooks/session-start.sh'" '[$k,"approved"]')" ] && ok "install: Codex takeover keeps hook indices" || bad "install: Codex takeover keeps hook indices" "$c"
# Codex: a stale kit hook in a matcher-scoped group is not reused (that would narrow the guard); the canonical one is appended.
jq --arg a "bash '$OK2/hooks/lead-guard.sh'" '.hooks.PreToolUse = [{matcher:"Bash",hooks:[{type:"command",command:$a},{type:"command",command:"approved"}]}]' "$CX/.codex/hooks.json" > "$T/c.json" && mv "$T/c.json" "$CX/.codex/hooks.json"
HOME="$CX" bash "$KIT/install.sh" >/dev/null 2>&1
c="$(jq -c --arg k "bash '$KIT/hooks/lead-guard.sh'" '[.hooks.PreToolUse[] | {m: .matcher, c: [.hooks[].command]}] | map(select(.c | index($k)))' "$CX/.codex/hooks.json")"
[ "$c" = '[{"m":null,"c":["bash '"'$KIT/hooks/lead-guard.sh'"'"]}]' ] && [ "$(jq -r '.hooks.PreToolUse[0].hooks[1].command' "$CX/.codex/hooks.json")" = approved ] \
  && ok "install: Codex never reuses a matcher-scoped stale hook" || bad "install: Codex never reuses a matcher-scoped stale hook" "$c"
# A scoped copy of the current guard doesn't count as installed: the unscoped stale slot is taken over, not dropped.
for f in "$CX/.codex/hooks.json" "$CX/.claude/settings.json"; do
  [ -f "$f" ] || echo '{}' > "$f"
  jq --arg k "bash '$KIT/hooks/lead-guard.sh'" --arg a "bash '$OK2/hooks/lead-guard.sh'" '.hooks.PreToolUse = [{matcher:"Bash",hooks:[{type:"command",command:$k}]},{hooks:[{type:"command",command:$a}]}]' "$f" > "$T/c.json" && mv "$T/c.json" "$f"
done
HOME="$CX" bash "$KIT/install.sh" >/dev/null 2>&1
for f in "$CX/.codex/hooks.json" "$CX/.claude/settings.json"; do
  c="$(jq -c '[.hooks.PreToolUse[] | {m: .matcher, c: [.hooks[].command]}]' "$f")"
  [ "$c" = "$(jq -nc --arg k "bash '$KIT/hooks/lead-guard.sh'" '[{m:"Bash",c:[$k]},{m:null,c:[$k]}]')" ] \
    && ok "install: scoped copy doesn't hide an unscoped guard (${f#"$CX"/})" || bad "install: scoped copy doesn't hide an unscoped guard (${f#"$CX"/})" "$c"
done
# A broken kit registry warns but doesn't stop hook registration.
BR="$T/br"; mkdir -p "$BR/.config/ph-orch/kits"
o="$(HOME="$BR" bash "$KIT/install.sh" 2>&1)"; rc=$?
[ "$rc" = 0 ] && [[ "$o" == *"couldn't record"* ]] && [ "$(jq '.hooks.Stop | length' "$BR/.claude/settings.json")" = 1 ] \
  && ok "install: unwritable kit registry still registers hooks" || bad "install: unwritable kit registry still registers hooks" "rc=$rc"
# Codex: a second stale entry that isn't last stays (reported), so trust indices after it don't shift.
jq --arg a "bash '$OK2/hooks/lead-stop.sh'" '.hooks.Stop = [{hooks:[{type:"command",command:$a}]},{hooks:[{type:"command",command:$a}]},{hooks:[{type:"command",command:"approved"}]}]' "$CX/.codex/hooks.json" > "$T/c.json" && mv "$T/c.json" "$CX/.codex/hooks.json"
o="$(HOME="$CX" bash "$KIT/install.sh" 2>&1)"; c="$(jq -c '[.hooks.Stop[].hooks[].command]' "$CX/.codex/hooks.json")"
[[ "$c" == "[\"bash '$KIT/hooks/lead-stop.sh'\",\"bash '$OK2/hooks/lead-stop.sh'\",\"approved\"]" && "$o" == *"NOTE"*"Stop"* ]] && ok "install: Codex keeps a stale hook that would shift trust" || bad "install: Codex keeps a stale hook that would shift trust" "$c"
for s in orch-sweep orch-review orch-deslop orch-fix orch-swarm orch-spec orch-grill; do [ -L "$FH/.claude/skills/$s" ] && [ -L "$FH/.codex/skills/$s" ] && ok "install: $s linked" || bad "install: $s linked"; done

# TokenEconomizer: fake clone + fake claude/codex that log their calls.
TE="$T/te"; git init -q "$TE"; git -C "$TE" commit -q --allow-empty -m init; git -C "$TE" remote add origin https://github.com/microsoft/TokenEconomizer.git
mkdir -p "$T/tebin"
for a in claude codex; do printf '#!/usr/bin/env bash\necho "$*" >> "%s/%s.log"\n[ "$*" = "plugin list" ] && [ -e "%s/%s.installed" ] && echo "tokeneconomizer@tokeneconomizer installed"\n[ "$*" = "plugin install tokeneconomizer@tokeneconomizer" ] || [ "$*" = "plugin add tokeneconomizer@tokeneconomizer" ] && touch "%s/%s.installed"\nexit 0\n' "$T" "$a" "$T" "$a" "$T" "$a" > "$T/tebin/$a"; chmod +x "$T/tebin/$a"; done
tei() { HOME="$FH" PATH="$T/tebin:$PATH" PH_ORCH_TOKENECONOMIZER=1 PH_ORCH_TE_DIR="$TE" bash "$KIT/install.sh" 2>&1; }
o="$(tei)"
grep -qx "plugin marketplace add $TE" "$T/claude.log" && grep -qx "plugin install tokeneconomizer@tokeneconomizer" "$T/claude.log" && ok "install: TokenEconomizer for Claude" || bad "install: TokenEconomizer for Claude" "$o"
grep -qx "plugin marketplace add $TE" "$T/codex.log" && grep -qx "plugin add tokeneconomizer@tokeneconomizer" "$T/codex.log" && ok "install: TokenEconomizer for Codex" || bad "install: TokenEconomizer for Codex" "$o"
: > "$T/claude.log"; : > "$T/codex.log"; o="$(tei)"
! grep -q "install\|plugin add" "$T/claude.log" "$T/codex.log" && ok "install: TokenEconomizer idempotent" || bad "install: TokenEconomizer idempotent" "$(cat "$T/claude.log" "$T/codex.log")"
o="$(HOME="$FH" PATH="$T/tebin:$PATH" PH_ORCH_TOKENECONOMIZER=1 PH_ORCH_TE_DIR="$R/src" bash "$KIT/install.sh" 2>&1)"; rc=$?
[[ "$o" == *"isn't a git clone"* || "$o" == *"isn't a microsoft"* ]] && [ "$rc" = 0 ] && ok "install: bad TokenEconomizer dir warns, install still ok" || bad "install: bad TokenEconomizer dir warns, install still ok" "$rc $o"

# A claude or codex plugin call that hangs is stopped and only warns. The fake `timeout` logs its arguments and waits 1 second,
# not 30. The hanging codex ignores TERM.
mkdir -p "$T/hang" "$T/short" "$T/notimeout"
for a in claude codex; do printf '#!/usr/bin/env bash\nif [[ "$*" =~ ^($TE_HANG)$ ]]; then echo "$*" >> "%s/%s.log"; [ %s = claude ] || trap "" TERM; sleep 60; exit 1; fi\nexec "%s/tebin/%s" "$@"\n' "$T" "$a" "$a" "$T" "$a" > "$T/hang/$a"; done
printf '#!/usr/bin/env bash\necho "$*" >> "%s/timeout.log"\n[ "$1" = -k ] || exec %q "$@"\nshift 3; exec %q -k 1 1 "$@"\n' "$T" "$(command -v timeout)" "$(command -v timeout)" > "$T/short/timeout"
chmod +x "$T"/hang/* "$T/short/timeout"
teh() { : > "$T/claude.log"; : > "$T/codex.log"; : > "$T/timeout.log"; TE_HANG="$1" HOME="$FH" PATH="$T/hang:${2:-$T/short:$PATH}" PH_ORCH_TOKENECONOMIZER=1 PH_ORCH_TE_DIR="$TE" bash "$KIT/install.sh" 2>&1; }
id=tokeneconomizer@tokeneconomizer
o="$(teh 'plugin list')"; rc=$?
[ "$rc" = 0 ] && [[ "$o" == *"claude plugin list timed out"*"codex plugin list timed out"* && "$o" != *"installed TokenEconomizer"* && "$o" != *"already installed for"* ]] && ! grep -qE '^plugin (install|add)' "$T/claude.log" "$T/codex.log" \
  && ok "install: a plugin list that hangs warns and installs nothing" || bad "install: a plugin list that hangs warns and installs nothing" "$rc $o"
o="$(teh 'plugin marketplace list')"; rc=$?
[ "$rc" = 0 ] && [[ "$o" == *"claude plugin marketplace list timed out"*"already installed for Claude"*"codex plugin marketplace list timed out"*"already installed for Codex"* ]] && ! grep -q 'marketplace add' "$T/claude.log" "$T/codex.log" \
  && ok "install: a marketplace list that hangs warns and adds no marketplace" || bad "install: a marketplace list that hangs warns and adds no marketplace" "$rc $o"
rm "$T/claude.installed" "$T/codex.installed"; o="$(teh 'plugin (marketplace add|install|add) .*')"; rc=$?
[ "$rc" = 0 ] && [[ "$o" == *"claude plugin marketplace add failed"*"claude plugin install failed"*"codex plugin marketplace add failed"*"codex plugin add failed"* ]] \
  && ok "install: an add that hangs only warns" || bad "install: an add that hangs only warns" "$rc $o"
o=""; for c in "claude plugin marketplace list" "claude plugin marketplace add $TE" "claude plugin list" "claude plugin install $id" "codex plugin marketplace list" "codex plugin marketplace add $TE" "codex plugin list" "codex plugin add $id"; do grep -qxF -- "-k 5 30 $c" "$T/timeout.log" || o+="$c; "; done
[ -z "$o" ] && ok "install: every plugin call gets 30 seconds" || bad "install: every plugin call gets 30 seconds" "$o"
IFS=: read -ra dirs <<< "$PATH"; for d in "${dirs[@]}"; do ln -s "$d"/* "$T/notimeout/" 2>/dev/null; done; rm -f "$T/notimeout/timeout"
o="$(teh none "$T/notimeout")"; rc=$?
[ "$rc" = 0 ] && [[ "$o" == *"installed TokenEconomizer for Claude"*"installed TokenEconomizer for Codex"* && "$o" != *"TokenEconomizer: c"* ]] && [ ! -s "$T/timeout.log" ] \
  && ok "install: without timeout the plugin calls run as they are" || bad "install: without timeout the plugin calls run as they are" "$rc $o"

# Shared GBrain client: env file -> claude mcp add + Codex [mcp_servers.gbrain], once.
cat > "$T/tebin/claude" <<FAKE
#!/usr/bin/env bash
echo "\$*" >> "$T/claude.log"
[ "\$1 \$2" = "mcp add" ] && printf '{"mcpServers":{"gbrain":{"type":"http","url":"%s","headers":{"Authorization":"%s"}}}}' "\$8" "\${10#Authorization: }" > "\$HOME/.claude.json"
exit 0
FAKE
mkdir -p "$FH/.config/ph-orch"; printf 'GBRAIN_URL=https://brain.example/mcp\nGBRAIN_TOKEN=gbrain_test\n' > "$FH/.config/ph-orch/gbrain.env"
gbi() { HOME="$FH" PATH="$T/tebin:$PATH" bash "$KIT/install.sh" 2>&1; }
: > "$T/claude.log"; o="$(gbi)"
grep -qx "mcp add -s user -t http gbrain https://brain.example/mcp -H Authorization: Bearer gbrain_test" "$T/claude.log" && ok "gbrain: Claude connected" || bad "gbrain: Claude connected" "$(cat "$T/claude.log")"
grep -q '^\[mcp_servers.gbrain\]' "$FH/.codex/config.toml" && grep -q 'Bearer gbrain_test' "$FH/.codex/config.toml" && ok "gbrain: Codex connected" || bad "gbrain: Codex connected" "$o"
: > "$T/claude.log"; o="$(gbi)"
! grep -q "mcp add" "$T/claude.log" && [ "$(grep -c '^\[mcp_servers.gbrain\]' "$FH/.codex/config.toml")" = 1 ] && ok "gbrain: idempotent" || bad "gbrain: idempotent" "$o"
rm "$FH/.config/ph-orch/gbrain.env"

# --- update.sh (fake origin + kit clone) ----------------------------------------
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
O="$T/kit-origin.git"; S="$T/seed"; C="$T/kitclone"; UH="$T/uhome"; mkdir -p "$UH/.codex"
git init -q --bare -b main "$O"; git clone -q "$O" "$S" 2>/dev/null
cp -r "$KIT/install.sh" "$KIT/update.sh" "$KIT/hooks" "$KIT/skills" "$S/"
up_commit() { echo "$1" > "$S/$1"; git -C "$S" add -A; git -C "$S" commit -qm "$1"; git -C "$S" push -q origin main 2>/dev/null; }
up_commit base; git clone -q "$O" "$C"
upd() { HOME="$UH" XDG_CACHE_HOME="$UH/.cache" bash "$C/update.sh" "$@" >/dev/null 2>&1; }
up_commit u1; upd
[ -e "$C/u1" ] && ok "update: fast-forwards from origin" || bad "update: fast-forwards from origin"
[ "$(readlink "$UH/.codex/skills/orch-init")" = "$C/skills/orch-init" ] && ok "update: re-runs install.sh after a change" || bad "update: re-runs install.sh after a change"
rm -f "$UH/.cache/ph-orch/last-update-check"
up_commit u2; PH_ORCH_AUTOUPDATE=1 upd --auto; up_commit u3; PH_ORCH_AUTOUPDATE=1 upd --auto
[ -e "$C/u2" ] && [ ! -e "$C/u3" ] && ok "update: --auto throttled to one check per interval" || bad "update: --auto throttled to one check per interval"
PH_ORCH_AUTOUPDATE=1 PH_ORCH_UPDATE_INTERVAL=0 upd --auto; [ -e "$C/u3" ] && ok "update: --auto runs once the interval passes" || bad "update: --auto runs once the interval passes"
up_commit u4; PH_ORCH_AUTOUPDATE=0 PH_ORCH_UPDATE_INTERVAL=0 upd --auto
[ ! -e "$C/u4" ] && ok "update: PH_ORCH_AUTOUPDATE=0 disables --auto" || bad "update: PH_ORCH_AUTOUPDATE=0 disables --auto"
git -C "$C" checkout -q -b dev; upd; [ ! -e "$C/u4" ] && ok "update: skips a checkout on another branch" || bad "update: skips a checkout on another branch"
git -C "$C" checkout -q main; echo edit >> "$C/install.sh"; upd
[ ! -e "$C/u4" ] && ok "update: skips a checkout with local changes" || bad "update: skips a checkout with local changes"
git -C "$C" checkout -q -- install.sh; touch "$C/.git/ph-orch-noupdate"; upd
[ ! -e "$C/u4" ] && ok "update: .git/ph-orch-noupdate opts out" || bad "update: .git/ph-orch-noupdate opts out"
rm "$C/.git/ph-orch-noupdate"; git -C "$C" commit -q --allow-empty -m local; upd
[ ! -e "$C/u4" ] && [ "$(git -C "$C" log -1 --format=%s)" = local ] && ok "update: leaves diverged local commits alone" || bad "update: leaves diverged local commits alone"
git -C "$C" reset -q --hard origin/main
n0="$(wc -l < "$UH/.cache/ph-orch/update.log")"
o="$(echo '{"cwd":"'"$T"'","source":"startup"}' | HOME="$UH" XDG_CACHE_HOME="$UH/.cache" PH_ORCH_AUTOUPDATE=1 PH_ORCH_UPDATE_INTERVAL=0 bash "$C/hooks/session-start.sh" 2>&1)"
# wait until the background run logs its last line (install.sh result), i.e. it has released the lock
for _ in $(seq 100); do tail -n +"$((n0 + 1))" "$UH/.cache/ph-orch/update.log" | grep -q 'install.sh' && break; sleep 0.1; done
[ -e "$C/u4" ] && ok "update: SessionStart hook triggers it in the background" || bad "update: SessionStart hook triggers it in the background"
[ -z "$o" ] && ok "update: hook prints nothing while starting it" || bad "update: hook prints nothing while starting it" "$o"
date -d '+1 day' +%s > "$UH/.cache/ph-orch/last-update-check" 2>/dev/null || echo 99999999999 > "$UH/.cache/ph-orch/last-update-check"
up_commit u5; PH_ORCH_AUTOUPDATE=1 upd --auto; [ -e "$C/u5" ] && ok "update: a stamp from the future is treated as stale" || bad "update: a stamp from the future is treated as stale"
if command -v flock >/dev/null; then
  rm -f "$UH/.cache/ph-orch/last-update-check"; up_commit u6
  ( exec 9> "$UH/.cache/ph-orch/update.lock"; flock 9; sleep 3 ) & sleep 0.3
  PH_ORCH_AUTOUPDATE=1 upd --auto; [ ! -e "$C/u6" ] && grep -q 'another update is running' "$UH/.cache/ph-orch/update.log" && ok "update: busy lock skips and logs" || bad "update: busy lock skips and logs"
  wait
fi

bash "$KIT/tests/context-test.sh" && ok "context: fixture tests" || bad "context: fixture tests"

echo "---"; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
