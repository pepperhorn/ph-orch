#!/usr/bin/env bash
# Self-contained tests for the lead scripts (orch-ledger, orch-merge, orch-cleanup). Usage: bash tests/scripts-test.sh [part|full]
# Without a part, all parts run, up to 8 at the same time, each with its own fixtures. The fault- parts then fail every
# 4th tool call the scripts make; "full" fails every one, which takes several minutes.
# Local fixture repos, a fake gh on PATH and a fake Mybuddy under a fake HOME: nothing reaches the network.
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PARTS="ledger ledger-fail archive cleanup clean clean-keep refs outcomes gate verify races report fault-set fault-archive fault-gate fault-base fault-cleanup-1 fault-cleanup-2 fault-cleanup-3 fault-clean fault-clean-branch"; PART="${1:-}"; export FAULT_STEP="${FAULT_STEP:-4}"
[ "$PART" != full ] || { FAULT_STEP=1; PART=""; }
if [ -z "$PART" ]; then
  n=0; for p in $PARTS; do [ $((n += 1)) -le 8 ] || wait -n; bash "$0" "$p" > "$T/$p.log" 2>&1 & done; wait
  for p in $PARTS; do cat "$T/$p.log"; done | grep -v '^TOTAL '
  for p in $PARTS; do tail -n 1 "$T/$p.log" | grep '^TOTAL ' || echo "TOTAL 0 1 (part $p stopped early)"; done |
    awk '{ p += $2; f += $3; if (NF > 3) print } END { print "---"; print p " passed, " f " failed"; exit f > 0 }'
  exit
fi
part() { [ "$PART" = "$1" ]; }
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '     got: %s\n' "$2"; }
check() { local name="$1" got="$2"; shift 2; if "$@"; then ok "$name"; else bad "$name" "$got"; fi; }

export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 TMPDIR="$T/tmp" FAKE="$T/fake"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$HOME" "$TMPDIR" "$FAKE" "$T/bin"
export PATH="$T/bin:$PATH"
# The scripts run from a copy with a stand-in for orch-gate, which has its own tests (gate-test.sh). It says yes, or what
# $FAKE/gate-says has ("<exit code> <json>"), and logs its calls.
mkdir "$T/kit"; cp -r "$KIT/scripts" "$KIT/hooks" "$T/kit/"; KIT="$T/kit"
cat > "$KIT/scripts/orch-gate" <<'EOG'
#!/bin/bash
echo "$*" >> "$FAKE/gate"
if [ "$1" = final ] && [ -s "$FAKE/gate-says" ]; then read -r rc said < "$FAKE/gate-says"; printf '%s\n' "${said//SHA/$4}"; exit "$rc"; fi
case "$1" in
  final) printf '{"outcome":"allowed","by":"policy","sha":"%s","authorised":{"by":"policy","sha":"%s","at":"now"}}\n' "$4" "$4" ;;
  result) [ ! -e "$FAKE/gate-silent" ] || { echo '{"outcome":"error","error":"no record"}'; exit 1; }; echo '{"outcome":"recorded"}' ;;
  *) exit 1 ;;
esac
EOG
TODAY="$(date +%F)"; ago() { date -d "$1 days ago" +%F; }

# run <script> <args…> → O (stdout), RC
run() { local s="$1"; shift; O="$("$KIT/scripts/$s" "$@" 2>"$T/stderr")"; RC=$?; }
is() { [ "$RC" = "$1" ] && jq -es "length == 1 and (.[0] | $2)" >/dev/null 2>&1 <<< "$O"; }   # is <exit code> <jq test on the one JSON object>

# A git that first runs $FAKE/on-git with the same arguments, for changes between two of the script's own git calls.
# If on-git exits 97, the call fails without output. 98: it works, but then fails. 96: it succeeds, but its output goes
# through $FAKE/cut.
REALGIT="$(command -v git)"; mkdir -p "$T/gitbin"; export REALGIT
cat > "$T/gitbin/git" <<'EOG'
#!/bin/sh
if [ -x "$FAKE/on-git" ]; then PATH="${PATH#*:}" "$FAKE/on-git" "$@" >/dev/null 2>&1
  case $? in 96) "$REALGIT" "$@" | "$FAKE/cut"; exit 0 ;; 97) exit 128 ;; 98) "$REALGIT" "$@"; exit 2 ;; esac
fi
exec "$REALGIT" "$@"
EOG
chmod +x "$T/gitbin/git"
hook() { printf '#!/bin/bash\n%s\n' "$2" > "$FAKE/$1"; chmod +x "$FAKE/$1"; }   # hook <on-…> <script>
racy() { local PATH="$T/gitbin:$PATH"; "$@"; rm -f "$FAKE/on-git"; }   # racy <command>: run it with that git

# faulty <n> <early|late> <command>: run it with the n-th call to any of these tools failing, either before it does
# anything or after its work is done and part of its output is out. calls() lists the calls that were made.
export FAULT="$T/fault"; mkdir -p "$T/faultbin" "$FAULT"
cat > "$T/faultbin/git" <<'EOG'
#!/bin/bash
PATH="${PATH#*:}"; me="${0##*/}"
case "$me $1" in "realpath /"*) exec "$me" "$@" ;; esac   # the scripts inspect with realpath -e; this one is for their temp folder
exec 8>>"$FAULT/calls"; flock 8; echo "$me $*" | head -n 1 >&8; n="$(wc -l < "$FAULT/calls")"; exec 8>&-
[ "$n" = "$FAULT_AT" ] || exec "$me" "$@"
[ "$FAULT_MODE" = early ] || "$me" "$@" 2>/dev/null | { head -n 1; cat >/dev/null; }
exit 2
EOG
chmod +x "$T/faultbin/git"; for p in jq gh awk sort; do ln -s git "$T/faultbin/$p"; done
faulty() { local -x FAULT_AT="$1" FAULT_MODE="$2" PATH="$T/faultbin:$PATH"; shift 2; rm -f "$FAULT/calls"; "$@"; }
# The same for jq: on-jq exits 97 to make a call fail.
cat > "$T/gitbin/jq" <<'EOG'
#!/bin/sh
PATH="${PATH#*:}"
if [ -x "$FAKE/on-jq" ]; then "$FAKE/on-jq" "$@" >/dev/null 2>&1; [ $? -ne 97 ] || exit 127; fi
exec jq "$@"
EOG
chmod +x "$T/gitbin/jq"
# Everything a script could have written: all refs on both sides, what is checked out where, and the files themselves.
remote_refs() { git -C "$T/origin.git" for-each-ref --format='%(refname) %(objectname)'; }
world() {
  remote_refs; git for-each-ref --format='%(refname) %(objectname) %(symref)'; git symbolic-ref HEAD; git status --porcelain
  git worktree list --porcelain; cat "$L" "$A" "$T"/w[123]/[ab] 2>/dev/null; ls "$TMPDIR" .git/*.pending 2>/dev/null; find .git/worktrees -name '*.lock' 2>/dev/null
}
one_json() { jq -es 'length == 1 and (.[0].outcome | type == "string")' >/dev/null 2>&1 <<< "$O"; }
snapshot() { rm -rf "$T/snap"; mkdir "$T/snap"; for p in repo origin.git fake w1 w2 w3; do [ ! -e "$T/$p" ] || cp -a "$T/$p" "$T/snap/"; done; }
restore()  { cd "$T" || exit 1; for p in repo origin.git fake w1 w2 w3; do rm -rf "${T:?}/$p"; [ ! -e "$T/snap/$p" ] || cp -a "$T/snap/$p" "$T/"; done; cd "$R" || exit 1; }
# sweep <name> <share> <of> <command> <first write> <check> [stopped check]: fail each call both ways, or only the first write and each
# FAULT_STEP-th call. A fault before the first call matching <first write> must stop the command with nothing changed
# anywhere. From that call on, <check> decides. With <first write> "none", the command must stop even without a fault.
# SCRATCH calls only tidy the scratch worktree and have a fallback, so <check> decides there too.
SCRATCH='^git worktree remove --force .*/tree$'
stopped() { one_json && [ "$RC" != 0 ] && ! jq -e '.merged == true or .pushed == true' >/dev/null <<< "$O" && [ "$(world)" = "$start" ]; }
sweep() {
  local name="$1" share="$2" of="$3" cmd="$4" write="$5" chk="$6" stopped="${7:-stopped}" n mode total first call start broken="" early=0 late=0
  snapshot; start="$(world)"; faulty 0 early $cmd; total="$(wc -l < "$FAULT/calls")"
  if [ "$write" = none ]; then first=$((total + 1)); stopped || broken="not stopped without a fault: $O"
  else
    first="$(grep -nE "$write" "$FAULT/calls" | head -n 1 | cut -d: -f1)"
    [ "$RC" = 0 ] && [ "${first:-0}" -gt 10 ] || broken="no clean run to compare with (first write at call '$first'): $O"
  fi
  for ((n = 1; n <= total; n++)); do
    [ $((n % (of * FAULT_STEP))) = $((share % (of * FAULT_STEP))) ] || [ "$share $n" = "1 $first" ] || continue
    for mode in early late; do
      restore; faulty "$n" "$mode" $cmd; call="$(sed -n "${n}p" "$FAULT/calls")"
      if [ "$n" -lt "$first" ] && [[ ! "$call" =~ $SCRATCH ]]; then early=$((early + 1)); $stopped
      else late=$((late + 1)); $chk; fi || broken+="${broken:+; }$mode failure of call $n of $total, first write $first ($call): rc=$RC ${O:0:600}"
    done
  done
  check "$name ($early cases before the first write, $late from there on)" "${broken:0:3000}" [ -z "$broken" ]
}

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

unchanged() { is 1 '.outcome == "error"' && [ "$(git rev-parse HEAD)" = "$at" ] && [ -z "$(git status --porcelain)" ]; }   # an error that left HEAD at $at

if part ledger; then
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
refused "ledger: unknown key refused" set 0404 --log x
sed -i 's/^| 0002 |/| 0001 |/' "$L"; git commit -qam dup; git push -q
refused "ledger: a key on two Active rows refused" set 0001 --autonomy e2e
refused "ledger: a key on two rows can't be closed either" set 0001 --status closed --gbrain none
ledger_repo; sed -i 's/^| 0000 |/| 0001 |/' "$L"; git commit -qam dup; git push -q
refused "ledger: a key in both Active and Done refused" set 0001 --waiting ci

ledger_repo; sed -i '/^## Done/,/^## Sugg/s/^| K |/| ID |/' "$L"; git commit -qam id; git push -q
run orch-ledger set 0003 --status closed --gbrain none --log ok
check "ledger: K closes into a Done table headed ID" "$RC $O $(row 0003)" [ "$(row 0003)" = "| 0003 | third | #7 | $TODAY | ok |" ]
ledger_repo; sed -i '/^## Done/,/^## Sugg/s/| Notes |/| Outcome |/' "$L"; git commit -qam col; git push -q
refused "ledger: a Done column nothing maps to is refused" set 0003 --status closed --gbrain none
ledger_repo; sed -i "s/^$(ago 5) 0000/$(ago 3) 0003 ready→merged — PR\n&/" "$L"; git commit -qam merged; git push -q
run orch-ledger set 0003 --status closed --gbrain none --log ok
check "ledger: a late close keeps the logged merge date" "$(row 0003)" [ "$(row 0003)" = "| 0003 | third | #7 | $(ago 3) | ok |" ]
ledger_repo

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

# A push that fails, loudly or not, changes nothing, so the next run can't publish a leftover commit.
hook="$T/origin.git/hooks/pre-receive"; at="$(git rev-parse HEAD)"
printf '#!/bin/sh\necho no; exit 1\n' > "$hook"; chmod +x "$hook"
run orch-ledger set 0001 --waiting "review r1"; check "ledger: rejected push changes nothing" "$RC $O" unchanged
rm "$hook"; printf '#!/bin/sh\nexit 1\n' > .git/hooks/pre-push; chmod +x .git/hooks/pre-push
run orch-ledger set 0001 --waiting "review r1"; check "ledger: silently failing push is an error" "$RC $O" unchanged
rm .git/hooks/pre-push; run orch-ledger set 0001 --waiting ci --log again
check "ledger: the retry pushes one commit" "$(git log --oneline "$at..origin/main")" [ "$RC $(git rev-list --count "$at..origin/main")" = "0 1" ]

# Local commits never ride along, whatever hides them from the hooks.
diverged() { # <name>
  local o; o="$(git ls-remote origin refs/heads/main)"; run orch-ledger set 0001 --waiting ci
  if is 2 '.outcome == "refused" and (.error | test("app.js"))' && [ "$(git ls-remote origin refs/heads/main)" = "$o" ]; then ok "$1"; else bad "$1" "$RC $O"; fi
}
ledger_repo; echo y > src/app.js; git commit -qam code; git update-ref -d refs/remotes/origin/main
diverged "ledger: code commit with no tracking ref refused"
ledger_repo; git switch -qc side; echo d > docs/d.md; git add -A; git commit -qm d; git switch -q main
git merge -q --no-ff --no-commit side 2>/dev/null; echo y > src/app.js; git add -A; git commit -qm merge; diverged "ledger: code changed only in a merge commit refused"
ledger_repo; echo d > docs/d.md; git add -A; git commit -qm docs; n="$(commits)"; run orch-ledger set 0001 --waiting ci
check "ledger: unpushed docs commits refused" "$RC $O" [ "$RC $(commits)" = "2 $n" ]

# Uncommitted edits to the ledger are neither published nor lost.
ledger_repo; echo hand >> "$L"; run orch-ledger set 0001 --waiting ci
check "ledger: dirty ledger refused and kept" "$RC $O" [ "$RC $(tail -1 "$L") $(commits)" = "2 hand 1" ]
git add "$L"; git show HEAD:"$L" > "$L"; run orch-ledger set 0001 --waiting ci
check "ledger: staged-only ledger content refused and kept" "$RC $O" [ "$RC $(git show :"$L" | tail -1)" = "2 hand" ]

# Two writers at once: both updates land.
ledger_repo; cat > .git/hooks/pre-push <<EOH
#!/bin/sh
touch "$T/pushing"; sleep 1
EOH
chmod +x .git/hooks/pre-push
"$KIT/scripts/orch-ledger" set 0001 --waiting ci --log one >"$T/o1" 2>/dev/null & p1=$!
for _ in $(seq 100); do [ -e "$T/pushing" ] && break; sleep 0.05; done
"$KIT/scripts/orch-ledger" set 0003 --waiting "review r1" --log two >"$T/o2" 2>/dev/null; r2=$?; wait "$p1"; r1=$?
check "ledger: concurrent writers both land" "$r1 $r2 $(cat "$T/o1" "$T/o2")" \
  [ "$r1$r2 $(git show origin/main:"$L" | grep -cE '^\| 0001 .*\| ci \||^\| 0003 .*\| review r1 \|| — (one|two)$') $(commits)" = "00 4 3" ]
exec 8> .git/ph-orch-ledger.lock; flock 8; export PH_ORCH_LOCK_WAIT=0
run orch-ledger archive; check "ledger: archive waits on the same lock" "$RC $O" is 2 '.error | test("lock")'
exec 8>&-; unset PH_ORCH_LOCK_WAIT; ledger_repo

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

# A wait for a merge decision is left to Mybuddy, if it supports that and the gate has a record for the PR's head.
cat > "$B/buddy" <<'EOG'
#!/bin/sh
case "$1" in
  supports)
    echo "$*" >> "$FAKE/supports"
    if [ -e "$FAKE/slow-buddy" ]; then
      trap 'touch "$FAKE/stopped-buddy"; exit 1' TERM
      sleep 60
      exit 1
    fi
    [ "$2" = merge-records ] && [ ! -e "$FAKE/old-buddy" ] ;;
  *) echo "$*" >> "$FAKE/buddy" ;;
esac
EOG
mkdir -p "$T/recbin"; cat > "$T/recbin/gh" <<'EOG'
#!/bin/sh
echo "$*" >> "$FAKE/lookups"
if [ -e "$FAKE/slow-gh" ]; then
  trap 'touch "$FAKE/stopped-gh"; exit 1' TERM
  sleep 60
  exit 1
