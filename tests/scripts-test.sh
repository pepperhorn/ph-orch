#!/usr/bin/env bash
# Self-contained tests for the lead scripts (orch-ledger, orch-merge). Usage: bash tests/scripts-test.sh
# Local fixture repos, a fake gh on PATH and a fake Mybuddy under a fake HOME: nothing reaches the network.
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '     got: %s\n' "$2"; }
check() { local name="$1" got="$2"; shift 2; if "$@"; then ok "$name"; else bad "$name" "$got"; fi; }

export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 TMPDIR="$T/tmp" FAKE="$T/fake"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$HOME" "$TMPDIR" "$FAKE" "$T/bin"
export PATH="$T/bin:$PATH"
TODAY="$(date +%F)"; ago() { date -d "$1 days ago" +%F; }

# run <script> <args…> → O (stdout), RC
run() { local s="$1"; shift; O="$("$KIT/scripts/$s" "$@" 2>"$T/stderr")"; RC=$?; }
is() { [ "$RC" = "$1" ] && jq -e "$2" >/dev/null 2>&1 <<< "$O"; }   # is <exit code> <jq test on the JSON>

# --- orch-ledger ------------------------------------------------------------------
R="$T/repo"
ledger_repo() { # [autonomy]
  rm -rf "$R" "$T/origin.git"; mkdir -p "$R/docs/wip" "$R/src"
  git init -q --bare -b main "$T/origin.git"; git init -q -b main "$R"; cd "$R" || exit 1
  git remote add origin "$T/origin.git"
  echo '{"MAIN_BRANCH":"main","REMOTE":"origin","VERIFY_CMD":"true"}' > .ph-orch.json; echo x > src/app.js
  cat > docs/wip/LEDGER.md <<EOL
# WIP Ledger

Next ID: 0009

## Active

| K | Title | Status | Waiting on |${1:+ Autonomy |} PR | Updated |
|---|---|---|---|${1:+---|}---|---|
| 0001 | first | dispatched | child 0001-impl-r1 |${1:+ gated |} | 2020-01-01 |

| 0002 | a \\| b | planned | |${1:+ |} | 2020-01-01 |
| 0003 | third | ready | lead: merge |${1:+ item |} #7 | 2020-01-01 |

## Done / closed

| K | Title | PR | Merged | Notes |
|---|---|---|---|---|
| 0000 | new | #3 | $(ago 5) (abc) | keep |
| 0010 | edge | #4 | $(ago 30) | exactly 30 days, keep |
| 0011 | older | #5 | $(ago 45) (def) | move |
| 0012 | oldest | #6 | 2020-03-01 | move |
| 0013 | undated | #8 | | keep |
| 0014 | owed | #9 | 2020-02-01 | GBrain owed, keep |

## Suggestions

| S | Kind | Suggestion | Status |
|---|---|---|---|
| S1 | risk | 2020-01-01 old idea | declined: no |

Last health scan: 2020-01-01

## Log
<!-- One line per status change, newest first: YYYY-MM-DD NNNN old→new — note -->
$(ago 5) 0000 merged→closed — done. GBrain: none
$(ago 45) 0011 merged→closed — done. GBrain: a/b
  continued
2020-03-01 0012 merged→closed — done. GBrain: none
2020-02-01 0014 merged→closed — done. GBrain: pending
2020-02-01 0014 ready→merged — old
EOL
  git add -A; git commit -qm init; git push -qu origin main
}
L=docs/wip/LEDGER.md; A=docs/wip/LEDGER-archive.md
row() { grep "^| $1 |" "$L"; }
logtop() { awk '/^<!--/{getline; print; exit}' "$L"; }
commits() { git ls-remote -q origin refs/heads/main | cut -f1 | xargs git rev-list --count; }
refused() { # <name> <args…>: exit 2, nothing changed
  local name="$1" n; shift; n="$(commits)"; run orch-ledger "$@"
  if is 2 '.outcome == "refused"' && [ "$(commits)" = "$n" ] && [ -z "$(git status --porcelain)" ]; then ok "$name"; else bad "$name" "rc=$RC $O"; fi
}

