#!/usr/bin/env bash
# Self-contained tests for orch-gate, and for orch-merge with the real gate. Usage: bash tests/gate-test.sh [part]
# Fixture repos, a fake gh that keeps PRs, reviews and comments as JSON files, and a fake buddy-verify under a fake HOME:
# nothing reaches the network. With GATE_TEST_STRICT=1 a skipped test is a failure.
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PARTS="races evidence recover merge record stops stops-reverts approval kinds related related-group protected protected-globs size limits limits-stages findings findings-prose reviews reviews-two reviews-v15 history settings
  table-off-low table-off-medium table-off-high table-small-low table-small-medium table-small-high table-policy-low table-policy-medium table-policy-high"; PART="${1:-}"
if [ -z "$PART" ]; then
  n=0; for p in $PARTS; do [ $((n += 1)) -le "${GATE_TEST_JOBS:-$(nproc)}" ] || wait -n; bash "$0" "$p" > "$T/$p.log" 2>&1 & done; wait
  for p in $PARTS; do cat "$T/$p.log"; done | grep -v '^TOTAL '
  for p in $PARTS; do tail -n 1 "$T/$p.log" | grep '^TOTAL ' || echo "TOTAL 0 1 0 (part $p stopped early)"; done |
    awk '{ p += $2; f += $3; s += $4; if (NF > 4) print } END { print "---"; print p " passed, " f " failed" (s ? ", " s " skipped" : ""); exit f > 0 }'
  exit
fi
part() { [ "$PART" = "$1" ]; }
pass=0; fail=0; skipped=0
ok()  { pass=$((pass + 1)); echo "PASS $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '     got: %s\n' "${2:0:1500}"; }
skip() { if [ "${GATE_TEST_STRICT:-}" = 1 ]; then bad "$1 (skipped, and GATE_TEST_STRICT is set)"; else skipped=$((skipped + 1)); echo "SKIP $1"; fi; }

export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 TMPDIR="$T/tmp" FAKE="$T/fake" T3CODE_THREAD_ID=thread:lead PH_ORCH_RETRY_WAIT=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$HOME/.t3/projects/mybuddy/bin" "$TMPDIR" "$T/bin" "$T/kit"; export PATH="$T/bin:$PATH"
cp -r "$KIT/scripts" "$KIT/hooks" "$T/kit/"

# --- the fake gh. $FAKE/prs/<n>.json is one PR; its head is refs/pull/<n>/head on the origin. $FAKE/break names a call
# that fails, $FAKE/cut one whose last page is short, $FAKE/edit-<call> is a jq filter over its pages, and $FAKE/on-<call>
# runs just before it answers.
cat > "$T/bin/gh" <<'EOG'
#!/usr/bin/env bash
O="$FAKE/../origin.git"; echo "$*" >> "$FAKE/calls"
call=""; n=""; body=""; method=""; path=""
case "$1 $2" in
  "pr view"|"pr checks"|"pr merge") call="${2}"; n="$3" ;;
  "repo view") echo o/r; exit 0 ;;
  "api graphql")
    for a in "$@"; do case "$a" in query=*) q="$a" ;; number=*) n="${a#*=}" ;; esac; done
    case "$q" in *"pullRequests("*) call=prs ;; *"reviews("*) call=reviews ;; *"reviewThreads("*) call=threads ;; *"comments("*) call=comments ;; esac ;;
  "api -X") call=write; method="$3" path="$4" body="${6#body=@}" ;;
esac
[ ! -x "$FAKE/on-$call" ] || "$FAKE/on-$call" >/dev/null 2>&1
if [ "$(cat "$FAKE/break" 2>/dev/null)" = "$call" ]; then echo "HTTP 502" >&2; exit 1; fi
full() { jq -c --arg h "$(git -C "$O" rev-parse "refs/pull/$1/head" 2>/dev/null)" '. + {head:$h}' "$FAKE/prs/$1.json"; }
pages() { # <path> <per page>: stdin is the array of nodes
  jq -c --arg p "$1" --argjson by "$2" --arg cut "$([ "$(cat "$FAKE/cut" 2>/dev/null)" != "$call" ] || echo 1)" '
    (to_entries | map({id:"node-\(.key)"} + .value)) as $all | $all | [range(0; [length, 1] | max; $by) as $i | {totalCount:($all | length), pageInfo:{hasNextPage:($i + $by < ($all | length)), endCursor:"\($i)"}, nodes:$all[$i:$i + $by]}
      | if $cut == "1" and $i + $by >= ($all | length) then .nodes |= .[:-1] else . end
      | . as $c | {data:{repository:({} | setpath($p | split("."); $c))}}]' | if [ -e "$FAKE/edit-$call" ]; then jq -c -f "$FAKE/edit-$call"; else cat; fi
}
case "$call" in
  view)
    case "$*" in *"-q .headRefOid"*) git -C "$O" rev-parse "refs/pull/$n/head"; exit ;; esac
    full "$n" | jq '. as $pr | {number, url, state, isDraft:false, isCrossRepository:false, headRefName:.branch, headRefOid:.head, baseRefName:.base, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN", mergeCommit:(if .mergeCommit then {oid:.mergeCommit} else null end)} + ($pr | with_entries(select(.key == "isCrossRepository")))' ;;
  checks) [ -s "$FAKE/checks" ] || { echo "no checks reported on the 'x' branch" >&2; exit 1; }; cat "$FAKE/checks" ;;
  merge)
    p="$FAKE/prs/$n.json"; [ "$(git -C "$O" rev-parse "refs/pull/$n/head")" = "${@: -1}" ] || exit 1
    rm -rf "$FAKE/clone"; git clone -q "$O" "$FAKE/clone" && cd "$FAKE/clone" && git fetch -q origin "refs/pull/$n/head" && git merge -q --squash FETCH_HEAD >/dev/null && git commit -qm "squash $n" && git push -q origin HEAD:main || exit 1
    jq --arg m "$(git rev-parse HEAD)" '.state = "MERGED" | .mergeCommit = $m | .mergedAt = (now | todate)' "$p" > "$p.new" && mv "$p.new" "$p" ;;
  prs) for f in $(ls "$FAKE/prs" | sort -n); do full "${f%.json}"; done | jq -cs 'map(select(.state != "CLOSED" and .base == "main") | {number, state, headRefName:.branch, headRefOid:.head, mergedAt, body, mergeCommit:(if .mergeCommit then {oid:.mergeCommit} else null end),
      comments:{totalCount:(.comments | length), nodes:(.comments | to_entries | map({id:"node-\(.key)"} + .value) | .[:100])}})' | pages pullRequests 50 ;;
  reviews|comments) jq -c ".$call" "$FAKE/prs/$n.json" | pages "pullRequest.$call" 100 ;;
  threads) jq -c .threads "$FAKE/prs/$n.json" | pages pullRequest.reviewThreads 100 ;;
  write)
    exec 9>"$FAKE/lock"; flock 9
    if [ "$method" = POST ]; then n="${path%/comments}"; n="${n##*/}"; p="$FAKE/prs/$n.json"
      id=$(($(cat "$FAKE/id" 2>/dev/null || echo 5000) + 1)); echo "$id" > "$FAKE/id"
      jq --argjson id "$id" --rawfile b "$body" '.comments += [{databaseId:$id, viewerDidAuthor:true, body:($b | rtrimstr("\n"))}]' "$p" > "$p.new"
    else id="${path##*/}"; p="$(grep -l "\"databaseId\": $id\b" "$FAKE"/prs/*.json | head -n 1)"
      jq --argjson id "$id" --rawfile b "$body" '(.comments[] | select(.databaseId == $id)).body = ($b | rtrimstr("\n"))' "$p" > "$p.new"; fi
    mv "$p.new" "$p"; if [ -e "$FAKE/lose-answer" ]; then rm "$FAKE/lose-answer"; exit 1; fi; echo '{}' ;;
  *) exit 9 ;;
esac
EOG
cat > "$HOME/.t3/projects/mybuddy/bin/buddy-verify" <<'EOG'
#!/bin/sh
echo "$*" >> "$FAKE/buddy-calls"
[ -s "$FAKE/buddy" ] || { echo '{"verified":false}'; exit 2; }
cat "$FAKE/buddy"
EOG
chmod +x "$T/bin/gh" "$HOME/.t3/projects/mybuddy/bin/buddy-verify"

# --- fixtures
R="$T/repo"; W="$T/work"; L=docs/wip/LEDGER.md; IN="$T/in.json"
CI='[{"name":"test","bucket":"pass","link":"https://ci/1","workflow":"CI"}]'
seq_lines() { seq -f "line %.0f" "$@"; }
new_pr() { # <n> <branch> [state]
  jq -n --argjson n "$1" --arg b "$2" --arg s "${3:-OPEN}" '{number:$n, url:"https://github.com/o/r/pull/\($n)", state:$s, branch:$b, base:"main", body:"", mergedAt:null, mergeCommit:null, comments:[], reviews:[], threads:[]}' > "$FAKE/prs/$1.json"
}
edit_pr() { local p="$FAKE/prs/$1.json"; shift; jq "$@" "$p" > "$p.new" && mv "$p.new" "$p"; }
onmain() { # <shell> [message]: change main and push
  (cd "$R" && eval "$1" && git add -A && { git diff --cached --quiet || { git commit -qm "${2:-main}" && git push -q origin main; }; }) || bad "FIXTURE: main: $1"
}
settings() { onmain "jq '$1' .ph-orch.json > .p && mv .p .ph-orch.json" $'settings\n\nHuman: "go ahead"'; }
change() { # <shell>: a new commit on PR 1, made in its checkout
  (cd "$W" && eval "$1" && git add -A && git commit -qm change && git push -qf origin HEAD:refs/heads/orch/0007-x HEAD:refs/pull/1/head) || bad "FIXTURE: change: $1"
  SHA="$(git -C "$W" rev-parse HEAD)"
}
other() { # <n> <branch> <shell> [open|merged] [ledger title and key…]: another PR, from main
  local n="$1" b="$2" sh="$3" st="${4:-merged}" m
  rm -rf "$T/o"; git clone -q "$T/origin.git" "$T/o"
  (cd "$T/o" && git switch -qc "$b" && eval "$sh" && git add -A && git commit -qm "$b" && git push -q origin "HEAD:refs/heads/$b" "HEAD:refs/pull/$n/head") || bad "FIXTURE: other: $*"
  new_pr "$n" "$b"
  if [ "$st" = merged ]; then
    (cd "$R" && git fetch -q origin "$b" && git merge -q --squash FETCH_HEAD >/dev/null && git commit -qm "squash $n" && git push -q origin main) || bad "FIXTURE: merge: $*"
    m="$(git -C "$R" rev-parse HEAD)"; edit_pr "$n" --arg m "$m" '.state = "MERGED" | .mergeCommit = $m | .mergedAt = (now - 86400 | todate)'
  fi
}
log() { onmain "sed -i 's|^<!-- log -->|&\n2026-12-30 ${2:-0007} $1|' $L" log; }
row() { onmain "sed -i 's/^| $1 |.*/| $1 | $2 |/' $L" row; }

DOOR="two-way — revert the commit" RISK="1 x 2 = 2 — a wrong total" TESTS="targeted — tests/app.test.js" SCOPE=inside PROT=none
rating() { printf 'Door: %s\nRisk: %s\nTests: %s\nScope: %s\nProtected: %s\n' "$DOOR" "$RISK" "$TESTS" "$SCOPE" "$PROT"; }
RID=0
post() { # <body> [commit] [seconds ago]: a review on PR 1 → RURL
  RID=$((RID + 1)); RURL="https://github.com/o/r/pull/1#pullrequestreview-$RID"
  edit_pr 1 --arg u "$RURL" --arg b "$1" --arg c "${2:-$SHA}" --argjson at "$((100000 - RID * 60))" '.reviews += [{url:$u, state:"COMMENTED", body:$b, submittedAt:(now - $at | floor | todate), commit:{oid:$c}}]'
}
review() { # <seat> <round> <vendor> [findings] [verdict] [coverage]: posted, logged and in the input
  post "Verdict: ${5:-approve}

${4:-}

$(rating)"
  listed "$1" "$2" "$3" "${6:-$([ "$2" = 1 ] && echo full || echo delta)}"
}
listed() { # <seat> <round> <vendor> <coverage>: the review posted last
  jq --arg s "$1" --argjson r "$2" --arg v "$3" --arg c "$4" --arg sha "$SHA" --arg u "$RURL" '.reviews += [{round:$r, seat:$s, thread:"thread:rev-\($s)\($r)", vendor:$v, sha:$sha, url:$u, coverage:$c}]' "$IN" > "$IN.new" && mv "$IN.new" "$IN"
  log "review: round=$2 seat=$1 coverage=$4 thread=thread:rev-$1$2, model-x, $3; $SHA, $RURL"
}
input() { jq "$@" "$IN" > "$IN.new" && mv "$IN.new" "$IN"; }