fi
[ "$1 $2 $3" = "pr view 7" ] && cat "$FAKE/pr7"
EOG
chmod +x "$T/recbin/gh"; H="$(printf 'a%.0s' {1..40})"; U=https://github.com/o/r/pull/7
pr7() { # [jq filter on the record] [jq filter on the PR]
  jq -n --arg h "$H" --arg u "$U" '{v:1, repo:"o/r", pr:7, sha:$h, decision:"human", input:{}} | '"${1:-.}"' | tojson as $r |
    {number:7, url:$u, state:"OPEN", headRefOid:$h, comments:[{viewerDidAuthor:true, body:"hello"},
      {viewerDidAuthor:true, body:"<!-- ph-orch:gate v1 -->\n**Merge gate**\n\n```json\n\($r)\n```"}]} | '"${2:-.}" > "$FAKE/pr7"
}
waits() { # <name> <mybuddy|sent> [waiting] [more arguments]: who tells the human, and the update lands either way
  local name="$1" who="$2" w="${3:-human: approve merge of $U}" n; shift 3 2>/dev/null || shift $#
  rm -f "$FAKE/buddy" "$FAKE/lookups" "$FAKE/supports"; n="$(commits)"
  PATH="$T/recbin:$PATH" PH_ORCH_LOOKUP_WAIT="${PH_ORCH_LOOKUP_WAIT:-30}" run orch-ledger set 0003 --waiting "$w" "$@"
  if is 0 ".notify == \"$who\" and .warning == null" && [ "$(commits)" = $((n + 1)) ] &&
    [ "$(cat "$FAKE/buddy" 2>/dev/null | wc -l)" = "$([ "$who" = sent ] && echo 1 || echo 0)" ]; then ok "alerts: $name"; else bad "alerts: $name" "rc=$RC $O"; fi
}
never_looked() { [ ! -e "$FAKE/lookups" ] && [ ! -e "$FAKE/supports" ]; }
ledger_repo
pr7; waits "a merge with a record is left to Mybuddy" mybuddy
check "alerts: after one support check and one look at the PR" "$(cat "$FAKE/supports" "$FAKE/lookups")" [ "$(cat "$FAKE/supports" "$FAKE/lookups" | wc -l)" = 2 ]
waits "also when the PR is set in the same call, as a link" mybuddy "" --pr "$U"
pr7 '.decision = "stopped"'; waits "and when the repo is stopped" mybuddy
pr7; for w in "pick a plan" "labelled do-not-merge" "main fails verify after $U" "don't approve merge of $U" \
  "approve merge policy for the next release" "approve merge" "approve merge of #7" "Approve merge of $U" "approve the merge of $U" "approve merge of $U, protected path" \
  "approve merge of $U and https://github.com/o/other/pull/7" "approve merge of ${U}0" "approve merge of https://github.com/o/r/pull/8"; do
  waits "another wait is sent: $w" sent "human: $w"; check "alerts: without a lookup" "$(ls "$FAKE")" never_looked
done
for c in "$U https://github.com/o/other/pull/7" "$U, #9" "#7, #9" https://github.com/o/other/pull/7 "#8" "o/other#7" -; do
  waits "a row whose PR cell is $c" sent "" --pr "$c"; check "alerts: without a lookup" "$(ls "$FAKE")" never_looked
done
waits "the same number in another repo" sent "human: approve merge of https://github.com/o/other/pull/7" --pr "#7"
touch "$FAKE/old-buddy"; waits "a Mybuddy without support" sent; check "alerts: and GitHub isn't asked" "" [ ! -e "$FAKE/lookups" ]; rm "$FAKE/old-buddy"
for slow in buddy gh; do
  touch "$FAKE/slow-$slow"
  PH_ORCH_LOOKUP_WAIT=5 waits "a $slow lookup that hangs" sent
  check "alerts: the $slow lookup was stopped by the timeout" "" test -e "$FAKE/stopped-$slow"
  rm "$FAKE/slow-$slow"
done
rm "$FAKE/pr7"; waits "a PR that can't be read" sent
: > "$FAKE/pr7"; waits "an empty answer" sent
echo '<html>' > "$FAKE/pr7"; waits "an answer that isn't JSON" sent
pr7 . '.comments = .comments[:1]'; waits "no record" sent
pr7 . '.headRefOid = "b" * 40'; waits "a record for an older head" sent
for h in 'del(.headRefOid)' '.headRefOid = null' '.headRefOid = "aaaaaaa"'; do
  pr7 'del(.sha)' "$h"; waits "no recorded head, and GitHub's is $h" sent; pr7 '.sha = "aaaaaaa"' "$h"; waits "a short recorded head, and GitHub's is $h" sent
done
pr7 . '.state = "MERGED"'; waits "a PR that is already merged" sent
pr7 . '.comments[1].viewerDidAuthor = false'; waits "a record by someone else" sent
pr7 . '.comments += .comments[1:]'; waits "two records" sent
pr7 . '.comments[1].body = "<!-- ph-orch:gate v1 -->\nbroken"'; waits "a record that can't be parsed" sent
pr7 . '.comments[1].body |= sub("gate v1"; "gate-event v1")'; waits "an event isn't a record" sent
for f in '.v = 2' '.pr = 8' '.repo = "o/other"' '.repo = "r"' 'del(.repo)' 'del(.sha)' 'del(.input)' '.input = "x"' 'del(.decision)' '.decision = "allowed"' '.decision = "not-ready"'; do pr7 "$f"; waits "a record with $f" sent; done

fi

if part ledger-fail; then
remote() { git -C "$T/origin.git" show "main:$1"; }
# Only what is committed on the fetched tip gets published.
ledger_repo; git update-index --assume-unchanged "$L"; echo DRAFT >> "$L"; run orch-ledger set 0001 --log hold
check "ledger: a hidden draft is refused, not published" "$RC $O" is 2 '.error | test("hidden")'
check "ledger: and the draft is still there" "" [ "$(tail -n 1 "$L") $(remote "$L" | grep -c DRAFT) $(commits)" = "DRAFT 0 1" ]
ledger_repo; run orch-ledger archive; sed -i '/^| 0012/d' "$A"; git update-index --skip-worktree "$A"; run orch-ledger set 0014 --gbrain x; run orch-ledger archive
check "archive: a hidden removal isn't published" "$RC $O" [ "$RC $(remote "$A" | grep -c '^| 0012')" = "2 1" ]
ledger_repo; git clone -q "$T/origin.git" "$T/other"; echo n > "$T/other/n"; git -C "$T/other" add n; git -C "$T/other" commit -qm n; git -C "$T/other" push -q; rm -rf "$T/other"
printf '#!/bin/sh\necho DRAFT >> "%s"\n' "$R/$L" > .git/hooks/post-merge; chmod +x .git/hooks/post-merge; run orch-ledger set 0001 --log hold
check "ledger: what a hook adds during the fast-forward isn't published" "$RC $O" [ "$RC $(remote "$L" | grep -c DRAFT)" = "2 0" ]
ledger_repo; cp "$L" src/notes.py; git add -A; git commit -qm mod; git push -q; jq '.LEDGER="src/notes.py"' .ph-orch.json > .p && mv .p .ph-orch.json; run orch-ledger set 0001 --log hold
check "ledger: an uncommitted LEDGER setting is ignored" "$RC $O" [ "$RC $(git show --name-only --format= origin/main)" = "0 $L" ]
git commit -qam cfg; git push -q; refused "ledger: a LEDGER outside the docs folder refused" set 0001 --log hold
jq '.LEDGER="docs/../src/notes.py"' .ph-orch.json > .p && mv .p .ph-orch.json; git commit -qam cfg; git push -q; refused "ledger: a LEDGER that climbs out of it refused" set 0001 --log hold

# Reads that fail only at the end, or only once, stop it before anything is written.
halts() { [ "$RC" != 0 ] && [ "$(world)" = "$start" ]; }
branch_read='case "$*" in "branch --show-current"|"symbolic-ref -q HEAD") exit 98 ;; esac'
ledger_repo; start="$(world)"; hook on-git "$branch_read"; racy run orch-ledger set 0001 --log x; check "ledger: a branch name from a failed command doesn't count" "$RC $O" halts
for key in MAIN_BRANCH REMOTE; do
  hook on-jq "case \"\$*\" in *'--arg k $key '*) [ -e '$FAKE/asked' ] || { touch '$FAKE/asked'; exit 97; } ;; esac"
  racy run orch-ledger set 0001 --log x; check "ledger: $key that can't be read isn't replaced by the default" "$RC $O" halts; rm -f "$FAKE/on-jq" "$FAKE/asked"
done
# A read that is cut short but succeeds: the blob's id gives it away.
ledger_repo; run orch-ledger archive; run orch-ledger set 0014 --gbrain x; start="$(world)"; id="$(git rev-parse "HEAD:$A")"
hook cut "sed '\$d'"; hook on-git "case \"\$*\" in 'cat-file blob $id') exit 96 ;; esac"
racy run orch-ledger archive; check "archive: an archive that is cut short on reading isn't published" "$RC $O" halts
id="$(git rev-parse "HEAD:$L")"; hook on-git "case \"\$*\" in 'cat-file blob $id') exit 96 ;; esac"
racy run orch-ledger set 0001 --log x; check "ledger: nor is a ledger" "$RC $O" halts

# The remote is rolled back just before the push: the withdrawn commit stays withdrawn.
ledger_repo; old="$(git rev-parse HEAD)"; echo y > src/app.js; git commit -qam withdrawn; git push -q
hook on-git "case \"\$*\" in *push*) \$REALGIT -C '$T/origin.git' update-ref refs/heads/main $old ;; esac"
racy run orch-ledger set 0001 --log hold
check "ledger: a rollback on the remote isn't undone" "$RC $O" is 1 '.outcome == "error" and .pushed == false'
check "ledger: and the remote stays rolled back" "" [ "$(git -C "$T/origin.git" rev-parse main)" = "$old" ]

# The push lands but its answer is lost, and the remote can't be read back.
ledger_repo; hook on-git "case \"\$*\" in *push*) \$REALGIT \"\$@\"; touch '$FAKE/lost'; exit 97 ;; *fetch*) [ ! -e '$FAKE/lost' ] || exit 97 ;; esac"
racy run orch-ledger set 0001 --log lost
check "ledger: a push that may have landed is reported as unknown" "$RC $O" is 1 ".pushed == \"unknown\" and .commit == \"$(git -C "$T/origin.git" rev-parse main)\" and (.error | test(\"nothing was changed\") | not)"
rm -f "$FAKE/lost"; run orch-ledger set 0001 --log lost
check "ledger: repeating it finds the landed commit first" "$RC $O" is 2 '.error | test("did land")'
check "ledger: so the update isn't doubled" "" [ "$(remote "$L" | grep -c '— lost$')" = 1 ]
run orch-ledger set 0001 --log next; check "ledger: later updates go through" "$RC $O" is 0 '.outcome == "updated"'
ledger_repo; hook on-git "case \"\$*\" in *push*) \$REALGIT \"\$@\"; exit 97 ;; esac"
racy run orch-ledger set 0001 --log lost; check "ledger: a lost answer is settled by reading back" "$RC $O" is 0 ".outcome == \"updated\" and .commit == \"$(git -C "$T/origin.git" rev-parse main)\""

# A parser that stops halfway hides the second row with the same key.
ledger_repo; sed -i 's/^| 0003 |/| 0001 |/' "$L"; git commit -qam dup; git push -q; mkdir -p "$T/halfbin"
printf '#!/bin/sh\nPATH="${PATH#*:}"\nawk "$@" | head -n 2\nexit 2\n' > "$T/halfbin/awk"; chmod +x "$T/halfbin/awk"; at="$(git rev-parse HEAD)"
PATH="$T/halfbin:$PATH" run orch-ledger set 0001 --autonomy e2e; check "ledger: a parser that fails halfway is an error" "$RC $O" unchanged
ledger_repo autonomy; sed -i 's/^| 0003 |/| 0001 |/' "$L"; git commit -qam dup; git push -q; at="$(git rev-parse HEAD)"
PATH="$T/halfbin:$PATH" run orch-ledger set 0001 --autonomy e2e; check "ledger: also when the row could be edited" "$RC $O" unchanged

fi

if part archive; then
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
check "archive: a written-back close moves next time" "$O $(cat "$A")" [ "$(jq -c '[.doneRows,.logLines]' <<< "$O")" = "[1,1]" ]
check "archive: rows stay newest first across runs" "$(cat "$A")" [ "$(grep -o '^| 00[0-9]*' "$A" | tr -d '| \n')" = 001100120014 ]
check "archive: log stays newest first across runs, continuation attached" "$(cat "$A")" \
  [ "$(sed -n '/^## Log/,$p' "$A" | sed 1d | cut -c1-15)" = "$(ago 45) 0011
  continued
2020-03-01 0012
2020-02-01 0014
2020-02-01 0014" ]

# archive failures: all or nothing
ledger_repo; run orch-ledger set 0014 --gbrain x; cp "$L" "$A"; sed -i '/^## Active/,/^## Done/{/^|/d}; /^| 00/d; /^20/d' "$A"; git add -A; git commit -qm arch; git push -q; chmod 444 "$A"
run orch-ledger archive
check "archive: a read-only archive still gets what the ledger loses" "$RC $O" [ "$RC $(git show origin/main:"$A" | grep -c '^| 00') $(git show origin/main:"$L" | grep -c '^| 001[124]')" = "0 3 0" ]
ledger_repo; at="$(git rev-parse HEAD)"; mkdir -p "$T/cut"; printf '#!/bin/sh\nexit 1\n' > "$T/cut/sort"; chmod +x "$T/cut/sort"
PATH="$T/cut:$PATH" run orch-ledger archive; check "archive: a failing step changes nothing" "$RC $O" unchanged
sed -i 's/| Notes |/| Outcome |/' "$L"; git show HEAD:"$L" > "$A"; git commit -qam x; git add -A; git commit -qm arch; git push -q; n="$(commits)"
run orch-ledger archive; check "archive: differing Done columns refused" "$RC $O" [ "$RC $(commits)" = "2 $n" ]
ledger_repo; run orch-ledger archive; n="$(git rev-parse HEAD)"; run orch-ledger set 0014 --gbrain x
hook on-git 'case "$*" in *cat-file*LEDGER-archive*|*ls-tree*LEDGER-archive*) exit 97 ;; esac'; racy run orch-ledger archive
check "archive: an archive that can't be read isn't replaced" "$RC $O" [ "$RC $(git ls-remote origin refs/heads/main | cut -f1) $(git rev-parse HEAD:"$A")" = "2 $(git rev-parse HEAD) $(git rev-parse "$n:$A")" ]
# The archive names or orders its columns differently: same columns, so rows are matched by name.
ledger_repo; run orch-ledger archive; sed -i 's/^| K |/| ID |/' "$A"; git commit -qam id; git push -q; run orch-ledger set 0014 --gbrain x; run orch-ledger archive
check "archive: K and ID are the same column" "$RC $O" is 0 '.doneRows == 1'
ledger_repo; run orch-ledger archive
sed -i 's/^| K | Title | PR | Merged | Notes |/| ID | Merged | Notes | Title | PR |/; s/^| 0011 .*/| 0011 | 2026-01-02 | move | older | #5 |/; s/^| 0012 .*/| 0012 | 2020-03-01 | move | oldest | #6 |/' "$A"
sed -i 's/^| 0014 | owed |/| 0014 | a \\| $(b) ] "c" |/' "$L"; git commit -qam order; git push -q; run orch-ledger set 0014 --gbrain x; run orch-ledger archive
check "archive: rows are rewritten to the archive's column order" "$RC $O $(cat "$A")" [ "$(grep '^| 0014' "$A")" = '| 0014 | 2020-02-01 | GBrain owed, keep | a \| $(b) ] "c" | #9 |' ]

fi

# --- orch-merge -------------------------------------------------------------------
# Fake gh: PR 1 from $FAKE/branch into $FAKE/base on the local origin. Merging squashes there, as GitHub would.
# $FAKE/on-checks, on-view and on-merge run just before those calls answer, to move things under the script.
# Like the real one, pr checks exits 0 with any JSON; $FAKE/checks-rc overrides that.
cat > "$T/bin/gh" <<'EOG'
#!/usr/bin/env bash
echo "$*" >> "$FAKE/calls"
O="$FAKE/../origin.git"
case "$1 $2" in
  "pr checks") [ -x "$FAKE/on-checks" ] && "$FAKE/on-checks" >/dev/null 2>&1 ;;
  "pr view") [ -x "$FAKE/on-view" ] && "$FAKE/on-view" >/dev/null 2>&1 ;;
  "pr merge") [ -x "$FAKE/on-merge" ] && "$FAKE/on-merge" >/dev/null 2>&1 ;;