for shape in "" autonomy; do
  ledger_repo "$shape"; tag="ledger${shape:+ (Autonomy column)}"; g="${shape:+ gated |}"
  run orch-ledger set 0001 --status in-review --waiting "lead: review" --pr https://x/pull/1 --log "PR up"
  check "$tag: set exits 0" "$RC $O" is 0 '.outcome == "updated" and .notify == null'
  want="| 0001 | first | in-review | lead: review |$g https://x/pull/1 | $TODAY |"
  check "$tag: row and Updated changed" "$(row 0001)" [ "$(row 0001)" = "$want" ]
  check "$tag: log line on top" "$(logtop)" [ "$(logtop)" = "$TODAY 0001 dispatched→in-review — PR up" ]
  check "$tag: exactly one pushed commit" "$(commits)" [ "$(commits)" = 2 ]
  check "$tag: only the ledger committed, tree clean" "$(git show --stat --format=)" [ "$(git show --name-only --format= HEAD)$(git status --porcelain)" = "$L" ]
done

run orch-ledger set 0002 --status dispatched --waiting "child 0002-impl-r1 | x"
check "ledger: escaped pipe in a title doesn't shift cells" "$(row 0002)" \
  [ "$(row 0002)" = "| 0002 | a \\| b | dispatched | child 0002-impl-r1 &#124; x | | | $TODAY |" ]
run orch-ledger set 0002 --autonomy e2e
check "ledger: --autonomy sets the column" "$(row 0002)" [ "$(row 0002)" = "| 0002 | a \\| b | dispatched | child 0002-impl-r1 &#124; x | e2e | | $TODAY |" ]
check "ledger: --autonomy is logged" "$(logtop)" [ "$(logtop)" = "$TODAY 0002 — autonomy: e2e" ]
refused "ledger: unknown autonomy refused" set 0002 --autonomy full
refused "ledger: empty autonomy refused" set 0002 --autonomy ""
refused "ledger: unknown status refused" set 0001 --status shipped
refused "ledger: two statuses in one refused" set 0001 --status "ready merged"
refused "ledger: empty --waiting refused" set 0001 --status ready --waiting ""
refused "ledger: dash --waiting refused" set 0001 --waiting "—"
refused "ledger: closed without --gbrain refused" set 0003 --status closed
refused "ledger: closed with empty --gbrain refused" set 0003 --status closed --gbrain ""
ledger_repo
refused "ledger: --autonomy without the column refused" set 0001 --autonomy item
refused "ledger: status change that leaves Waiting on empty refused" set 0002 --status dispatched
run orch-ledger set 0404 --log x; check "ledger: unknown key is an error" "$RC $O" is 1 '.error | test("no row 0404")'

echo '- staged' > docs/other.md; git add docs/other.md
run orch-ledger set 0003 --status closed --gbrain "decisions/x, gotchas/y" --log "Shipped."
check "ledger: closed row leaves Active for the top of Done" "$(row 0003)" [ "$(row 0003)" = "| 0003 | third | #7 | $TODAY | Shipped. |" ]
check "ledger: Done row sits right under the header" "$(grep -A2 '| Merged |' "$L")" [ "$(grep -A2 '| Merged |' "$L" | tail -1 | cut -c1-8)" = "| 0003 |" ]
check "ledger: GBrain ends the close line" "$(logtop)" [ "$(logtop)" = "$TODAY 0003 ready→closed — Shipped. GBrain: decisions/x, gotchas/y" ]
check "ledger: other staged files stay out of the commit" "$(git status --porcelain)" [ "$(git status --porcelain)" = "A  docs/other.md" ]
git rm -qf docs/other.md
run orch-ledger set 0003 --gbrain projects/z
check "ledger: write-back on a Done row is logged" "$(logtop)" [ "$RC $(logtop)" = "0 $TODAY 0003 — GBrain: projects/z" ]
refused "ledger: status change on a Done row refused" set 0003 --status ready --waiting ci