template() { # one fixture that every case copies: item 0007 with one task, and PR 1 with a small change
  mkdir -p "$FAKE/prs" "$R/docs/wip" "$R/docs/specs" "$R/docs/plans" "$R/src" "$R/tests" "$R/.github/workflows"; cd "$R" || exit 1
  git init -q --bare -b main "$T/origin.git"; git init -q -b main .; git remote add origin "$T/origin.git"
  echo '{"kitVersion":"v13","MAIN_BRANCH":"main","REMOTE":"origin","VERIFY_CMD":"true","WORKTREE_SETUP":"","MERGE":"squash","AUTO_MERGE":"small"}' > .ph-orch.json
  echo 'on: pull_request' > .github/workflows/ci.yml; seq_lines 5 > src/app.js; seq_lines 40 > tests/app.test.js; seq_lines 30 > src/shared.js
  printf -- '- **Status:** approved\n- **Autonomy:** e2e\n' > docs/specs/0007-x.md
  printf '## Tasks\n### T1 — x\n- **Stands alone:** yes\n' > docs/plans/0007-x.md
  cat > "$L" <<'EOL'
# WIP Ledger

## Active

| K | Title | Status | Waiting on | Autonomy | PR |
|---|---|---|---|---|---|
| 0007 | x | in-review | review | gated | #1 |

## Done / closed

| K | Title | PR | Merged | Notes |
|---|---|---|---|---|

## Log
<!-- log -->
2026-12-30 0007 planned→dispatched — task-1, thread thread:impl, gpt-6.3-sol, OpenAI; worktree /w
EOL
  git add -A; git commit -qm init; git push -qu origin main
  settings '.kitVersion = "v14" | .AUTO_MERGE = "policy" | .AUTO_MERGE_STAGE = "full" | .MERGE_DEPLOYS = "no"'
  git clone -q "$T/origin.git" "$W"; git -C "$W" switch -qc orch/0007-x; new_pr 1 orch/0007-x; echo "$CI" > "$FAKE/checks"
  change 'seq_lines 100 109 > src/new.js'
  echo '{"key":"0007","kind":"planned","autonomy":"gated","implementer":{"vendor":"OpenAI","thread":"thread:impl"},"reviews":[]}' > "$IN"
  mkdir "$T/template"; cp -a "$R" "$W" "$T/origin.git" "$FAKE" "$IN" "$T/template/"; SHA0="$SHA"
}
fresh() { cd "$T" || exit 1; rm -rf "$R" "$W" "$T/origin.git" "$FAKE"; cp -a "$T/template/." "$T/"; cd "$R" || exit 1; SHA="$SHA0" RID=0; }
approved() { fresh; review a 1 Anthropic; }   # the plain case that may merge
lines() { change "seq_lines 1000 $((999 + $1)) > src/new.js"; }   # PR 1 becomes exactly this size

gate() { O="$("$T/kit/scripts/orch-gate" "$@" 2>"$T/stderr")"; RC=$?; }
check() { gate check 1 --input "$IN"; }
merge() { O="$("$T/kit/scripts/orch-merge" 1 --sha "$SHA" "$@" 2>"$T/stderr")"; RC=$?; }
is() { [ "$RC" = "$1" ] && jq -es "length == 1 and (.[0] | $2)" >/dev/null 2>&1 <<< "$O"; }
want() { if is "$2" "$3"; then ok "$1"; else bad "$1" "rc=$RC $(jq -c '{outcome,by,would,reasons,size,error}' <<< "$O" 2>/dev/null || echo "$O") $(head -c 600 "$T/stderr")"; fi; }
yes() { check; want "$1" 0 '.outcome == "allowed" and .by == "policy" and .reasons == []'; }
no() { check; want "$1" 2 ".outcome == \"$2\" and any(.reasons[]; .code == \"$3\")"; }                    # <name> <decision> <code>
only() { check; want "$1" 2 ".outcome == \"$2\" and (.reasons | map(.code) | unique) == [\"$3\"]"; }        # the same, and for no other reason
events() { jq -c '[.comments[] | select(.body | startswith("<!-- ph-orch:gate-event v1 -->")) | .body | split("```json\n") | last | split("\n```") | first | fromjson]' "$FAKE/prs/${1:-1}.json"; }
happened() { if events "${3:-1}" 2>/dev/null | jq -e "$2" >/dev/null 2>&1; then ok "$1"; else bad "$1" "$(events "${3:-1}" 2>&1)"; fi; }   # <name> <jq test on the list of events> [PR]
record() { jq '[.comments[] | select(.body | startswith("<!-- ph-orch:gate v1 -->"))] | last | .body | split("```json\n") | last | split("\n```") | first | fromjson' "$FAKE/prs/${1:-1}.json"; }
recorded() { if record "${3:-1}" 2>/dev/null | jq -e "$2" >/dev/null 2>&1; then ok "$1"; else bad "$1" "$(record "${3:-1}" 2>&1 | jq -c 'del(.input)' 2>/dev/null)"; fi; }
put_event() { # <n> <jq object>: an event on another PR, for its head unless the object says otherwise
  edit_pr "$1" --argjson n "$1" --arg h "$(git -C "$T/origin.git" rev-parse "refs/pull/$1/head")" "(({v:1, repo:\"o/r\", pr:\$n, sha:\$h, at:\"2026-12-01T00:00:00Z\", mergeCommit:\$h, commit:\$h} + $2) | tojson) as \$r | .comments += [{databaseId:(2000 + (.comments | length)), viewerDidAuthor:true, body:(\"<!-- ph-orch:gate-event v1 -->\n\`\`\`json\n\" + \$r + \"\n\`\`\`\")}]"
}
template

# --- parts
if part reviews-v15; then
  by_writer() { # actual writer, lines, first vendor, optional second vendor
    fresh; lines "$2"
    log "implementer: thread thread:impl, $1"
    input --arg v "$1" '.implementer.vendor = $v | .justification = "One atomic change"'
    gate size 1 --input "$IN"
    want "v15: $1 at $2 lines is sized" 0 ".size.total == $2 and .reviewsNeeded == $((1 + ($2 > 500)))"
    review a 1 "$3"
    if [ -n "${4:-}" ]; then review b 1 "$4"; fi
  }
  by_writer OpenAI 500 Anthropic; yes "v15: Sol ordinary or final first seat"
  by_writer OpenAI 501 Anthropic DeepSeek; yes "v15: Sol with a fresh outside second seat"
  by_writer Anthropic 501 OpenAI DeepSeek; yes "v15: Sonnet or Opus with outside seats"
  by_writer DeepSeek 501 Anthropic OpenAI; yes "v15: DeepSeek with two outside seats"
  by_writer alibaba 501 Anthropic DeepSeek; yes "v15: Qwen with two outside seats"
  mixed() {
    by_writer unknown "$@"
    log "writers: openai and anthropic"
  }
  exact_approval() { input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"Merge PR 1", pr:1, sha:$s}'; }
  mixed 500 DeepSeek
  only "v15: one outside seat still needs human approval for mixed code" human reviewer-vendor
  exact_approval; check; want "v15: mixed approval at the exact head" 0 '.outcome == "allowed" and .by == "human"'
  change 'sed -i "1s/^/moved /" src/new.js'; review a 2 DeepSeek '' approve full
  no "v15: mixed routing and a current review cannot carry approval to a new head" human approval-invalid
  mixed 501 DeepSeek
  log "final assessment: thread thread:assessment, anthropic, sha=$SHA, clear"
  exact_approval; no "v15: human approval and a separate assessment cannot fill the second seat" not-ready reviews-needed
  review b 1 Anthropic; check; want "v15: mixed pair with human approval" 0 '.outcome == "allowed" and .by == "human"'
  change 'sed -i "1s/^/moved /" src/new.js'
  exact_approval; no "v15: an approval of the moved head cannot waive stale reviews" not-ready review-stale
  review a 2 DeepSeek '- [R2a-1] blocker — app — src/new.js:1 — original requirement unmet' changes-requested full
  review b 2 Anthropic '' approve full
  no "v15: neither a current-head approval nor the other seat can waive a blocker" not-ready blocker-open
  # With no separate namespace the review brief falls back to seat a's IDs.
  assessment_id="$(sed -n 's/^Assessment IDs: `\([^\`]*\)`\..*/\1/p' "$KIT/skills/orch-dispatch/SKILL.md")"
  assessment_id="${assessment_id:-R<N>a-<n>}"
  assessment_id="${assessment_id//<N>/1}"; assessment_id="${assessment_id//<n>/1}"
  assessment_collision() {
    fresh; lines 501
    input '.implementer.vendor = "anthropic" | .justification = "One atomic change"'
    log "implementer: thread thread:impl, anthropic"
    review a 1 OpenAI '- [R1a-1] blocker — app — src/new.js:1 — missing check' changes-requested
    review b 1 DeepSeek
    log "final assessment $assessment_id at $SHA: independent issue"
    review a 2 OpenAI
    review b 2 DeepSeek "$1"
    check
    want "$2" 2 '.outcome == "not-ready" and any(.reasons[]; .code == "blocker-open") and (.findings | length == 1 and .[0].id == "1/R1a-1" and .[0].state == "open")'
  }
  assessment_collision "Coverage: $assessment_id is outside this assessment's scope." "v15: prose assessment answers leave the PR blocker open"
  assessment_collision "- [$assessment_id] withdrawn — assessment issue only" "v15: even a review-shaped assessment answer cannot close a PR blocker"
  for size in 500 501; do
    mixed "$size" Anthropic OpenAI
    only "v15: mixed outside outage at $size still needs a human" human reviewer-vendor
    exact_approval; check; want "v15: mixed outage pair at $size with approval" 0 '.outcome == "allowed" and .by == "human"'
  done
  mixed 501 DeepSeek DeepSeek
  only "v15: no shared-vendor consent, two fresh outside sessions" human reviewer-vendor
  exact_approval; check; want "v15: two outside sessions still need the exact-head approval" 0 '.outcome == "allowed" and .by == "human"'
fi
if part settings; then
  . "$T/kit/hooks/lib.sh"
  while IFS= read -r c; do
    got="$(jq -c .after <<< "$c" | ph_gate_settings | jq -Sc .)"; exp="$(jq -Sc '{parsed, invalid}' <<< "$c")"
    if [ "$got" = "$exp" ]; then ok "settings: $(jq -r .name <<< "$c")"; else bad "settings: $(jq -r .name <<< "$c")" "$got"; fi
  done < <(jq -c '.cases[]' "$KIT/tests/fixtures/gate-settings.json")
  if ph_gate_settings <<< '[]' >/dev/null 2>&1; then bad "settings: not an object"; else ok "settings: not an object is an error"; fi
  set +e; cd "$R" || exit 1
  approved; settings '.AUTO_MERGE_STAGE = "on"'; only "settings: an invalid value goes to the human" human config-invalid
  approved; settings '.PROTECTED_PATHS = "src/**"'; only "settings: also one that would only add a limit" human config-invalid
  # the PR can't change its own judge
  fresh; settings '.AUTO_MERGE = "off"'; change 'git fetch -q; git merge -q origin/main; jq ".AUTO_MERGE = \"policy\"" .ph-orch.json > .p; mv .p .ph-orch.json'; review a 1 Anthropic
  no "settings: a PR that edits them is judged by the base branch" human auto-merge-off
  check; want "settings: and the file is protected" 2 'any(.reasons[]; .code == "protected-path" and (.detail | test("ph-orch.json")))'
fi

# Every cell: AUTO_MERGE x autonomy x size x risk. The expected answers are the spec's table, written out again here.
expected() { # <auto> <autonomy> <lines> <risk>
  if [ "$1" = off ] || [ "$4" = high ]; then echo human
  elif [ "$1" = small ] && [ "$3" -gt 250 ]; then echo human
  elif [ "$4" = medium ] && [ "$3" -gt 250 ]; then echo human
  elif [ "$3" -gt 1000 ] && [ "$2" = gated ]; then echo human
  else echo allowed; fi
}
table() { # <auto> <risk>
  local size level exp auto="$1" risk="$2"
  for size in 250 251 500 501 1000 1001; do
      fresh; settings ".AUTO_MERGE = \"$auto\" | .AUTO_MERGE_MAX_LINES = 250"; lines "$size"
      case "$risk" in low) RISK="1 x 2 = 2 — x" ;; medium) RISK="2 x 2 = 4 — x" ;; high) RISK="3 x 2 = 6 — x" ;; esac
      review a 1 Anthropic; [ "$size" -le 500 ] || { review b 1 Google; input '.justification = "one unit"'; }
      for level in gated item e2e; do
        row 0007 "x | in-review | review | $level | #1"; input ".autonomy = \"$level\""; exp="$(expected "$auto" "$level" "$size" "$risk")"
        check; want "table: $auto, $level, $size lines, $risk risk: $exp" "$([ "$exp" = allowed ] && echo 0 || echo 2)" ".outcome == \"$exp\" and .would == \"$exp\" and .size.total == $size and .risk.rating == \"$risk\""
      done
  done
}
for a in off small policy; do for r in low medium high; do if part "table-$a-$r"; then table "$a" "$r"; fi; done; done
RISK="1 x 2 = 2 — a wrong total"