esac
b="$(cat "$FAKE/branch")"; base="$(cat "$FAKE/base")"
head="$(cat "$FAKE/merged-head" 2>/dev/null || git -C "$O" rev-parse "refs/heads/$b")"
case "$1 $2" in
  "pr view")
    [ -e "$FAKE/merged" ] && st=MERGED || st=OPEN
    jq -n --arg h "$head" --arg b "$b" --arg base "$base" --arg st "$st" --arg m "$(cat "$FAKE/merged" 2>/dev/null)" \
      --argjson over "$(cat "$FAKE/over" 2>/dev/null || echo '{}')" \
      '{number:1,url:"https://x/pull/1",state:$st,isDraft:false,isCrossRepository:false,headRefName:$b,headRefOid:$h,baseRefName:$base,mergeable:"MERGEABLE",mergeStateStatus:"CLEAN",mergeCommit:(if $m == "" then null else {oid:$m} end)} + $over' ;;
  "pr checks")
    [ -s "$FAKE/checks" ] || { echo "no checks reported on the '$b' branch" >&2; exit 1; }
    cat "$FAKE/checks"; exit "$(cat "$FAKE/checks-rc" 2>/dev/null || echo 0)" ;;
  "pr merge")
    [ "$(git -C "$O" rev-parse "refs/heads/$b")" = "${@: -1}" ] || { echo "head mismatch" >&2; exit 1; }
    rm -rf "$FAKE/clone"; git clone -q -b "$base" "$O" "$FAKE/clone" && cd "$FAKE/clone" && case "$4" in --merge) git merge -q --no-ff -m "merge $b" "origin/$b" ;; --rebase) git rebase -q "$base" "origin/$b" ;; *) git merge -q --squash "origin/$b" >/dev/null && git commit -qm "squash $b" ;; esac || exit 1
    git push -q origin "HEAD:$base"; git rev-parse HEAD > "$FAKE/merged"; echo "$head" > "$FAKE/merged-head" ;;
  *) exit 9 ;;
esac
EOG
chmod +x "$T/bin/gh"

PASS_CI='[{"name":"test","bucket":"pass","link":"https://ci/1","workflow":"CI"}]'
SKIPPED='{"name":"e2e","bucket":"skipping","link":"","workflow":"CI"}'
BR=orch/0001-x
merge_repo() { # [pr branch]: fresh origin + lead checkout with a PR branch in worktree $T/w1; SHA = its pushed head
  BR="${1:-orch/0001-x}"
  cd "$T" || exit 1; rm -rf "$R" "$T/origin.git" "$FAKE" "$T"/w[0-9]*; mkdir -p "$R/docs" "$R/.github/workflows" "$FAKE"
  git init -q --bare -b main "$T/origin.git"; git init -q -b main "$R"; cd "$R" || exit 1; git remote add origin "$T/origin.git"
  jq -n --arg v "echo verify >> '$FAKE/verified'; cat a b; ! grep -q BROKEN a b" --arg m "${METHOD:-squash}" '{MAIN_BRANCH:"main",VERIFY_CMD:$v,WORKTREE_SETUP:"",MERGE:$m}' > .ph-orch.json
  echo 'on: pull_request' > .github/workflows/ci.yml; echo a > a; echo b > b; echo '*.ignored' > .gitignore
  git add -A; git commit -qm init; git push -qu origin main
  git worktree add -q "$T/w1" -b t3/start; git -C "$T/w1" switch -qc "$BR"
  echo feature > "$T/w1/a"; git -C "$T/w1" commit -qam feature; git -C "$T/w1" push -qu origin "$BR"
  SHA="$(git -C "$T/w1" rev-parse HEAD)"
  echo "$BR" > "$FAKE/branch"; echo main > "$FAKE/base"; echo "$PASS_CI" > "$FAKE/checks"
}
main_moves() { echo "$2" > "$1"; git commit -qam "main: $1"; git push -q origin main; }
policy() { jq "$@" .ph-orch.json > .p && mv .p .ph-orch.json; git commit -qam policy; git push -q origin main; }   # change .ph-orch.json on main
no_scratch() { [ "$(git worktree list | grep -c "$TMPDIR")" = 0 ] && [ -z "$(ls -A "$TMPDIR")" ]; }
merged_calls() { grep -c '^pr merge' "$FAKE/calls"; }
verifies() { cat "$FAKE/verified" 2>/dev/null | wc -l; }
outcome() { # <name> <exit> <outcome> <jq test on evidence>: also no merge, no scratch worktree, task worktree kept
  if is "$2" ".outcome == \"$3\" and (.evidence | $4) and .removed == []" && [ "$(merged_calls)" = 0 ] && no_scratch && [ -d "$T/w1" ]; then ok "$1"
  else bad "$1" "rc=$RC $O $(cat "$T/stderr")"; fi
}
on_remote() { [ -n "$(git ls-remote origin "refs/heads/$1")" ]; }
gate_calls() { [ "$(cat "$FAKE/gate" 2>/dev/null)" = "$(printf '%s\n' "$@")" ]; }
merge() { run orch-merge 1 --sha "$SHA" "$@"; }

if part cleanup; then
merge_repo; merge
check "merge: merged" "$RC $O $(cat "$T/stderr")" is 0 '.outcome == "merged" and .pr == "https://x/pull/1" and .kept == []'
check "merge: pinned to the reviewed SHA, squash" "$(cat "$FAKE/calls")" grep -qx "pr merge 1 --squash --match-head-commit $SHA" "$FAKE/calls"
check "merge: gh only views, reads checks and merges" "$(cat "$FAKE/calls")" [ -z "$(grep -vE '^pr (view|checks|merge) ' "$FAKE/calls")" ]
check "merge: main fast-forwarded; candidate and main each verified" "$(git log --oneline)" [ "$(cat a) $(git rev-parse HEAD) $(verifies)" = "feature $(cat "$FAKE/merged") 2" ]
check "merge: worktree and every task branch removed, t3/ included" "$O" [ "$(jq -r '.removed[]' <<< "$O") $(ls -d "$T/w1" 2>&1 | grep -c 'No such') [$(git branch --list 'orch/*' 't3/*')$(git ls-remote origin 'refs/heads/orch/*')]" = "$T/w1 1 []" ]
check "merge: no scratch left" "$(git worktree list)" no_scratch
merge; check "merge: rerun on a merged PR is harmless, and says that the remote branch is gone" "$RC $O" is 0 '.outcome == "merged" and .removed == [] and .absent == ["origin/orch/0001-x"] and any(.kept[]; .reason | contains("starting branch is unknown"))'
check "merge: rerun doesn't merge again" "" [ "$(merged_calls)" = 1 ]
# the confirmed merge of the reviewed SHA is proof enough to delete the branch on the remote, whether main contains it or not
for method in squash rebase merge; do
  METHOD=$method merge_repo; main_moves b two; merge; git merge-base --is-ancestor "$SHA" "$(cat "$FAKE/merged")"; in_main=$?
  check "merge: with $method, the branch on the remote goes" "$RC $in_main $O" eval 'is 0 ".kept == [] and .absent == [] and (.evidence.branchesDeleted | index(\"origin/$BR\") != null)" && ! on_remote "$BR" && case "$method $in_main" in "squash 1"|"rebase 1"|"merge 0") ;; *) false ;; esac'
done

# --- cleanup
merge_repo; git worktree add -q "$T/w2" -b "$BR-r2" "$SHA"; echo later > "$T/w2/a"; git -C "$T/w2" commit -qam later
git worktree add -q "$T/w3" -b "$BR-r3" main; git worktree add -q "$T/w4" -b "$BR-extra" main; git branch "$BR-r4" main; git branch "$BR-r5" "$BR-r2"
merge
# must-not-break: a worktree with commits beyond the reviewed SHA survives
check "cleanup: worktree with later commits is kept" "$O" [ "$(cat "$T/w2/a" 2>/dev/null)" = later ]
check "cleanup: its branch is kept" "$(git branch)" git show-ref -q --verify "refs/heads/$BR-r2"
check "cleanup: both kept refs reported with a reason" "$O" is 0 "[.kept[] | select(.reason | test(\"beyond the reviewed SHA\")) | .path] == [\"$T/w2\",\"refs/heads/$BR-r5\"]"
check "cleanup: contained replacements removed, other branches left" "$O $(git branch)" \
  [ "$(jq -c '.removed' <<< "$O") $(git for-each-ref --format='%(refname:lstrip=3)' refs/heads/orch | tr '\n' ' ')" = "[\"$T/w1\",\"$T/w3\"] 0001-x-extra 0001-x-r2 0001-x-r5 " ]

kept() { # <name> <reason regex>: merged, $T/w1 kept with that reason, its git locks released
  if is 0 ".removed == [] and (.kept[0] | .path == \"$T/w1\" and (.reason | test(\"$2\")))" && [ -z "$(find .git/worktrees -name '*.lock' -newer "$FAKE/branch")" ]; then ok "$1"; else bad "$1" "$RC $O"; fi
}
merge_repo; echo wip > "$T/w1/b"; merge; kept "cleanup: uncommitted edits keep the worktree" "uncommitted"
merge_repo; echo only-copy > "$T/w1/new-source.py"; merge; kept "cleanup: an untracked file keeps the worktree" "new-source.py"
check "cleanup: and the file is intact" "" [ "$(cat "$T/w1/new-source.py" 2>/dev/null)" = only-copy ]
merge_repo; echo x > "$T/w1/new"; git config status.showUntrackedFiles no; merge; kept "cleanup: untracked files count even if git config hides them" "new"
merge_repo; echo x > "$T/w1/b"; git -C "$T/w1" update-index --assume-unchanged b; merge; kept "cleanup: assume-unchanged edits keep the worktree" "hidden from git status"
merge_repo; echo x > "$T/w1/b"; git -C "$T/w1" update-index --skip-worktree b; merge; kept "cleanup: skip-worktree edits keep the worktree" "hidden from git status"
for flag in assume-unchanged skip-worktree; do
  merge_repo; echo x > "$T/w1/b"; git -C "$T/w1" update-index "--$flag" b; hook on-git 'case "$*" in *"ls-files -v"*) exit 97 ;; esac'
  racy merge; kept "cleanup: $flag edits keep the worktree when they can't be listed" "inspected"
  check "cleanup: and the $flag edit is intact" "" [ "$(cat "$T/w1/b" 2>/dev/null)" = x ]
done
for flag in assume-unchanged skip-worktree; do
  merge_repo; echo x > "$T/w1/b"; git -C "$T/w1" update-index "--$flag" b; hook cut 'head -c 2'; hook on-git 'case "$*" in *"ls-files -v"*) exit 96 ;; esac'
  racy merge; kept "cleanup: $flag edits keep the worktree when their listing is cut short" "inspected"