# Remote moved on: fast-forward first. Diverged or rejected: nothing half-done.
git clone -q "$T/origin.git" "$T/other"; echo n > "$T/other/new.txt"; git -C "$T/other" add -A; git -C "$T/other" commit -qm other; git -C "$T/other" push -q
run orch-ledger set 0001 --waiting ci
check "ledger: fast-forwards onto a moved remote" "$RC $O" [ "$RC$(git rev-parse HEAD)" = "0$(git ls-remote origin refs/heads/main | cut -f1)" ]
cp "$L" "$T/before"; printf '#!/bin/sh\nexit 1\n' > .git/hooks/pre-commit; chmod +x .git/hooks/pre-commit
run orch-ledger set 0001 --waiting "review r1"
check "ledger: failed commit restores the file" "$RC $O" cmp -s "$L" "$T/before"
check "ledger: failed commit is an error" "$RC $O" is 1 '.outcome == "error"'
rm .git/hooks/pre-commit
printf '#!/bin/sh\nexit 1\n' > "$T/origin.git/hooks/pre-receive"; chmod +x "$T/origin.git/hooks/pre-receive"
run orch-ledger set 0001 --waiting "review r1"
check "ledger: rejected push says the commit is local" "$RC $O" is 1 ".error | test(\"committed $(git rev-parse HEAD) but the push failed\")"
rm "$T/origin.git/hooks/pre-receive"; git push -q origin main
git worktree add -q "$T/lwt" -b orch/x; cd "$T/lwt" || exit 1
run orch-ledger set 0001 --waiting ci; check "ledger: refused in a linked worktree" "$RC $O" is 2 .error
cd "$R" || exit 1

# buddy
B="$HOME/.t3/projects/mybuddy/bin"
run orch-ledger set 0001 --waiting "human: x"
check "buddy: absent binary warns, update succeeds" "$RC $O" is 0 '.notify == "absent" and (.warning | length > 0)'
mkdir -p "$B"; printf '#!/bin/sh\npwd > "$FAKE/buddy"; printf "%%s\\n" "$@" >> "$FAKE/buddy"\n' > "$B/buddy"; chmod +x "$B/buddy"
run orch-ledger set 0001 --waiting "human: pick a plan"
check "buddy: notified" "$RC $O" is 0 '.notify == "sent" and .warning == null'
check "buddy: key, title and reason sent from Mybuddy's own folder" "$(cat "$FAKE/buddy")" \
  [ "$(cat "$FAKE/buddy")" = "${B%/bin}"$'\nnotify\n--text\nrepo 0001 first: pick a plan' ]
rm "$FAKE/buddy"; run orch-ledger set 0001 --waiting ci; check "buddy: not called for other waits" "$O" [ ! -e "$FAKE/buddy" ]
printf '#!/bin/sh\necho no network; exit 1\n' > "$B/buddy"; n="$(commits)"
run orch-ledger set 0001 --waiting "human: y"
check "buddy: failure is reported, update succeeds" "$RC $O" is 0 '.notify == "failed" and (.warning | test("no network"))'
check "buddy: failure still pushes one commit" "$(commits)" [ "$(commits)" = $((n + 1)) ]

# archive
. "$KIT/hooks/lib.sh"
ledger_repo; ph_main_checkout; view() { ph_ledger_table | grep -a $'\x1factive\x1f' | cut -d $'\x1f' -f2-; ph_ledger_needs_lead; }
active="$(view)"; sugg="$(sed -n '/^## Suggestions/,/^## Log/p' "$L")"
run orch-ledger archive
check "archive: counts" "$RC $O" is 0 '.outcome == "archived" and .doneRows == 2 and .logLines == 3'
check "archive: Active rows look the same to the hooks" "$(view)" [ "$(view)" = "$active" ]
check "archive: Suggestions and health scan untouched" "" [ "$(sed -n '/^## Suggestions/,/^## Log/p' "$L")" = "$sugg" ]
check "archive: live Done keeps recent, 30-day, undated and GBrain-pending rows" "$(cat "$L")" \
  [ "$(sed -n '/^## Done/,/^## Sugg/p' "$L" | grep -o '^| 00[0-9]*' | tr -d '| \n')" = 0000001000130014 ]