if part reviews; then
  approved; yes "reviews: one approval at the head may merge"
  recorded "reviews: and the record says so" ".v == 1 and .repo == \"o/r\" and .sha == \"$SHA\" and .decision == \"allowed\" and .by == \"policy\" and (has(\"authorised\") or has(\"result\") | not) and .door == \"two-way\" and .risk.rating == \"low\" and .tests == \"targeted\" and .input.key == \"0007\""
  fresh; no "reviews: none" not-ready review-missing
  approved; change 'echo more >> src/new.js'; only "reviews: a new commit makes it stale" not-ready review-stale
  approved; change 'echo more >> src/new.js'; input --arg s "$SHA" '.reviews[0].sha = $s'; log "round=1 seat=a coverage=full thread:rev-a1 Anthropic $SHA $RURL"
  only "reviews: an old review can't be passed off as one of the head" not-ready review-stale
  review a 2 Anthropic; yes "reviews: a delta by a vendor that read it all"
  approved; change 'echo more >> src/new.js'; review a 2 Google; no "reviews: a delta by another vendor" not-ready review-coverage
  fresh; review a 1 Anthropic "" approve delta; no "reviews: a first review that isn't full" not-ready review-coverage
  approved; onmain "sed -i '/rev-a1/d' $L"; only "reviews: one that isn't in the lead's log" not-ready review-unlogged
  approved; onmain "sed -i 's/pullrequestreview-1/pullrequestreview-12/' $L"; only "reviews: a log line with a longer url" not-ready review-unlogged
  approved; input '.reviews[0].url += "9"'; no "reviews: a url that isn't on the PR" not-ready review-not-found
  approved; input '.reviews[0].vendor = "Google"'; only "reviews: another vendor than in the log" not-ready review-unlogged
  # vendors
  fresh; review a 1 OpenAI; only "reviews: the implementer's vendor" human reviewer-vendor
  fresh; review a 1 openai; only "reviews: also in another case" human reviewer-vendor
  fresh; review a 1 Claude; only "reviews: a vendor nobody knows" human reviewer-vendor
  approved; input '.implementer.vendor = "unknown"'; log "thread:impl unknown"; only "reviews: an unknown implementer" human reviewer-vendor
  approved; input '.implementer.thread = "thread:rev-a1"'; log "thread:rev-a1 OpenAI"; only "reviews: the implementer's own session" not-ready reviewer-not-independent
  approved; input 'del(.implementer)'; no "reviews: no implementer" not-ready implementer-missing
  approved; input '.implementer.vendor = "Google"'; only "reviews: an implementer that the log contradicts" not-ready implementer-unlogged
fi
if part reviews-two; then
  big() { fresh; lines 600; input '.justification = "one unit"'; }
  # the log and the input have to agree on what each review was
  for f in "round=1 seat=b coverage=full|round=2 seat=a coverage=delta" "round=1 seat=b|round=2 seat=b" "seat=b|seat=a" "seat=b coverage=full|seat=b coverage=delta" "round=1 seat=b coverage=full|"; do
    big; review a 1 Anthropic; review b 1 Google; onmain "sed -i '/thread:rev-b1/s/${f%|*}/${f#*|}/' $L"; only "reviews: seat b in the input, but the log has '${f#*|}'" not-ready review-unlogged
  done
  big; review a 1 Anthropic; review b 1 Google; log "round=2 seat=a coverage=delta thread:rev-b1 Google $SHA $RURL"; only "reviews: or has both" not-ready review-unlogged
  log "ready, see $RURL"; onmain "sed -i '/round=2 seat=a/d' $L"; yes "reviews: another mention of a review doesn't matter"
  big; review a 1 Anthropic; only "reviews: 600 lines need two" not-ready reviews-needed
  input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"merge it", pr:1, sha:$s}'; only "reviews: and the human can't lift that" not-ready reviews-needed
  review b 1 Google; input 'del(.humanApproval)'; yes "reviews: two vendors may"
  big; review a 1 Anthropic; review b 1 Anthropic; only "reviews: two sessions of one vendor go to the human" human reviewer-vendor
  input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"merge it", pr:1, sha:$s}'; check; want "reviews: who can allow that" 0 '.by == "human"'
  big; review a 1 Anthropic; review b 1 Google; input '.reviews[1].thread = "thread:rev-a1"'; onmain "sed -i '/thread:rev-b1/d' $L"; log "round=1 seat=b coverage=full thread:rev-a1 Google $SHA $RURL"; only "reviews: two seats need two sessions" not-ready reviewer-not-independent
  big; review a 1 Anthropic; review b 1 Google; input 'del(.justification)'; only "reviews: above 500 lines without a justification" human justification-missing
  big; review a 1 Anthropic; review b 1 Google "- [R1b-1] blocker — app — src/new.js:1 — broken" changes-requested; only_b() { check; want "$1" 2 '.outcome == "not-ready" and any(.reasons[]; .code == "review-not-approved")'; }
  only_b "reviews: both have to approve"
  big; review a 1 Anthropic; review b 1 Google; change 'echo x >> src/new.js'; review a 2 Anthropic; only "reviews: and both at the head" not-ready review-stale
  approved; lines 600; input '.justification = "x"'; review a 2 Anthropic; review b 1 Google "" approve delta; no "reviews: a second reviewer of a PR that grew reads all of it" not-ready review-coverage
  # the strictest answer wins
  fresh; review a 1 Anthropic; DOOR="one-way — sends mail" review b 1 Google; only "reviews: the stricter door wins" human risk-high
  fresh; RISK="3 x 2 = 6 — x" review b 1 Google; review a 1 Anthropic; only "reviews: the stricter risk wins, whether it is seat b" human risk-high
  fresh; RISK="3 x 2 = 6 — x" review a 1 Anthropic; review b 1 Google; only "reviews: or seat a" human risk-high
  fresh; PROT="auth" review a 1 Anthropic; review b 1 Google; only "reviews: a protected subsystem" human protected-subsystem
  fresh; review a 1 Anthropic; SCOPE="outside — a new page" review b 1 Google; only "reviews: out of scope" human scope-outside
  # reading it
  approved; echo reviews > "$FAKE/break"; only "reviews: unreadable" not-ready evidence-unreadable
  approved; echo reviews > "$FAKE/cut"; only "reviews: an incomplete list" not-ready evidence-unreadable
  approved; for i in $(seq 120); do edit_pr 1 --arg i "$i" '.reviews += [{url:"u\($i)", state:"COMMENTED", body:"", submittedAt:"2026-01-01T00:00:00Z", commit:null}]'; done
  yes "reviews: more than one page, and empty comments don't matter"
  post "Verdict: changes-requested

- [R1b-1] blocker — app — src/new.js:1 — broken"; only "reviews: a second reviewer's blocker that the lead left out, on the second page" not-ready review-unlisted
fi

if part findings; then
  B="- [R1a-1] blocker — app — src/new.js:1 — it breaks"
  fresh; review a 1 Anthropic "$B"; only "findings: an open blocker" not-ready blocker-open
  fresh; review a 1 Anthropic "$B" changes-requested; change 'echo fix >> src/new.js'; review a 2 Anthropic; only "findings: approving isn't closing" not-ready blocker-open
  fresh; review a 1 Anthropic "$B" changes-requested; change 'echo fix >> src/new.js'; review a 2 Anthropic "- [R1a-1] fixed — tests pass"; yes "findings: fixed by a later review"
  check; want "findings: the record tells how it ended" 0 ".findings == [{id:\"1/R1a-1\", class:\"blocker\", module:\"app\", file:\"src/new.js:1\", text:\"it breaks\", state:\"fixed\", closedBy:\"$RURL\"}]"
  fresh; review a 1 Anthropic "$B" changes-requested; change 'echo fix >> src/new.js'; review a 2 Anthropic "- [R1a-1] withdrawn — not reachable"; yes "findings: withdrawn by a later review"
  fresh; review a 1 Anthropic "$B"$'\n'"- [R1a-1] fixed — already"; no "findings: closed in the review that raised it" not-ready finding-invalid
  fresh; review a 1 Anthropic "- [R1a-1] cleanup — app — src/new.js:1 — an odd file"$'\n'"- [R1a-2] note — app — src/new.js:2 — a name"; yes "findings: cleanup and notes don't block"
  check; want "findings: and cleanup is deferred" 0 '[.findings[] | .state] == ["deferred","open"]'
  fresh; review a 1 Anthropic "- [R1a-9] fixed — yes"; only "findings: a closing for something nobody raised" not-ready finding-invalid
  fresh; review a 1 Anthropic "- [R2b-1] cleanup — app — x:1 — y"; only "findings: an id of another round" not-ready finding-invalid
  fresh; review a 1 Anthropic "" changes-requested; no "findings: changes requested without a blocker" not-ready review-invalid
  for line in "- [R1a-1] blocker: it breaks" "* [R1a-1] blocker — app — x:1 — y" "- **[R1a-1]** blocker — app — x:1 — y" "- [R1a-1] Blocker — app — x:1 — y" "- [R1-1] blocker — app — x:1 — y" "- [R1a-1] critical — app — x:1 — y"; do
    fresh; review a 1 Anthropic "$line"; only "findings: malformed: $line" not-ready review-invalid
  done
  fresh; review a 1 Anthropic "$B" changes-requested; change 'echo fix >> src/new.js'; post "Verdict: approve

- [R1a-1] fixed — says the lead

$(rating)"; review a 2 Anthropic; no "findings: a closing in a review that isn't listed doesn't count" not-ready blocker-open
fi
if part evidence; then
  # what counts, by who said it and what became of it
  state() { edit_pr 1 --arg s "$2" --argjson i "$1" '.reviews[$i].state = $s'; }
  for st in DISMISSED CHANGES_REQUESTED; do approved; check; state 0 $st; gate final 1 --sha "$SHA"; want "evidence: an approval that is $st doesn't count" 2 '.outcome == "not-ready" and [.reasons[].code] == ["review-not-approved"]'; done
  approved; state 0 APPROVED; yes "evidence: one that GitHub shows as approved does"
  B="- [R1a-1] blocker — app — src/new.js:1 — it breaks"; by_impl() { onmain "sed -i 's/thread:rev-$1/thread:impl/' $L"; input --arg t "thread:rev-$1" '(.reviews[] | select(.thread == $t)).thread = "thread:impl"'; }
  fresh; review a 1 Anthropic "$B" changes-requested; state 0 DISMISSED; review a 2 Anthropic; only "evidence: a dismissed review's blocker stays open" not-ready blocker-open
  fresh; review a 1 Anthropic "$B" changes-requested; review a 2 Anthropic "- [R1a-1] fixed — yes"; by_impl a2; review a 3 Anthropic; only "evidence: the implementer can't close a blocker" not-ready blocker-open
  review a 4 Anthropic "- [R1a-1] fixed — checked"; yes "evidence: a reviewer can"
  fresh; review a 1 Anthropic "$B" changes-requested; review a 2 Anthropic "- [R1a-1] fixed — yes"; state 1 DISMISSED; review a 3 Anthropic; only "evidence: nor can a dismissed review" not-ready blocker-open
  # recovering
  original() { fresh; post "$1"; O1="$RURL"; }
  original "Verdict: changes-requested

- [R1b-1] blocker — app — src/new.js:1 — it breaks
- [R1b-2] cleanup: a name"
  review a 1 Anthropic "Recovers: $O1"; no "evidence: a bare recovery doesn't lose a blocker" not-ready recovery-invalid
  review a 2 Anthropic "Recovers: $O1"$'\n'"- [R2a-1] note — app — x:1 — y"$'\n'"- [R2a-2] cleanup — app — x:1 — y"; no "evidence: nor one that lists it as something else" not-ready recovery-invalid
  review a 3 Anthropic "Recovers: $O1"$'\n'"- [R3a-1] blocker — app — x:1 — y"$'\n'"- [R3a-1] fixed — checked"; no "evidence: nor one that lists too few" not-ready recovery-invalid
  review a 4 Anthropic "- [R4a-1] cleanup — app — x:1 — mine"$'\n'"Recovers: $O1"$'\n'"- [R4a-2] blocker — app — x:1 — y"$'\n'"- [R4a-2] fixed — checked"; no "evidence: nor by counting its own findings" not-ready recovery-invalid
  review a 5 Anthropic "Recovers: $O1"$'\n'"- [R5a-1] blocker — app — x:1 — y"$'\n'"- [R5a-1] fixed — checked"$'\n'"- [R5a-2] note — app — x:1 — y"; by_impl a5; review a 6 Anthropic; no "evidence: nor by the implementer" not-ready recovery-invalid
  review a 7 Anthropic "Recovers: $O1"$'\n'"- [R7a-1] blocker — app — x:1 — y"$'\n'"- [R7a-1] fixed — checked"$'\n'"- [R7a-2] note — app — x:1 — y"$'\n'"- [R5a-1] withdrawn — it was the same one"; yes "evidence: one that lists them all does"
  original $'Two things.\n1. **Blocker**: it breaks\n2. Cleanup: a name'; review a 1 Anthropic "Recovers: $O1"$'\n'"- [R1a-1] note — app — x:1 — y"$'\n'"- [R1a-2] note — app — x:1 — y"; no "evidence: a blocker without an id is recognised too" not-ready recovery-invalid
  # lists from GitHub
  P=.data.repository.pullRequest
  approved; for i in $(seq 99); do edit_pr 1 --arg i "$i" '.reviews += [{url:"u\($i)", state:"COMMENTED", body:"", submittedAt:"2026-01-01T00:00:00Z", commit:null}]'; done; post "Verdict: changes-requested