done
merge_repo; echo x > "$T/w1/b"; git -C "$T/w1" update-index --assume-unchanged b; hook cut 'head -n 3'; hook on-git 'case "$*" in *"ls-files -v"*) exit 96 ;; esac'
racy merge; kept "cleanup: also when it is cut between records" "inspected"
merge_repo; git branch keep main; git symbolic-ref "refs/heads/$BR-r9" refs/heads/keep; merge
check "cleanup: a symbolic ref is kept, and so is its target" "$O" is 0 "[.kept[].path] == [\"refs/heads/$BR-r9\"] and (.kept[0].reason | test(\"symbolic\"))"
check "cleanup: and the target branch still exists" "$(git branch)" git show-ref -q --verify refs/heads/keep
merge_repo 'orch/0001-you|me'; merge; check "cleanup: a branch name with a pipe is cleaned like any other" "$O" is 0 ".removed == [\"$T/w1\"] and .kept == [] and (.evidence.branchesDeleted | index(\"t3/start\") != null)"
merge_repo; echo x > "$T/w1/build.ignored"; merge; check "cleanup: ignored files don't keep it" "$O" [ ! -e "$T/w1" ]
merge_repo; : > .git/worktrees/w1/index.lock; touch -d yesterday .git/worktrees/w1/index.lock; merge; kept "cleanup: a worktree git is busy in is kept" "in use"
check "cleanup: and its lock is left alone" "" [ -e .git/worktrees/w1/index.lock ]
merge_repo; mv "$T/w1" "$T/w5"; merge; kept "cleanup: a worktree that can't be inspected is kept" "inspected"
# races: an edit just before git removes the folder; a switch to another task after the listing; a ref that moves
merge_repo; hook on-git "case \"\$*\" in *'worktree remove $T/w1'*|*'worktree remove --force $T/w1'*) echo late > $T/w1/late.py ;; esac"
PATH="$T/gitbin:$PATH" merge; kept "cleanup: a file written just before removal is kept" "untracked"
merge_repo; git branch orch/0002-y main; hook on-git "case \"\$*\" in *'worktree list --porcelain'*) git -C $T/w1 switch -q orch/0002-y ;; esac"
# the listing answers first, then the switch happens
printf '#!/bin/sh\ncase "$*" in "worktree list --porcelain") "$REALGIT" "$@"; "$FAKE/on-git" "$@"; exit ;; esac\nexec "$REALGIT" "$@"\n' > "$T/gitbin/git-late"; chmod +x "$T/gitbin/git-late"
mkdir -p "$T/latebin"; ln -sf "$T/gitbin/git-late" "$T/latebin/git"
sed -i 's/git -C/$REALGIT -C/' "$FAKE/on-git"; PATH="$T/latebin:$PATH" merge; check "cleanup: a worktree that switched to another task is kept" "$O" [ -d "$T/w1" ]
merge_repo; hook on-git "case \"\$*\" in *' status --porcelain'*) \$REALGIT -C $T/w1 switch -q -c orch/0002-z && touch $FAKE/switched ;; esac"
PATH="$T/gitbin:$PATH" merge; check "cleanup: nothing can switch branch while the worktree is inspected" "$O" [ ! -e "$FAKE/switched" ]
merge_repo; git branch "$BR-r3" main; new="$(git commit-tree -p "$SHA" -m newer "$SHA^{tree}")"
hook on-git "case \"\$*\" in 'update-ref '*'-d refs/heads/$BR-r3'*) \$REALGIT update-ref refs/heads/$BR-r3 $new ;; esac"
PATH="$T/gitbin:$PATH" merge; check "cleanup: a branch that moves before deletion is kept" "$O" [ "$(git rev-parse -q --verify "refs/heads/$BR-r3")" = "$new" ]
# the t3/ branch the worktree started on
record_start() {
  mkdir -p docs/wip
  printf '## Log\n- %s 0001 ready→dispatched — task, thread id, model, vendor; worktree %s, started on t3/start\n' "$TODAY" "$T/w1" > docs/wip/LEDGER.md
  printf -- '- %s 0001 dispatched→in-review — review; worktree %s, started on t3/review\n' "$TODAY" "$T/w2" >> docs/wip/LEDGER.md
  git add docs/wip/LEDGER.md; git commit -qm dispatch; git push -q origin main
}
merge_repo; git worktree remove "$T/w1"; git branch t3/review main; record_start; merge
check "cleanup: missing worktree uses the dispatch log, leaving the reviewer branch" "$O" is 0 '(.evidence.branchesDeleted | index("t3/start") != null) and .kept == []'
check "cleanup: reviewer branch is still present" "" git show-ref -q --verify refs/heads/t3/review
merge_repo; git worktree remove "$T/w1"; merge
check "cleanup: reports a missing worktree with no readable starting branch" "$O" is 0 'any(.kept[]; .reason | contains("starting branch is unknown"))'
merge_repo; git worktree remove "$T/w1"; record_start; git branch t3/second main
sed -n '2s@t3/start$@t3/second@p' docs/wip/LEDGER.md > "$T/second-start"
cat "$T/second-start" >> docs/wip/LEDGER.md; git commit -qam redispatch; git push -q origin main; merge
check "cleanup: conflicting dispatch entries leave both starting branches" "$O" is 0 'any(.kept[]; .reason | contains("starting branch is unknown")) and (.evidence.branchesDeleted | all(startswith("t3/") | not))'
check "cleanup: both candidate branches are still present" "" test "$(git branch --list 't3/*' | wc -l)" = 2
merge_repo; git worktree remove "$T/w1"; record_start
git update-ref refs/heads/t3/start "$(git commit-tree -p "$SHA" -m own "$SHA^{tree}")"; merge
check "cleanup: the ledger cannot override the proof for a starting branch" "$O" is 0 'any(.kept[]; .path == "refs/heads/t3/start" and (.reason | contains("beyond")))'
merge_repo; git update-ref refs/heads/t3/start "$(git commit-tree -p "$SHA" -m own "$SHA^{tree}")"; merge
check "cleanup: a t3/ branch with its own commits is kept" "$O" is 0 '.kept | map(.path) == ["refs/heads/t3/start"]'
merge_repo; git worktree add -q "$T/w2" t3/start; git branch t3/other main; merge
check "cleanup: a t3/ branch in use elsewhere, or unrelated, is kept" "$O" is 0 '.kept[0].reason == "in use in a worktree"'
check "cleanup: both t3/ branches still exist" "" [ "$(git branch --list 't3/*' | wc -l)" = 2 ]
merge_repo; cat > .git/hooks/post-merge <<EOH
#!/bin/sh
cd "$T/w1" && echo late > b && git commit -qam late && git push -q origin $BR
EOH
chmod +x .git/hooks/post-merge; merge
check "cleanup: a remote branch pushed to after the merge is kept" "$O" is 0 "[.kept[].path] == [\"$T/w1\",\"origin/$BR\"]"
check "cleanup: and still exists" "" [ -n "$(git ls-remote origin "refs/heads/$BR")" ]
merge_repo; git push -q origin "$SHA:refs/heads/other"; hook on-merge "\$REALGIT -C '$T/origin.git' symbolic-ref 'refs/heads/$BR' refs/heads/other"; merge
check "cleanup: a remote branch that became symbolic is kept, and so is its target" "$O $(remote_refs)" eval 'is 0 "[.kept[] | select(.path == \"origin/$BR\") | .reason] == [\"is a symbolic ref on origin\"]" && [ -n "$(git ls-remote origin refs/heads/other)" ]'
merge_repo; mkdir "$T/w1/private"; echo x > "$T/w1/private/only-copy"; chmod 000 "$T/w1/private"; merge; kept "cleanup: a folder that can't be read keeps the worktree" "inspected"; chmod 755 "$T/w1/private"
merge_repo; git remote set-url --push origin "$T/nowhere.git"; merge; check "cleanup: a remote branch is kept if pushes go elsewhere" "$O" eval 'is 0 "any(.kept[]; .path == \"origin/$BR\" and (.reason | test(\"push\")))" && [ -n "$(git ls-remote origin "refs/heads/$BR")" ]'
# GitHub may delete the merged branch itself
merge_repo; hook on-view '[ ! -e "$FAKE/merged" ] || git -C "$FAKE/../origin.git" update-ref -d refs/heads/orch/0001-x'
hook on-git 'case "$*" in *force-with-lease*) touch "$FAKE/pushed" ;; esac'; racy merge
check "cleanup: a remote branch that is already gone is absent, not kept, and isn't pushed to" "$RC $O" eval 'is 0 ".removed == [\"$T/w1\"] and .kept == [] and .absent == [\"origin/$BR\"]" && [ ! -e "$FAKE/pushed" ]'
merge_repo; hook on-git 'case "$*" in *"ls-remote --symref"*) exit 97 ;; esac'; racy merge
check "cleanup: one that can't be read is kept, not absent" "$RC $O" is 0 ".absent == [] and (.kept | length == 1) and .kept[0].path == \"origin/$BR\" and (.kept[0].reason | test(\"inspected\"))"
# the lock it shares with orch-cleanup
merge_repo; start="$(remote_refs | grep orch/)"; exec 7>> .git/ph-orch-cleanup.lock; flock 7; PH_ORCH_LOCK_WAIT=0 merge
check "cleanup: while orch-cleanup runs, the merge stands and nothing is removed" "$RC $O" eval 'is 0 ".outcome == \"merged\" and .removed == [] and .evidence.branchesDeleted == null and (.kept | length == 1) and (.kept[0].reason | test(\"holds the cleanup lock\"))" && [ -d "$T/w1" ] && git show-ref -q --verify "refs/heads/$BR" && [ "$(remote_refs | grep orch/)" = "$start" ]'
exec 7>&-; merge; check "cleanup: and another run finishes it" "$RC $O" is 0 ".removed == [\"$T/w1\"] and .kept == []"
merge_repo; git branch t3/free main; hook on-git "case \"\$*\" in *force-with-lease*) PH_ORCH_LOCK_WAIT=0 '$KIT/scripts/orch-cleanup' --safe origin/main --branch t3/free > '$FAKE/second' 2>/dev/null ;; esac"; racy merge
check "cleanup: orch-cleanup is refused until it is done" "$RC $O $(cat "$FAKE/second")" eval 'is 0 ".kept == []" && jq -e ".outcome == \"refused\"" "$FAKE/second" >/dev/null && git show-ref -q --verify refs/heads/t3/free'
# a worktree git can't identify: listed with exit 0, but without the branch it is on, or not listed at all
untold() { # <name> <reason>: merged, but every branch and worktree is still there
  chmod 644 .git/worktrees/w1/HEAD
  if is 0 ".outcome == \"merged\" and .removed == [] and .evidence.branchesDeleted == null and (.kept[0].reason | test(\"$2\"))" && [ -d "$T/w1" ] &&
    [ "$(git rev-parse -q --verify "refs/heads/$BR") $(git ls-remote origin "refs/heads/$BR" | cut -f1)" = "$SHA $SHA" ]; then ok "$1"; else bad "$1" "$RC $O"; fi
}
merge_repo; chmod 000 .git/worktrees/w1/HEAD; merge; untold "cleanup: a worktree whose HEAD can't be read keeps every branch" "can.t tell what is checked out in .*/w1"
merge_repo; rm .git/worktrees/w1/gitdir; merge; untold "cleanup: so does a registered worktree that git doesn't list" "every branch counts as in use"
merge_repo; git worktree add -q --detach "$T/w2" main; git worktree lock --reason "a b" "$T/w2"; git worktree add -q "$T/w3" -b t3/gone main; rm -rf "$T/w3"; merge
check "cleanup: detached, locked and missing worktrees elsewhere don't stop it" "$O" is 0 ".removed == [\"$T/w1\"] and .kept == []"
merge_repo; echo '{"isCrossRepository":true}' > "$FAKE/over"; merge
check "cleanup: an outside PR cleans nothing" "$O" is 2 '.outcome == "refused" and .removed == [] and .kept == []'

fi

if part refs; then
# Refs that aren't the script's business: a symbolic tracking ref, which git would write through, and local tags.
untouched() { is 2 '.outcome == "refused" and (.error | test("symbolic"))' && [ "$(world)" = "$start" ]; }
alias_ref() { # <branch>: its tracking ref becomes an alias of keep, the only branch with an unpublished commit
  git branch keep "$(git commit-tree -p main -m private 'main^{tree}')"; git symbolic-ref "refs/remotes/origin/$1" refs/heads/keep; start="$(world)"
}
merge_repo; alias_ref "$BR"; merge; check "refs: merge refused with a symbolic tracking ref for the PR branch" "$RC $O" untouched
merge_repo; alias_ref main; merge; check "refs: and for main" "$RC $O" untouched
merge_repo orch/0001-t1-x; git push -q origin main:refs/heads/orch/0001-int; echo orch/0001-int > "$FAKE/base"; alias_ref orch/0001-int
merge --base orch/0001-int --verify true; check "refs: and for an integration base" "$RC $O" untouched
merge_repo; git remote set-head origin main; merge; check "refs: origin/HEAD is symbolic and fine" "$RC $O" is 0 '.outcome == "merged" and .kept == []'
ledger_repo; alias_ref main; run orch-ledger set 0001 --log x; check "refs: ledger update refused with a symbolic tracking ref" "$RC $O" untouched
ledger_repo; alias_ref main; run orch-ledger set 0404 --log x; check "refs: also when the update would be refused anyway" "$RC $O" untouched

tagged() { git config push.followTags true; git tag -a local-release -m local; }
only_moved() { [ "$(remote_refs | cut -d' ' -f1 | tr '\n' ' ')" = "$1" ]; }   # the refs left on the remote
ledger_repo; tagged; run orch-ledger set 0001 --log x; check "refs: a ledger push takes no tags along" "$RC $(remote_refs)" only_moved "refs/heads/main "
run orch-ledger archive; check "refs: nor does an archive" "$RC $(remote_refs)" only_moved "refs/heads/main "
merge_repo; tagged; merge; check "refs: nor does deleting the branch" "$RC $(remote_refs)" only_moved "refs/heads/main "
ledger_repo; old="$(git rev-parse HEAD)"; echo y > src/app.js; git commit -qam withdrawn; git push -q; tagged
hook on-git "case \"\$*\" in push*) \$REALGIT -C '$T/origin.git' update-ref refs/heads/main $old ;; esac"
racy run orch-ledger set 0001 --log x
check "refs: a rejected push leaves every remote ref alone" "$RC $O $(remote_refs)" [ "$(jq -r .pushed <<< "$O") $(remote_refs)" = "false refs/heads/main $old" ]

fi

if part outcomes; then
for cross in true null '"false"'; do
  merge_repo
  printf '{"isCrossRepository":%s}\n' "$cross" > "$FAKE/over"
  hook on-git 'case "$1 $2" in "worktree add") touch "$FAKE/checked-out" ;; "fetch "*) touch "$FAKE/fetched" ;; esac'
  racy merge
  check "merge: refuses outside PR (isCrossRepository=$cross)" "$RC $O" is 2 '.outcome == "refused" and .merged == false and (.error | contains("outside PR"))'
  check "merge: no fetch, worktree, or VERIFY_CMD (isCrossRepository=$cross)" "$RC $O" eval '[ ! -e "$FAKE/fetched" ] && [ ! -e "$FAKE/checked-out" ] && [ ! -e "$FAKE/verified" ]'
done
merge_repo; echo more > "$T/w1/a"; git -C "$T/w1" commit -qam more; git -C "$T/w1" push -q; merge
outcome "outcome: head-moved" 2 head-moved ".head == \"$(git -C "$T/w1" rev-parse HEAD)\""
merge_repo; main_moves a clash; merge; outcome "outcome: conflict" 2 conflict '.conflicts == ["a"]'
merge_repo; echo '{"mergeable":"CONFLICTING"}' > "$FAKE/over"; merge; outcome "outcome: conflict when only GitHub sees one" 2 conflict '.reason'
merge_repo; echo '[{"name":"t","bucket":"pending","link":"l","workflow":"CI"}]' > "$FAKE/checks"; merge
outcome "outcome: checks-pending" 2 checks-pending '.pending[0].name == "t"'
echo '[{"name":"t","bucket":"fail","link":"https://ci/9","workflow":"CI"},{"name":"u","bucket":"pending","link":"","workflow":"CI"}]' > "$FAKE/checks"
merge; outcome "outcome: checks-failed, with names and links" 2 checks-failed '.failed == [{name:"t",workflow:"CI",link:"https://ci/9"}]'
: > "$FAKE/checks"; merge; outcome "outcome: checks-missing, none reported" 2 checks-missing '.missing | length == 1'
echo "[$SKIPPED]" > "$FAKE/checks"; merge; outcome "outcome: checks-missing, all skipped" 2 checks-missing '.skipped[0].name == "e2e"'
jq -c ". + [$SKIPPED]" <<< "$PASS_CI" > "$FAKE/checks"; merge; outcome "outcome: checks-missing, one skipped" 2 checks-missing '.missing == ["e2e"]'
echo "$PASS_CI" > "$FAKE/checks"; echo '{"isDraft":true}' > "$FAKE/over"; merge; outcome "outcome: checks-missing for a draft" 2 checks-missing '.reason | test("draft")'
echo '{"mergeStateStatus":"BLOCKED"}' > "$FAKE/over"; merge; outcome "outcome: checks-missing when GitHub blocks" 2 checks-missing '.reason | test("blocks")'
for state in UNSTABLE UNKNOWN BEHIND "" NEW; do
  merge_repo; echo "{\"mergeStateStatus\":\"$state\"}" > "$FAKE/over"; merge; outcome "outcome: not merged when GitHub's state is '$state'" 2 "$([ "$state" = BEHIND ] && echo checks-missing || echo checks-pending)" .reason
done
merge_repo; echo '{"mergeable":"UNKNOWN"}' > "$FAKE/over"; merge; outcome "outcome: not merged while mergeability is unknown" 2 checks-pending .reason
merge_repo; echo '{"mergeable":null,"isDraft":"no"}' > "$FAKE/over"; merge; check "outcome: a malformed PR is an error" "$RC $O" is 1 '.outcome == "error" and .merged == false'

# checks output that can't be trusted is never a pass
distrust() { # <name> <exit status> <output>
  merge_repo; echo "$2" > "$FAKE/checks-rc"; printf '%s' "$3" > "$FAKE/checks"; merge
  if is 1 '.outcome == "error" and .merged == false' && [ "$(merged_calls)" = 0 ]; then ok "$1"; else bad "$1" "$RC $O"; fi
}
distrust "checks: an object isn't a pass" 1 '{}'
distrust "checks: an object with exit 0 isn't either" 0 '{}'
distrust "checks: passing checks with a failed exit" 1 "$PASS_CI"
distrust "checks: passing checks with a pending exit" 8 "$PASS_CI"
distrust "checks: two documents" 0 "$PASS_CI $PASS_CI"
distrust "checks: an entry without a name" 0 '[{"bucket":"pass"}]'
distrust "checks: an unknown bucket" 0 '[{"name":"t","bucket":"neutral","link":"","workflow":""}]'
distrust "checks: cut off output" 0 "${PASS_CI%?}"
merge_repo; echo 8 > "$FAKE/checks-rc"; echo '[{"name":"t","bucket":"pending","link":"l","workflow":"CI"}]' > "$FAKE/checks"; merge
outcome "checks: pending with gh's documented exit 8" 2 checks-pending '.pending[0].name == "t"'
echo 1 > "$FAKE/checks-rc"; echo '[{"name":"t","bucket":"cancel","link":"l","workflow":"CI"}]' > "$FAKE/checks"; merge
outcome "checks: cancelled with exit 1 is failed" 2 checks-failed '.failed[0].name == "t"'
O="$(bash -e "$KIT/scripts/orch-merge" 1 --sha "$SHA" 2>/dev/null)"; RC=$?; outcome "checks: the same under bash -e" 2 checks-failed '.failed[0].name == "t"'
merge_repo; main_moves b BROKEN; merge
outcome "outcome: verify-failed on the merged candidate, with output" 2 verify-failed '.step == "verify" and (.output | test("feature\nBROKEN"))'
merge_repo; policy '.VERIFY_CMD="[ \"$(git rev-list --count HEAD)\" = 2 ]"'; merge   # true before the merge, false after
check "outcome: main-verify-failed" "$RC $O" is 1 '.outcome == "main-verify-failed" and .evidence.step == "verify" and .evidence.mergeCommit and .removed == []'
check "outcome: main-verify-failed merged but kept the worktree" "" [ "$(merged_calls) $(ls -d "$T/w1")" = "1 $T/w1" ]
check "outcome: main-verify-failed leaves no scratch" "" no_scratch
check "outcome: main-verify-failed is on the gate record" "$(cat "$FAKE/gate")" gate_calls "final 1 --sha $SHA" "result 1 --verify failed"
policy '.VERIFY_CMD="true"'; merge; check "merge: rerun after main is fixed cleans up" "$RC $O" is 0 ".removed == [\"$T/w1\"]"
check "gate: a rerun reports the interruption before its own result" "$(cat "$FAKE/gate")" gate_calls "final 1 --sha $SHA" "result 1 --verify failed" "result 1 --verify interrupted" "result 1 --verify passed"