check "archive: live Log keeps recent and pending lines" "$(cat "$L")" [ "$(sed -n '/^<!--/,$p' "$L" | sed 1d)" = "$(ago 5) 0000 merged→closed — done. GBrain: none
2020-02-01 0014 merged→closed — done. GBrain: pending" ]
check "archive: rows and lines arrive newest first, with continuations" "$(cat "$A")" [ "$(sed -n '/^| 00/p;/^## Log/,$p' "$A")" = "| 0011 | older | #5 | $(ago 45) (def) | move |
| 0012 | oldest | #6 | 2020-03-01 | move |
## Log
$(ago 45) 0011 merged→closed — done. GBrain: a/b
  continued
2020-03-01 0012 merged→closed — done. GBrain: none
2020-02-01 0014 ready→merged — old" ]
check "archive: one pushed commit, tree clean" "$(git status --porcelain)" [ "$(commits)$(git status --porcelain)" = 2 ]
run orch-ledger archive; check "archive: nothing left to move, no commit" "$RC $O" is 0 '.commit == null and .doneRows == 0'
run orch-ledger set 0014 --gbrain a/late; run orch-ledger archive
check "archive: a written-back close moves next time, above older entries" "$O $(cat "$A")" \
  [ "$(jq -c '[.doneRows,.logLines]' <<< "$O") $(grep -c '^| 00' "$A") $(grep -A2 '^| K' "$A" | tail -1 | cut -c1-6)" = "[1,1] 3 | 0014" ]

# --- orch-merge -------------------------------------------------------------------
# Fake gh: PR 1 from $FAKE/branch into $FAKE/base on the local origin. Merging squashes there, as GitHub would.
cat > "$T/bin/gh" <<'EOG'
#!/usr/bin/env bash
echo "$*" >> "$FAKE/calls"
O="$FAKE/../origin.git"; b="$(cat "$FAKE/branch")"; base="$(cat "$FAKE/base")"
head="$(cat "$FAKE/merged-head" 2>/dev/null || git -C "$O" rev-parse "refs/heads/$b")"
case "$1 $2" in
  "pr view")
    [ -e "$FAKE/merged" ] && st=MERGED || st=OPEN
    jq -n --arg h "$head" --arg b "$b" --arg base "$base" --arg st "$st" --arg m "$(cat "$FAKE/merged" 2>/dev/null)" \
      --argjson over "$(cat "$FAKE/over" 2>/dev/null || echo '{}')" \
      '{url:"https://x/pull/1",state:$st,isDraft:false,isCrossRepository:false,headRefName:$b,headRefOid:$h,baseRefName:$base,mergeStateStatus:"CLEAN",mergeCommit:(if $m == "" then null else {oid:$m} end)} + $over' ;;
  "pr checks")
    [ -s "$FAKE/checks" ] || { echo "no checks reported on the '$b' branch" >&2; exit 1; }
    cat "$FAKE/checks"; grep -q '"pass"' "$FAKE/checks" ;;
  "pr merge")
    [ -x "$FAKE/on-merge" ] && "$FAKE/on-merge"
    [ "$(git -C "$O" rev-parse "refs/heads/$b")" = "${@: -1}" ] || { echo "head mismatch" >&2; exit 1; }
    rm -rf "$FAKE/clone"; git clone -q -b "$base" "$O" "$FAKE/clone" && cd "$FAKE/clone" && git merge -q --squash "origin/$b" >/dev/null || exit 1
    git commit -qm "squash $b"; git push -q origin "$base"; git rev-parse HEAD > "$FAKE/merged"; echo "$head" > "$FAKE/merged-head" ;;
  *) exit 9 ;;
esac
EOG
chmod +x "$T/bin/gh"
PASS_CI='[{"name":"test","bucket":"pass","link":"https://ci/1","workflow":"CI"}]'
BR=orch/0001-x
merge_repo() { # fresh origin + lead checkout with a PR branch in worktree $T/w1; SHA = its pushed head
  cd "$T" || exit 1; rm -rf "$R" "$T/origin.git" "$FAKE" "$T"/w[0-9]; mkdir -p "$R/docs" "$R/.github/workflows" "$FAKE"
  git init -q --bare -b main "$T/origin.git"; git init -q -b main "$R"; cd "$R" || exit 1; git remote add origin "$T/origin.git"
  jq -n --arg v "echo verify >> '$FAKE/verified'; cat a b; ! grep -q BROKEN a b" '{MAIN_BRANCH:"main",VERIFY_CMD:$v,WORKTREE_SETUP:"none needed (plain files)"}' > .ph-orch.json
  echo 'on: pull_request' > .github/workflows/ci.yml; echo a > a; echo b > b
  git add -A; git commit -qm init; git push -qu origin main
  git worktree add -q "$T/w1" -b "$BR"; echo feature > "$T/w1/a"; git -C "$T/w1" commit -qam feature; git -C "$T/w1" push -qu origin "$BR"
  SHA="$(git -C "$T/w1" rev-parse HEAD)"
  echo "$BR" > "$FAKE/branch"; echo main > "$FAKE/base"; echo "$PASS_CI" > "$FAKE/checks"
}
main_moves() { echo "$2" > "$1"; git commit -qam "main: $1"; git push -q origin main; }
no_scratch() { [ "$(git worktree list | grep -c "$TMPDIR")" = 0 ] && [ -z "$(ls -A "$TMPDIR")" ]; }
merged_calls() { grep -c '^pr merge' "$FAKE/calls"; }
outcome() { # <name> <exit> <outcome> <jq test on evidence>: also no merge, no scratch worktree, task worktree kept
  if is "$2" ".outcome == \"$3\" and (.evidence | $4) and .removed == []" && [ "$(merged_calls)" = 0 ] && no_scratch && [ -d "$T/w1" ]; then ok "$1"
  else bad "$1" "rc=$RC $O $(cat "$T/stderr")"; fi
}