- [R1b-1] blocker — app — x:1 — y"
  echo ".[1]$P.reviews.nodes[0] = .[0]$P.reviews.nodes[0]" > "$FAKE/edit-reviews"; only "evidence: 101 reviews of which one is there twice" not-ready evidence-unreadable
  echo ".[1]$P.reviews.totalCount = 100" > "$FAKE/edit-reviews"; only "evidence: pages that count differently" not-ready evidence-unreadable
  approved; edit_pr 1 '.threads = [{isResolved:true}] | .comments = [{databaseId:1, viewerDidAuthor:false, body:"hi"}]'
  gone() { echo "$2" > "$FAKE/edit-$1"; only "evidence: $1 with ${2##*.data.repository.}" not-ready evidence-unreadable; rm "$FAKE/edit-$1"; }
  for f in id url state body submittedAt commit; do gone reviews "del(.[0]$P.reviews.nodes[0].$f)"; done; gone reviews ".[0]$P.reviews.nodes[0].state = \"OTHER\""; gone reviews ".[0]$P.reviews.nodes[0].body = null"
  gone threads "del(.[0]$P.reviewThreads.nodes[0].isResolved)"; gone threads "del(.[0]$P.reviewThreads.totalCount)"; gone threads "del(.[0]$P.reviewThreads.pageInfo)"
  for f in databaseId body viewerDidAuthor; do gone comments "del(.[0]$P.comments.nodes[0].$f)"; gone prs "del(.[0].data.repository.pullRequests.nodes[0].comments.nodes[0].$f)"; done
  for f in number state headRefName headRefOid mergedAt body mergeCommit comments; do gone prs "del(.[0].data.repository.pullRequests.nodes[0].$f)"; done
  yes "evidence: and with all of it, it may merge"
fi
if part findings-prose; then
  approved; post "This looks wrong to me in several places."; only "findings: a prose review can't be read" not-ready review-unparsed
  P="$RURL"; review a 2 Anthropic "Recovers: $P
- [R2a-1] blocker — app — src/new.js:3 — several places
- [R2a-1] fixed — not so at the head"; yes "findings: until a later review recovers it"
  approved; post "Wrong in several places."; P="$RURL"; review a 2 Anthropic "Recovers: $P
- [R2a-1] blocker — app — src/new.js:3 — several places" changes-requested; no "findings: its open blocker still counts" not-ready blocker-open
  approved; post "Wrong."; P="$RURL"; edit_pr 1 '.threads = [{isResolved:false}]'; review a 2 Anthropic "Recovers: $P"; only "findings: and so do its unresolved threads" not-ready threads-unresolved
  approved; post "Verdict: changes-requested

- [R1b-1] blocker — app — x:1 — y"; P="$RURL"; review a 2 Anthropic "Recovers: $P"; no "findings: a review that can be read can't be recovered away" not-ready recovery-invalid
  approved; edit_pr 1 '.reviews += [{url:"u", state:"CHANGES_REQUESTED", body:"", submittedAt:"2026-12-01T00:00:00Z", commit:null}]'; only "findings: an empty request for changes" not-ready review-unparsed
  approved; edit_pr 1 '.threads = [range(130) | {isResolved:(. != 120)}]'; only "findings: an unresolved thread on the second page" not-ready threads-unresolved
  approved; edit_pr 1 '.threads = [{isResolved:true}]'; echo threads > "$FAKE/cut"; only "findings: an incomplete list of threads" not-ready evidence-unreadable
  # a review from before v14: a verdict, and numbered prose
  V13="Verdict: changes-requested

1. src/new.js:3 crashes on an empty list. Return early.
2. The helper duplicates src/shared.js.

**Coverage**: the whole diff"
  v13() { fresh; post "$V13"; P="$RURL"; change 'echo fix >> src/new.js'; }
  v13; review a 1 Anthropic; only "findings: a v13 review that requests changes blocks" not-ready review-unparsed
  input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"merge it", pr:1, sha:$s}'; no "findings: also with the human's approval" not-ready review-unparsed
  fresh; post "$V13"; listed a 1 Anthropic full; no "findings: listed, it is no approval either" not-ready review-not-approved
  check; want "findings: and the gate says to recover it" 2 'any(.reasons[]; .code == "review-invalid" and (.detail | test("recovered")))'
  v13; review a 1 Anthropic "Recovers: $P"; no "findings: a bare recovery of it doesn't lose its findings" not-ready recovery-invalid
  v13; review a 1 Anthropic "Recovers: $P
- [R1a-1] blocker — app — src/new.js:3 — crashes on an empty list
- [R1a-2] cleanup — app — src/new.js:9 — a duplicate helper" changes-requested; no "findings: recovered, its open blocker still blocks" not-ready blocker-open
  review a 2 Anthropic "- [R1a-1] fixed — returns early"; yes "findings: until a later review closes it"
  v13; review a 1 Anthropic "Recovers: $P
- [R1a-1] blocker — app — src/new.js:3 — crashes on an empty list
- [R1a-1] fixed — returns early at this head
- [R1a-2] cleanup — app — src/new.js:9 — a duplicate helper"; yes "findings: or it is recovered with its fix in one review"
  check; merge; want "findings: and then it merges" 0 '.outcome == "merged" and .evidence.gate.by == "policy"'
  # from v14 on, such a review only repeats a blocker that is still open. In the input it stays readable
  approved; review a 2 Anthropic "- [R2a-1] blocker — app — x:1 — y" changes-requested; review a 3 Anthropic "" changes-requested; check; want "findings: a round that only repeats an open blocker needs no recovery" 2 '.outcome == "not-ready" and ([.reasons[].code] | unique) == ["blocker-open","review-not-approved"]'
  review a 4 Anthropic "- [R2a-1] fixed — yes"; yes "findings: and the next one closes it"
  # the example that reviewers copy
  sed -n '/<!-- example:begin -->/,/<!-- example:end -->/p' "$KIT/skills/orch-review/SKILL.md" | sed '1d;$d' > "$T/example"
  if [ -s "$T/example" ]; then
    fresh; review a 1 Anthropic "- [R1a-1] blocker — export — src/export/csv.ts:40 — commas shift the columns" changes-requested; change 'echo fix >> src/new.js'
    post "$(cat "$T/example")"; listed a 2 Anthropic delta; yes "findings: the example review in orch-review is read as written"
    check; want "findings: with its finding and rating" 0 '.findings[1].class == "cleanup" and .findings[1].state == "deferred" and .risk.score == 2 and .scope == "inside" and .protected == "none"'
  else skip "findings: the example review in orch-review"; fi
fi

if part limits; then
  one() { fresh; "$@"; }   # an override of one rating line for one review
  fresh; DOOR="one-way — deletes rows" review a 1 Anthropic; only "limits: one-way" human risk-high
  fresh; RISK="1 x 3 = 3 — data loss" review a 1 Anthropic; only "limits: impact 3 at score 3" human risk-high
  fresh; RISK="3 x 1 = 3 — odd colour" review a 1 Anthropic; check; want "limits: chance 3 at impact 1 is medium" 0 '.risk.rating == "medium"'
  for bad in "2 x 2 = 2 — wrong sum" "4 x 1 = 4 — no such chance" "low" "1 x 2 = 2"; do fresh; RISK="$bad" review a 1 Anthropic; only "limits: malformed risk: $bad" human rating-missing; done
  fresh; DOOR="maybe" review a 1 Anthropic; only "limits: malformed door" human rating-missing
  fresh; post "Verdict: approve"; listed a 1 Anthropic full; no "limits: no rating at all" human rating-missing
  fresh; review a 1 Anthropic "Risk: 1 x 1 = 1 — another"; only "limits: two risk lines" human rating-missing
  fresh; TESTS="not enough — none" review a 1 Anthropic; only "limits: not enough tests" human tests-not-relevant
  fresh; TESTS="relevant" review a 1 Anthropic; only "limits: tests that aren't named" human tests-not-relevant
  fresh; TESTS="relevant — npm test" review a 1 Anthropic; yes "limits: relevant tests are enough for a small PR"
  fresh; lines 251; TESTS="relevant — npm test" review a 1 Anthropic; only "limits: but not for 251 lines" human tests-not-targeted
  fresh; settings '.AUTO_MERGE = "small" | .AUTO_MERGE_MAX_LINES = "20"'; lines 20; review a 1 Anthropic; yes "limits: AUTO_MERGE_MAX_LINES is allowed up to its value"
  lines 21; review a 2 Anthropic; only "limits: and not above it" human size-limit
  fresh; settings 'del(.AUTO_MERGE)'; review a 1 Anthropic; only "limits: no AUTO_MERGE" human auto-merge-off
fi
if part limits-stages; then
  approved; settings 'del(.AUTO_MERGE_STAGE)'; check; want "limits: no stage means shadow, which tells what it would do" 2 '.outcome == "human" and .would == "allowed" and [.reasons[].code] == ["stage-shadow"]'
  approved; settings '.AUTO_MERGE_STAGE = "first"'; yes "limits: stage first, small and low"
  fresh; settings '.AUTO_MERGE_STAGE = "first"'; lines 251; review a 1 Anthropic; check; want "limits: stage first, 251 lines" 2 '.outcome == "human" and .would == "allowed" and [.reasons[].code] == ["stage-first"]'
  fresh; settings '.AUTO_MERGE_STAGE = "first"'; RISK="2 x 2 = 4 — x" review a 1 Anthropic; only "limits: stage first, medium risk" human stage-first
  approved; settings '.AUTO_MERGE_STAGE = "first" | .MERGE_DEPLOYS = "yes"'; only "limits: stage first, where merges deploy" human stage-first
  # the kit's own cap, over every repo's stage
  G="$T/kit/scripts/orch-gate"; cp "$G" "$T/shipped"
  if [ "$(head -n 60 "$G" | grep -c '^MAX_STAGE=full$')" = 1 ]; then ok "cap: shipped as full, in one line near the top"; else bad "cap: shipped as full, in one line near the top" "$(grep -n MAX_STAGE "$G")"; fi
  cap() { sed "s/^MAX_STAGE=full\$/$1/" "$T/shipped" > "$G"; }
  capped() { approved; settings ".AUTO_MERGE_STAGE = \"$1\""; }
  for v in full first; do cap "MAX_STAGE=$v"; capped full; yes "cap: $v lets a small low-risk PR merge"; capped shadow; only "cap: $v doesn't raise a repo's shadow" human stage-shadow; done
  for v in full first; do
    cap "MAX_STAGE=$v"; fresh; lines 251; review a 1 Anthropic
    if [ "$v" = full ]; then yes "cap: full leaves stage full alone"; settings '.AUTO_MERGE_STAGE = "first"'; only "cap: and stage first" human stage-first; else only "cap: first holds stage full to first" human stage-first; fi
  done
  while IFS='|' read -r name line; do
    cap "$line"; for s in full first; do capped "$s"; check; want "cap: $name sends stage $s to the human" 2 '.outcome == "human" and .would == "allowed" and [.reasons[].code] == ["stage-shadow"] and (.reasons[0].detail | test("MAX_STAGE"))'; done
  done <<< $'shadow|MAX_STAGE=shadow\nempty|MAX_STAGE=\nmissing|\nunknown|MAX_STAGE=on\nanother case|MAX_STAGE=Full'
  cap MAX_STAGE=shadow; capped full; input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"yes", pr:1, sha:$s}'; check; want "cap: the human can still approve" 0 '.by == "human"'
  cp "$T/shipped" "$G"; approved; check; cap MAX_STAGE=shadow; gate final 1 --sha "$SHA"; want "cap: it holds for a PR that was allowed before" 2 '.outcome == "human" and .authorised == null'
  cp "$T/shipped" "$G"
  # deploys
  approved; settings 'del(.MERGE_DEPLOYS)'; only "limits: nobody said whether a merge deploys" human deploys-unknown
  approved; settings '.MERGE_DEPLOYS = "yes"'; yes "limits: a deploy, small and low"
  fresh; settings '.MERGE_DEPLOYS = "yes"'; lines 251; review a 1 Anthropic; only "limits: a deploy, 251 lines" human deploys
  fresh; settings '.MERGE_DEPLOYS = "yes"'; RISK="2 x 2 = 4 — x" review a 1 Anthropic; only "limits: a deploy, medium risk" human deploys
  # checks
  approved; echo '[{"name":"test","bucket":"fail","link":"l","workflow":"CI"}]' > "$FAKE/checks"; only "limits: a failed check" not-ready checks-failed
  approved; echo '[{"name":"test","bucket":"pending","link":"l","workflow":"CI"}]' > "$FAKE/checks"; only "limits: a pending check" not-ready checks-pending
  settings '.AUTO_MERGE = "off"'; check; want "limits: a limit is told while checks are outstanding" 2 '.outcome == "human" and [.reasons[].code] == ["auto-merge-off","checks-pending"]'
  approved; : > "$FAKE/checks"; only "limits: checks that haven't started" not-ready checks-pending
  approved; settings '.REQUIRED_CHECKS = ["test","lint"]'; only "limits: a required check nobody reported" not-ready checks-pending
  approved; echo '[{"name":"lint","bucket":"pass","link":"l","workflow":"CI"}]' > "$FAKE/checks"; only "limits: only a lint check" human tests-lint-only
  for n in "frontend / lint" "ci / ESLint (18)" "web-lint" "Type check" "a / b / prettier"; do jq -n --arg n "$n" '[{name:$n, bucket:"pass", link:"l", workflow:"CI"}]' > "$FAKE/checks"; only "limits: only $n" human tests-lint-only; done
  settings '.VERIFY_CONFIRMED = "true"'; only "limits: whatever VERIFY_CMD is confirmed" human tests-lint-only
  settings '.REQUIRED_CHECKS = []'; yes "limits: unless the human also said that no check is required"
  approved   # without the settings above, under which a lint-only name passes as well
  for n in "lint / unit" "lint and test" "latest / build"; do jq -n --arg n "$n" '[{name:$n, bucket:"pass", link:"l", workflow:"CI"}]' > "$FAKE/checks"; yes "limits: $n is more than lint"; done
  approved; onmain 'git rm -rq .github'; : > "$FAKE/checks"; no "limits: a repo without CI" human no-ci
  approved; settings '.REQUIRED_CHECKS = []'; : > "$FAKE/checks"; only "limits: no CI required, but the verify command isn't confirmed" human verify-unconfirmed
  settings '.VERIFY_CONFIRMED = "true"'; yes "limits: until it is"
  settings '.VERIFY_CMD = "true || true"'; only "limits: and changing it cancels that" human verify-unconfirmed
  approved; echo '{}' > "$FAKE/checks"; only "limits: checks that make no sense" not-ready evidence-unreadable