# --- CI policy: REQUIRED_CHECKS on the base
merge_repo; policy '.REQUIRED_CHECKS=[]'; : > "$FAKE/checks"; merge
check "policy: [] needs no CI" "$RC $O" is 0 '.outcome == "merged" and .evidence.requiredChecks == []'
merge_repo; policy '.REQUIRED_CHECKS=[]'; echo '[{"name":"t","bucket":"fail","link":"","workflow":"CI"}]' > "$FAKE/checks"; merge
outcome "policy: [] still stops on a red check" 2 checks-failed '.failed[0].name == "t"'
merge_repo; policy '.REQUIRED_CHECKS=["test"]'; jq -c ". + [$SKIPPED]" <<< "$PASS_CI" > "$FAKE/checks"; merge
check "policy: a skipped check that isn't required is fine" "$RC $O" is 0 '.outcome == "merged" and .evidence.skipped[0].name == "e2e"'
merge_repo; policy '.REQUIRED_CHECKS=["test","lint"]'; merge; outcome "policy: a required check nobody reported" 2 checks-missing '.missing == ["lint"]'
merge_repo; policy '.REQUIRED_CHECKS="none"'; merge; check "policy: an invalid value is refused" "$RC $O" is 2 '.error | test("REQUIRED_CHECKS")'
merge_repo; jq '.REQUIRED_CHECKS=[] | .VERIFY_CMD="true"' .ph-orch.json > .p && cp .p "$T/w1/.ph-orch.json" && mv .p .ph-orch.json; rm "$T/w1/.github/workflows/ci.yml"
git -C "$T/w1" commit -qam "drop ci"; git -C "$T/w1" push -q; SHA="$(git -C "$T/w1" rev-parse HEAD)"; : > "$FAKE/checks"; merge
outcome "policy: neither the PR nor the checkout can waive CI" 2 checks-missing '.requiredChecks == null'

fi

if part gate; then
gate_says() { merge_repo; echo "$1" > "$FAKE/gate-says"; merge; }
merge_repo; merge
check "gate: asked once, and told the result" "$O $(cat "$FAKE/gate")" gate_calls "final 1 --sha $SHA" "result 1 --verify passed"
check "gate: its answer is in the evidence" "$O" is 0 '.evidence.gate == {decision:"allowed",by:"policy"}'
gate_says '2 {"outcome":"human","reasons":[{"code":"risk-high"}]}'; outcome "gate: human" 2 gate-human '.gate == {decision:"human",reasons:[{code:"risk-high"}]}'
check "gate: asked after verify, and no result without a merge" "$(verifies) $(cat "$FAKE/gate")" [ "$(verifies) $(wc -l < "$FAKE/gate")" = "1 1" ]
for d in not-ready stopped; do gate_says "2 {\"outcome\":\"$d\",\"reasons\":[]}"; outcome "gate: $d" 2 gate-refused ".gate.decision == \"$d\""; done
OTHER=0123456789012345678901234567890123456789
while IFS='|' read -r name says; do gate_says "$says"; outcome "gate: $name" 1 error 'true'; done <<EOC
it fails|1 {"outcome":"error","error":"x"}
no answer|0
not JSON|0 yes
two answers|0 {"outcome":"allowed","sha":"SHA","authorised":{"sha":"SHA"}}{"outcome":"allowed","sha":"SHA","authorised":{"sha":"SHA"}}
allowed, but exit 1|1 {"outcome":"allowed","sha":"SHA","authorised":{"sha":"SHA"}}
human with exit 0|0 {"outcome":"human","sha":"SHA","authorised":{"sha":"SHA"}}
another SHA|0 {"outcome":"allowed","sha":"$OTHER","authorised":{"sha":"SHA"}}
authorised for another SHA|0 {"outcome":"allowed","sha":"SHA","authorised":{"sha":"$OTHER"}}
not authorised|0 {"outcome":"allowed","sha":"SHA"}
EOC
merge_repo; mv "$KIT/scripts/orch-gate" "$T/gate"; merge; mv "$T/gate" "$KIT/scripts/orch-gate"; outcome "gate: missing" 1 error 'true'
merge_repo; hook on-view "[ \$(grep -c '^pr view' '$FAKE/calls') -lt 3 ] || echo '2 {\"outcome\":\"stopped\"}' > '$FAKE/gate-says'"; merge
outcome "gate: its answer counts at the end, not at the start" 2 gate-refused '.gate.decision == "stopped"'
merge_repo; touch "$FAKE/gate-silent"; merge
check "gate: merged, but the result can't be recorded" "$RC $O" is 1 '.outcome == "error" and .merged == true and .removed == [] and (.error | test("no record"))'
rm "$FAKE/gate-silent"; merge; check "gate: the rerun records it and cleans up" "$RC $O" is 0 '.outcome == "merged" and (.removed | length > 0)'
merge_repo; policy '.VERIFY_CMD="[ \"$(git rev-list --count HEAD)\" = 2 ]"'; touch "$FAKE/gate-silent"; merge
check "gate: a failed main is reported even if it can't be recorded" "$RC $O" is 1 '.outcome == "main-verify-failed" and (.evidence.gateRecord | test("no record"))'
# an integration branch isn't main: the gate has no say
merge_repo; git push -q origin main:orch/0001-int; echo orch/0001-int > "$FAKE/base"; merge --base orch/0001-int --verify true
check "gate: not asked for a merge into an integration branch" "$RC $O" is 0 '.outcome == "merged" and .policy != "main"'
check "gate: and told nothing about it" "" [ ! -e "$FAKE/gate" ]
fi

if part verify; then
merge_repo; main_moves b two; merge --verify "echo task >> '$FAKE/task'; grep -q two b && grep -q feature a"
check "verify: --verify runs on the merged candidate" "$RC $O" is 0 ".evidence.verified[0].commands | length == 2"
check "verify: and again on main, like VERIFY_CMD" "$O" [ "$(wc -l < "$FAKE/task") $(verifies) $(jq '.evidence.verified[1].commands | length' <<< "$O")" = "2 2 2" ]
merge_repo; merge --verify true --verify "git rev-parse -q --verify MERGE_HEAD"   # true before the merge, false after
check "verify: a --verify that fails only on main is main-verify-failed" "$RC $O" is 1 '.outcome == "main-verify-failed" and .merged == true and .evidence.command == "git rev-parse -q --verify MERGE_HEAD" and .removed == []'
check "verify: and the gate never hears that main passed" "$(cat "$FAKE/gate")" gate_calls "final 1 --sha $SHA" "result 1 --verify failed"
merge_repo; merge --verify true --verify "echo nope; exit 3"; outcome "verify: a failing --verify stops the merge" 2 verify-failed '.command == "echo nope; exit 3" and .output == "nope\n"'
merge_repo; git clone -q "$T/origin.git" "$T/w9"; (cd "$T/w9" && jq '.VERIFY_CMD="exit 1"' .ph-orch.json > .p && mv .p .ph-orch.json && git commit -qam strict && git push -q); merge
outcome "verify: uses VERIFY_CMD from the fetched base" 2 verify-failed '.command == "exit 1"'
merge_repo; policy '.VERIFY_CMD="[ -e helper ] || git rev-parse -q --verify MERGE_HEAD"'; echo x > helper; merge
check "verify: main can't pass on an untracked file in the checkout" "$RC $O" is 1 '.outcome == "main-verify-failed"'
merge_repo; policy '.WORKTREE_SETUP="MODE=ci touch ready # notes" | .VERIFY_CMD="[ -e ready ]"'; merge
check "verify: setup runs as shell, for the candidate and for main" "$RC $O" is 0 '.outcome == "merged" and .evidence.setupSkipped == null'
merge_repo; policy '.WORKTREE_SETUP="cat no-such-file"'; merge; outcome "verify: a failing setup is reported" 2 verify-failed '.step == "setup"'
merge_repo; policy '.WORKTREE_SETUP="npm ci (once it exists)"'; merge
check "verify: unparseable setup is reported even on success" "$RC $O" is 0 '.outcome == "merged" and (.evidence.setupSkipped | test("not valid shell"))'
# main moves while the candidate is being verified
merge_repo; git clone -q "$T/origin.git" "$T/w9"
policy --arg v "echo v >> '$FAKE/verified'; [ -e '$FAKE/once' ] || { touch '$FAKE/once'; cd '$T/w9' && git pull -q && echo three > b && git commit -qam three && git push -q; }" '.VERIFY_CMD=$v'
merge --verify "echo t >> '$FAKE/task'"
check "verify: a base that moves is verified again" "$RC $O" is 0 ".evidence.verified[1].commit == \"$(git -C "$T/w9" rev-parse HEAD)\""
check "verify: both commands on both attempts, then main" "" [ "$(verifies) $(wc -l < "$FAKE/task")" = "3 3" ]

fi

if part races; then   # the PR changes under the script
merge_repo; hook on-merge "cd '$T/w1' && echo z > a && git commit -qam z && git push -q"
merge; check "race: a push during the merge is head-moved, nothing merged" "$RC $O" is 2 '.outcome == "head-moved"'
check "race: main untouched" "" [ "$(git ls-remote origin refs/heads/main | cut -f1)" = "$(git rev-parse HEAD)" ]
merge_repo orch/0001-t1-x; git push -q origin main:refs/heads/orch/0001-int; echo orch/0001-int > "$FAKE/base"; hook on-checks "echo main > '$FAKE/base'"
merge --base orch/0001-int --verify true; check "race: a retargeted PR isn't merged" "$RC $O" [ "$RC $(merged_calls) $(jq -r .outcome <<< "$O")" = "2 0 refused" ]
merge_repo; policy --arg v "echo '[{\"name\":\"t\",\"bucket\":\"fail\",\"link\":\"\",\"workflow\":\"CI\"}]' > '$FAKE/checks'" '.VERIFY_CMD=$v'; merge
outcome "race: a check that turns red during verify stops the merge" 2 checks-failed '.failed[0].name == "t"'
# the second checks call is the final gate
second='[ "$(grep -c "^pr checks" "$FAKE/calls")" = 2 ] || exit 0;'
merge_repo; git clone -q "$T/origin.git" "$T/w9"
hook on-checks "$second cd '$T/w9' && jq '.VERIFY_CMD=\"exit 9\" | .REQUIRED_CHECKS=[\"safety\"]' .ph-orch.json > .p && mv .p .ph-orch.json && git commit -qam strict && git push -q"
merge; outcome "race: a base that changes during the final gate is checked again" 2 checks-missing '.missing == ["safety"]'
merge_repo; git clone -q "$T/origin.git" "$T/w9"; hook on-view "$second cd '$T/w9' && echo four > b && git commit -qam four && git push -q; rm -f '$FAKE/on-view'"
merge; check "race: a base that moves during the final PR read is verified again" "$RC $O" is 0 ".evidence.verified[1].commit == \"$(git -C "$T/w9" rev-parse HEAD)\""
# the same change, while another process keeps putting the shared tracking ref back
merge_repo; old="$(git rev-parse HEAD)"; git clone -q "$T/origin.git" "$T/w9"
hook on-checks "$second cd '$T/w9' && jq '.VERIFY_CMD=\"exit 9\" | .REQUIRED_CHECKS=[\"safety\"]' .ph-orch.json > .p && mv .p .ph-orch.json && git commit -qam strict && git push -q"
hook on-git "case \"\$*\" in rev-parse*) \$REALGIT -C '$R' update-ref refs/remotes/origin/main $old ;; esac"
racy merge; outcome "race: a tracking ref that lies doesn't hide a changed base" 2 checks-missing '.missing == ["safety"]'
merge_repo; hook on-view "$second echo '{\"mergeStateStatus\":\"UNSTABLE\"}' > '$FAKE/over'"; merge
outcome "race: a PR that turns unstable at the final read isn't merged" 2 checks-pending '.reason | test("UNSTABLE")'
merge_repo; hook on-view "$second [ ! -e '$TMPDIR'/*/tree ] && touch '$FAKE/torn-down'; rm '$FAKE/on-view'"; merge
check "race: scratch is gone before the final read" "$RC $O" [ -e "$FAKE/torn-down" ]
merge_repo; hook on-merge "echo '{\"state\":7}' > '$FAKE/over'"; merge
check "race: an unreadable result after the merge is reported as unknown" "$RC $O" is 1 '.outcome == "error" and .merged == "unknown" and .removed == []'
merge_repo; git push -q origin main:refs/heads/release; hook on-merge "echo release > '$FAKE/base'"; merge
check "race: landing on another base is an error and cleans nothing" "$RC $O" is 1 '.outcome == "error" and (.error | test("into release")) and .evidence.mergeCommit and .removed == []'
merge_repo; echo "{\"mergeCommit\":{\"oid\":\"$SHA\"}}" > "$FAKE/over"; merge
check "race: a merge commit that isn't on the base is an error" "$RC $O" [ "$RC $(jq -r .outcome <<< "$O") $(ls -d "$T/w1")" = "1 error $T/w1" ]

# --- integration base
merge_repo orch/0001-t1-x; git push -q origin main:refs/heads/orch/0001-int; echo orch/0001-int > "$FAKE/base"; : > "$FAKE/checks"
merge; check "base: a PR on another base refused" "$RC $O" is 2 '.outcome == "refused"'
merge --base orch/0001-int
check "base: a shard without --verify is refused" "$RC $O" is 2 '.outcome == "refused" and .policy == "integration" and .merged == false and (.error | test("--verify"))'
check "base: and nothing was merged" "$(cat "$FAKE/calls")" [ "$(merged_calls)" = 0 ]
git push -q origin "$(git commit-tree -p main -m int "$(jq '.REQUIRED_CHECKS=["ci"] | .VERIFY_CMD="exit 2"' .ph-orch.json | git hash-object -w --stdin | { read -r o; git ls-tree main | sed "s/[0-9a-f]\{40\}\t.ph-orch.json/$o\t.ph-orch.json/" | git mktree; })"):refs/heads/orch/0001-int"
before="$(git rev-parse HEAD)"; merge --base orch/0001-int --verify "echo t >> '$FAKE/task'"
check "base: a shard needs no CI and runs only its own verify" "$RC $O" [ "$RC $(jq -r .outcome <<< "$O") $(git rev-parse HEAD) $(verifies) $(wc -l < "$FAKE/task")" = "0 merged $before 0 1" ]
check "base: says which policy applied and what ran" "$O" is 0 '.policy == "integration" and (.evidence | has("requiredChecks") | not) and (.evidence.verified | length == 1 and (.[0].commands | length == 1))'
check "base: shard cleaned, also on the remote, integration branch kept" "$O $(remote_refs)" eval 'is 0 ".removed == [\"$T/w1\"] and .kept == [] and .absent == [] and (.evidence.branchesDeleted | index(\"origin/$BR\") != null)" && ! on_remote "$BR" && on_remote orch/0001-int'
merge_repo; git push -q origin main:refs/heads/release main:refs/heads/orch/0002-int; echo release > "$FAKE/base"; : > "$FAKE/checks"
merge --base release; check "base: any other branch refused" "$RC $O" is 2 '.error | test("orch/NNNN-int")'
echo orch/0002-int > "$FAKE/base"; merge --base orch/0002-int --verify true; check "base: another item's integration branch refused" "$RC $O" is 2 '.error | test("shard")'
merge_repo orch/0001-t1-x; git push -q origin main:refs/heads/orch/0001-int; echo orch/0001-int > "$FAKE/base"; echo y > b; git commit -qam code
merge --base orch/0001-int --verify true; check "base: unpushed main commits refused for a shard too" "$RC $O" is 2 '.error | test("unpushed")'