merge_repo; run orch-merge 1 --sha "$SHA"
check "merge: merged" "$RC $O $(cat "$T/stderr")" is 0 '.outcome == "merged" and .pr == "https://x/pull/1" and .kept == []'
check "merge: pinned to the reviewed SHA, squash" "$(cat "$FAKE/calls")" grep -qx "pr merge 1 --squash --match-head-commit $SHA" "$FAKE/calls"
check "merge: gh only views, reads checks and merges" "$(cat "$FAKE/calls")" [ -z "$(grep -vE '^pr (view|checks|merge) ' "$FAKE/calls")" ]
check "merge: main fast-forwarded and verified once" "$(git log --oneline)" [ "$(cat a) $(git rev-parse HEAD) $(wc -l < "$FAKE/verified")" = "feature $(cat "$FAKE/merged") 1" ]
check "merge: worktree, local and remote branch removed" "$O" [ "$(jq -r '.removed[]' <<< "$O") $(ls -d "$T/w1" 2>&1 | grep -c 'No such') [$(git branch --list 'orch/*')$(git ls-remote origin 'refs/heads/orch/*')]" = "$T/w1 1 []" ]
check "merge: no scratch left" "$(git worktree list)" no_scratch
run orch-merge 1 --sha "$SHA"; check "merge: rerun on a merged PR is harmless" "$RC $O" is 0 '.outcome == "merged"'
check "merge: rerun doesn't merge again" "" [ "$(merged_calls)" = 1 ]

merge_repo; git worktree add -q "$T/w2" -b "$BR-r2" "$SHA"; echo later > "$T/w2/a"; git -C "$T/w2" commit -qam later
git worktree add -q "$T/w3" -b "$BR-r3" main; git worktree add -q "$T/w4" -b "$BR-extra" main; git branch "$BR-r4" main; git branch "$BR-r5" "$BR-r2"
run orch-merge 1 --sha "$SHA"
# must-not-break: a worktree with commits beyond the reviewed SHA survives
check "cleanup: worktree with later commits is kept" "$O" [ "$(cat "$T/w2/a" 2>/dev/null)" = later ]
check "cleanup: its branch is kept" "$(git branch)" git show-ref -q --verify "refs/heads/$BR-r2"
check "cleanup: both kept refs reported with a reason" "$O" is 0 "[.kept[] | select(.reason | test(\"beyond the reviewed SHA\")) | .path] == [\"$T/w2\",\"refs/heads/$BR-r5\"]"
check "cleanup: contained replacements removed, other branches left" "$O $(git branch)" \
  [ "$(jq -c '.removed' <<< "$O") $(git for-each-ref --format='%(refname:lstrip=3)' refs/heads/orch | tr '\n' ' ')" = "[\"$T/w1\",\"$T/w3\"] 0001-x-extra 0001-x-r2 0001-x-r5 " ]