fi

if part size; then
  size() { fresh; change "$1"; review a 1 Anthropic; check; want "$2" "$RC" ".size | $3"; }
  size 'sed -i 1,10d tests/app.test.js; seq_lines 900 929 >> tests/app.test.js' "size: deleted test lines count, added ones don't" '.counted == 20 and .excluded.testsAdded == 30'
  size 'seq_lines 500 > docs/guide.md; seq_lines 7 > README.md' "size: docs don't count" '.counted == 10 and .excluded.docs == 507'
  size 'mkdir -p src/__snapshots__ src/generated; seq_lines 60 > src/__snapshots__/a.snap; seq_lines 70 > src/generated/api.ts; seq_lines 80 > yarn.lock' "size: nor do snapshots, generated files and lockfiles" '.counted == 10 and .excluded.snapshots == 60 and .excluded.generated == 70 and .excluded.lockfiles == 80'
  size 'git mv src/shared.js src/moved.js' "size: a plain move is no change" '.counted == 10'
  size 'git mv src/shared.js tests/shared.js' "size: code moved into the tests is deleted code" '.counted == 40 and .excluded.testsAdded == 30'
  size 'printf "a b" > "src/a	b \"q\".js"' "size: an odd file name" '.counted == 11'
  fresh; change 'printf "\0\1" > src/blob.bin'; review a 1 Anthropic; only "size: a file without readable lines" human size-unknown
  fresh; change 'printf "\0\1" > src/logo.png'; review a 1 Anthropic; yes "size: an image is fine"
fi
if part protected; then
  prot() { fresh; change "$1"; review a 1 Anthropic; check; want "protected: $2" 2 ".outcome == \"human\" and any(.reasons[]; .code == \"protected-path\" and (.detail | contains(\"$2\")))"; }
  for f in .github/workflows/x.yml db/migrations/1.py schema.sql .env.local config/secrets.ts Dockerfile api.Dockerfile docker-compose.yml deploy/run.sh infra/main.tf vercel.json src/auth/x.ts src/authMiddleware.ts src/useAuth.ts lib/payments.ts src/stripe-client.js package.json apps/web/package.json requirements-dev.txt yarn.lock go.mod AGENTS.md docs/LEAD.md .ph-orch.json; do
    prot "mkdir -p '$(dirname "$f")'; echo '{}' > '$f'" "$f"
  done
  fresh; onmain 'mkdir -p src/auth; seq_lines 30 > src/auth/token.js'; change 'git fetch -q; git merge -q origin/main; git mv src/auth/token.js src/helper.js'; review a 1 Anthropic
  only "protected: a rename out of a protected path" human protected-path
  fresh; change 'mkdir -p src/x; echo 1 > src/author.ts; echo 1 > src/x/authored.js; echo 1 > src/capitalise.js'; review a 1 Anthropic; yes "protected: names that only look like one"
fi
if part protected-globs; then
  glob() { fresh; settings ".PROTECTED_PATHS = [\"$1\"]"; change "mkdir -p '$(dirname "$2")'; echo 1 > '$2'"; review a 1 Anthropic; if [ "$3" = in ]; then only "protected: $1 covers $2" human protected-path; else yes "protected: $1 doesn't cover $2"; fi; }
  glob "lib/**" lib/a/b.js in; glob lib lib/a/b.js in; glob "lib/*.js" lib/a/b.js out; glob "*.rs" lib/a/b.rs in; glob "**/core/*" core/x.js in; glob "lib/*.{js,ts}" lib/x.ts in; glob "lib/*.[jt]s" lib/x.js in; glob "app/[id]/*" "app/[id]/x.js" in; glob "lib/a.js" lib/abjs out
  fresh; git -C "$W" update-index --add --cacheinfo "160000,$SHA,vendor/lib"; (cd "$W" && git commit -qm sub && git push -qf origin HEAD:refs/heads/orch/0007-x HEAD:refs/pull/1/head); SHA="$(git -C "$W" rev-parse HEAD)"; review a 1 Anthropic
  no "protected: a submodule" human protected-path
fi
if part size; then
  # the command
  fresh; lines 501; gate size 1 --input "$IN"; want "size: the command tells how many reviews are needed" 0 '.outcome == "sized" and .size.total == 501 and .size.band == "501-1000" and .reviewsNeeded == 2'
  if grep -q '^api -X' "$FAKE/calls"; then bad "size: it writes nothing"; else ok "size: it writes nothing"; fi
  git -C "$R" fetch -q origin orch/0007-x:pr; gate size --base origin/main --head pr --input "$IN"; want "size: before there is a PR" 0 '.size.counted == 501'
  gate size 1; want "size: it needs an input" 1 '.outcome == "error"'
  # evidence that is cut off
  approved; echo prs > "$FAKE/break"; only "size: the other PRs can't be read" not-ready evidence-unreadable
  approved; echo prs > "$FAKE/cut"; only "size: or are incomplete" not-ready evidence-unreadable
fi

if part related; then
  quick() { # PR 1 is a quick item, and 0008 was one too, merged as PR 8
    fresh; row 0007 "[quick] x | in-review | review | gated | #1"; input '.kind = "quick"'
    other 8 orch/0008-y "$1"; onmain "sed -i 's/^|---|---|---|---|---|\$/&\n| 0008 | [quick] y | #8 | 2026-12-29 | |/' $L"
  }
  quick 'seq_lines 700 899 >> src/shared.js'; change 'git fetch -q; git merge -q origin/main; sed -i "s/^line 1\$/x/" src/shared.js; seq_lines 1000 1099 > src/new.js'; review a 1 Anthropic
  check; want "related: two quick PRs on one file are sized together" 0 '.size.counted == 102 and .size.total == 302 and .size.band == "251-500" and .size.related == [{pr:8, lines:200, why:"quick"}]'
  settings '.AUTO_MERGE = "small" | .AUTO_MERGE_MAX_LINES = 250'; only "related: and hit the limit together" human size-limit
  U="$RURL"; input --arg u "$U" '.unrelated = [{pr:8, url:$u}]'; no "related: unrelated only if the review says so" not-ready unrelated-invalid
  review a 2 Anthropic "Unrelated: #8 — another feature"; input --arg u "$RURL" '.unrelated[0].url = $u'; check; want "related: a reviewer can exclude one" 0 '.size.total == 102 and .size.related == [] and (.size.unrelated | length == 1 and .[0].pr == 8 and .[0].reason == "another feature")'
  input '.unrelated[0].reason = "same feature"'; check; recorded "related: with the reviewer's reason and not the lead's" '.input.unrelated[0] == {pr:8, url:.size.unrelated[0].url} and .size.unrelated[0].reason == "another feature"'
  onmain "sed -i 's/thread:rev-a2/thread:impl/' $L"; input '.reviews[1].thread = "thread:impl"'; no "related: the implementer can't exclude one" not-ready unrelated-invalid
  # an exclusion holds for one head. PR 1 goes on to change a line that PR 8 brought in
  quick 'seq_lines 700 899 >> src/shared.js'; change 'git fetch -q; git merge -q origin/main; sed -i "s/^line 1\$/x/" src/shared.js'; review a 1 Anthropic "Unrelated: #8 — another feature"; input --arg u "$RURL" '.unrelated = [{pr:8, url:$u}]'
  settings '.AUTO_MERGE = "small" | .AUTO_MERGE_MAX_LINES = 100'; yes "related: excluded at this head"; gate size 1 --input "$IN"; want "related: also by size" 0 '.size.total == 12 and .size.related == []'
  change 'sed -i "s/^line 800\$/x/" src/shared.js'; gate size 1 --input "$IN"; want "related: after a new commit, size counts it again, so the reviewer sees it" 0 '.size.total == 214 and .size.related[0].pr == 8'
  review a 2 Anthropic; no "related: and an approval that doesn't repeat the line doesn't exclude it" not-ready unrelated-invalid
  input 'del(.unrelated)'; only "related: without the old entry its lines count" human size-limit
  review a 3 Anthropic "Unrelated: #8 — still another feature"; input --arg u "$RURL" '.unrelated = [{pr:8, url:$u}]'; yes "related: until an approval of the new head repeats it"
  review a 4 Anthropic "Unrelated: #8 — x"$'\n'"- [R4a-1] blocker — app — x:1 — y" changes-requested; input --arg u "$RURL" '.unrelated[0].url = $u'; no "related: a review that requests changes can't exclude one" not-ready unrelated-invalid
  quick 'seq_lines 700 1300 >> src/shared.js'; change 'git fetch -q; git merge -q origin/main; echo x >> src/shared.js'; review a 1 Anthropic; input '.justification = "x"'; only "related: 611 lines need two reviews" not-ready reviews-needed
  edit_pr 8 '.mergeCommit = null'; only "related: also if GitHub doesn't say what was merged" not-ready evidence-unreadable
  quick 'seq_lines 700 899 >> src/shared.js'; onmain "sed -i '/^| 0008 /d' $L"; change 'git fetch -q; git merge -q origin/main; echo x >> src/shared.js'; review a 1 Anthropic; check; want "related: a PR that nothing calls quick" 0 '.size.total == 11'
  edit_pr 8 '.comments = [{databaseId:1, viewerDidAuthor:true, body:"<!-- ph-orch:gate v1 -->\nbroken"}]'; check; want "related: unless its record can't be read, as it may be" 0 '.size.total == 211'
  quick 'seq_lines 700 899 >> src/shared.js'; review a 1 Anthropic; check; want "related: not without a file in common" 0 '.size.total == 10'
  quick 'seq_lines 900 >> tests/app.test.js; sed -i 1,20d tests/app.test.js'; change 'echo x >> tests/app.test.js'; review a 1 Anthropic; check; want "related: a test file in common doesn't count" 0 '.size.total == 10'
  quick 'seq_lines 700 899 >> src/shared.js'; edit_pr 8 '.mergedAt = (now - 8 * 86400 | todate)'; change 'git fetch -q; git merge -q origin/main; echo x >> src/shared.js'; review a 1 Anthropic; check; want "related: nor one merged 8 days ago" 0 '.size.total == 11'