fi

if part report; then   # one JSON object, whatever happens
mkdir -p "$T/nolib"; cp -r "$KIT/scripts" "$T/nolib/"
for s in orch-merge orch-ledger; do O="$(cd "$T" && "$T/nolib/scripts/$s" 1 2>/dev/null)"; RC=$?; check "report: $s without its library" "$RC $O" is 1 '.outcome == "error" and (.error | test("lib.sh"))'; done
merge_repo; policy '.VERIFY_CMD="head -c 300000 /dev/zero | tr \"\\0\" x; exit 1"'; merge
outcome "report: a huge output line is cut to size" 2 verify-failed '.output | length > 1000 and length < 10000'
merge_repo; policy --arg v "mv \"\$PWD\" '$T/w8'; exit 1" '.VERIFY_CMD=$v'; merge; outcome "report: a scratch folder that vanished leaves no registration" 2 verify-failed .step
merge_repo; policy --arg v "rm -rf '$TMPDIR'/*; exit 1" '.VERIFY_CMD=$v'; merge
check "report: losing the temp folder still reports the outcome" "$RC $O" [ "$RC $(jq -r .outcome <<< "$O") $(git worktree list | wc -l)" = "2 verify-failed 2" ]
# jq stops working once the merge or the push is done
merge_repo; hook on-merge "touch '$FAKE/nojq'"; hook on-jq '[ ! -e "$FAKE/nojq" ] || exit 97'; racy merge; rm "$FAKE/on-jq"
check "report: without jq the merge state is still told" "$RC $O" is 1 '.outcome == "error" and .merged == "unknown"'
merge_repo; hook on-jq 'case "$*" in *evidence*) [ ! -e "$FAKE/merged" ] || touch "$FAKE/nojq" ;; esac; [ ! -e "$FAKE/nojq" ] || exit 97'; racy merge; rm "$FAKE/on-jq"
check "report: and so is the merge commit" "$RC $O" is "$RC" ".merged == true and .evidence.mergeCommit == \"$(cat "$FAKE/merged")\""
merge_repo; rm -f "$FAKE/nojq"; once='case "$*" in *evidence*) [ ! -e "$FAKE/merged" ] || [ -e "$FAKE/once" ] || { touch "$FAKE/once"; exit 97; } ;; esac'
hook on-jq "$once"; racy merge; rm -f "$FAKE/on-jq" "$FAKE/once"
check "report: nor does losing one jq call after the merge drop its commit" "$RC $O" is 0 ".merged == true and .warning and .evidence.mergeCommit == \"$(cat "$FAKE/merged")\""
ledger_repo; rm -f "$FAKE/nojq"; printf '#!/bin/sh\ntouch "$FAKE/nojq"\n' > .git/hooks/pre-push; chmod +x .git/hooks/pre-push
hook on-jq '[ ! -e "$FAKE/nojq" ] || exit 97'; racy run orch-ledger set 0001 --waiting ci; rm -f "$FAKE/on-jq" "$FAKE/nojq"
check "report: without jq the pushed commit is still told" "$RC $O" is 0 ".pushed == true and .commit == \"$(git -C "$T/origin.git" rev-parse main)\""
merge_repo; policy --arg v "touch '$FAKE/running'; sleep 30; touch '$FAKE/finished'" '.VERIFY_CMD=$v'
"$KIT/scripts/orch-merge" 1 --sha "$SHA" > "$T/o1" 2>/dev/null & p1=$!
for _ in $(seq 200); do [ -e "$FAKE/running" ] && break; sleep 0.05; done
t0=$SECONDS; kill -TERM "$p1"; wait "$p1"; RC=$?; O="$(cat "$T/o1")"
check "report: TERM during verify reports at once" "$RC $O" is 1 '.outcome == "error" and (.error | test("interrupted while running verify"))'
check "report: and stops the command and the scratch worktree" "" eval '[ $((SECONDS - t0)) -lt 10 ] && no_scratch && ! pgrep -f "touch .$FAKE/running" >/dev/null'

merge_repo; run orch-merge 1 --sha "${SHA:0:12}"; check "args: a short SHA is an error" "$RC $O" is 1 '.outcome == "error"'
merge --verify ""; check "args: an empty --verify is refused" "$RC $O" is 2 '.outcome == "refused"'
merge --verify $' \t'; check "args: a blank --verify is refused" "$RC $O" is 2 '.outcome == "refused"'
merge_repo; policy '.VERIFY_CMD="  "'; merge; check "args: a blank VERIFY_CMD is refused" "$RC $O" is 2 '.outcome == "refused" and .merged == false'
run orch-merge https://y/pull/1 --sha "$SHA"; check "args: a PR of another repo is refused" "$RC $O" is 2 '.outcome == "refused"'
echo d > docs/d.md; git add -A; git commit -qm docs; merge
check "args: refused while main has unpushed commits" "$RC $O" is 2 '.error | test("unpushed")'
merge_repo; cd "$T/w1" || exit 1; merge; check "args: refused in a linked worktree" "$RC $O" is 2 '.outcome == "refused"'

fi

# --- orch-cleanup -----------------------------------------------------------------
# On top of merge_repo: w2, a reviewer's worktree, started on t3/review and is detached at the PR head; w3, a spec
# session's, started on t3/spec and is on spec/0002-y, which is pushed and merged.
SP=spec/0002-y
clean_repo() {
  merge_repo; git worktree add -q "$T/w2" -b t3/review main; git -C "$T/w2" switch -q --detach "$SHA"
  git worktree add -q "$T/w3" -b t3/spec main; git -C "$T/w3" switch -qc "$SP"; git -C "$T/w3" push -qu origin "$SP"
}
clean() { run orch-cleanup "$@"; }
review() { clean --safe "$SHA" --worktree "$T/w2" --branch t3/review "$@"; }
spec() { clean --safe origin/main --worktree "$T/w3" --branch "$SP" --branch t3/spec --remote-branch "$SP" "$@"; }
later() { git commit-tree -p "$1" -m later "$1^{tree}"; }   # a commit on top of that one
has() { git show-ref -q --verify "refs/heads/$1"; }
# stays <name> <reason>: exit 0, nothing removed, the first thing kept for that reason, and nothing changed since $start
stays() { if is 0 ".outcome == \"done\" and .removed == [] and (.kept[0].reason | test(\"$2\"))" && [ "$(world)" = "$start" ]; then ok "$1"; else bad "$1" "$RC $O"; fi; }
turned_down() { if is "${3:-2}" ".removed == [] and (.error | test(\"$2\"))" && [ "$(world)" = "$start" ]; then ok "$1"; else bad "$1" "$RC $O"; fi; }   # the same for a refusal or an error
removed() { [ "$RC $(jq -c '[.outcome, .removed, .kept]' <<< "$O")" = "0 [\"done\",$1,[]]" ]; }

if part clean; then
clean_repo; review
check "clean: a reviewer's worktree and starting branch go" "$RC $O" removed "[\"$T/w2\",\"refs/heads/t3/review\"]"
check "clean: and nothing else" "$(git branch)" [ "$(git branch --format='%(refname:short)' | tr '\n' ' ')$(ls -d "$T"/w? | tr -d '\n')" = "main $BR $SP t3/spec t3/start $T/w1$T/w3" ]
spec
check "clean: a spec session's worktree, both branches and the remote one go" "$RC $O" removed "[\"$T/w3\",\"refs/heads/$SP\",\"refs/heads/t3/spec\",\"origin/$SP\"]"
check "clean: their refs, config and folder are gone" "" [ "$(git branch --list 'spec/*' 't3/spec')$(git ls-remote origin "refs/heads/$SP")$(git config --get-regexp '^branch\.spec')$(ls -d "$T/w3" 2>/dev/null)" = "" ]
check "clean: no lock or temp folder left" "" [ -z "$(ls -A "$TMPDIR")$(find .git -name '*.lock' ! -name 'ph-orch-*.lock')" ]
clean_repo; git worktree remove --force "$T/w2"; clean --safe origin/main --branch t3/review --remote-branch "$SP"
check "clean: branches alone, local and remote" "$RC $O" removed "[\"refs/heads/t3/review\",\"origin/$SP\"]"
clean_repo; git branch t3/one "$SHA"; git branch orch/two main; git config branch.orch/two.remote origin; clean --safe "$SHA" --branch t3/one --branch orch/two
check "clean: two branches, the first without any config" "$RC $O" removed '["refs/heads/t3/one","refs/heads/orch/two"]'
clean_repo; later="$(later main)"; git push -q origin "$later:refs/heads/main"; git worktree add -q --detach "$T/w4" "$later"; clean --safe "$SHA" --worktree "$T/w4"
check "clean: what the live main branch contains is safe too" "$RC $O" removed "[\"$T/w4\"]"
clean_repo; git worktree add -q --detach "$T/w4" "$SHA"; clean --safe "$SHA" --worktree "$T/w4"
check "clean: of two worktrees at one commit only the named one goes" "$RC $O $(ls -d "$T"/w?)" eval 'removed "[\"$T/w4\"]" && [ -d "$T/w2" ]'
clean_repo; odd="$T/w4 \"q\" \\ é&"$'\t\x01x'; git worktree add -q --detach "$odd" "$SHA"; clean --safe "$SHA" --worktree "$odd"
check "clean: a path with quotes, a backslash, spaces and control characters is reported as it is" "$RC $O" [ "$(jq -r '.removed[0]' <<< "$O")" = "$odd" ]
clean_repo; cd "$T/repo/docs" || exit 1; clean --safe "$SHA" --worktree ../../w2; cd "$R" || exit 1
check "clean: a relative path counts from where it was run" "$RC $O" [ "$(jq '.removed | length' <<< "$O") $(ls -d "$T/w2" 2>/dev/null)" = "1 " ]
clean_repo; git branch t3/free main; git worktree lock "$T/w3"; rm -rf "$T/w1"; clean --safe origin/main --branch t3/free
check "clean: a mix of detached, locked and missing worktrees doesn't hold a free branch" "$RC $O" removed '["refs/heads/t3/free"]'
clean_repo; echo x > "$T/w2/build.ignored"; review; check "clean: ignored files don't keep a worktree" "$RC $O" is 0 '.kept == []'
# T3 renames a thread's branch after launch
clean_repo; git -C "$T/w3" switch -q t3/spec; git -C "$T/w3" branch -m t3/spec t3/named; git -C "$T/w3" branch -m t3/named t3/again; git branch t3/spec main; git -C "$T/w3" switch -q "$SP"
clean --safe origin/main --worktree "$T/w3" --branch t3/spec
check "clean: a renamed starting branch is followed" "$RC $O" removed "[\"$T/w3\",\"refs/heads/t3/again\"]"
check "clean: and a new branch with the old name is left alone" "" has t3/spec
clean_repo; git -C "$T/w3" branch -m "$SP" wip; start="$(world)"; spec; stays "clean: one renamed to a name of another kind is kept" "is now wip"
# the same result whatever the shell options
for mode in "" -e "-o pipefail" "-euo pipefail"; do
  clean_repo; O="$(bash $mode "$KIT/scripts/orch-cleanup" --safe origin/main --worktree "$T/w3" --branch t3/spec --branch "$BR" --remote-branch "$SP" 2>/dev/null)"; RC=$?
  check "clean: bash $mode: removes and keeps the same" "$RC $O" is 0 "(.removed == []) and ([.kept[].path] == [\"$T/w3\",\"refs/heads/t3/spec\",\"refs/heads/$BR\",\"origin/$SP\"])"
  O="$(bash $mode "$KIT/scripts/orch-cleanup" --safe origin/main --worktree "$T/w3" --branch t3/spec 2>/dev/null; bash $mode "$KIT/scripts/orch-cleanup" --safe origin/main --branch t3/none --branch "$BR" --remote-branch "$SP" 2>/dev/null)"; RC=$?
  check "clean: bash $mode: and across two calls" "$RC $O" [ "$RC $(jq -c '[.removed, [.kept[].path]]' <<< "$O" | tr -d '\n')" = "0 [[\"$T/w3\",\"refs/heads/t3/spec\"],[]][[],[\"refs/heads/t3/none\",\"refs/heads/$BR\",\"origin/$SP\"]]" ]
done
# arguments, and where it can run
clean_repo; start="$(world)"
clean --safe origin/main --branch main; turned_down "clean: the main branch can't be named" "isn.t an orch/"
clean --safe origin/main --remote-branch main; turned_down "clean: nor on the remote" "isn.t an orch/"
clean --safe origin/main --branch "t3/a b"; turned_down "clean: an invalid branch name is refused" "isn.t an orch/"
for rev in t3/spec 't3/spec^0' main HEAD "refs/remotes/origin/main" "${SHA:0:12}"; do
  clean --safe "$rev" --branch t3/spec; turned_down "clean: --safe $([ "$rev" = "${SHA:0:12}" ] && echo "with a short id" || echo "$rev") is refused" "full commit id or origin/main"