merge_repo; echo wip > "$T/w1/b"; run orch-merge 1 --sha "$SHA"
check "cleanup: uncommitted edits keep the worktree" "$O" is 0 ".kept == [{path:\"$T/w1\",reason:\"has uncommitted changes to tracked files\"}]"
merge_repo; echo junk > "$T/w1/build.log"; run orch-merge 1 --sha "$SHA"; check "cleanup: untracked leftovers don't keep it" "$O" [ ! -e "$T/w1" ]
merge_repo
cat > .git/hooks/post-merge <<EOH
#!/bin/sh
cd "$T/w1" && echo late > b && git commit -qam late && git push -q origin $BR
EOH
chmod +x .git/hooks/post-merge; run orch-merge 1 --sha "$SHA"
check "cleanup: a remote branch pushed to after the merge is kept" "$O" is 0 "[.kept[].path] == [\"$T/w1\",\"origin/$BR\"]"
check "cleanup: and still exists" "" [ -n "$(git ls-remote origin "refs/heads/$BR")" ]
merge_repo; echo '{"isCrossRepository":true}' > "$FAKE/over"; run orch-merge 1 --sha "$SHA"
check "cleanup: a fork's PR cleans nothing" "$O" is 0 '.removed == [] and (.kept | length == 1)'

merge_repo; echo more > "$T/w1/a"; git -C "$T/w1" commit -qam more; git -C "$T/w1" push -q; run orch-merge 1 --sha "$SHA"
outcome "outcome: head-moved" 2 head-moved ".head == \"$(git -C "$T/w1" rev-parse HEAD)\""
merge_repo; main_moves a clash; run orch-merge 1 --sha "$SHA"; outcome "outcome: conflict" 2 conflict '.conflicts == ["a"]'
merge_repo; echo '[{"name":"t","bucket":"pending","link":"l","workflow":"CI"}]' > "$FAKE/checks"; run orch-merge 1 --sha "$SHA"
outcome "outcome: checks-pending" 2 checks-pending '.pending[0].name == "t"'
echo '[{"name":"t","bucket":"fail","link":"https://ci/9","workflow":"CI"},{"name":"u","bucket":"pending","link":"","workflow":"CI"}]' > "$FAKE/checks"
run orch-merge 1 --sha "$SHA"; outcome "outcome: checks-failed, with names and links" 2 checks-failed '.failed == [{name:"t",workflow:"CI",link:"https://ci/9"}]'
: > "$FAKE/checks"; run orch-merge 1 --sha "$SHA"; outcome "outcome: checks-missing, none reported" 2 checks-missing .reason
echo '[{"name":"t","bucket":"skipping","link":"","workflow":"CI"}]' > "$FAKE/checks"; run orch-merge 1 --sha "$SHA"
outcome "outcome: checks-missing, all skipped" 2 checks-missing '.skipped[0].name == "t"'
echo "$PASS_CI" > "$FAKE/checks"; echo '{"isDraft":true}' > "$FAKE/over"; run orch-merge 1 --sha "$SHA"; outcome "outcome: checks-missing for a draft" 2 checks-missing '.reason | test("draft")'
echo '{"mergeStateStatus":"BLOCKED"}' > "$FAKE/over"; run orch-merge 1 --sha "$SHA"; outcome "outcome: checks-missing when GitHub blocks" 2 checks-missing '.reason | test("blocks")'
merge_repo; main_moves b BROKEN; run orch-merge 1 --sha "$SHA"
outcome "outcome: verify-failed on the merged candidate, with output" 2 verify-failed '.step == "verify" and (.output | test("feature\nBROKEN"))'
jq '.WORKTREE_SETUP="cat no-such-file"' .ph-orch.json > .p && mv .p .ph-orch.json; run orch-merge 1 --sha "$SHA"
outcome "outcome: verify-failed names a failing setup" 2 verify-failed '.step == "setup"'
merge_repo; main_moves b two; jq --arg v "[ -e .git/refs ] && exit 1; test -e ready" '.VERIFY_CMD=$v | .WORKTREE_SETUP="touch ready"' .ph-orch.json > .p && mv .p .ph-orch.json
run orch-merge 1 --sha "$SHA"
check "outcome: main-verify-failed" "$RC $O" is 1 '.outcome == "main-verify-failed" and .evidence.step == "verify" and .evidence.verifiedAgainst and .removed == []'
check "outcome: main-verify-failed merged but kept the worktree" "" [ "$(merged_calls) $(ls -d "$T/w1")" = "1 $T/w1" ]
check "outcome: main-verify-failed leaves no scratch" "" no_scratch
git checkout -q .ph-orch.json; run orch-merge 1 --sha "$SHA"; check "merge: rerun after main is fixed cleans up" "$RC $O" is 0 ".removed == [\"$T/w1\"]"