fi
if part related-group; then   # tasks that only work together
  plan() { onmain "printf '## Tasks\n### T1 — x\n$1\n### T2 — y\n$2\n### T3 — z\n$3\n' > docs/plans/0007-x.md; sed -i 's/^| 0007 |.*/| 0007-t1 | x | in-review | review | gated | #1 |\n| 0007-t2 | y | dispatched | child | gated | #2 |/; s/0007 planned/0007-t1 planned/' $L"; input '.key = "0007-t1"'; }
  A='- **Stands alone:** yes' N2='- **Stands alone:** no, with T2' N1='- **Stands alone:** no, with T1'
  rv() { post "Verdict: approve

$(rating)"; jq --arg sha "$SHA" --arg u "$RURL" --arg s "$1" --arg v "$2" '.reviews += [{round:1, seat:$s, thread:"thread:rev-\($s)1", vendor:$v, sha:$sha, url:$u, coverage:"full"}]' "$IN" > "$IN.new" && mv "$IN.new" "$IN"; log "round=1 seat=$1 coverage=full thread:rev-${1}1 $2 $SHA $RURL" 0007-t1; }
  fresh; other 2 orch/0007-t2-y 'seq_lines 300 > src/y.js' open; plan "$A" "$A" "$A"; rv a Anthropic; yes "related: tasks that stand alone are sized alone"
  for way in "$N2|$A" "$A|$N1"; do
    fresh; other 2 orch/0007-t2-y 'seq_lines 300 > src/y.js' open; plan "${way%|*}" "${way#*|}" "$A"; rv a Anthropic; only "related: a sibling left out of the group (${way##*:\*\*})" not-ready group-incomplete
    input '.group = [{task:"T2", pr:2}]'; check; want "related: and with it, the total counts" 0 '.size.total == 310 and .size.related == [{pr:2, task:"T2", lines:300, why:"group"}]'
  done
  input '.group = [{task:"T2", pr:1}]'; only "related: a sibling with this PR's own number" not-ready group-mismatch
  input '.group = [{task:"T2", pr:2}, {task:"T3", pr:2}]'; only "related: two siblings with one PR" not-ready group-mismatch
  input '.group = [{task:"T2", pr:2}]'; row 0007-t2 "y | dispatched | child | gated |"; only "related: a sibling's PR that the ledger doesn't name" not-ready group-mismatch
  row 0007-t2 "y | dispatched | child | gated | #2"; yes "related: until it does"
  input '.group = [{task:"0007-t2", pr:null, lines:5}]'; only "related: a sibling that does have a PR" not-ready group-mismatch
  fresh; plan "$N2" "$A" "$A"; onmain "sed -i '/^| 0007-t2/d' $L"; rv a Anthropic; input '.group = [{task:"T2", pr:1, lines:600}]'; only "related: this PR's own number for a sibling without a PR" not-ready group-mismatch
  input '.group[0].pr = null'; no "related: the estimate counts instead" not-ready reviews-needed
  fresh; plan "$N2" "$A" "- **Stands alone:** no, with T2"; onmain "sed -i '/^| 0007-t2/d' $L"; rv a Anthropic; input '.group = [{task:"T2", pr:null, lines:90}]'; check; want "related: the group is followed further" 2 'any(.reasons[]; .code == "group-incomplete" and (.detail | contains("T3")))'
  input '.group += [{task:"T3", pr:null}]'; only "related: a sibling of unknown size" human size-unknown
  input '.group[1].lines = 40'; check; want "related: estimates add up" 0 '.size.total == 140'
  fresh; plan "$A" "" "$A"; onmain "sed -i '/^| 0007-t2/d' $L"; rv a Anthropic; only "related: a plan that doesn't say" human size-unknown
  fresh; onmain "printf '## Tasks\n### T1 — x\n$A\n### T2 — y\n$A\n' > docs/plans/0007-x.md"; review a 1 Anthropic; only "related: a part of an item under the item's key" not-ready plan-task
  edit_pr 1 '.branch = "orch/0007-int"'; yes "related: the integration branch holds the whole item"
fi
if part related; then   # a PR that was split
  fresh; other 5 orch/0007-old 'seq_lines 700 > src/old.js' open; edit_pr 5 '.state = "CLOSED"'; review a 1 Anthropic; input '.splitFrom = 5'
  check; want "related: a part has the size of what it was split from" 2 'any(.reasons[]; .code == "reviews-needed") and .size.total == 700'
  input '.splitFrom = 1'; only "related: a PR can't be split from itself" not-ready ledger-mismatch
  input '.splitFrom = "orch/0007-gone"'; only "related: a split from a branch that is gone" human size-unknown
  input '.splitFrom = "orch/0007-old"'; check; want "related: or from one that is there" 2 '.size.total == 700'
fi

if part kinds; then
  approved; onmain "rm docs/specs/0007-x.md"; only "kinds: planned without a spec" not-ready spec-missing
  approved; onmain "sed -i 's/approved/draft/' docs/specs/0007-x.md"; only "kinds: without an approved one" not-ready spec-unapproved
  approved; onmain "rm docs/plans/0007-x.md"; only "kinds: without a plan" not-ready plan-task
  approved; onmain "sed -i '/^| 0007 /d' $L"; only "kinds: without a ledger row" not-ready ledger-row
  approved; row 0007 "x | in-review | review | gated | #2"; only "kinds: a row that names another PR" not-ready ledger-mismatch
  approved; input '.kind = "quick"'; no "kinds: quick, but the row says planned" not-ready ledger-mismatch
  approved; input '.autonomy = "item"'; only "kinds: more autonomy than the row has" not-ready autonomy-mismatch
  approved; row 0007 "x | in-review | review | e2e | #1"; input '.autonomy = "item"'; check; want "kinds: less than allowed is fine" 0 '.outcome == "allowed"'
  onmain "sed -i 's/e2e/gated/' docs/specs/0007-x.md"; only "kinds: the spec's level counts too" not-ready autonomy-mismatch
  quick() { fresh; row 0007 "[quick] x | in-review | review | gated | #1"; onmain "rm -r docs/specs docs/plans"; input '.kind = "quick"'; }
  quick; review a 1 Anthropic; yes "kinds: quick needs no spec or plan"
  input '.autonomy = "item"'; only "kinds: and is always gated" not-ready autonomy-mismatch
  quick; row 0007 "[quick] x | in-review | review | e2e | #1"; lines 1001; input '.justification = "x"'; review a 1 Anthropic; review b 1 Google; only "kinds: whatever its row says" human size-limit
  adopt() { fresh; row 0007 "[pr] x | in-review | review | gated | #1"; onmain "rm -r docs/specs docs/plans"; input '.kind = "adopted" | .implementer = {vendor:"unknown"}'; }
  adopt; review a 1 Anthropic; only "kinds: an adopted PR by someone unknown goes to the human" human reviewer-vendor
  adopt; input '.implementer = {vendor:"OpenAI", thread:"t"}'; post "I don't like the names."; P="$RURL"; review a 1 Anthropic "Recovers: $P
- [R1a-1] note — app — src/new.js:1 — names"; yes "kinds: an adopted PR with a recovered prose review"
  for f in 'del(.key)' '.key = "7"' '.kind = "x"' 'del(.autonomy)' '.reviews[0].sha = "abc"' '.reviews += .reviews' '.group = [{task:"T2"}]' '.group = {}' '.unrelated = [{pr:3}]' '.splitFrom = -1' '.humanApproval = "yes"' '.reviews[0].seat = "c"'; do
    approved; input "$f"; check; want "kinds: malformed input: $f" 2 '.outcome == "not-ready" and .reasons[0].code == "input-invalid" and .recorded == false'
  done
  approved; echo '{' > "$IN"; only "kinds: input that isn't JSON" not-ready input-invalid
  approved; edit_pr 1 '.base = "orch/0007-int"'; check; want "kinds: not for other bases" 2 '.outcome == "refused"'
  approved; echo comments > "$FAKE/break"; only "kinds: comments that can't be read" not-ready evidence-unreadable
fi

if part approval; then
  say() { input --arg s "${2:-$SHA}" --arg q "$1" '.humanApproval = {source:"thread", quote:$q, pr:1, sha:$s}'; }
  big() { fresh; lines 1200; input '.justification = "x"'; review a 1 Anthropic; review b 1 Google; }
  big; only "approval: 1,200 lines at gated need the human" human size-limit
  say "yes, merge #1"; check; want "approval: the human lifts the limit" 0 '.outcome == "allowed" and .by == "human" and .would == "allowed" and .reasons[0].code == "size-limit"'
  recorded "approval: and is quoted in the record" '.input.humanApproval.quote == "yes, merge #1"'
  echo '[{"name":"test","bucket":"fail","link":"l","workflow":"CI"}]' > "$FAKE/checks"; no "approval: but not a failed check" not-ready checks-failed
  echo '[{"name":"test","bucket":"pending","link":"l","workflow":"CI"}]' > "$FAKE/checks"; no "approval: nor an outstanding one" not-ready checks-pending
  approved; settings '.AUTO_MERGE = "off"'; review a 2 Anthropic "- [R2a-1] blocker — app — x:1 — y"; say yes; no "approval: nor an open blocker" not-ready blocker-open
  approved; settings '.AUTO_MERGE = "off"'; say yes; change 'echo x >> src/new.js'; review a 2 Anthropic; check; want "approval: it lapses when the head moves" 2 '.outcome == "human" and any(.reasons[]; .code == "approval-invalid")'
  approved; settings '.AUTO_MERGE = "off"'; say yes "${SHA:0:12}"; no "approval: a short SHA isn't one" human approval-invalid
  say yes; input '.humanApproval.source = "thread-id-123"'; check
  want "approval: identifies the literal thread source and marker syntax" 2 '.outcome == "human" and any(.reasons[]; .code == "approval-invalid" and (.detail | contains("literal word thread") and contains("[mybuddy #id]")))'
  say yes; input '.humanApproval.pr = 2'; no "approval: for another PR" human approval-invalid
  say " "; no "approval: without a quote" human approval-invalid
  approved; say yes; check; want "approval: one that wasn't needed isn't used" 0 '.by == "policy"'
  # through Mybuddy
  relay() { approved; settings '.AUTO_MERGE = "off"'; say x; input '.humanApproval.source = "[mybuddy #ab12]"'; jq -n --arg d "$1" --arg t "${2:-thread:lead}" --argjson v "${3:-true}" '{verified:$v, threadId:$t, decision:$d}' > "$FAKE/buddy"; }
  relay "S approves merging PR #1 at head ${SHA0:0:7} (alert #x). Run your own merge gates."; check; want "approval: a marker that buddy-verify confirms" 0 '.by == "human"'
  recorded "approval: with the decision it returned, not the lead's quote" '.input.humanApproval.quote | startswith("S approves merging PR #1")'
  if grep -qxF -- "--marker [mybuddy #ab12] --thread thread:lead" "$FAKE/buddy-calls"; then ok "approval: asked for the lead's own thread"; else bad "approval: asked for the lead's own thread" "$(cat "$FAKE/buddy-calls")"; fi
  (unset T3CODE_THREAD_ID; check; is 2 '.outcome == "human" and any(.reasons[]; .code == "approval-invalid")') && ok "approval: without a thread id a marker doesn't count" || bad "approval: without a thread id a marker doesn't count"
  relay "S approves merging PR #1 at head 0000000"; no "approval: a decision for another head" human approval-invalid
  relay "S approves merging PR #12 at head ${SHA0:0:7}"; no "approval: for another PR" human approval-invalid
  relay "S denies merging PR #1 at head ${SHA0:0:7}"; no "approval: another decision" human approval-invalid
  relay "S approves merging PR #1 at head ${SHA0:0:7}" thread:other; no "approval: for another thread" human approval-invalid
  relay "S approves merging PR #1 at head ${SHA0:0:7}" thread:lead false; no "approval: not verified" human approval-invalid
  relay x; : > "$FAKE/buddy"; no "approval: refused by buddy-verify" human approval-invalid
fi

case "$PART" in stops*)
  auto() { # <n> "<outcome>…" [days ago]: an autonomous merge with these verify events
    local o; other "$1" "orch/00$1-z" "echo $1 > src/z$1.js"; edit_pr "$1" ".mergedAt = (now - ${3:-1} * 86400 | todate)"; put_event "$1" '{event:"authorised", by:"policy"}'
    for o in $2; do put_event "$1" "{event:\"verify\", outcome:\"$o\"}"; done
  } ;;