done
clean --safe "$(printf %040d 7)" --branch t3/spec; turned_down "clean: an unknown --safe is refused" "isn.t a commit"
clean --safe "" --branch t3/spec; turned_down "clean: an empty --safe is refused" "empty"
clean --safe origin/main --worktree ""; turned_down "clean: an empty --worktree is refused" "empty"
clean --branch t3/spec; turned_down "clean: --safe is required" "usage" 1
clean --safe origin/main; turned_down "clean: nothing to remove is an error" "usage" 1
clean --safe origin/main --force; turned_down "clean: there is no --force" "unknown argument" 1
cd "$T/w1" || exit 1; clean --safe origin/main --branch t3/spec; cd "$R" || exit 1; turned_down "clean: refused in a linked worktree" "main checkout"
hook on-git 'case "$*" in "fetch "*) exit 97 ;; esac'; racy clean --safe origin/main --branch t3/spec; turned_down "clean: a failed fetch removes nothing" "can.t fetch" 1
mkdir -p "$T/nolib"; cp -r "$KIT/scripts" "$T/nolib/"; O="$("$T/nolib/scripts/orch-cleanup" 2>/dev/null)"; RC=$?; check "clean: without its library" "$RC $O" is 1 '.outcome == "error" and .removed == [] and .kept == [] and .absent == [] and (.error | test("lib.sh"))'
mkdir -p "$T/nojq"; for p in bash dirname readlink; do ln -sf "$(command -v "$p")" "$T/nojq/"; done
O="$(PATH="$T/nojq" "$KIT/scripts/orch-cleanup" 2>/dev/null)"; RC=$?; check "clean: without jq installed" "$RC $O" is 1 '.outcome == "error" and .removed == [] and .kept == [] and .absent == [] and (.error | test("jq"))'
clean_repo; hook on-jq 'exit 97'; racy review; rm "$FAKE/on-jq"; check "clean: without jq it removes nothing" "$RC $O" is 2 '.removed == []'
clean_repo; hook on-jq "[ -d '$T/w3' ] || exit 97"; racy spec; rm "$FAKE/on-jq"
check "clean: if jq fails after the first removal, what was removed is still told" "$RC $O" is 0 ".removed == [\"$T/w3\",\"refs/heads/$SP\",\"refs/heads/t3/spec\",\"origin/$SP\"]"
# TERM while git is at work: the report still matches what is on disk
interrupt() { # <git command> <exit status of the hook> <orch-cleanup arguments…>
  local cmd="$1" status="$2" pid; shift 2; rm -f "$FAKE/busy"
  hook on-git "case \"\$*\" in *'$cmd'*) touch '$FAKE/busy'; sleep 1; exit $status ;; esac"
  (PATH="$T/gitbin:$PATH" exec "$KIT/scripts/orch-cleanup" "$@" > "$T/o1" 2>/dev/null) & pid=$!
  while [ ! -e "$FAKE/busy" ] && kill -0 "$pid" 2>/dev/null; do sleep 0.05; done   # however slow the machine is
  kill -TERM "$pid"; wait "$pid"; RC=$?; O="$(cat "$T/o1")"; rm -f "$FAKE/on-git"
}
clean_repo; interrupt "worktree remove" 0 --safe "$SHA" --worktree "$T/w2" --branch t3/review
check "clean: TERM during a removal that succeeds reports it" "$RC $O $(ls -d "$T"/w?)" eval 'is 1 ".removed == [\"$T/w2\"] and .kept == [] and (.error | test(\"interrupted while removing $T/w2\"))" && [ ! -e "$T/w2" ] && has t3/review'
clean_repo; interrupt "worktree remove" 97 --safe "$SHA" --worktree "$T/w2" --branch t3/review
check "clean: TERM during one that fails says it is still there" "$RC $O" eval 'is 1 ".removed == [] and (.kept | length == 1) and .kept[0].path == \"$T/w2\" and (.kept[0].reason | test(\"still there\"))" && [ -e "$T/w2/a" ] && [ -z "$(find .git/worktrees -name "*.lock")" ]'
clean_repo; interrupt "update-ref" 0 --safe origin/main --branch t3/review --remote-branch "$SP"
check "clean: the same for a local branch" "$RC $O" eval 'is 1 ".removed == [\"refs/heads/t3/review\"] and .kept == []" && ! has t3/review && on_remote "$SP"'
clean_repo; interrupt "push -q" 0 --safe origin/main --remote-branch "$SP"
check "clean: and for a remote one" "$RC $O" eval 'is 1 ".removed == [\"origin/$SP\"] and .kept == []" && ! on_remote "$SP"'
# the look after a removal is out of reach for the fault sweeps, which fail one call
clean_repo; interrupt "update-ref" "97 ;; 'for-each-ref '*' refs/heads/t3/spec') [ ! -e '$FAKE/busy' ] || exit 97" --safe origin/main --branch t3/spec
check "clean: if that look fails, a local branch is reported as unknown" "$RC $O" eval 'is 1 ".removed == [] and (.kept[0].reason | test(\"can.t tell whether it was removed\"))" && has t3/spec'
clean_repo; interrupt "push -q" "97 ;; *ls-remote*' refs/heads/$SP') [ ! -e '$FAKE/busy' ] || exit 97" --safe origin/main --remote-branch "$SP"
check "clean: and so is a remote one" "$RC $O" eval 'is 1 ".removed == [] and (.kept[0].reason | test(\"can.t tell whether it was removed\"))" && on_remote "$SP"'
clean_repo; interrupt "ls-files -v" 0 --safe "$SHA" --worktree "$T/w2"
check "clean: TERM before the removal reports nothing removed" "$RC $O" eval 'is 1 ".removed == [] and .kept == []" && [ -e "$T/w2" ]'
# --safe has to stay reachable without what is removed
clean_repo; git -C "$T/w2" switch -q t3/review; git -C "$T/w2" commit -q --allow-empty -m unpushed; own="$(git rev-parse t3/review)"; git -C "$T/w2" branch -m t3/new; start="$(world)"
clean --safe "$own" --worktree "$T/w2" --branch t3/review; turned_down "clean: a renamed branch can't prove itself safe" "leaves alone reaches it"
clean --safe "$own" --worktree "$T/w2"; check "clean: another branch that reaches --safe is proof enough" "$RC $O" removed "[\"$T/w2\"]"
start="$(world)"; clean --safe "$own" --branch t3/new; turned_down "clean: nor can a branch without its worktree" "leaves alone reaches it"
own_repo() { clean_repo; own="$(later "$SHA")"; git branch t3/new "$own"; git push -q origin t3/new; git fetch -q; start="$(world)"; }   # t3/new, its copy on the remote and the tracking ref are all that reach $own
own_repo; clean --safe "$own" --branch t3/new; check "clean: a tracking ref is proof enough" "$RC $O" removed '["refs/heads/t3/new"]'
own_repo; git tag kept t3/new; git update-ref -d refs/remotes/origin/t3/new; clean --safe "$own" --branch t3/new; check "clean: so is a tag" "$RC $O" removed '["refs/heads/t3/new"]'
own_repo; git update-ref -d refs/remotes/origin/t3/new; for ref in refs/heads/t3/alias refs/tags/alias refs/remotes/origin/alias; do git symbolic-ref "$ref" refs/heads/t3/new; done; start="$(world)"
clean --safe "$own" --branch t3/new; turned_down "clean: symbolic refs aren't" "leaves alone reaches it"
# a reviewer's worktree at a commit that isn't merged, whose PR branch exists only on the remote
clean_repo; git worktree remove "$T/w1"; git branch -q -D "$BR"; hook on-git 'case "$*" in "push "*) touch "$FAKE/pushed" ;; esac'; start="$(remote_refs)"; racy review
check "clean: a reviewer's worktree at an unmerged commit goes, without a push" "$RC $O" eval 'removed "[\"$T/w2\",\"refs/heads/t3/review\"]" && [ ! -e "$FAKE/pushed" ] && [ "$(remote_refs)" = "$start" ]'
# nothing on the remote is deleted for work that isn't merged, whatever else reaches it
unmerged() { local name="$1"; shift; start="$(world)"; clean --safe "$own" "$@"; turned_down "$name" "isn.t in origin/main, so no branch on origin"; }
for to in refs/remotes/other refs/heads/mirror refs/tags/mirror; do   # the push would delete this one too
  own_repo; git update-ref -d refs/remotes/origin/t3/new; git config remote.origin.fetch "+refs/heads/t3/*:$to/*"; git fetch -q
  unmerged "clean: an unmerged branch isn't deleted on the remote, if it is fetched to $to" --branch t3/new --remote-branch t3/new
done
own_repo; git push -q origin "$own:refs/pull/7/head"; git tag kept "$own"; unmerged "clean: nor if a tag and a closed PR hold it" --branch t3/new --remote-branch t3/new
unmerged "clean: nor on its own" --remote-branch t3/new
unmerged "clean: nor with a merged one, and that one stays too" --branch t3/spec --remote-branch "$SP"

# one run at a time: two branches can't each be removed on the proof that the other one is there
held() { git for-each-ref --contains "$own" | wc -l; }
pair() { clean_repo; own="$(later main)"; git branch t3/review1 "$own"; git branch t3/review2 "$own"; rm -f "$FAKE/second"; }
second="'$KIT/scripts/orch-cleanup' --safe \$own --branch t3/review2 > '$FAKE/second' 2>/dev/null; echo \$? >> '$FAKE/second'"; export own
pair; hook on-git "case \"\$*\" in 'update-ref '*t3/review1*) PH_ORCH_LOCK_WAIT=0 $second ;; esac"; racy clean --safe "$own" --branch t3/review1
check "lock: a second run in the middle of the first is refused and changes nothing" "$RC $O $(cat "$FAKE/second")" eval 'removed "[\"refs/heads/t3/review1\"]" && [ "$(tail -n 1 "$FAKE/second") $(held)" = "2 1" ] && jq -e ".outcome == \"refused\" and .removed == [] and (.error | test(\"holds the cleanup lock\"))" <<< "$(head -n 1 "$FAKE/second")" >/dev/null'
pair; hook on-git "case \"\$*\" in 'update-ref '*t3/review1*) touch '$FAKE/busy'; sleep 1 ;; esac"
racy clean --safe "$own" --branch t3/review1 > /dev/null & pid=$!
while [ ! -e "$FAKE/busy" ] && kill -0 "$pid" 2>/dev/null; do sleep 0.05; done
clean --safe "$own" --branch t3/review2; wait "$pid"
check "lock: one that waits for the first sees what is left" "$RC $O $(held)" eval 'is 2 ".removed == [] and (.error | test(\"leaves alone reaches it\"))" && [ "$(held)" = 1 ] && has t3/review2'
pair; (clean --safe "$own" --branch t3/review1; echo "$RC $(jq -c .removed <<< "$O")" > "$T/o1") & pid=$!; clean --safe "$own" --branch t3/review2; wait "$pid"
check "lock: with two at the same time, one branch stays" "$RC $O $(cat "$T/o1")" [ "$(held) $(printf '%s\n' "$RC" "$(cut -d' ' -f1 "$T/o1")" | sort | tr '\n' ' ')" = "1 0 2 " ]
pair; hook on-git "case \"\$*\" in *ls-remote*) sleep 5 & ;; esac"; racy clean --safe origin/main --branch t3/review
(PH_ORCH_LOCK_WAIT=0; export PH_ORCH_LOCK_WAIT; clean --safe origin/main --branch t3/spec; [ "$RC" = 0 ]); check "lock: a process that git leaves behind doesn't hold it" "" [ $? = 0 ]
pair; mkdir "$T/noflock"; for p in bash dirname readlink jq git mktemp realpath cat rm tail tr head; do ln -s "$(command -v "$p")" "$T/noflock/"; done; start="$(world)"
O="$(PATH="$T/noflock" "$KIT/scripts/orch-cleanup" --safe origin/main --branch t3/review 2>/dev/null)"; RC=$?; turned_down "lock: without flock installed nothing is removed" "flock is not installed"
rm -f .git/ph-orch-cleanup.lock; mkdir .git/ph-orch-cleanup.lock; clean --safe origin/main --branch t3/review; turned_down "lock: nor if it can't be opened" "can.t open the cleanup lock"

fi

if part clean-keep; then
keeps() { local name="$1" why="$2"; shift 2; start="$(world)"; racy "$@"; stays "$name" "$why"; }
clean_repo; git -C "$T/w2" switch -q t3/review
keeps "keep: a branch that is checked out" "in use in a worktree" clean --safe "$SHA" --branch t3/review
git -C "$T/w2" reset -q --hard "$SHA"; git -C "$T/w2" rebase -q --force-rebase --exec false main 2>/dev/null
keeps "keep: a branch that is being rebased" "in use in a worktree" clean --safe "$SHA" --branch t3/review
keeps "keep: a worktree in the middle of a rebase" "in the middle of a rebase" review
clean_repo; git branch t3/stacked "$SHA"; git -C "$T/w2" switch -q t3/review; git -C "$T/w2" reset -q --hard "$SHA"; git -C "$T/w2" rebase -q --update-refs --force-rebase --exec false main 2>/dev/null
keeps "keep: a branch that a rebase is going to update" "in use in a worktree" clean --safe "$SHA" --branch t3/stacked
clean_repo; git -C "$T/w2" switch -q t3/review; git -C "$T/w2" bisect start -q >/dev/null; git -C "$T/w2" switch -q --detach
keeps "keep: a branch that is being bisected" "in use in a worktree" clean --safe "$SHA" --branch t3/review
keeps "keep: a worktree in the middle of a bisect" "BISECT_START exists" review
chmod 000 .git/worktrees/w2/BISECT_START
keeps "keep: a bisect that can't be read holds every branch" "can.t tell what is being bisected" clean --safe origin/main --branch t3/spec
clean_repo; mkdir .git/worktrees/w2/rebase-merge; keeps "keep: so does a rebase without its branch name" "can.t tell what is being rebased" clean --safe origin/main --branch t3/spec
rmdir .git/worktrees/w2/rebase-merge
hook on-git 'case "$*" in "worktree list --porcelain") exit 97 ;; esac'; keeps "keep: everything, if the worktrees can't be listed" "can.t list the worktrees" review
hook cut 'head -n 6'; hook on-git 'case "$*" in "worktree list --porcelain") exit 96 ;; esac'; keeps "keep: everything, if that list is cut short" "every branch counts as in use" review
unread() { chmod 000 .git/worktrees/w2/HEAD; run orch-cleanup "$@"; chmod 644 .git/worktrees/w2/HEAD; }
keeps "keep: a worktree whose own HEAD can't be read" "can.t be inspected" unread --safe "$SHA" --worktree "$T/w2" --branch t3/review
keeps "keep: everything, if another worktree's HEAD can't be read" "can.t tell what is checked out in .*/w2" unread --safe origin/main --worktree "$T/w3" --branch "$SP" --remote-branch "$SP"
keeps "keep: also a remote branch alone" "can.t tell what is checked out in .*/w2" unread --safe origin/main --remote-branch "$SP"
mv .git/worktrees/w2/gitdir "$T/gitdir"; keeps "keep: everything, if a registered worktree isn't listed" "every branch counts as in use" spec; mv "$T/gitdir" .git/worktrees/w2/gitdir
git worktree lock "$T/w2"; keeps "keep: a locked worktree, and its branch" "locked" review; git worktree unlock "$T/w2"
echo x > "$T/w2/new.py"; keeps "keep: an untracked file" "new.py" review; rm "$T/w2/new.py"
echo x > "$T/w2/b"; keeps "keep: an uncommitted edit" "uncommitted" review
for flag in assume-unchanged skip-worktree; do
  git -C "$T/w2" update-index "--$flag" b; keeps "keep: a hidden edit ($flag)" "hidden from git status" review; git -C "$T/w2" update-index "--no-$flag" b
done
hook on-git 'case "$*" in *"ls-files -v"*) exit 97 ;; esac'; git -C "$T/w2" checkout -q b; keeps "keep: a worktree whose files can't be listed" "inspected" review
git -C "$T/w2" merge -q --no-commit -s ours "$(later main)" 2>/dev/null; keeps "keep: a merge that hasn't been committed" "MERGE_HEAD exists" review
clean_repo; git -C "$T/w2" commit -q --allow-empty -m later; keeps "keep: a detached worktree with later commits" "beyond $SHA and origin/main" review
clean_repo; git worktree add -q "$T/w2/x.ignored" t3/start; keeps "keep: a worktree with another one inside it" "another worktree inside it: .*/w2/x.ignored" review
clean_repo; keeps "keep: a worktree that was never on the branch" "never on t3/start" clean --safe "$SHA" --worktree "$T/w2" --branch t3/review --branch t3/start
git -C "$T/w2" commit -q --allow-empty -m "t3/start to orch/x"; keeps "keep: a commit message that names the branch is no proof" "never on t3/start" clean --safe "$(git -C "$T/w2" rev-parse HEAD)" --worktree "$T/w2" --branch t3/start
mkdir "$T/w2/sub"; keeps "keep: a folder inside a worktree" "can.t be inspected" clean --safe "$SHA" --worktree "$T/w2/sub"
keeps "keep: the main checkout" "isn.t a linked worktree" clean --safe "$SHA" --worktree "$R"
keeps "keep: a path that isn't there" "no such folder" clean --safe "$SHA" --worktree "$T/nope" --branch t3/spec
hook on-git 'case "$*" in *force-with-lease*) touch "$FAKE/pushed" ;; esac'; keeps "keep: a missing local branch is reported" "doesn.t exist" clean --safe origin/main --branch t3/nope --remote-branch t3/nope
check "keep: a missing remote one is absent, not kept, and isn't pushed to" "$O" eval 'is 0 "[.kept[].path] == [\"refs/heads/t3/nope\"] and .absent == [\"origin/t3/nope\"]" && [ ! -e "$FAKE/pushed" ]'
hook on-git 'case "$*" in *ls-remote*refs/heads/spec*) exit 97 ;; esac'; keeps "keep: a remote branch that can't be read" "can.t be inspected" clean --safe origin/main --remote-branch "$SP"
check "keep: and isn't taken for a missing one" "$O" is 0 '.absent == []'
git branch t3/broken main; hook on-git 'case "$*" in "symbolic-ref -q refs/heads/t3/broken") echo garbage > .git/refs/heads/t3/broken ;; esac'; racy clean --safe origin/main --branch t3/broken
check "keep: a broken ref isn't taken for a missing one" "$RC $O" is 0 '.removed == [] and (.kept[0].reason | test("can.t be inspected"))'; rm .git/refs/heads/t3/broken
git symbolic-ref refs/heads/t3/alias refs/heads/t3/spec; keeps "keep: a symbolic ref" "symbolic ref" clean --safe origin/main --branch t3/alias
git branch t3/ahead "$(later main)"; git branch t3/free main; keeps "keep: a branch with later commits, and all that come after it" "beyond" clean --safe origin/main --branch t3/ahead --branch t3/free --remote-branch "$SP"
check "keep: each of them with its reason" "$O" is 0 '[.kept[].reason] | length == 3 and .[1] == .[2] and (.[1] | test("not attempted, because refs/heads/t3/ahead"))'
: > .git/worktrees/w2/index.lock; keeps "keep: a worktree another run is working on" "in use: index.lock exists" clean --safe "$SHA" --worktree "$T/w2"
check "keep: and its lock is left alone" "" [ -e .git/worktrees/w2/index.lock ]