merge_repo; main_moves b two; run orch-merge 1 --sha "$SHA"
check "merge: moved base verified in scratch, then main" "$RC $O" is 0 '.outcome == "merged" and .evidence.verifiedAgainst'
check "merge: verify ran twice, no scratch left" "$(cat "$FAKE/verified")" [ "$(wc -l < "$FAKE/verified") $(git worktree list | wc -l)" = "2 1" ]
merge_repo; printf '%s\n' "$PASS_CI" | jq -c '. + [{name:"e2e",bucket:"skipping",link:"",workflow:"CI"}]' > "$FAKE/checks"; run orch-merge 1 --sha "$SHA"
check "merge: a skipped job makes the script verify the candidate" "$RC $O" is 0 '.evidence.skipped[0].name == "e2e" and .evidence.verifiedAgainst'
merge_repo; git rm -q .github/workflows/ci.yml; git commit -qm "no ci"; git push -q; git -C "$T/w1" merge -q main 2>/dev/null; git -C "$T/w1" push -q; SHA="$(git -C "$T/w1" rev-parse HEAD)"; : > "$FAKE/checks"
run orch-merge 1 --sha "$SHA"; check "merge: a repo without PR CI relies on the local verify" "$RC $O" is 0 '.outcome == "merged" and .evidence.verifiedAgainst'
# main moves while the candidate is being verified
merge_repo; main_moves b two; git clone -q "$T/origin.git" "$T/w9"
jq --arg v "echo v >> '$FAKE/verified'; [ -e '$FAKE/once' ] || { touch '$FAKE/once'; cd '$T/w9' && echo three > b && git commit -qam three && git push -q; }" '.VERIFY_CMD=$v' .ph-orch.json > .p && mv .p .ph-orch.json
run orch-merge 1 --sha "$SHA"
check "merge: base that moves during verify is verified again" "$RC $O" is 0 ".evidence.verifiedAgainst == \"$(git -C "$T/w9" rev-parse HEAD)\""
check "merge: two scratch runs and one on main" "" [ "$(wc -l < "$FAKE/verified")" = 3 ]
# head moves between the gates and the merge
merge_repo; printf '#!/bin/sh\ncd "%s" && echo z > a && git commit -qam z && git push -q\n' "$T/w1" > "$FAKE/on-merge"; chmod +x "$FAKE/on-merge"
run orch-merge 1 --sha "$SHA"; check "merge: a push during the merge is head-moved, nothing merged" "$RC $O" is 2 '.outcome == "head-moved"'
check "merge: main untouched after the race" "" [ "$(git ls-remote origin refs/heads/main | cut -f1)" = "$(git rev-parse HEAD)" ]

# integration base
merge_repo; git push -q origin main:refs/heads/orch/0001-int; echo orch/0001-int > "$FAKE/base"; : > "$FAKE/checks"
run orch-merge 1 --sha "$SHA"; check "base: wrong base refused" "$RC $O" is 2 '.outcome == "refused"'
before="$(git rev-parse HEAD)"; run orch-merge 1 --sha "$SHA" --base orch/0001-int
check "base: integration merge needs no CI and no local verify" "$RC $O" [ "$RC $(jq -r .outcome <<< "$O") $(git rev-parse HEAD) $(ls "$FAKE/verified" 2>/dev/null)" = "0 merged $before " ]
check "base: shard cleaned, integration branch kept" "$O" [ "$(git ls-remote origin 'refs/heads/orch/*' | cut -f2) $(ls -d "$T/w1" 2>/dev/null)" = "refs/heads/orch/0001-int " ]

merge_repo; run orch-merge 1 --sha "${SHA:0:12}"; check "args: a short SHA is an error" "$RC $O" is 1 '.outcome == "error"'
run orch-merge https://y/pull/1 --sha "$SHA"; check "args: a PR of another repo is refused" "$RC $O" is 2 '.outcome == "refused"'
echo d > docs/d.md; git add -A; git commit -qm docs; run orch-merge 1 --sha "$SHA"
check "args: refused while main has unpushed commits" "$RC $O" is 2 '.error | test("unpushed")'
cd "$T/w1" || exit 1; run orch-merge 1 --sha "$SHA"; check "args: refused in a linked worktree" "$RC $O" is 2 '.outcome == "refused"'

echo "---"; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