esac
if part stops; then
  approved; auto 20 "passed"; yes "stops: an autonomous merge that passed"
  approved; auto 20 "failed"; only "stops: it failed" stopped main-verify-failed
  approved; auto 20 "failed passed"; only "stops: a later pass doesn't clear it" stopped main-verify-failed
  approved; auto 20 "interrupted passed"; only "stops: nor an interrupted one" stopped main-verify-failed
  approved; auto 20 ""; only "stops: it has no result" stopped main-verify-missing
  settings '.AUTO_MERGE_RESUMED = [20]'; yes "stops: the human cleared it"
  auto 21 "" 0; only "stops: that one only" stopped main-verify-missing
  approved; auto 20 "failed" 3; auto 21 "passed" 1; only "stops: a later merge that passed doesn't clear it" stopped main-verify-failed
  settings '.AUTO_MERGE_RESUMED = [21]'; only "stops: nor does clearing that merge" stopped main-verify-failed
  settings '.AUTO_MERGE_RESUMED = [20]'; yes "stops: clearing the one that failed does"
  approved; auto 20 "failed" 3; auto 21 "" 2; settings '.AUTO_MERGE_RESUMED = [21]'; only "stops: each one needs its own, the first" stopped main-verify-failed
  settings '.AUTO_MERGE_RESUMED = [20]'; only "stops: each one needs its own, the second" stopped main-verify-missing
  settings '.AUTO_MERGE_RESUMED = [20,21]'; yes "stops: until both are cleared"
  approved; auto 20 "failed"; onmain 'echo later > src/later.js'; only "stops: later commits on main don't matter" stopped main-verify-failed
  approved; other 20 orch/0020-z 'echo z > src/z.js'; put_event 20 '{event:"authorised", by:"human"}'; yes "stops: a merge by the human isn't autonomous"
  approved; auto 20 "passed"; put_event 20 '{event:"verify", outcome:"maybe"}'; only "stops: an event that can't be read" stopped main-verify-failed
  approved; auto 20 "passed"; put_event 20 '{event:"verify", outcome:"passed", pr:21}'; only "stops: or is for another PR" stopped main-verify-failed
  approved; auto 20 ""; put_event 20 '{event:"verify", outcome:"passed", repo:"o/other"}'; only "stops: or for another repo" stopped main-verify-failed
  approved; other 20 orch/0020-z 'echo z > src/z.js'; put_event 20 "{event:\"authorised\", by:\"policy\", sha:\"$SHA0\"}"; only "stops: an authorisation of an earlier head counts too" stopped main-verify-missing
  put_event 20 '{event:"authorised", by:"human"}'; only "stops: also with the human's beside it" stopped main-verify-missing
  put_event 20 '{event:"verify", outcome:"passed"}'; yes "stops: and nothing is open once it passed"
  approved; auto 20 "failed"; edit_pr 20 '.comments = [range(130) | {databaseId:., viewerDidAuthor:false, body:"chat"}] + .comments'; only "stops: a record behind 130 comments" stopped main-verify-failed
  approved; auto 20 "failed"; edit_pr 20 '.comments[].viewerDidAuthor = false'; yes "stops: someone else's comments are no events"
  approved; auto 20 ""; edit_pr 20 '.comments += [.comments[0] | .databaseId = 9 | .viewerDidAuthor = false | .body |= sub("\"authorised\""; "\"verify\"") | .body |= sub("\"by\""; "\"outcome\":\"passed\",\"by\"")]'; only "stops: nor can they pass a verify" stopped main-verify-missing
  approved; auto 20 "failed"; input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"revert it", pr:1, sha:$s}'; check; want "stops: the human can approve one merge meanwhile" 0 '.by == "human" and .reasons[0].code == "main-verify-failed"'
fi
if part stops-reverts; then
  reverts() { # <days ago>…: PRs 30, 31, … were autonomous, and reverted then
    local n=30 d; approved; for d in "$@"; do auto "$n" "passed" 90; other $((n + 10)) "orch/00$((n + 10))-r" "echo r > src/r$n.js"; edit_pr $((n + 10)) ".body = \"Bad.\nReverts: #$n\n\" | .mergedAt = (now - $d * 86400 | todate)"; n=$((n + 1)); done
  }
  reverts 20 10; yes "stops: two reverts"
  reverts 25 10 1; only "stops: three in 30 days" stopped reverts
  settings '.AUTO_MERGE_RESUMED = [30]'; only "stops: cleared for an older one" stopped reverts
  settings '.AUTO_MERGE_RESUMED = [32]'; yes "stops: cleared for the latest one"
  reverts 45 10 1; yes "stops: three in 44 days"
  reverts 80 75 70; only "stops: time doesn't clear it" stopped reverts
  reverts 25 10 1; edit_pr 41 '.body = "Reverts: #30"'; yes "stops: one PR reverted twice counts once"
fi

if part history; then
  approved; onmain "jq '.AUTO_MERGE_MAX_LINES = 200' .ph-orch.json > .p && mv .p .ph-orch.json" "raise it"; only "history: loosened without the human" human settings-unconfirmed
  onmain 'echo x > src/later.js'; only "history: also after other commits" human settings-unconfirmed
  settings '.AUTO_MERGE_MAX_LINES = 220'; only "history: a later quote is for that change only" human settings-unconfirmed
  onmain "jq '.AUTO_MERGE_MAX_LINES = 50' .ph-orch.json > .p && mv .p .ph-orch.json" "back"; yes "history: until it is taken back"
  settings '.AUTO_MERGE_MAX_LINES = 200'; yes "history: and then loosened with a quote"
  quietly() { onmain "jq '$1' .ph-orch.json > .p && mv .p .ph-orch.json" "$1"; }   # a change without the human's words
  approved; quietly '.AUTO_MERGE_MAX_LINES = 200'; quietly '.AUTO_MERGE_STAGE = "shadow"'; quietly '.AUTO_MERGE_STAGE = "full" | .AUTO_MERGE_MAX_LINES = 50'
  only "history: undoing one loosening with another one" human settings-unconfirmed
  quietly '.AUTO_MERGE_STAGE = "shadow"'; settings '.AUTO_MERGE_STAGE = "full"'; yes "history: until that is undone too, and done with a quote"
  approved; quietly '.AUTO_MERGE_MAX_LINES = 200'; quietly '.AUTO_MERGE_RESUMED = [5]'; quietly 'del(.AUTO_MERGE_RESUMED)'; only "history: undoing the second of two" human settings-unconfirmed
  quietly '.AUTO_MERGE_MAX_LINES = 50'; yes "history: and then the first"
  approved; onmain "jq '.AUTO_MERGE_MAX_LINES = 20' .ph-orch.json > .p && mv .p .ph-orch.json" "lower it"; yes "history: tightening needs no quote"
  approved; onmain "jq '.AUTO_MERGE_MAX_LINES = 200' .ph-orch.json > .p && mv .p .ph-orch.json" $'raise\n\nHuman: ""'; only "history: an empty quote" human settings-unconfirmed
  approved; onmain "jq '.AUTO_MERGE_MAX_LINES = 200' .ph-orch.json > .p && mv .p .ph-orch.json" $'raise\n\nHuman: "yes" (I think)'; only "history: a quote with something after it" human settings-unconfirmed
  approved; settings '.kitVersion = "v13"'; yes "history: it starts with the first v14 commit, whatever comes later"
  approved; git -C "$R" switch -qc side; (cd "$R" && jq '.AUTO_MERGE_MAX_LINES = 200' .ph-orch.json > .p && mv .p .ph-orch.json && git commit -qam side && git switch -q main && git merge -q --no-ff -m merge side && git push -q origin main)
  only "history: loosened in a merge commit" human settings-unconfirmed
  approved; settings '.kitVersion = "v13"'; G="$(git -C "$R" commit-tree -m old "$(git -C "$R" rev-parse 'HEAD^{tree}')")"; git -C "$R" push -qf origin "$G:refs/heads/main"; git -C "$R" reset -q --hard "$G"
  git -C "$W" fetch -q; git -C "$W" reset -q --hard "$G"; change 'echo x > src/new.js'; review a 2 Anthropic; only "history: no v14 commit" human settings-unconfirmed
  approved; rm "$T/kit/hooks/gate-settings.sh"; input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"yes", pr:1, sha:$s}'; only "history: without gate-settings.sh nothing merges, not even with approval" not-ready settings-unreadable
  echo 'ph_settings_change() { echo maybe; }' > "$T/kit/hooks/gate-settings.sh"; input 'del(.humanApproval)'; only "history: an answer that makes no sense is never the same" human settings-unconfirmed
  echo 'ph_settings_change() { return 1; }' > "$T/kit/hooks/gate-settings.sh"; only "history: nor is a failure" human settings-unconfirmed
fi

final() { gate final 1 --sha "$SHA"; }
if part record; then
  approved; final; want "final: refused without a record" 2 '.outcome == "not-ready" and .reasons[0].code == "record-missing"'
  check; check; want "record: a second check replaces the first" 0 '.outcome == "allowed"'
  n="$(jq '.comments | length' "$FAKE/prs/1.json")"; if [ "$n" = 1 ]; then ok "record: there is one comment"; else bad "record: there is one comment" "$n"; fi
  final; want "final: authorises from the stored input" 0 ".outcome == \"allowed\" and .authorised.sha == \"$SHA\" and .authorised.by == \"policy\""
  happened "final: and writes that down as an event" "length == 1 and (.[0] | .v == 1 and .repo == \"o/r\" and .pr == 1 and .sha == \"$SHA\" and .event == \"authorised\" and .by == \"policy\")"
  E="$(events)"; change 'echo x >> src/new.js'; review a 2 Anthropic; check; happened "record: another check doesn't touch it" ". == $E"
  approved; check; change 'echo x >> src/new.js'; final; want "final: a record of another head" 2 '.outcome == "not-ready" and .reasons[0].code == "record-missing"'
  gate final 1 --sha "$SHA0"; want "final: a head that moved" 2 '.outcome == "not-ready" and .reasons[0].code == "review-stale"'
  approved; echo '[{"name":"test","bucket":"pending","link":"l","workflow":"CI"}]' > "$FAKE/checks"; check; echo "$CI" > "$FAKE/checks"; final; want "final: a record that wasn't ready" 2 '.reasons[0].code == "record-missing"'
  approved; check; echo '[{"name":"test","bucket":"fail","link":"l","workflow":"CI"}]' > "$FAKE/checks"; final; want "final: everything is checked again" 2 '.outcome == "not-ready" and .authorised == null and .reasons[0].code == "checks-failed"'
  approved; check; settings '.AUTO_MERGE = "off"'; final; want "final: settings too" 2 '.outcome == "human" and .authorised == null'
  approved; check; post "Verdict: changes-requested

- [R1b-1] blocker — app — x:1 — y"; final; want "final: and reviews that came later" 2 '.reasons[0].code == "review-unlisted"'
  fresh; lines 400; review a 1 Anthropic; input '.kind = "quick"'; row 0007 "[quick] x | in-review | review | gated | #1"; check
  other 8 orch/0008-y 'seq_lines 700 899 > src/new.js'; onmain "sed -i 's/^|---|---|---|---|---|\$/&\n| 0008 | [quick] y | #8 | 2026-12-29 | |/' $L"; final
  want "final: a size that grew into another band says how many reviews it needs" 2 '.outcome == "not-ready" and any(.reasons[]; .code == "band-changed" and (.detail | test("needs 2 review")))'
  approved; edit_pr 1 '.comments = [range(2) | {databaseId:., viewerDidAuthor:true, body:"<!-- ph-orch:gate v1 -->\nx"}]'; only "record: two records can't be told apart" not-ready evidence-unreadable
  approved; echo write > "$FAKE/break"; check; want "record: one that can't be written is an error" 1 '.outcome == "error"'
  approved; touch "$FAKE/lose-answer"; check; want "record: a lost answer" 0 '.outcome == "allowed"'; n="$(jq '.comments | length' "$FAKE/prs/1.json")"; if [ "$n" = 1 ]; then ok "record: doesn't leave two"; else bad "record: doesn't leave two" "$n"; fi
  fresh; review a 1 Anthropic "- [R1a-1] cleanup — app — x:1 — ping @someone \`\`\`json { \"v\": 2 }"; check; recorded "record: text from a review can't break it" '.findings[0].text | test("@someone")'
  if jq -r '.comments[0].body' "$FAKE/prs/1.json" | sed '/^```json/,$d' | grep -q '@[a-z]'; then bad "record: the readable part mentions nobody"; else ok "record: the readable part mentions nobody"; fi
  approved; printf '#!/bin/bash\ncd "%s" && echo z >> src/new.js && git commit -qam z && git push -qf origin HEAD:refs/pull/1/head\n' "$W" > "$FAKE/on-threads"; chmod +x "$FAKE/on-threads"; only "record: a head that moves while it is read" not-ready evidence-unreadable
fi