clean_repo; mkdir "$T/w2/x.ignored"; echo x > "$T/w2/x.ignored/f"; chmod 555 "$T/w2/x.ignored"; review; chmod 755 "$T/w2/x.ignored"
check "keep: a worktree git could only remove in part is reported as such, and its branch is kept" "$RC $O" eval 'is 0 ".removed == [] and (.kept[0].reason | test(\"removed only in part\"))" && has t3/review'

# What git reports has to be complete and well-formed.
clean_repo; mkdir "$T/w2/private"; echo x > "$T/w2/private/only-copy"; chmod 000 "$T/w2/private"; keeps "keep: a worktree with a folder that can't be read" "can.t be inspected" review; chmod 755 "$T/w2/private"
check "keep: and the file in it is intact" "" [ "$(cat "$T/w2/private/only-copy")" = x ]
clean_repo; hook cut "sed 's/^branch .*spec.*/& /'"; hook on-git 'case "$*" in "worktree list --porcelain") exit 96 ;; esac'
keeps "keep: a branch whose worktree is listed with a malformed name" "can.t tell what is checked out in .*/w3" clean --safe origin/main --branch "$SP"
clean_repo; echo "t3/review ^x" > .git/worktrees/w2/BISECT_START; keeps "keep: a branch in a malformed bisect record" "can.t tell what is being bisected" clean --safe origin/main --branch t3/review
rm .git/worktrees/w2/BISECT_START; mkdir .git/worktrees/w2/rebase-merge; echo "refs/heads/t3/review ^x" > .git/worktrees/w2/rebase-merge/head-name
keeps "keep: a branch in a malformed rebase record" "can.t tell what is being rebased" clean --safe origin/main --branch t3/review
echo "detached HEAD" > .git/worktrees/w2/rebase-merge/head-name; printf 'refs/heads/t3/review ^x\n%s\n%s\n' "$SHA" "$SHA" > .git/worktrees/w2/rebase-merge/update-refs
keeps "keep: a branch in a malformed list of those a rebase will update" "can.t tell what is being rebased" clean --safe origin/main --branch t3/review
clean_repo; git branch t3/task/sub main; git branch t3/free main; clean --safe origin/main --branch t3/task --branch t3/free
check "keep: a branch below a missing one isn't taken for it" "$RC $O" is 0 '.removed == ["refs/heads/t3/free"] and (.kept == [{path:"refs/heads/t3/task",reason:"doesn'"'"'t exist"}])'
# The remote: symbolic branches, contradicting answers, a push that goes elsewhere, and a main that moves.
clean_repo; git -C "$T/origin.git" symbolic-ref refs/heads/spec/old refs/heads/main; keeps "keep: a symbolic branch on the remote, and with it the branch it points at" "symbolic ref on origin" clean --safe origin/main --remote-branch spec/old
git config protocol.version 0; keeps "keep: also with the old protocol, which doesn't tell" "symbolic ref on origin" clean --safe origin/main --remote-branch spec/old
clean_repo; hook cut "tee '$FAKE/answer'; sed 's/^[0-9a-f]*/$(git rev-parse main)/' '$FAKE/answer'"; later="$(later main)"; git push -q origin "$later:refs/heads/$SP"; hook on-git "case \"\$*\" in *ls-remote*'refs/heads/$SP') exit 96 ;; esac"
keeps "keep: a remote branch with two answers" "can.t be inspected" clean --safe origin/main --remote-branch "$SP"
# only a row of exactly two fields and one newline says where the branch is, and only an empty answer that it is gone
clean_repo
for bad in "a third field|sed 's/\\t/\\trefs\\/heads\\/other\\t/'" "a blank line after it|cat; echo" "no newline|tr -d '\\n'" "nothing but a newline|cat >/dev/null; echo"; do
  hook cut "${bad#*|}"; hook on-git "case \"\$*\" in *ls-remote*'refs/heads/$SP') exit 96 ;; esac"
  keeps "keep: a remote branch, if the answer has ${bad%%|*}" "can.t be inspected" clean --safe origin/main --remote-branch "$SP"
  check "keep: and it isn't taken for absent (${bad%%|*})" "$O" is 0 '.absent == []'
  hook on-git "case \"\$*\" in *ls-remote*refs/heads/main) exit 96 ;; esac"; start="$(world)"; racy clean --safe origin/main --branch t3/spec
  turned_down "keep: everything, if the answer for main has ${bad%%|*}" "can.t read main" 1
done
clean_repo; rm -rf "$T/second.git"; git clone -q --mirror "$T/origin.git" "$T/second.git"; git remote set-url --push origin "$T/second.git"
keeps "keep: a remote branch, if pushes go to another repository" "doesn.t push to exactly" clean --safe origin/main --remote-branch "$SP"
check "keep: and the other repository's branch is still there" "" git -C "$T/second.git" show-ref -q --verify "refs/heads/$SP"
git remote set-url --push origin "$T/origin.git"; git remote set-url --add --push origin "$T/second.git"
keeps "keep: also if they go to both" "doesn.t push to exactly" clean --safe origin/main --remote-branch "$SP"
clean_repo; old="$(git rev-parse main)"; later="$(later main)"; git branch spec/x "$later"; git push -q origin "$later:refs/heads/main"
hook on-git "case \"\$*\" in 'fetch '*) \$REALGIT -C '$T/origin.git' update-ref refs/heads/main $old ;; esac"; racy clean --safe origin/main --branch spec/x
check "keep: everything, if the remote main is rewound while it is read" "$RC $O" eval 'is 0 ".removed == [] and (.kept[0].reason | test(\"changed while it was read\"))" && [ "$(git rev-parse spec/x)" = "$later" ]'
git tag origin/main "$later"; git fetch -q; keeps "keep: a tag called origin/main isn't the remote main" "beyond origin/main" clean --safe origin/main --branch spec/x

# Changes between the inspection and the removal.
clean_repo; hook on-git "case \"\$*\" in *'worktree remove'*) \$REALGIT -C '$T/w2' commit -q --allow-empty -m late && touch '$FAKE/committed'; \$REALGIT -C '$T/w2' switch -q t3/review && touch '$FAKE/committed' ;; esac"
racy review; check "race: nothing can be committed or switched between inspection and removal" "$RC $O" eval '[ ! -e "$FAKE/committed" ] && is 0 ".kept == []"'
clean_repo; later="$(later "$SHA")"; hook on-git "case \"\$*\" in *'ls-files -v'*) echo $later > .git/worktrees/w2/HEAD ;; esac"
racy review; check "race: a HEAD that moves in spite of the lock keeps the worktree" "$RC $O" eval 'is 0 ".removed == [] and (.kept[0].reason | test(\"changed while\"))" && [ "$(git -C "$T/w2" rev-parse HEAD)" = "$later" ]'
clean_repo; hook on-git "case \"\$*\" in *'worktree remove'*) echo late > '$T/w2/late.py' ;; esac"
racy review; check "race: a file written just before the removal is kept" "$RC $O" eval 'is 0 ".removed == []" && [ "$(cat "$T/w2/late.py")" = late ]'
clean_repo; git branch t3/free main; later="$(later main)"; hook on-git "case \"\$*\" in update-ref*) \$REALGIT update-ref refs/heads/t3/free $later ;; esac"
racy clean --safe origin/main --branch t3/free; check "race: a local branch that advances is kept" "$RC $O" eval 'is 0 ".removed == []" && [ "$(git rev-parse t3/free)" = "$later" ]'
clean_repo; later="$(later main)"; git push -q origin "$later:refs/heads/t3/x"; hook on-git "case \"\$*\" in push*) \$REALGIT -C '$T/origin.git' update-ref 'refs/heads/$SP' $later ;; esac"
racy clean --safe origin/main --remote-branch "$SP"; check "race: a remote branch that advances is kept" "$RC $O" eval 'is 0 ".removed == []" && [ "$(git ls-remote origin "refs/heads/$SP" | cut -f1)" = "$later" ]'

fi

# --- every call may fail ------------------------------------------------------------
# From the push on, the remote is either untouched or exactly what a clean run leaves, and the report says which.
content() { git -C "$T/origin.git" rev-parse "main:$L" "main:$A" 2>/dev/null; git -C "$T/origin.git" rev-list --count main; }
ledger_told() {
  local now tip; now="$(content)"; tip="$(git -C "$T/origin.git" rev-parse main)"
  one_json || return 1
  case "$now" in
    "$before") [ "$RC" != 0 ] && jq -e '(.pushed == false or .pushed == "unknown") and (.commit | test("^[0-9a-f]{40}$"))' >/dev/null <<< "$O" ;;
    "$after") jq -e --arg c "$tip" '.commit == $c and (.outcome == "updated" or .outcome == "archived" or .pushed == true or .pushed == "unknown")
        and .pushed != false and (.error // "" | test("nothing was changed") | not)' >/dev/null <<< "$O" ;;
    *) return 1 ;;
  esac
}
if part fault-set; then
  ledger_repo; set_one() { run orch-ledger set 0003 --status closed --gbrain none --log done; }
  before="$(content)"; snapshot; set_one; after="$(content)"; restore
  sweep "fault: orch-ledger set writes nothing or reports what landed" 1 1 set_one '^git push ' ledger_told
fi
if part fault-archive; then
  ledger_repo; run orch-ledger archive; run orch-ledger set 0014 --gbrain x; do_archive() { run orch-ledger archive; }
  before="$(content)"; snapshot; do_archive; after="$(content)"; restore
  sweep "fault: orch-ledger archive writes nothing or reports what landed" 1 1 do_archive '^git push ' ledger_told
fi

# A PR that lacks proof: no single fault gets it merged, or anything else changed.
if part fault-gate; then
  merge_repo; jq -c ". + [$SKIPPED]" <<< "$PASS_CI" > "$FAKE/checks"
  no_merge() { one_json && [ "$RC" != 0 ] && [ ! -e "$FAKE/merged" ] && jq -e '.merged == false' >/dev/null <<< "$O"; }
  sweep "fault: orch-merge never merges without the proof" 1 1 merge none no_merge
fi

# From the merge on, the report says whether it landed and as which commit, and unmerged and hidden work survives and is reported.
merge_told() {
  local landed=false id=""; [ ! -e "$FAKE/merged" ] || { landed=true; id="$(cat "$FAKE/merged")"; }
  one_json && jq -e --argjson l "$landed" --arg id "$id" '.merged == "unknown" or (.merged == $l and (.merged == false or .evidence.mergeCommit == $id))' >/dev/null <<< "$O" &&
    [ "$(cat "$T/w1/b" 2>/dev/null)" = hidden ] && [ "$(git rev-parse -q --verify "refs/heads/$BR-r2")" = "$later" ] &&
    git show-ref -q --verify refs/heads/keep && [ ! -e "$FAKE/unverified" ] && [ -z "$(ls -A "$TMPDIR")" ] &&
    jq -e --arg w "$T/w1" --arg b "refs/heads/$BR-r2" '.outcome != "merged" or .warning or (.error // "" | test("could not be built")) or any(.kept[]; .reason | test("^can.t (list the worktrees|tell what is checked out in )")) or
      ([.kept[].path] | (index($w) != null and (index($b) != null or index("refs/heads/'"$BR"'") != null)))' >/dev/null <<< "$O"
}
for i in 1 2 3; do
  if part "fault-cleanup-$i"; then
    merge_repo; echo hidden > "$T/w1/b"; git -C "$T/w1" update-index --assume-unchanged b
    later="$(git commit-tree -p "$SHA" -m later "$SHA^{tree}")"; git branch "$BR-r2" "$later"
    git branch keep main; git symbolic-ref "refs/heads/$BR-r9" refs/heads/keep
    hook on-merge '[ -s "$FAKE/verified" ] || touch "$FAKE/unverified"'
    sweep "fault: orch-merge writes nothing or reports what landed, $i/3" "$i" 3 merge '^gh pr merge ' merge_told
  fi
done
if part fault-base; then   # the same with an integration base
  merge_repo orch/0001-t1-x; git push -q origin main:refs/heads/orch/0001-int; echo orch/0001-int > "$FAKE/base"; : > "$FAKE/checks"
  echo hidden > "$T/w1/b"; git -C "$T/w1" update-index --skip-worktree b
  later="$(git commit-tree -p "$SHA" -m later "$SHA^{tree}")"; git branch "$BR-r2" "$later"; git branch keep main
  hook on-merge '[ -s "$FAKE/verified" ] || touch "$FAKE/unverified"'
  git fetch -q; merge_shard() { merge --base orch/0001-int --verify "echo t >> '$FAKE/verified'"; }
  sweep "fault: orch-merge into an integration base, the same" 1 2 merge_shard '^gh pr merge ' merge_told
fi

# From the first removal on, the report names exactly what is gone, and what has later commits survives.
stopped_clean() { one_json && jq -e '(.removed // []) == []' >/dev/null <<< "$O" && [ "$(world)" = "$start" ]; }
clean_told() {
  local gone=()
  [ -e "$T/w3" ] || [ -e .git/worktrees/w3 ] || gone+=("$T/w3")
  ! has_not "$SP" || gone+=("refs/heads/$SP"); ! has_not t3/spec || gone+=("refs/heads/t3/spec")
  on_remote "$SP" || gone+=("origin/$SP")
  one_json && [ "$(jq -r '.removed[]' <<< "$O" | sort)" = "$(printf '%s\n' ${gone[@]+"${gone[@]}"} | sort)" ] &&
    [ "$(git -C "$T/origin.git" rev-parse refs/heads/orch/ahead) $(git rev-parse refs/heads/orch/ahead)" = "$later $later" ] && [ -z "$(ls -A "$TMPDIR")$(find .git/worktrees -name '*.lock')" ] &&
    jq -e 'any(.kept[]; .path | endswith("/orch/ahead"))' >/dev/null <<< "$O"
}
has_not() { ! has "$1"; }
fault_repo() { clean_repo; later="$(later main)"; git branch orch/ahead "$later"; git push -q origin orch/ahead; git fetch -q; }
# These sweeps also fail the other tools the inspections use.
case "$PART" in fault-clean*) for p in cat ls find realpath; do ln -s git "$T/faultbin/$p"; done ;; esac
if part fault-clean; then
  fault_repo; clean_all() { spec --remote-branch orch/ahead; }
  sweep "fault: orch-cleanup removes nothing or reports what it removed" 1 1 clean_all '^git .*worktree remove ' clean_told stopped_clean
fi
if part fault-clean-branch; then
  fault_repo; git -C "$T/w3" switch -q --detach; proof="$(git commit-tree -p main -m proof 'main^{tree}')"; git tag proof "$proof"
  clean_refs() { clean --safe "$proof" --branch "$SP" --branch t3/spec --branch orch/ahead; }   # work that isn't merged
  # a bisect and a rebase elsewhere, of branches that are in no other record
  echo t3/bisected > .git/worktrees/w1/BISECT_START; mkdir .git/worktrees/w2/rebase-merge; echo refs/heads/t3/rebased > .git/worktrees/w2/rebase-merge/head-name
  printf 'refs/heads/t3/updated\n%s\n%s\n' "$SHA" "$SHA" > .git/worktrees/w2/rebase-merge/update-refs
  snapshot; faulty 0 early clean_refs; reached=""
  for b in rebased updated bisected; do reached+="$(sed -n "/^git update-ref /q;/^git check-ref-format refs\/heads\/t3\/$b\$/p" "$FAULT/calls" | wc -l) $(grep -c "^git check-ref-format refs/heads/t3/$b\$" "$FAULT/calls"), "; done
  check "fault: the sweep reaches the rebase and bisect records before and after the first removal" "$reached" [ "$reached" = "1 3, 1 3, 1 3, " ]; restore
  sweep "fault: orch-cleanup does the same with branches alone" 1 1 clean_refs '^git update-ref ' clean_told stopped_clean
fi

echo "TOTAL $pass $fail"
[ "$fail" -eq 0 ]