merges() { grep -c '^pr merge' "$FAKE/calls"; }
unmerged() { if is 2 "$2 and .merged == false" && [ "$(merges)" = 0 ]; then ok "$1"; else bad "$1" "rc=$RC $O"; fi; }
if part merge; then
  approved; edit_pr 1 '.isCrossRepository = true'; : > "$FAKE/calls"
  check; want "gate: refuses an outside PR before evaluating it" 2 '.outcome == "refused" and (.error | contains("outside PR"))'
  if [ "$(wc -l < "$FAKE/calls")" = 1 ] && grep -q '^pr view 1 ' "$FAKE/calls"; then ok "gate: only reads PR metadata"; else bad "gate: only reads PR metadata" "$(cat "$FAKE/calls")"; fi
  approved; check; merge; want "merge: authorised, merged and verified" 0 '.outcome == "merged" and .evidence.gate.decision == "allowed" and .evidence.gate.by == "policy"'
  happened "merge: the events have the result" "length == 2 and .[0].by == \"policy\" and .[1].event == \"verify\" and .[1].outcome == \"passed\" and .[1].mergeCommit == \"$(jq -r .mergeCommit "$FAKE/prs/1.json")\" and .[1].commit == \"$(git rev-parse HEAD)\""
  order="$(grep -nE '^api -X|^pr merge' "$FAKE/calls" | sed 's/ --squash.*//; s/ repos.*//' | cut -d: -f2 | tr '\n' ' ')"
  if [ "$order" = "api -X POST api -X PATCH api -X POST pr merge 1 api -X POST " ]; then ok "merge: authorised before, result after"; else bad "merge: authorised before, result after" "$order"; fi
  approved; merge; unmerged "merge: refused without a record" '.outcome == "gate-refused" and .evidence.gate.reasons[0].code == "record-missing"'
  approved; settings '.AUTO_MERGE = "off"'; check; merge; unmerged "merge: refused with a human record" '.outcome == "gate-human" and .evidence.gate.reasons[0].code == "auto-merge-off"'
  input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"yes", pr:1, sha:$s}'; check; merge; want "merge: until the human approves" 0 '.outcome == "merged" and .evidence.gate.by == "human"'
  approved; check; lines 20; merge; unmerged "merge: a record for another head" '.outcome == "gate-refused"'
  approved; check; edit_pr 1 '.threads = [{isResolved:false}]'; merge; unmerged "merge: a thread that was opened since" '.outcome == "gate-refused" and .evidence.gate.reasons[0].code == "threads-unresolved"'
  # a ledger push between the review and the merge
  approved; check; log "0007 ready"; merge; want "merge: a ledger push doesn't undo the review, and the new base is tested" 0 ".outcome == \"merged\" and .evidence.verified[0].commit == \"$(git rev-parse HEAD^)\""
  approved; check; printf '#!/bin/bash\nrm -f "$FAKE/on-write"; cd "%s" && echo m > src/m.js && git add -A && git commit -qm m && git push -q origin main && git reset -q --hard HEAD^\n' "$R" > "$FAKE/on-write"; chmod +x "$FAKE/on-write"; merge
  want "merge: a base that moves during the authorisation is tested again" 0 '.outcome == "merged" and (.evidence.verified | length) == 3'
  approved; check; mv "$T/kit/scripts/orch-gate" "$T/gate"; merge; if is 1 '.outcome == "error" and .merged == false' && [ "$(merges)" = 0 ]; then ok "merge: nothing without the gate"; else bad "merge: nothing without the gate" "$RC $O"; fi
  for fake in 'echo "{\"outcome\":\"allowed\"}"' 'echo "{\"outcome\":\"allowed\",\"sha\":\"x\",\"authorised\":{\"sha\":\"x\"}}"' 'exit 0' 'echo "{\"outcome\":\"human\"}"' 'echo "{\"outcome\":\"allowed\"}"; exit 2'; do
    fresh; printf '#!/bin/bash\n%s\n' "$fake" > "$T/kit/scripts/orch-gate"; chmod +x "$T/kit/scripts/orch-gate"; merge
    if [ "$RC" != 0 ] && [ "$(merges)" = 0 ]; then ok "merge: an answer that isn't a clear yes: $fake"; else bad "merge: an answer that isn't a clear yes: $fake" "$RC $O"; fi
  done
  mv "$T/gate" "$T/kit/scripts/orch-gate"
fi

case "$PART" in recover|races)
  next() { # another PR, with its own review, in a fresh session: PR 1's record is what the gate has to go by
    edit_pr 1 '.number = 9 | .url = "https://github.com/o/r/pull/9"'; mv "$FAKE/prs/1.json" "$FAKE/prs/9.json"; jq '.comments |= map(.body |= sub("\"pr\":1,"; "\"pr\":9,"))' "$FAKE/prs/9.json" > "$T/9" && mv "$T/9" "$FAKE/prs/9.json"
    git -C "$T/origin.git" update-ref refs/pull/9/head "$(git -C "$T/origin.git" rev-parse refs/pull/1/head)"
    rm -rf "$W"; git clone -q "$T/origin.git" "$W"; git -C "$W" switch -qc orch/0007-x; new_pr 1 orch/0007-x; change 'echo next > src/next.js'; RID=50; input '.reviews = []'; git -C "$R" pull -q origin main; review a 1 Anthropic; check
  } ;;
esac
if part races; then
  held() { # <command…>: start it and hold it just before its first write, until released
    printf '#!/bin/bash\n[ -n "${HOLD:-}" ] && [ ! -e "$FAKE/held" ] || exit 0\ntouch "$FAKE/held"; for i in $(seq 1200); do [ ! -e "$FAKE/go" ] || exit 0; sleep 0.05; done\n' > "$FAKE/on-write"; chmod +x "$FAKE/on-write"
    HOLD=1 "$@" > "$T/held" 2>&1 & HELD=$!
    for _ in $(seq 1200); do [ ! -e "$FAKE/held" ] || return 0; sleep 0.05; done; bad "FIXTURE: held: $*" "$(cat "$T/held")"
  }
  release() { touch "$FAKE/go"; wait "$HELD"; rm -f "$FAKE/on-write"; }
  fresh; settings '.VERIFY_CMD = "[ ! -e src/new.js ] || git rev-parse -q --verify MERGE_HEAD"'; review a 1 Anthropic; check
  held "$T/kit/scripts/orch-gate" check 1 --input "$IN"; merge; want "races: main fails verify while a check is about to write" 1 '.outcome == "main-verify-failed"'
  release; happened "races: the late check loses nothing" '[.[].outcome] == [null,"failed"]'
  settings '.VERIFY_CMD = "true"'; merge; next; want "races: so the next PR is stopped" 2 '.outcome == "stopped" and .reasons[0].code == "main-verify-failed"'
  # two runs of orch-merge, in two checkouts, on a merged PR
  fresh; settings '.VERIFY_CMD = "[ -z \"${BROKEN:-}\" ]"'; review a 1 Anthropic; check; merge; want "races: merged" 0 '.outcome == "merged"'
  rm -rf "$T/repo2"; git clone -q "$T/origin.git" "$T/repo2"
  held "$T/kit/scripts/orch-merge" 1 --sha "$SHA"; O="$(cd "$T/repo2" && BROKEN=1 "$T/kit/scripts/orch-merge" 1 --sha "$SHA" 2>"$T/stderr")"; RC=$?; want "races: one run fails while another is about to write that it passed" 1 '.outcome == "main-verify-failed"'
  release; happened "races: both results are there" '[.[].outcome] == [null,"passed","failed","passed"]'
  settings '.VERIFY_CMD = "true"'; next; want "races: and the failure stops the next PR" 2 '.outcome == "stopped" and .reasons[0].code == "main-verify-failed"'
fi

if part recover; then
  failing() { fresh; settings ".VERIFY_CMD = \"[ ! -e src/new.js ] || git rev-parse -q --verify MERGE_HEAD\""; review a 1 Anthropic; check; merge; }
  failing; want "recover: main fails verify" 1 '.outcome == "main-verify-failed" and .merged == true'
  happened "recover: and the record says so" '[.[].outcome | values] == ["failed"]'
  settings '.VERIFY_CMD = "true"'; merge; want "recover: once it passes, the run finishes" 0 '.outcome == "merged"'
  happened "recover: the pass is added" '[.[].outcome | values] == ["failed","passed"]'
  next; want "recover: and a fresh session is still stopped" 2 '.outcome == "stopped" and .reasons[0].code == "main-verify-failed"'
  # the item's last task: VERIFY_CMD passes on main, and the whole-item check passes only on the candidate
  approved; check; merge --verify "git rev-parse -q --verify MERGE_HEAD"; want "recover: the whole-item check fails on main" 1 '.outcome == "main-verify-failed" and .merged == true'
  happened "recover: and there is no pass before it" '[.[].outcome | values] == ["failed"]'
  next; want "recover: so the next PR is stopped" 2 '.outcome == "stopped" and [.reasons[].code] == ["main-verify-failed"]'
  # killed between the merge and the result
  killed() {
    local pid deadline
    approved; check
    settings ".VERIFY_CMD = \"if git rev-parse -q --verify MERGE_HEAD; then true; else touch '$FAKE/running'; exec sleep 600; fi\""
    "$T/kit/scripts/orch-merge" 1 --sha "$SHA" > "$T/o1" 2>"$T/killed.err" & pid=$!
    deadline=$((SECONDS + 120))
    while [ ! -e "$FAKE/running" ] && kill -0 "$pid" 2>/dev/null && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.05; done
    [ -e "$FAKE/running" ] || bad "FIXTURE: main verify never started" "$(cat "$T/o1" "$T/killed.err")"
    kill -TERM "$pid" 2>/dev/null; wait "$pid"
    O="$(cat "$T/o1")"; settings '.VERIFY_CMD = "true"'
  }
  killed; happened "recover: interrupted after the merge: authorised, without a result" 'map(.event) == ["authorised"]'
  next; want "recover: a fresh session is stopped" 2 '.outcome == "stopped" and .reasons[0].code == "main-verify-missing"'
  killed; merge; want "recover: the next run finishes the job" 0 '.outcome == "merged"'; happened "recover: and records the interruption first" '[.[].outcome | values] == ["interrupted","passed"]'
  merge; happened "recover: a second recovery only adds to it" '[.[].outcome | values] == ["interrupted","passed","passed"]'
  next; want "recover: recovering twice doesn't restart autonomy" 2 '.outcome == "stopped" and .reasons[0].code == "main-verify-failed"'
  settings '.AUTO_MERGE_RESUMED = [9]'; check; want "recover: the human does" 0 '.outcome == "allowed"'
  # interrupted before the authorisation, and between it and the merge
  approved; check; echo merge > "$FAKE/break"; merge; want "recover: authorised, but GitHub didn't merge" 1 '.outcome == "error" and .merged == false'
  happened "recover: the authorisation stays, unused" 'map(.event) == ["authorised"]'
  rm "$FAKE/break"; merge; want "recover: and the next run merges" 0 '.outcome == "merged"'
  # authorised by policy, then merged by the human after another merge had failed
  approved; check; echo merge > "$FAKE/break"; merge; rm "$FAKE/break"; other 20 orch/0020-z 'echo z > src/z.js'; put_event 20 '{event:"authorised", by:"policy"}'; put_event 20 '{event:"verify", outcome:"failed"}'
  only "recover: authorised, but another merge failed since" stopped main-verify-failed
  input --arg s "$SHA" '.humanApproval = {source:"thread", quote:"merge it", pr:1, sha:$s}'; check; merge; want "recover: the human lets it merge" 0 '.outcome == "merged"'
  happened "recover: with both authorisations" 'map(.by // .outcome) == ["policy","human","passed"]'
  input 'del(.humanApproval)'; next; want "recover: which doesn't clear the other merge's stop" 2 '.outcome == "stopped" and [.reasons[].code] == ["main-verify-failed"] and (.reasons[0].detail | test("#20"))'
  settings '.AUTO_MERGE_RESUMED = [20]'; check; want "recover: clearing that merge does" 0 '.outcome == "allowed" and .by == "policy"'
  approved; check; echo write > "$FAKE/break"; merge; if is 1 '.outcome == "error" and .merged == false' && [ "$(merges)" = 0 ]; then ok "recover: nothing merges if the authorisation can't be written"; else bad "recover: nothing merges if the authorisation can't be written" "$RC $O"; fi
  approved; check; printf '#!/bin/bash\ntail -n 1 "$FAKE/calls" | grep -q POST && echo write > "$FAKE/break"\n' > "$FAKE/on-write"; chmod +x "$FAKE/on-write"; merge
  if is 1 '.outcome == "error" and .merged == false' && [ "$(merges)" = 0 ] && [ "$(events)" = "[]" ]; then ok "recover: nor if only its event can't be"; else bad "recover: nor if only its event can't be" "$RC $O"; fi
  # the result can't be written
  approved; check; printf '#!/bin/bash\necho write > "$FAKE/break"\n' > "$FAKE/on-merge"; chmod +x "$FAKE/on-merge"; merge; want "recover: a result that can't be written is an error" 1 '.outcome == "error" and .merged == true and .removed == []'
  rm "$FAKE/break" "$FAKE/on-merge"; merge; happened "recover: and counts as an interruption" '[.[].outcome | values] == ["interrupted","passed"]'
  # result on its own
  approved; gate result 1 --verify passed; want "result: only for a merged PR" 2 '.outcome == "refused"'
  other 6 orch/0006-q 'echo q > src/q.js'; gate result 6 --verify interrupted; want "result: a merge without a record" 0 '.outcome == "no-record"'
  put_event 6 '{event:"verify", outcome:"passed"}'; gate result 6 --verify interrupted; want "result: nothing to interrupt once there is one" 0 '.added == false'
  gate result 6 --verify maybe; want "result: another word is an error" 1 '.outcome == "error"'
fi

echo "TOTAL $pass $fail $skipped"
[ "$fail" = 0 ]
