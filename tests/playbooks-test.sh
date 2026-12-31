#!/usr/bin/env bash
# Self-contained tests for the lead's playbooks: orch-dispatch, orch-sweep, orch-swarm, orch-spec and orch-grill.
# Usage: bash tests/playbooks-test.sh [part]
# The commands and the gate's input are taken from the skills themselves, filled in and run with the kit's real scripts,
# in the fixture repo and with the fake gh of tests/gate-test.sh. Nothing reaches the network. A command that isn't in
# the skill any more, has a placeholder this doesn't know, or is quoted in a skill and never run here, is a failure.
# PLAYBOOKS=<folder> tests other skills.
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; SK="${PLAYBOOKS:-$KIT/skills}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PARTS="policy shadow relay evidence recovery conditions pending stopped broken revert group pair vendors dispute refused swarm quick lead spec architect review-v15 simple sweep cleanup due settle runners gh wording"; PART="${1:-}"
SKILLS="orch-dispatch orch-sweep orch-swarm orch-spec orch-grill"; REAL_GH="$(command -v gh)"
# commands <skill>: every command it quotes, each ended by a NUL: a ```bash block, `code` on a line or in a brief, an
# indented git or gh line of a brief, and `--options` that a sentence adds to a command
commands() {
  perl -0777 -ne '
    my @c; while (/^ *```(\w*)\n(.*?)^ *```$/msg) { my ($k, $b) = ($1, $2);
      if ($k eq "bash") { $b =~ s/^ +//; push @c, $b } elsif ($k eq "") { push @c, $1 while $b =~ /`([^`\n]+)`/g; push @c, $1 while $b =~ /^\s+((?:git|gh) .*)$/mg } else { push @c, "json:$b" } }
    s/^ *```.*?^ *```$//msg; push @c, $1 while /`([^`\n]+)`/g;
    my %s; print map { "$_\0" } grep { !$s{$_}++ } @c' "$SK/$1/SKILL.md"
}
if [ -z "$PART" ]; then
  export USED="$T/used"; : > "$USED"
  n=0; for p in $PARTS; do [ $((n += 1)) -le "$(nproc)" ] || wait -n; bash "$0" "$p" > "$T/$p.log" 2>&1 & done; wait
  for p in $PARTS; do cat "$T/$p.log"; done | grep -v '^TOTAL '
  # Coverage: what the skills quote and no part ran. A bare name, such as `orch-gate check`, has to be the start of a
  # command that ran, and a bare option a part of one. "Never add `--force`" is the one that isn't an instruction.
  mapfile -d '' -t ran < "$USED"
  did() { local r; for r in "${ran[@]}"; do case "$2" in is) [ "$r" = "$1" ] ;; starts) [[ "$r" == "$1 "* ]] ;; has) [[ "$r" == *"$1 "* ]] ;; esac && return; done; return 1; }
  for s in $SKILLS; do
    commands "$s" | while IFS= read -r -d '' c; do
      [[ "$c" =~ ^(set|git|gh|jq|awk|ls|wc|du|timeout|orch-(ledger|gate|merge|cleanup|runners)|MAIN=.*|--[a-z-]+)([[:space:]]|$) ]] || continue
      case "$c" in --force|'--lead-to-<author>.md') continue ;; esac
      if did "$c" is || { [[ "$c" =~ ^--[a-z-]+$ ]] && did "$c" has; } || { [[ "$c" =~ ^[a-z][a-z-]*(\ [a-z]+)*$ ]] && did "$c" starts; }; then continue; fi
      echo "FAIL COVERAGE: $s quotes a command that no part runs: ${c:0:300}"
    done
  done > "$T/coverage.log"
  if [ -s "$T/coverage.log" ]; then cat "$T/coverage.log"; else echo "PASS coverage: every command the skills quote was run"; fi
  echo "TOTAL $([ -s "$T/coverage.log" ] && echo 0 || echo 1) $(grep -c ^FAIL "$T/coverage.log")" > "$T/coverage.total"
  { cat "$T/coverage.total"; for p in $PARTS; do tail -n 1 "$T/$p.log" | grep '^TOTAL ' || echo "TOTAL 0 1 (part $p stopped early)"; done; } |
    awk '{ p += $2; f += $3; if (NF > 3) print } END { print "---"; print p " passed, " f " failed"; exit f > 0 }'
  exit
fi
part() { [ "$PART" = "$1" ]; }
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '     got: %s\n' "${2:0:1500}"; }
same() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2"; fi; }   # <name> <got> <expected>

# --- what the skills say
# quoted <skill> <text>: the one command that has the text, or that is exactly the text
quoted() {
  local c got="" n=0
  while IFS= read -r -d '' c; do
    [ "$c" != "$2" ] || { got="$c"; n=1; break; }
    [[ "$c" != *"$2"* ]] || { got="$c"; n=$((n + 1)); }
  done < <(commands "$1")
  [ "$n" = 1 ] || { bad "QUOTE: $1 has one command with: $2" "$n of them" >&2; echo >> "$T/lost"; return 1; }   # in a subshell, so it is counted at the end
  [ -z "${USED:-}" ] || printf '%s\0' "$got" >> "$USED"
  printf '%s' "${got#json:}"
}
# fill <command> [<placeholder> <value>]…: every <placeholder> has to be known
fill() {
  local c="$1"; shift
  while [ $# -gt 0 ]; do c="${c//"$1"/"$2"}"; shift 2; done
  if sed 's/(?<[a-z]*>//g' <<< "$c" | grep -qE '<[A-Za-z][^<>]*>'; then bad "FILL: a placeholder nobody knows" "$c" >&2; echo >> "$T/lost"; return 1; fi
  printf '%s' "$c"
}
do_it() { O="$(cd "${AT:-$R}" && MAIN=main REMOTE=origin LEDGER="$L" bash -ec "$1" 2>"$T/stderr")"; RC=$?; }   # a command, as the lead runs it, in $AT if it isn't for the main checkout
play() { local c; c="$(fill "$(quoted "$1" "$2")" "${@:3}")" && do_it "$c" || RC=99; }   # <skill> <text> [<placeholder> <value>]…
runs() { local name="$1"; shift; play "$@"; if [ "$RC" = 0 ]; then ok "$name"; else bad "$name" "rc=$RC $O $(head -c 600 "$T/stderr")"; fi; }   # <name> and the same
gives() { local name="$1" want="$2"; shift 2; play "$@"; same "$name" "$RC $O" "0 $want"; }   # <name> <output> and the same
updated() { local name="$1"; shift; play orch-dispatch "$@"; want "$name" 0 '.outcome == "updated"'; }

# --- the fixture of gate-test.sh, up to the line that builds it
sed -n '/^export HOME=/,/^template$/p' "$KIT/tests/gate-test.sh" | sed '$d' > "$T/fixture.sh"
grep -q '^template()' "$T/fixture.sh" || { bad "tests/gate-test.sh has the fixture"; echo "TOTAL 0 1"; exit 1; }
. "$T/fixture.sh"
mkdir "$T/first"; export PATH="$T/first:$T/kit/scripts:$PATH"
cat > "$T/first/gh" <<'EOG'
#!/usr/bin/env bash
# What the other fake doesn't know: the merged PRs of $FAKE/merged.json, a PR with its comments, a merge into another
# base than main, and the repo for orch-runners
case "$*" in
  "pr list --state open --json "*) cat "$FAKE/open.json" ;;
  "pr view "*" --json number,mergedAt,reviews") jq -ce --argjson n "$3" '.[] | select(.number == $n)' "$FAKE/merged.json" ;;
  "pr view "*" --json number,url,state,headRefOid,comments") jq -c --arg h "$(git -C "$FAKE/../origin.git" rev-parse "refs/pull/$3/head")" '{number, url, state, headRefOid:$h, comments}' "$FAKE/prs/$3.json" ;;
  "pr close "*) p="$FAKE/prs/$3.json"; jq '.state = "CLOSED"' "$p" > "$p.new" && mv "$p.new" "$p" ;;
  "pr merge "*) p="$FAKE/prs/$3.json"; base="$(jq -r .base "$p")"; [ "$base" != main ] || exec "$FAKE/../bin/gh" "$@"
    O="$FAKE/../origin.git"; [ "$(git -C "$O" rev-parse "refs/pull/$3/head")" = "${@: -1}" ] || exit 1
    rm -rf "$FAKE/clone"; git clone -q -b "$base" "$O" "$FAKE/clone" && cd "$FAKE/clone" && git fetch -q origin "refs/pull/$3/head" && git merge -q --squash FETCH_HEAD >/dev/null && git commit -qm "squash $3" && git push -q origin "HEAD:$base" || exit 1
    jq --arg m "$(git rev-parse HEAD)" '.state = "MERGED" | .mergeCommit = $m | .mergedAt = (now | todate)' "$p" > "$p.new" && mv "$p.new" "$p" ;;
  "repo view --json nameWithOwner"*) cat "$FAKE/repo.json" ;;
  "api --paginate orgs/"*) cat "$FAKE/installations" 2>/dev/null ;;
  *) exec "$FAKE/../bin/gh" "$@" ;;
esac
EOG
chmod +x "$T/first/gh"

URL=https://github.com/o/r/pull/1; K=0007
put_row() { onmain "sed -i '/^| $1 |/d; 0,/^|---.*/s~~&\n| $1 | $2 | dispatched | child x | ${3:-gated} | codex | orch/$1-x | ${4:-} | | | | | | 2026-12-30 |~' $L" row; }
ledger() { # the template's ledger, with this item's row and nothing logged
  onmain "sed 's/{{[A-Z_]*}}/main/g' '$KIT/template/docs/wip/LEDGER.md' > $L" ledger; put_row 0007 x
}
template; ledger
rm -rf "$T/template"; mkdir "$T/template"; cp -a "$R" "$W" "$T/origin.git" "$FAKE" "$IN" "$T/template/"

cell() { awk -F' *[|] *' -v k="$1" -v n="$2" '$2 == k {print $n; exit}' "$R/$L"; }   # 4 status, 5 waiting on, 9 PR
clone() { rm -rf "$T/$1"; git clone -q "$T/origin.git" "$T/$1"; AT="$T/$1"; }   # another checkout, for a child's commands
row_is() { same "$1" "$(cell "$K" 4), $(cell "$K" 5)" "$2"; }   # <name> <status, waiting on>
INPUT_JSON="$(quoted orch-dispatch '{"key": "<K>"')"
[ -n "$INPUT_JSON" ] || bad "QUOTE: orch-dispatch shows the gate's input"
input_json() { # <round> <seat> <coverage> <thread> <vendor> <quote>: the skill's block, filled in
  fill "$INPUT_JSON" '<K>' "$K" '<planned|quick|adopted>' "${KIND:-planned}" '<gated|item|e2e>' "${LEVEL:-gated}" '<N>' "$1" '<a|b>' "$2" '<full|delta>' "$3" '<childThreadId>' "$4" '<vendor>' "$5" \
    '<full sha>' "$SHA" '<review url>' "${RURL:-}" '"source": "thread"' "\"source\": \"${SOURCE:-thread}\"" '<their exact words>' "$6" '<n>' 1
}
recorded_pr() { play orch-dispatch 'orch-ledger set <K> --pr' '<K>' "$1" '<url>' "$2"; is 0 '.outcome == "updated"' || bad "D: record the PR of $1" "$O"; }
launched() { # [thread] [vendor]: the implementer is dispatched and opens PR 1, both recorded as in C and D
  do_it "$(fill "$(quoted orch-dispatch 'orch-ledger set <K> --status dispatched')" '<K>' "$K" '<clientRequestId>' "$K-impl-r1" '<taskId>' task:1 '<childThreadId>' "${1:-thread:impl}" '<resolved id>' gpt-6.3-sol '<name>' builder '<instance>' codex '<value>' high '<vendor>' "${2:-OpenAI}" '<path>' /w '<t3/… branch>' t3/x)"
  is 0 '.outcome == "updated"' || bad "C: record the launch" "$O"
  recorded_pr "$K" "$URL"
  do_it "$(fill "$(quoted orch-dispatch 'orch-ledger set <K> --status in-review')" '<K>' "$K" '<clientRequestId>' "$K-review-r1-a" '<head sha>' "$SHA" '<local branch>' "orch/$K-x" '<assumptions>' 0 '<tier>' standard \
    '<taskId>' task:2 '<childThreadId>' thread:rev-a1 '<resolved id>' opus '<name>' highOpenAI '<instance>' claudeAgent '<value>' high '<vendor>' Anthropic '<path>' /w2 '<t3/… branch>' t3/y)"
  is 0 '.outcome == "updated"' || bad "D: record the review" "$O"
  input_json 1 a full "${1:-thread:impl}" "${2:-OpenAI}" x | jq '.reviews = [] | .humanApproval = null' > "$IN" || bad "E: the input is JSON"
}
item() { fresh; [ $# = 0 ] || "$@"; launched; }   # [what to change first]
seat() { # <seat> <round> <vendor> [findings] [verdict] [coverage]: a posted review, logged and added to the input as in E
  local cov="${6:-$([ "$2" = 1 ] && echo full || echo delta)}" th="thread:Rev-$1$2"
  post "Verdict: ${5:-approve}

${4:-}

$(rating)"
  LOGGED="$(fill "$(quoted orch-dispatch 'review: round=')" '<K>' "$K" '<N>' "$2" '<a|b>' "$1" '<full|delta>' "$cov" '<childThreadId>' "$th" '<vendor>' "$3" '<full sha>' "$SHA" '<review url>' "$RURL")"
  [ -n "${UNLOGGED:-}" ] || { do_it "$LOGGED"; is 0 '.outcome == "updated"' || bad "E: log a review" "$O"; }
  input --argjson e "$(input_json "$2" "$1" "$cov" "$th" "$3" x | jq -c '.reviews[0]')" '.reviews += [$e]'
}
gated()  { do_it "$(fill "$(quoted orch-dispatch 'orch-gate check <n> --input')" '<n>' 1 '<input file>' "$IN")"; }
sized()  { do_it "$(fill "$(quoted orch-dispatch 'orch-gate size <n> --input')" '<n>' 1 '<input file>' "$IN")"; }
ask()    { do_it "$(fill "$(quoted orch-dispatch 'human: approve merge of')" '<K>' "$K" '<PR url>' "$URL" '<outcome>' "$(jq -r .outcome <<< "$O")" '<full sha>' "$SHA" '<would>' "$(jq -r .would <<< "$O")" '<reason codes>' "$(jq -r '[.reasons[].code] | join(", ")' <<< "$O")")"; }
ready()  { do_it "$(fill "$(quoted orch-dispatch 'gate allowed at')" '<K>' "$K" '<full sha>' "$SHA")"; }
approve() { input --argjson h "$(input_json 1 a full t v "$1" | jq -c .humanApproval)" '.humanApproval = $h'; }   # <quote>
merged() { do_it "$(fill "$(quoted orch-dispatch 'orch-merge <n> --sha')" '<n>' 1 '<full reviewed sha>' "$SHA" '<command>' "${1:-true}")"; }   # [--verify command]
code() { echo "any(.reasons[]; .code == \"$1\")"; }

# --- the decisions, in the order of the plan's table
if part policy; then   # 7: nothing stands in the way
  item; sized; want "size: before any review, one is needed" 0 '.outcome == "sized" and .reviewsNeeded == 1 and .size.total == 10 and .size.related == []'
  seat a 1 Anthropic; gated; want "allowed: by the policy" 0 '.outcome == "allowed" and .by == "policy" and .reasons == []'
  ready; row_is "allowed: the row is ready to merge" "ready, lead: merge"
  merged; want "allowed: the merge goes through and verifies" 0 '.outcome == "merged" and .evidence.gate.by == "policy" and (.evidence.verified | last.commands) == ["true","true"]'
  do_it "$(fill "$(quoted orch-dispatch 'orch-ledger set <K> --status closed')" '<K>' "$K" '<slugs>|none|pending' none '<PR url>' "$URL" '<commands>' true '<last evidence.verified entry>' true '<rollout checks, or none>' none '<paths, or none>' none '<MAIN>' main)"
  want "allowed: and the row closes" 0 '.outcome == "updated"'; if sed -n '/^## Done/,/^## S/p' "$R/$L" | grep -q '^| 0007 |'; then ok "allowed: into Done"; else bad "allowed: into Done"; fi
fi
if part shadow; then   # 4 and 6: the human decides
  item settings 'del(.AUTO_MERGE_STAGE)'; seat a 1 Anthropic; gated; want "shadow: the human decides, and the answer says what the gate would do" 2 ".outcome == \"human\" and .would == \"allowed\" and $(code stage-shadow)"
  ask; want "shadow: the wait is recorded" 0 '.outcome == "updated"'; row_is "shadow: worded so that orch-ledger knows a merge wait" "ready, human: approve merge of $URL"
  if grep -q "gate human at $SHA, would be allowed: stage-shadow" "$R/$L"; then ok "shadow: the log says what the gate would have decided"; else bad "shadow: the log says what the gate would have decided" "$(sed -n '/^## Log/,$p' "$R/$L")"; fi
  same "shadow: the row names one PR" "$(cell "$K" 9)" "$URL"
  printf '#!/bin/sh\n[ "$1" != supports ] || exit 0\necho "$*" >> "$FAKE/sent"\n' > "$HOME/.t3/projects/mybuddy/bin/buddy"; chmod +x "$HOME/.t3/projects/mybuddy/bin/buddy"
  gated; ask; want "shadow: a gate run before the row leaves the alert to Mybuddy" 0 '.notify == "mybuddy"'; same "shadow: so nothing is sent twice" "$(cat "$FAKE/sent" 2>/dev/null)" ""
  play orch-dispatch 'orch-ledger set <K> --pr' '<K>' "$K" '--pr <url>' "$(fill "$(quoted orch-dispatch '--waiting "human: …"')" '…' "pick a plan")"; want "shadow: any other wait is sent" 0 '.notify == "sent"'; rm "$HOME/.t3/projects/mybuddy/bin/buddy"
  merged; want "shadow: nothing merges before the answer" 2 '.outcome == "gate-human" and .merged == false'
  approve "yes, merge #1"; gated; want "shadow: the human's words let it through" 0 '.outcome == "allowed" and .by == "human"'
  merged; want "shadow: and it merges" 0 '.outcome == "merged" and .evidence.gate.by == "human"'
  item settings '.AUTO_MERGE = "off"'; RISK="3 x 3 = 9 — it all breaks" seat a 1 Anthropic; gated; want "human: a request has every fact it needs" 2 '.outcome == "human" and .would == "human" and .risk.rating == "high" and all(.door, .tests, .size.total; . != null) and (.reasons | length) >= 2'
fi
if part relay; then   # the same through Mybuddy
  item settings '.AUTO_MERGE = "off"'; seat a 1 Anthropic; jq -n --arg d "S approves merging PR #1 at head ${SHA:0:7}" '{verified:true, threadId:"thread:lead", decision:$d}' > "$FAKE/buddy"
  SOURCE='[mybuddy #ab12]' approve x; gated; want "relay: a marker counts once buddy-verify confirms it" 0 '.outcome == "allowed" and .by == "human"'
  change 'echo more >> src/new.js'; seat a 2 Anthropic; gated; want "relay: and lapses when the head moves" 2 ".outcome == \"human\" and $(code approval-invalid)"
fi
if part evidence; then   # 1: evidence is missing or contradicts itself
  UNLOGGED=1; item; seat a 1 Anthropic; gated; want "evidence: a review nobody logged" 2 ".outcome == \"not-ready\" and $(code review-unlogged)"
  unset UNLOGGED; do_it "$LOGGED"; row_is "evidence: the line also says what is next" "in-review, lead: run the gate"; gated; want "evidence: the skill's log line is what the gate looks for" 0 '.outcome == "allowed"'
  item; post "I don't like the names."; P="$RURL"; seat a 1 Anthropic; gated; want "evidence: a prose review blocks the PR" 2 ".outcome == \"not-ready\" and $(code review-unparsed)"
  seat a 2 Anthropic "Recovers: $P
- [R2a-1] note — app — src/new.js:1 — names"; gated; want "evidence: until a further round of seat a recovers it" 0 '.outcome == "allowed"'
  K=0008; put_row 0008 "[pr] y" gated "$URL"; KIND=adopted; input_json 1 a full t v x | jq '.reviews = [] | .humanApproval = null | .implementer = null' > "$IN"; edit_pr 1 '.reviews = []'
  seat a 1 Anthropic; gated; want "evidence: an adopted PR by someone unknown goes to the human" 2 ".outcome == \"human\" and ([.reasons[].code] == [\"reviewer-vendor\"])"
fi
if part recovery; then   # a review we asked for ourselves that can't be parsed
  item; post "**Verdict: approve** — looks good"; P="$RURL"
  play orch-dispatch 'review: round=' '<K>' "$K" '<N>' 1 '<a|b>' a '<full|delta>' full '<childThreadId>' thread:Rev-a1 '<vendor>' Anthropic '<full sha>' "$SHA" '<review url>' "$P"
  gated; want "recovery: the original is logged, not in the input, and blocks" 2 ".outcome == \"not-ready\" and $(code review-unparsed)"
  seat a 2 Google "Recovers: $P" approve full; gated; want "recovery: a full round that recovers it lets the PR through" 0 '.outcome == "allowed"'
  input --argjson e "$(RURL="$P" input_json 1 a full thread:Rev-a1 Anthropic x | jq -c '.reviews[0]')" '.reviews += [$e]'; gated; want "recovery: which is why the original stays out of the input" 2 "$(code review-invalid)"
fi
if part conditions; then   # 2: a condition has failed
  item; seat a 1 Anthropic "- [R1a-1] blocker — app — src/new.js:1 — it breaks" changes-requested; gated; want "conditions: an open blocker" 2 ".outcome == \"not-ready\" and $(code blocker-open)"
  approve "merge it"; gated; want "conditions: which the human can't lift" 2 ".outcome == \"not-ready\" and $(code blocker-open)"; input '.humanApproval = null'
  change 'echo fix >> src/new.js'; gated; want "conditions: a new head needs a new round" 2 ".outcome == \"not-ready\" and $(code review-stale)"
  seat a 2 Anthropic "- [R1a-1] fixed — tests pass
- [R2a-1] cleanup — app — src/new.js:2 — odd input"; gated; want "conditions: fixed in round 2, and a cleanup finding doesn't block" 0 '.outcome == "allowed" and [.findings[].state] == ["fixed","deferred"]'
fi
if part pending; then   # 5: only the checks are missing
  item; echo '[{"name":"test","bucket":"pending","link":"l","workflow":"CI"}]' > "$FAKE/checks"; seat a 1 Anthropic; gated; want "pending: nothing to fix but the checks" 2 '.outcome == "not-ready" and [.reasons[].code] == ["checks-pending"]'
  do_it "$(fill "$(quoted orch-dispatch 'gh pr view <n> --json state,mergeable')" '<n>' 1)"; want "pending: the look before CI" 0 ".state == \"OPEN\" and .headRefOid == \"$SHA\""
  echo "$CI" > "$FAKE/checks"; merged; want "pending: a not-ready record doesn't merge" 2 '.outcome == "gate-refused" and .evidence.gate.reasons[0].code == "record-missing"'
  gated; merged; want "pending: after another check it does" 0 '.outcome == "merged"'
  item settings '.AUTO_MERGE = "off"'; : > "$FAKE/checks"; seat a 1 Anthropic; gated; want "pending: the human is asked before CI starts" 2 ".outcome == \"human\" and $(code checks-pending)"
  approve yes; gated; want "pending: then the approved limit is listed beside it" 2 '.outcome == "not-ready" and ([.reasons[].code] | sort) == ["auto-merge-off","checks-pending"]'
  item settings '.REQUIRED_CHECKS = ["test","e2e"]'; echo '[{"name":"test","bucket":"pass","link":"l","workflow":"CI"},{"name":"e2e","bucket":"skipping","link":"l","workflow":"CI"}]' > "$FAKE/checks"
  seat a 1 Anthropic; gated; want "pending: the gate counts a skipped check as pending" 2 '.outcome == "not-ready" and [.reasons[].code] == ["checks-pending"]'
  merged; want "pending: orch-merge says that it is missing" 2 '.outcome == "checks-missing" and .merged == false'
  # opt-in CI: the PR is ready, has no label, and `e2e` is skipped until `run-ci`. The label starts it on the same head.
  f2="$(sed -n '/^2\. \*\*Start CI once/,/^3\. /p' "$SK/orch-dispatch/SKILL.md")"
  first='For a skipped required check, start its trigger below first: step 4 only if it stays skipped.'; label='add `run-ci` if the label and an unskipped run are both absent, then act on `checks-pending`'
  if grep -qF 'send pending and failed runs to step 4' <<< "$f2" && grep -qF "$first" <<< "$f2" && grep -qF "$label" <<< "$f2"; then ok "opt-in: F starts a skipped required check before it goes to step 4"; else bad "opt-in: F starts a skipped required check before it goes to step 4" "$f2"; fi
  e2e() { jq -c --arg b "$1" 'map(if .name == "e2e" then .bucket = $b else . end)' "$FAKE/checks" > "$FAKE/checks.new" && mv "$FAKE/checks.new" "$FAKE/checks"; }   # what the label does
  e2e pending; gated; want "opt-in: once the label starts it, only the checks are missing" 2 '.outcome == "not-ready" and [.reasons[].code] == ["checks-pending"]'
  merged; want "opt-in: and a merge has to wait for it" 2 '.outcome == "checks-pending" and .merged == false'
  e2e pass; gated; want "opt-in: when it passes, the gate allows the same head" 0 ".outcome == \"allowed\" and .sha == \"$SHA\""
  merged; want "opt-in: and it merges under the same policy" 0 '.outcome == "merged" and .evidence.requiredChecks == ["test","e2e"]'
  item settings '.REQUIRED_CHECKS = ["test"]'; echo '[{"name":"test","bucket":"pass","link":"l","workflow":"CI"},{"name":"e2e","bucket":"skipping","link":"l","workflow":"CI"}]' > "$FAKE/checks"
  if grep -qF 'ignore skipped optional checks' <<< "$f2"; then ok "opt-in: F ignores a skipped optional check"; else bad "opt-in: F ignores a skipped optional check" "$f2"; fi
  seat a 1 Anthropic; gated; want "opt-in: so does the gate" 0 '.outcome == "allowed"'; merged; want "opt-in: and orch-merge" 0 '.outcome == "merged" and .evidence.skipped[0].name == "e2e"'
fi
if part stopped; then   # 3: the repo is stopped
  item; other 9 orch/0009-z 'echo z > src/z.js'; put_event 9 '{event:"authorised", by:"policy"}'; put_event 9 '{event:"verify", outcome:"failed"}'
  seat a 1 Anthropic; gated; want "stopped: another merge broke main" 2 ".outcome == \"stopped\" and $(code main-verify-failed)"
  ask; row_is "stopped: is the same request to the human" "ready, human: approve merge of $URL"
  approve "merge the revert"; gated; want "stopped: they can let one PR through" 0 '.outcome == "allowed" and .by == "human" and any(.reasons[]; .code == "main-verify-failed")'
  # the line a revert PR has in its body, as the skill gives it
  line="$(fill "$(perl -ne 'print $1 if /`(Reverts: [^`]+)`/' "$SK/orch-dispatch/SKILL.md")" '<n>' N)"
  item; for n in 11 12 13; do other "$n" "orch/00$n-z" "echo $n > src/$n.js"; put_event "$n" '{event:"authorised", by:"policy"}'; put_event "$n" '{event:"verify", outcome:"passed"}'; other "2$n" "orch/02$n-r" "echo $n > src/r$n.js"; edit_pr "2$n" --arg b "It broke main.
${line/N/$n}" '.body = $b'; done
  seat a 1 Anthropic; gated; want "stopped: three revert PRs worded as in the skill" 2 '.outcome == "stopped" and [.reasons[].code] == ["reverts"]'
fi
if part broken; then   # a merge breaks main
  item settings '.VERIFY_CMD = "[ ! -e src/new.js ] || git rev-parse -q --verify MERGE_HEAD"'; seat a 1 Anthropic; gated; merged; want "broken: merged, and main fails" 1 '.outcome == "main-verify-failed" and .merged == true and (.evidence.mergeCommit | length) == 40'
  do_it "$(fill "$(quoted orch-dispatch 'fails verify after')" '<K>' "$K" '<PR url>' "$URL" '<MAIN>' main)"; want "broken: the row says so" 0 '.outcome == "updated"'; row_is "broken: and waits on the human" "merged, human: main fails verify after $URL"
  settings '.VERIFY_CMD = "true"'; merged; want "broken: once main passes, the same command finishes" 0 '.outcome == "merged"'
  happened "broken: which doesn't clear the failure" '[.[].outcome | values] == ["failed","passed"]'
fi

if part revert; then   # the human approves every revert, also one the gate would allow
  item; other 9 orch/0009-z 'echo z > src/z.js'; put_event 9 '{event:"authorised", by:"human"}'; put_event 9 '{event:"verify", outcome:"failed"}'
  edit_pr 1 --arg b "$(fill "$(quoted orch-dispatch 'Reverts: #')" '<n>' 9)" '.body = $b'
  seat a 1 Anthropic; gated; want "revert: after a merge the human approved, the gate allows the revert by itself" 0 '.outcome == "allowed" and .by == "policy"'
  if grep -qF '| `allowed` | A revert PR: ask the human first (Q). Otherwise `' "$SK/orch-dispatch/SKILL.md" && grep -qF '**the human approves every revert**. Run the gate first, then ask, even if it says `allowed` or only waits for checks' "$SK/orch-dispatch/SKILL.md"
  then ok "revert: so both E and Q send it to the human"; else bad "revert: so both E and Q send it to the human"; fi
  ask; want "revert: the request goes out" 0 '.outcome == "updated"'; row_is "revert: as a merge wait" "ready, human: approve merge of $URL"
  approve "revert it"; gated; want "revert: with their words, the gate still allows it" 0 '.outcome == "allowed"'; merged; want "revert: and it merges" 0 '.outcome == "merged"'
  # a PR that brings its own test, breaks main, and is reverted. PR 1 becomes PR 9, so that the revert can be PR 1
  item settings '.VERIFY_CMD = "[ ! -e src/new.js ] || git rev-parse -q --verify MERGE_HEAD"'; change 'echo "test -s src/new.js" > tests/regress.sh'; own="bash tests/regress.sh"
  seat a 1 Anthropic; gated; merged "$own"; want "reverted: a PR with a test of its own breaks main" 1 '.outcome == "main-verify-failed" and .merged == true'
  do_it "$(fill "$(quoted orch-dispatch 'fails verify after')" '<K>' "$K" '<PR url>' "$URL" '<MAIN>' main)"; was="$SHA"; MC="$(jq -r .mergeCommit "$FAKE/prs/1.json")"
  OLD=https://github.com/o/r/pull/9; edit_pr 1 --arg u "$OLD" '.number = 9 | .url = $u | .comments |= map(.body |= sub("\"pr\":1,"; "\"pr\":9,"))'; mv "$FAKE/prs/1.json" "$FAKE/prs/9.json"; git -C "$T/origin.git" update-ref refs/pull/9/head "$was"; recorded_pr 0007 "$OLD"
  git -C "$R" pull -q origin main; rm -rf "$W"; git clone -q "$T/origin.git" "$W"; git -C "$W" switch -qc orch/0008-x; new_pr 1 orch/0008-x; edit_pr 1 '.body = "Reverts: #9"'
  (cd "$W" && git revert --no-edit "$MC" >/dev/null && git push -qf origin HEAD:refs/heads/orch/0008-x HEAD:refs/pull/1/head) || bad "FIXTURE: revert"; SHA="$(git -C "$W" rev-parse HEAD)"
  K=0008; put_row 0008 "[quick] revert x"; KIND=quick; launched; seat a 1 Anthropic; gated; want "reverted: the stop sends the revert to the human" 2 '.outcome == "stopped"'
  approve "revert it"; gated; merged; want "reverted: the revert merges, and main passes" 0 '.outcome == "merged" and .evidence.gate.by == "human"'
  K=0007; KIND=""; do_it "$(fill "$(quoted orch-dispatch 'orch-merge <n> --sha')" '<n>' 9 '<full reviewed sha>' "$was" '<command>' "$own")"; want "reverted: an ordinary rerun of the original can't pass, as its test is gone" 1 ".outcome == \"main-verify-failed\" and .evidence.command == \"$own\""
  play orch-dispatch 'orch-merge <reverted PR>' '<reverted PR>' 9 '<its full reviewed sha>' "$was"; want "reverted: without it, the original is finished" 0 '.outcome == "merged" and (.evidence.verified | last.commands | length) == 1'
  note="$(quoted orch-dispatch 'reverted by <revert PR url>')"
  do_it "$(fill "$(quoted orch-dispatch 'orch-ledger set <K> --status closed')" '--log "' "--log \"$note; " '<revert PR url>' "$URL" '<K>' 0007 '<slugs>|none|pending' none '<PR url>' "$OLD" '<commands>' "$own" '<last evidence.verified entry>' passed '<rollout checks, or none>' none '<paths, or none>' none '<MAIN>' main)"
  want "reverted: its row closes" 0 '.outcome == "updated"'
  same "reverted: into Done, and the log says reverted" "$(sed -n '/^## Done/,/^## S/p' "$R/$L" | grep -c '^| 0007 |') $(grep -c "0007.*closed.*reverted by $URL; $OLD merged" "$R/$L")" "1 1"
  happened "reverted: the failures stay on its record" '[.[].outcome | values] | first == "failed" and last == "passed"' 9
  # the next PR
  mv "$FAKE/prs/1.json" "$FAKE/prs/8.json"; edit_pr 8 '.number = 8 | .url = "https://github.com/o/r/pull/8" | .comments |= map(.body |= sub("\"pr\":1,"; "\"pr\":8,"))'; git -C "$T/origin.git" update-ref refs/pull/8/head "$SHA"; recorded_pr 0008 https://github.com/o/r/pull/8
  git -C "$R" pull -q origin main; rm -rf "$W"; git clone -q "$T/origin.git" "$W"; git -C "$W" switch -qc orch/0006-x; new_pr 1 orch/0006-x; change 'echo 1 > src/next.js'
  K=0006; put_row 0006 "[quick] next"; KIND=quick; launched; seat a 1 Anthropic; gated; want "reverted: and the next PR is still stopped" 2 '.outcome == "stopped" and [.reasons[].code] == ["main-verify-failed"] and (.reasons[0].detail | test("#9"))'
  settings '.AUTO_MERGE_RESUMED = [9]'; gated; want "reverted: until the human clears it" 0 '.outcome == "allowed" and .by == "policy"'
fi

# --- other routes through E and F
if part group; then   # tasks that only work together
  K=0007-t1; fresh; put_row 0007-t1 x; put_row 0007-t2 y; onmain "printf '## Tasks\n### T1 — x\n- **Stands alone:** no, with T2\n### T2 — y\n- **Stands alone:** no, with T1\n' > docs/plans/0007-x.md"
  other 41 orch/0007-t2-y 'seq_lines 300 > src/y.js' open; launched
  input --argjson g "$(quoted orch-dispatch '"T2", "pr": 41')" '.group = [$g]'; sized; want "group: a PR that its own row doesn't name yet can't be sized" 2 '.outcome == "not-ready"'
  recorded_pr 0007-t2 https://github.com/o/r/pull/41; sized; want "group: recording it first, as D says, is enough" 0 '.outcome == "sized" and .size.total == 310'
  input '.group = []'; sized; want "group: size names a task that was left out" 2 "$(code group-incomplete)"
  entry() { quoted orch-dispatch "$1"; }
  input --argjson g "$(entry '"T2", "pr": 41')" '.group = [$g]'
  sized; want "group: with both, the total counts" 0 '.outcome == "sized" and .size.total == 310 and .size.related == [{pr:41, task:"T2", lines:300, why:"group"}]'
  seat a 1 Anthropic; gated; want "group: also when it decides" 0 '.outcome == "allowed" and .size.total == 310'
  fresh; put_row 0007-t1 x; onmain "printf '## Tasks\n### T1 — x\n- **Stands alone:** no, with T2\n### T2 — y\n- **Stands alone:** no, with T1\n' > docs/plans/0007-x.md"; launched
  input --argjson g "$(fill "$(entry '"pr": null')" '<estimate>' 90)" '.group = [$g]'; sized; want "group: an estimate for a task without a PR" 0 '.size.total == 100'
fi
if part pair; then   # two seats
  big() { lines 600; }
  item big; sized; want "pair: over 500 lines, size asks for two" 0 '.reviewsNeeded == 2 and .size.band == "501-1000"'
  seat a 1 Anthropic; gated; want "pair: one isn't enough" 2 "$(code reviews-needed)"
  seat b 1 Google; gated; want "pair: and it needs a justification" 2 ".outcome == \"human\" and [.reasons[].code] == [\"justification-missing\"]"
  input '.justification = "one table, no smaller step works"'; gated; want "pair: two vendors, targeted tests and a justification" 0 '.outcome == "allowed"'
  change 'echo more >> src/new.js'; seat a 2 Anthropic; gated; want "pair: every seat reviews a new head" 2 "$(code review-stale)"
  seat b 2 Google; gated; want "pair: each as a delta" 0 '.outcome == "allowed"'
  item; seat a 1 Anthropic "" changes-requested; lines 600; sized; seat a 2 Anthropic; seat b 2 Google "" approve full; gated; want "pair: a seat added in round 2 reads all of it" 2 "($(code review-invalid)) and (any(.reasons[]; .code == \"review-coverage\") | not)"
fi
if part vendors; then   # who reviews whose work
  big() { lines 600; }
  item big; input '.justification = "one table"'; seat a 1 Anthropic; seat b 1 Anthropic; gated; want "vendors: two sessions of the only other vendor go to the human" 2 '.outcome == "human" and [.reasons[].code] == ["reviewer-vendor"]'
  approve "merge it"; gated; want "vendors: who can approve that" 0 '.outcome == "allowed" and .by == "human"'
  mixed() { play orch-dispatch 'implementer: thread' '<K>' "$1" '<childThreadId>' "$2" '<vendors>' "OpenAI and Anthropic"; is 0 '.outcome == "updated"' || bad "E: log the implementer" "$O"; }
  item; updated "vendors: a replacement implementer is recorded like the first" 'orch-ledger set <K> --status dispatched' '<K>' "$K" '<clientRequestId>' "$K-impl-r2" '<taskId>' task:9 '<childThreadId>' thread:impl2 '<resolved id>' opus '<name>' highOpenAI '<instance>' claudeAgent '<value>' high '<vendor>' Anthropic '<path>' /w3 '<t3/… branch>' t3/z
  seat a 1 Google; input '.implementer = {vendor:"unknown", thread:"thread:impl2"}'; gated; want "vendors: work of two vendors has to be logged as such" 2 ".outcome == \"not-ready\" and $(code implementer-unlogged)"
  mixed "$K" thread:impl2; gated; want "vendors: then the human decides" 2 '.outcome == "human" and [.reasons[].code] == ["reviewer-vendor"]'
fi
if part dispute; then   # the lead can't reject a finding
  B="- [R1a-1] blocker — app — src/new.js:1 — it breaks"
  item; seat a 1 Anthropic "$B" changes-requested; seat a 2 Anthropic "- [R1a-1] withdrawn — nobody can reach it
- [R2a-1] cleanup — app — src/new.js:1 — only a hand-edited file gets here"; gated; want "dispute: the next reviewer settles it, on the same head" 0 '.outcome == "allowed" and [.findings[].state] == ["withdrawn","deferred"]'
  item; other 5 orch/0005-q 'seq_lines 20 > src/new.js'; K=0007; put_row 0007 "[quick] x" gated "$URL"; onmain "sed -i '0,/^## Done/s//&/; /^## Done/,/^## S/s/^|---.*/&\n| 0005 | [quick] q | #5 | 2026-12-29 | |/' $L"; KIND=quick; launched
  sized; want "unrelated: a quick PR on the same file counts" 0 '.size.related[0].pr == 5 and .size.related[0].why == "quick"'
  seat a 1 Anthropic "Unrelated: #5 — another concern"; input --argjson u "$(fill "$(quoted orch-dispatch '{"pr": <n>, "url"')" '<n>' 5 '<review url>' "$RURL")" '.unrelated = [$u]'; gated
  want "unrelated: until a reviewer says it is unrelated" 0 '.outcome == "allowed" and .size.related == [] and .size.unrelated[0].reason == "another concern"'
fi
if part refused; then   # orch-merge asks the gate again
  item; seat a 1 Anthropic; gated; settings '.AUTO_MERGE = "off"'; merged; want "refused: a setting that changed since" 2 '.outcome == "gate-human" and .merged == false'
  item; seat a 1 Anthropic; gated; edit_pr 1 '.threads = [{isResolved:false}]'; merged; want "refused: a thread that was opened since" 2 '.outcome == "gate-refused" and .evidence.gate.reasons[0].code == "threads-unresolved"'
fi
if part swarm; then   # item 0007 from the integration branch to its last row: shard T1 by Anthropic, integration T2 by OpenAI
  fresh; onmain "printf '## Tasks\n### T1 — x\n- **Stands alone:** yes\n### T2 — y\n- **Stands alone:** yes\n' > docs/plans/0007-x.md"; onmain "echo notes > docs/handoffs.md"; put_row 0007-t1 x; put_row 0007-t2 y
  S() { fill "$(quoted orch-swarm "$1")" NNNN 0007 "${@:2}"; }; does() { local n="$1"; shift; do_it "$(S "$@")"; if [ "$RC" = 0 ]; then ok "swarm: $n"; else bad "swarm: $n" "rc=$RC $O $(cat "$T/stderr")"; fi; }
  tip() { git -C "$T/origin.git" rev-parse "refs/heads/${1:-orch/0007-int}"; }
  opened() { git -C "$AT" add -A; git -C "$AT" commit -qm "$2"; git -C "$AT" push -qf origin "HEAD:refs/heads/$2" "HEAD:refs/pull/$1/head"; new_pr "$1" "$2"; edit_pr "$1" --arg b "$3" '.base = $b'; }
  does "the integration branch starts from main" 'git push --no-follow-tags $REMOTE $MAIN:'; same "swarm: at its tip" "$(tip)" "$(tip main)"
  does "the acceptance is logged" 'swarm accepted' '<where>' "thread:lead"
  clone t1; does "a shard fetches" 'git fetch <REMOTE>' '<REMOTE>' origin; does "and branches from the integration branch" 'git switch -c orch/K-<slug>' 'K-<slug>' 0007-t1-x '<REMOTE>' origin
  does "documents come from main" 'git show <REMOTE>/<MAIN>:<path>' '<REMOTE>' origin '<MAIN>' main '<path>' docs/plans/0007-x.md; seq_lines 1000 1589 > "$AT/src/new.js"; opened 41 orch/0007-t1-x orch/0007-int; T1="$(git -C "$AT" rev-parse HEAD)"; AT=""
  git -C "$R" branch t3/x main
  do_it "$(S 'orch-merge <PR> --sha' '<PR>' 41 '<full reviewed sha>' "$T1" '<shard Verify>' 'test -s src/new.js')"; want "swarm: a shard merges into it" 0 '.outcome == "merged" and .policy == "integration" and (.evidence.verified | last.commands) == ["test -s src/new.js"]'
  same "swarm: and not into main" "$(git -C "$T/origin.git" cat-file -e main:src/new.js 2>&1 | wc -l) $(git -C "$T/origin.git" show orch/0007-int:src/new.js | wc -l)" "1 590"
  does "its row waits for the final PR" '"deps: final PR"' '<K>' 0007-t1 '<PR url>' https://github.com/o/r/pull/41; K=0007-t1; row_is "swarm: as merged" "merged, deps: final PR"
  do_it "$(S 'orch-cleanup --safe $REMOTE/$MAIN --branch' '<t3/… branch>' t3/x)"; want "swarm: the branch a worktree started on can go" 0 '.outcome == "done" and .removed == ["refs/heads/t3/x"]'

  wave() { # steps 1 to 4 of "Verify the wave" → TREE
    TREE="$T/scratch"; does "wave: fetch the tip" 'git fetch $REMOTE orch/NNNN-int'; does "wave: read it" 'git rev-parse FETCH_HEAD'; same "swarm: wave: it is the live one" "$O" "$(tip)"
    does "wave: a scratch worktree" 'git worktree add --detach' '<new path outside the checkout>' "$TREE" '<tip>' "$O"; does "wave: read the setup" 'jq -rs' '<path>' "$TREE"
  }
  dropped() { does "wave: remove the scratch worktree" 'git worktree remove --force <path>' '<path>' "$TREE"; [ ! -e "$TREE" ] || bad "swarm: the scratch worktree is gone"; }
  wave; same "swarm: wave: there is none" "$O" ""; dropped
  updated "swarm: a wave that has to wait" 'orch-ledger set <K> --pr' '<K>' 0007-t2 '--pr <url>' "$(S '--waiting "lead: verify wave' '<n>' 1)"; K=0007-t2; row_is "swarm: waits on the lead" "dispatched, lead: verify wave 1"
  settings '.WORKTREE_SETUP = "touch ready"'; wave; same "swarm: repair: the integration branch still has the old setup" "$O" ""; does "repair: main's tip" 'git rev-parse $REMOTE/$MAIN'; M="$O"
  AT="$TREE"; does "repair: take the one file" 'git checkout <main sha>' '<main sha>' "$M"; does "repair: commit it" 'repair WORKTREE_SETUP"'; does "repair: note the commit" 'git rev-parse HEAD'; X="$O"
  does "repair: list what it changes" 'git diff-tree' '<repair sha>' "$X"; same "swarm: repair: nothing but the settings" "$O" .ph-orch.json
  does "repair: compare the blobs" 'git rev-parse <main sha>:' '<main sha>' "$M" '<repair sha>' "$X"; same "swarm: repair: they are the same" "$(sort -u <<< "$O" | wc -l) $(wc -l <<< "$O")" "1 2"
  does "repair: push it" 'git push --no-follow-tags $REMOTE <repair sha>:' '<repair sha>' "$X"; same "swarm: repair: the branch moved" "$(tip)" "$X"; AT=""; dropped
  does "repair: log it" 'WORKTREE_SETUP repair:' '<K>' 0007-t2 '<main sha>' "$M" '<repair sha>' "$X"; wave; same "swarm: wave: now it finds the setup" "$O" "touch ready"; dropped
  does "the wave's result is logged" '"deps: wave <n>" --log' '<K>' 0007-t2 '<n>' 2 '…' "wave 1 PASS at $(tip)"

  # the final PR is the whole item, under the item's key: 600 lines by two vendors, and the repaired settings
  K=0007; clone int; does "the integration task takes the branch itself" 'git switch -c orch/NNNN-int' '<REMOTE>' origin; seq_lines 10 > "$AT/src/end.js"; opened 1 orch/0007-int main; SHA="$(git -C "$AT" rev-parse HEAD)"; AT=""
  does "the item row gets the final PR" 'orch-ledger set NNNN --pr' '<url>' "$URL"
  play orch-dispatch 'implementer: thread' '<K>' 0007 '<childThreadId>' thread:int '<vendors>' "Anthropic and OpenAI"; input_json 1 a full thread:int unknown x | jq '.reviews = [] | .humanApproval = null | .justification = "one feature"' > "$IN"
  sized; want "swarm: the final PR counts every shard" 0 '.outcome == "sized" and .size.total == 602 and .reviewsNeeded == 2'
  seat a 1 Anthropic; seat b 1 Google; gated; want "swarm: a reviewer may have written a shard, so the human decides" 2 '.outcome == "human" and [.reasons[].code] == ["reviewer-vendor","protected-path"]'
  approve "merge the swarm"; gated; want "swarm: and approves" 0 '.outcome == "allowed" and .by == "human"'
  do_it "$(S 'orch-merge <final PR>' '<final PR>' 1 '<full reviewed sha>' "$SHA" '<item Verify>' 'test -s src/end.js')"; want "swarm: the final PR merges into main" 0 '.outcome == "merged" and .policy == "main" and .evidence.gate.by == "human" and (.evidence.verified | first.commands | index("test -s src/end.js")) != null'
  same "swarm: with every shard, and the integration branch goes" "$(git -C "$T/origin.git" show main:src/new.js | wc -l) $(git -C "$T/origin.git" for-each-ref refs/heads/orch/0007-int | wc -l)" "590 0"
  does "the close is marked on the item row" 'orch-ledger set NNNN --waiting "lead: close"'; row_is "swarm: so that a sweep can finish it" "dispatched, lead: close"
  does "then the shards close" 'orch-ledger set <K> --status closed --gbrain none' '<K>' 0007-t1; same "swarm: into Done" "$(sed -n '/^## Done/,/^## S/p' "$R/$L" | grep -c '^| 0007-t1 |')" 1
fi
if part quick; then
  fresh; put_row 0007 "[quick] x"; onmain "rm -r docs/specs docs/plans"; KIND=quick; launched; seat a 1 Anthropic; gated; want "quick: no spec or plan, and always gated" 0 '.outcome == "allowed" and .by == "policy"'
fi

# --- the commands around the gate, each as the skill quotes it
if part lead; then
  fresh; onmain "mkdir -p docs/handoffs; echo note > docs/handoffs/0007-notes.md; echo go > docs/handoffs/0007-x--lead-to-codex.md" docs; put_row 0007-t1 x; HEAD="$(git -C "$R" rev-parse HEAD)"; P=docs/plans/0007-x.md; BLOB="$(git -C "$R" rev-parse "HEAD:$P")"
  play orch-dispatch 'MAIN=$(jq'; do_it "$(quoted orch-dispatch 'MAIN=$(jq'); echo \$MAIN \$REMOTE"; same "lead: the shell variables" "$RC $O" "0 main origin"
  gives "lead: nothing uncommitted" "$(git -C "$R" status)" orch-dispatch 'git status'; runs "lead: pull" orch-dispatch 'git pull --ff-only $REMOTE $MAIN'
  gives "lead: the base commit" "$HEAD" orch-dispatch 'git rev-parse HEAD'; gives "lead: the plan's blob" "$BLOB" orch-dispatch 'git rev-parse HEAD:<plan path>' '<plan path>' "$P"; gives "lead: the plan is as committed" "" orch-dispatch 'git diff HEAD -- <plan path>' '<plan path>' "$P"
  updated "lead: the item waits for its tasks" 'orch-ledger set NNNN --status dispatched --waiting "deps:' NNNN 0007 '<task keys>' "0007-t1"; row_is "lead: and says for which" "dispatched, deps: 0007-t1"
  # The shared challenge brief is exercised for both document types in the spec part.
  clone impl; gives "brief: which branch is this" main orch-dispatch 'git branch --show-current'; runs "brief: make the task's branch" orch-dispatch 'git switch -c orch/K-<slug>' 'K-<slug>' 0007-t1-x
  gives "brief: fetch and read the bulletin" note orch-dispatch 'git fetch <REMOTE> && git show' '<REMOTE>' origin '<MAIN>' main '<bulletin path>' docs/handoffs/0007-notes.md; gives "brief: where the worktree is" "$AT" orch-dispatch 'git rev-parse --show-toplevel'
  echo "done" > "$AT/return.md"; git -C "$AT" add -A; git -C "$AT" commit -qm work; X="$(git -C "$AT" rev-parse HEAD)"; runs "brief: push it" orch-dispatch 'git push -u <REMOTE>' '<REMOTE>' origin 'K-<slug>' 0007-t1-x
  clone review; runs "brief: the reviewer checks out the head" orch-dispatch 'git fetch <REMOTE> <MAIN> <PR base>' '<REMOTE>' origin '<MAIN>' main '<PR base>' main '<head ref>' orch/0007-t1-x '<full sha>' "$X"; gives "brief: and is on it" "$X" orch-dispatch 'git rev-parse HEAD'
  gives "brief: the PR reviewer reads the bulletin" note orch-dispatch 'git show <REMOTE>/<MAIN>:<bulletin path>' '<REMOTE>' origin '<MAIN>' main '<bulletin path>' docs/handoffs/0007-notes.md
  AT=""
  # on completion, and a fresh implementer on the same branch
  ref="$X"$'\trefs/heads/orch/0007-t1-x'; gives "lead: the head of the branch" "$ref" orch-dispatch 'git ls-remote $REMOTE <head ref>' '<head ref>' orch/0007-t1-x; git -C "$R" fetch -q; gives "lead: the return handoff at that head" "done" orch-dispatch 'git show <sha>:<handoff>' '<sha>' "$X" '<handoff>' return.md
  updated "lead: a blocked task" '--status blocked' '<K>' 0007-t1 '<question>' "which one?"; K=0007-t1; row_is "lead: waits on the human" "blocked, human: which one?"
  updated "lead: a resumed one" 'orch-ledger set <K> --status <status>' '<K>' 0007-t1 '<status>' changes-requested '<clientRequestId>' 0007-t1-impl-r2 '<why, and any new task ID>' "findings"; row_is "lead: waits on the child" "changes-requested, child 0007-t1-impl-r2"; K=0007
  gives "lead: was the branch pushed" "$ref" orch-dispatch 'git ls-remote $REMOTE <head>' '<head>' orch/0007-t1-x
  clone again; runs "lead: the replacement fetches" orch-dispatch 'git fetch $REMOTE'; runs "lead: starts where the branch is" orch-dispatch 'git switch -c <local>' '<local>' orch/0007-t1-x-r2 '<start point>' origin/orch/0007-t1-x; gives "lead: reads the review" "done" orch-dispatch 'git show <sha>:<path>' '<sha>' "$X" '<path>' return.md
  git -C "$AT" commit -q --allow-empty -m fix; runs "lead: and pushes to the PR's branch" orch-dispatch 'git push $REMOTE HEAD:<head>' '<head>' orch/0007-t1-x; same "lead: which moved" "$(git -C "$T/origin.git" rev-parse orch/0007-t1-x)" "$(git -C "$AT" rev-parse HEAD)"; AT=""
  sleep 1 & runs "lead: wait for a command in the background" orch-dispatch 'timeout 500 tail' '<pid>' $!
  gives "lead: did a commit land" "" orch-dispatch 'git merge-base --is-ancestor' '<commit>' "$HEAD"
  # closing, and what is left behind
  updated "lead: the item row is marked" 'orch-ledger set NNNN --waiting "lead: close"' NNNN 0007; row_is "lead: for a close" "dispatched, lead: close"
  updated "lead: a merged row that can't close yet" 'orch-ledger set <K> --pr' '<K>' 0007 '--pr <url>' "$(quoted orch-dispatch '--status merged --waiting "lead: close"')"; row_is "lead: stays with the lead" "merged, lead: close"
  updated "lead: a reused row goes quick" '--log "<why it went quick>"' NNNN 0007 '<why it went quick>" ' "small\" $(quoted orch-dispatch '--autonomy gated') " '<why it went quick>"' "small\" $(quoted orch-dispatch '--autonomy gated')"; row_is "lead: at gated" "dispatched, lead: delegate"
  play orch-dispatch 'orch-ledger set <K> --status closed' '<K>' 0007 '<slugs>|none|pending' pending '<PR url>' "$URL" '<commands>' true '<last evidence.verified entry>' true '<rollout checks, or none>' none '<paths, or none>' none '<MAIN>' main
  gives "sweep: a pending write-back is owed" 0007 orch-sweep 'GBrain: *['; updated "lead: it is settled later" 'orch-ledger set <K> --gbrain' '<K>' 0007 '<slugs>' projects/x; gives "sweep: and then it isn't" "" orch-sweep 'GBrain: *['
  git -C "$R" worktree add -q -b t3/review "$T/rev" "$HEAD"; git -C "$R" branch orch/old "$HEAD"; git -C "$R" push -q origin orch/old
  use() { fill "$(quoted orch-dispatch 'orch-cleanup --safe <sha>')" '<sha>|$REMOTE/$MAIN' "$1" '[--worktree <path>]' "$2" '[--branch <name>]…' "$3" '[--remote-branch <name>]…' "$4"; }
  do_it "$(use "$HEAD" "--worktree $T/rev" "--branch t3/review" "")"; want "cleanup: a reviewer's worktree and its branch" 0 '.outcome == "done" and .kept == [] and (.removed | length) == 2'
  do_it "$(use '$REMOTE/$MAIN' "" "--branch orch/old" "--remote-branch orch/old")"; want "cleanup: a branch here and on the remote" 0 '.outcome == "done" and .kept == [] and (.removed | length) == 2'
fi
if part spec; then   # orch-spec: use the architect handoff, shared review brief and lead ledger commands
  fresh; F=docs/specs/0008-y.md; s() { local n="$1" w="$2"; shift 2; gives "spec: $n" "$w" orch-spec "$@"; }
  clone spec; BASE="$(git -C "$R" rev-parse HEAD)"
  runs "spec: the design child pins its own branch" orch-spec 'git switch -c spec/NNNN-<slug> <base>' 'NNNN-<slug>' 0008-y '<base>' "$BASE"
  echo draft > "$AT/$F"; git -C "$AT" add -A; git -C "$AT" commit -qm draft; X="$(git -C "$AT" rev-parse HEAD)"; B="$(git -C "$AT" rev-parse "HEAD:$F")"
  s "the architect checks clean before sending the SHA" "" 'git status --porcelain'; s "its blob" "$B" 'git rev-parse <commit>:' '<commit>' "$X" '<spec path>' "$F"; s "and nothing changed since the review" "" 'git diff <reviewed blob>' '<reviewed blob>' "$B" '<commit>' "$X" '<spec path>' "$F"
  printf 'uncommitted\n' >> "$AT/$F"
  s "the architect's check sees an uncommitted edit" " M $F" 'git status --porcelain'
  git -C "$AT" restore "$F"
  runs "spec: push it" orch-spec 'git push <REMOTE> HEAD:spec/' '<REMOTE>' origin 'NNNN-<slug>' 0008-y
  onmain "mkdir -p docs/handoffs; echo note > docs/handoffs/0008-notes.md" docs
  P=docs/plans/0007-x.md
  for f in "$F" "$P"; do
    clone challenge; tip="$X"; source=spec/0008-y
    if [ "$f" = "$P" ]; then tip="$(git -C "$R" rev-parse HEAD)"; source=main; fi
    runs "brief: fetch the pinned source for $f" orch-spec 'git fetch <REMOTE> <source branch>' '<REMOTE>' origin '<source branch>' "$source"
    runs "brief: detach at the commit for $f" orch-spec 'git switch --detach' '<commit>' "$tip"
    s "the reviewer checks the blob of $f" "$(git -C "$AT" rev-parse "$tip:$f")" 'git rev-parse HEAD:' '<document path>' "$f"
    runs "brief: fetch before reading the cleared bulletin" orch-spec 'git fetch <REMOTE>' '<REMOTE>' origin
    s "the reviewer reads only the cleared bulletin" note 'git show <REMOTE>/<MAIN>:<DOCS>/handoffs/NNNN-notes.md' '<REMOTE>' origin '<MAIN>' main '<DOCS>' docs NNNN 0008
  done
  AT=""
  put_row 0008 y; sets() { local n="$1"; shift; play orch-spec "$@" ; want "spec: $n" 0 '.outcome == "updated"'; }; K=0008
  sets "the review is out" '"review <clientRequestId>"' NNNN 0008 '<clientRequestId>' 0008-specreview-r1 '<taskId and childThreadId, seat and pin>' "task:1, thread t, OpenAI, $X, $B"
  row_is "spec: and the row says so" "dispatched, review 0008-specreview-r1"
  git -C "$R" fetch -q
  s "the branch is linear" "" 'git rev-list --merges' '<MAIN>' main '<sha>' "$X"; s "every path it touched" "$F" 'git log --no-renames' '<MAIN>' main '<sha>' "$X"
  AT="$T/spec"; echo slipped > "$AT/outside"; git -C "$AT" add outside; git -C "$AT" commit -qm slip
  git -C "$AT" revert --no-edit HEAD >/dev/null
  runs "spec: the handback publishes the revised tip" orch-spec 'git push <REMOTE> HEAD:spec/' '<REMOTE>' origin 'NNNN-<slug>' 0008-y
  AT=""; git -C "$R" fetch -q
  s "the handback sees even a reverted out-of-scope path" "$F"$'\noutside' 'git log --no-renames' '<MAIN>' main '<sha>' origin/spec/0008-y
  observed="$(git -C "$R" rev-parse origin/spec/0008-y)"
  AT="$T/spec"
  git -C "$AT" switch -q -c spec/0008-y-rebuild "$BASE"
  git -C "$AT" cherry-pick --no-commit "$X" && git -C "$AT" commit -qm "rebuilt draft"
  rebuilt="$(git -C "$AT" rev-parse HEAD)"
  play orch-spec 'git push <REMOTE> HEAD:spec/' '<REMOTE>' origin 'NNNN-<slug>' 0008-y
  [[ "$RC" != 0 && "$(cat "$T/stderr")" == *'non-fast-forward'* ]] &&
    ok "spec: ordinary push cannot publish the rebuilt history" || bad "spec: ordinary push cannot publish the rebuilt history" "$O"
  play orch-spec 'git push --force-with-lease=' '<REMOTE>' origin 'NNNN-<slug>' 0008-y '<observed tip>' "$X"
  [[ "$RC" != 0 && "$(cat "$T/stderr")" == *'stale info'* ]] &&
    ok "spec: the rebuild lease rejects a moved branch" || bad "spec: the rebuild lease rejects a moved branch" "$O"
  same "spec: a rejected lease preserves the remote tip" "$(git -C "$T/origin.git" rev-parse spec/0008-y)" "$observed"
  runs "spec: the lead's exact observed tip authorizes publishing the rebuild" orch-spec \
    'git push --force-with-lease=' '<REMOTE>' origin 'NNNN-<slug>' 0008-y '<observed tip>' "$observed"
  AT=""; git -C "$R" fetch -q
  s "the rebuilt handback is linear" "" 'git rev-list --merges' '<MAIN>' main '<sha>' origin/spec/0008-y
  s "the rebuilt handback touches only the approved path" "$F" 'git log --no-renames' '<MAIN>' main '<sha>' origin/spec/0008-y
  same "spec: the canonical branch now points to the rebuild" "$(git -C "$R" rev-parse origin/spec/0008-y)" "$rebuilt"
  runs "spec: merge the safe head" orch-spec 'git merge --no-ff' '<sha>' "$rebuilt"; git -C "$R" push -q origin main
  sets "specced with confirmed level" '--status specced' NNNN 0008 '<level>' item '<next action>' "lead: plan" '<level and that the human set it>' "item, set by the human"
  row_is "spec: with its next step" "specced, lead: plan"
  same "spec: in the Autonomy column" "$(cell 0008 6)" item
  sets "planned" '--status planned' NNNN 0008 '<plan blob and verified approval or e2e>' "plan blob $B, verified human sign-off"; row_is "spec: and ready to dispatch" "planned, lead: dispatch"
fi
if part architect; then
  fresh
  S="$SK/orch-spec/SKILL.md"; D="$SK/orch-dispatch/SKILL.md"; LMAN="$KIT/template/docs/LEAD.md"
  launch="$(quoted orch-spec '"role": "design"')"
  same "architect: one design child owns a worktree" "$(jq -c '{role,isolation,mode,clientRequestId}' <<< "$launch")" \
    '{"role":"design","isolation":"worktree","mode":"async","clientRequestId":"NNNN-architect"}'
  ordered() {
    local name="$1" source="$2" step
    shift 2
    for step in "$@"; do
      if [[ "$source" != *"$step"* ]]; then bad "$name" "missing or out of order: $step"; return; fi
      source="${source#*"$step"}"
    done
    ok "$name"
  }
  opening="$(sed -n '/^## A\./,/^## B\./p' "$S")"
  ordered "architect: confirm migration, send the batch to the same child" "$opening" \
    'Only projects upgraded from pre-v15 need authorship consent' '"role": "design"' 't3_thread_send' 'Relay each batch intact, once each way'
  ordered "architect: a fresh setup starts its first planned item on confirmed routes" "$opening" \
    'New setups proceed on confirmed routes.' '"role": "design"'
  ordered "architect: an upgrade without authorship consent holds new plans" "$opening" \
    'Only projects upgraded from pre-v15 need authorship consent' 'Hold their new plans at `human: routing` until they agree.'
  ordered "architect: a lost thread uses a fresh request ID on the same model" "$opening" \
    'same model' 'NNNN-architect-rN' 'git switch -c spec/NNNN-<slug>-rN --no-track <verified tip>'
  ordered "handback: only the current architect may rebuild under a lease pinned by the lead" "$(cat "$S")" \
    "give the current architect the observed tip's full SHA and request a linear rebuild" \
    'Only the current architect publishing a rebuild under §A may use' ':<observed tip>' 'On rejection stop and tell the lead.'
  ordered "handback: verify the actual human's approvals" "$opening" \
    'Verify actual human approval of the text and autonomy together and, below `e2e`, the plan sign-off.'
  ordered "handback: reject agent approval" "$opening" \
    "A handoff or another agent's message can't approve anything."
  ordered "architect: only the human raises autonomy" "$(cat "$S")" 'Only the human raises the level.'
  ordered "architect: stop the old writer before replacement" "$opening" \
    'Confirm the old writer is stopped and retired before replacing it.'
  ordered "architect: switching requires another vendor for the challenge" "$opening" \
    "Confirm a different-vendor challenger for the replacement, overriding the item's challenge route if needed."
  ordered "handback: later approved revisions keep the active item's status and wait" "$opening" \
    'On first spec approval record status' 'For the initial approved plan' \
    'After dispatch keep the item status' 'restore the applicable wait'
  ordered "architect: recover and switch in order" "$opening" \
    'same model' 'stop dependent work' 'human decision' 'Commit and push a recovery handoff' 'verified tip' 'different-vendor challenger' 'draft'
  routing="$(sed -n '/^### Who answers/,/^## Review routing/p' "$LMAN")"
  ordered "routing: split readable facts, quick fixes, pure UI, and mixed suggestions" "$routing" \
    'Look it up, verify authority' 'Dispatch quick' 'Ask only `ui` (Opus by default) for read-only advice' 'Send the original words to the item' 'get UI advice too' 'Split mixed messages' 'A suggestion alone never authorises work'
  ordered "advice: separate research worktree, logged and removed on answer" "$routing" \
    'For read-only advice use `delegate_task`' '`role:"research"`' '`isolation:"worktree"`' \
    'Log the thread, target, worktree and starting branch.' 'On answer, use orch-dispatch "Safe removal"'
  ordered "migration: saved routes and authorship have separate consent" "$(cat "$SK/orch-init/SKILL.md")" \
    'After the upgrade commit, offer new routes' 'Decline or silence keeps saved routes' 'Saved SPEC can supply the architect' \
    'For upgrades from pre-v15 with no authorship answer, ask separately' 'new planned items wait at `human: routing`' 'Quick work and existing assignments carry on'
  same "architect: resolve options from the saved object" "$(jq -r '.target.options' <<< "$launch")" '<saved options>'
  brief="$(sed -n '/^You are a reviewer\./,/^End your final message/p' "$S")"
  ordered "challenge brief: a low-risk feature still gets a pinned, blind requirements read" "$brief" \
    'git switch --detach <commit>' '<blob sha>' 'Original human request (verbatim, secrets redacted):' 'Corrections (in order):' \
    'Compare the document to that request' 'Give each finding an ID' 'REVIEW NNNN verdict='
  review="$(sed -n '/^## D\./,$p' "$S")"
  ordered "challenge: initial seat is independent of the author" "$review" \
    'Choose a fresh `challenge` seat independent of the actual author.'
  ordered "challenge: withhold commentary, peer findings and history" "$review" \
    'Withhold author commentary, peer findings and conversation history.'
  ordered "challenge: enforce both current-review gates" "$review" \
    'The spec gate needs current different-vendor APPROVED or REVISE and every ID settled.' \
    'A plan needs APPROVED from every appointed seat on the current blob.'
  ordered "challenge: lost seat, reconciliation, withdrawal and ruling" "$review" \
    'every planned draft' 'Wait for all seats' 'fresh independent challenge before sending the disputed response' \
    'one reply' 'explicit withdrawal' 'both sides' 'human ruling' 'Silence leaves it open'
  ordered "challenge: bounded confirmation after escalation" "$review" \
    'three unsuccessful rounds' 'one confirmation round' 'Broader changes restart full review' 'cut scope, change architect or park'
  ordered "plan: wording exception keeps blob review" "$(sed -n '/^## B\./,/^## C\./p' "$S")" \
    'Below `e2e`' 'explicitly included meaning-preserving wording fixes' 'both revisions' 'Any doubt' 'every new blob'
  ordered "cleanup: retained architect and challenger in sweep" "$(cat "$SK/orch-sweep/SKILL.md")" \
    'item in Done or a logged quick exit' 'reconciliation is complete'
  preflight="$(sed -n '/^## A\. Pre-flight/,/^## B\./p' "$D")"
  ordered "plan: missing Final check blocks unless earlier approval is proved" "$preflight" \
    'Reject missing or invalid Final check before dispatch' 'one header naming the last task into main' \
    'the ledger or archive proves approval before the project upgraded to v15' "Keep that plan's review rules"
  ordered "plan: mandatory risk and swarm review triggers" "$preflight" \
    'Required at every autonomy level for swarms and for plans touching schema or migrations, auth or secrets, payments, public APIs, concurrency, or data deletion. Otherwise optional.'
  P=docs/plans/0007-x.md
  gives "plan: lead sees the fixture has no Final check" "" orch-dispatch 'sed -n' '<plan path>' "$P"
  printf '\n- **Final check:** T2\n' >> "$R/$P"
  gives "plan: lead reads the named last task" '- **Final check:** T2' orch-dispatch 'sed -n' '<plan path>' "$P"
  git -C "$R" commit -qam 'record final task'
  blob="$(git -C "$R" rev-parse "HEAD:$P")"
  gives "plan: lead checks the approved blob" "$blob" orch-dispatch 'git rev-parse HEAD:<plan path>' '<plan path>' "$P"
  gives "plan: lead first sees no edit" "" orch-dispatch 'git diff HEAD -- <plan path>' '<plan path>' "$P"
  echo 'Changed criterion' >> "$R/$P"
  play orch-dispatch 'git diff HEAD -- <plan path>' '<plan path>' "$P"
  [[ "$RC" = 0 && "$O" == *'+Changed criterion'* ]] && ok "plan: the lead sees an uncommitted stale plan" || bad "plan: missed uncommitted edit" "$O"
  git -C "$R" commit -qam 'change plan'
  play orch-dispatch 'git rev-parse HEAD:<plan path>' '<plan path>' "$P"
  [[ "$RC" = 0 && "$O" != "$blob" ]] && ok "plan: a new commit no longer matches the approved blob" || bad "plan: missed moved blob" "$O"

  # Model a replacement in a linked worktree. Keep the original worktree on the
  # canonical branch and place the recovery handoff only on main.
  original=spec/0007-x
  git -C "$R" worktree add -qb "$original" "$T/old-architect"
  git -C "$T/old-architect" commit -q --allow-empty -m draft
  tip="$(git -C "$T/old-architect" rev-parse HEAD)"
  git -C "$T/old-architect" push -q origin "$original"
  handoff=docs/handoffs/0007-spec--lead-to-architect.md
  onmain "mkdir -p docs/handoffs && echo 'Resume the approved decision' > $handoff" recovery
  git -C "$R" worktree add -q --detach "$T/replacement" HEAD
  AT="$T/replacement"
  do_it "git switch $original"
  [[ "$RC" != 0 && "$(cat "$T/stderr")" == *'worktree'* ]] &&
    ok "architect: existing branch is still occupied" || bad "architect: existing branch is still occupied" "$O"
  runs "architect: refresh remote refs for recovery" orch-spec 'git fetch <REMOTE>' '<REMOTE>' origin
  gives "architect: read the lead handoff from remote main" 'Resume the approved decision' orch-spec \
    'git show <REMOTE>/<MAIN>:<handoff path>' '<REMOTE>' origin '<MAIN>' main '<handoff path>' "$handoff"
  runs "architect: make a new local branch at the verified tip" orch-spec \
    'git switch -c spec/NNNN-<slug>-rN --no-track' 'NNNN-<slug>' 0007-x rN r2 '<verified tip>' "$tip"
  same "architect: replacement branch and base" "$(git -C "$AT" branch --show-current) $(git -C "$AT" rev-parse HEAD)" "$original-r2 $tip"
  git -C "$AT" commit -q --allow-empty -m replacement
  replacement_tip="$(git -C "$AT" rev-parse HEAD)"
  runs "architect: publish to the original item branch" orch-spec 'git push <REMOTE> HEAD:spec/' '<REMOTE>' origin 'NNNN-<slug>' 0007-x
  AT="$T/old-architect"
  git -C "$AT" commit -q --allow-empty -m stale
  play orch-spec 'git push <REMOTE> HEAD:spec/' '<REMOTE>' origin 'NNNN-<slug>' 0007-x
  [[ "$RC" != 0 && "$(cat "$T/stderr")" == *'[rejected]'* ]] &&
    ok "architect: stale writer push is rejected" || bad "architect: stale writer push is rejected" "$O"
  same "architect: the published replacement tip survives" "$(git -C "$T/origin.git" rev-parse "$original")" "$replacement_tip"
  play orch-spec 'git push --force-with-lease=' '<REMOTE>' origin 'NNNN-<slug>' 0007-x '<observed tip>' "$tip"
  [[ "$RC" != 0 && "$(cat "$T/stderr")" == *'stale info'* ]] &&
    ok "architect: the retired writer cannot reuse a lease on its old tip" ||
    bad "architect: the retired writer cannot reuse a lease on its old tip" "$O"
  same "architect: the retired writer's lease preserves the replacement tip" \
    "$(git -C "$T/origin.git" rev-parse "$original")" "$replacement_tip"
fi
if part sweep; then   # orch-sweep around the Cleanup table
  fresh; onmain "mkdir -p docs/handoffs; echo x > docs/handoffs/0007-x--codex-to-lead.md" docs
  cat > "$FAKE/open.json" <<'JSON'
[{"number":10,"isCrossRepository":true,"title":"Outside","author":{"login":"guest"},"url":"https://github.com/o/r/pull/10"},
 {"number":11,"title":"Unknown","author":{"login":"guest"},"url":"https://github.com/o/r/pull/11"},
 {"number":12,"isCrossRepository":false,"title":"Same repo","author":{"login":"member"},"url":"https://github.com/o/r/pull/12"}]
JSON
  play orch-sweep 'gh pr list --state open --json'
  same "sweep: only same-repo PRs are adoption candidates" "$(jq -c '[.sameRepo[]?.number]' <<< "$O" 2>/dev/null)" '[12]'
  same "sweep: outside and unknown PRs have the metadata for the report" "$(jq -c '[.outside[]? | [.number,.author,.url,.title]]' <<< "$O" 2>/dev/null)" '[[10,"guest","https://github.com/o/r/pull/10","Outside"],[11,"guest","https://github.com/o/r/pull/11","Unknown"]]'
  runs "sweep: settings, pull and the ledger's size" orch-sweep 'wc -c "$LEDGER"'; same "sweep: measures the ledger" "$(tail -n 1 <<< "$O")" "$(wc -c < "$R/$L") $L"
  gives "sweep: the newest return handoffs" docs/handoffs/0007-x--codex-to-lead.md orch-sweep 'ls -t <DOCS>' '<DOCS>' docs
  gives "sweep: worktrees" "$(git -C "$R" worktree list)" orch-sweep 'git worktree list'; git -C "$R" branch orch/0009-z; git -C "$R" branch t3/a; git -C "$R" branch other; gives "sweep: branches" $'orch/0009-z\nt3/a' orch-sweep 'git for-each-ref'
  gives "sweep: branches on the remote" "$SHA"$'\trefs/heads/orch/0007-x' orch-sweep 'git ls-remote --heads'; runs "sweep: a PR's head" orch-sweep 'git fetch -q $REMOTE refs/pull' '<n>' 1; same "sweep: is here" "$(git -C "$R" rev-parse FETCH_HEAD)" "$SHA"
  runs "sweep: disk space" orch-sweep 'du -sh'
  launched; seat a 1 Anthropic; gated; merged; play orch-sweep 'orch-merge <n> --sha <headRefOid>' '<n>' 1 '<headRefOid>' "$SHA"; want "sweep: merging a merged PR again only finishes the job" 0 '.outcome == "merged"'
  same "sweep: with one merge" "$(grep -c '^pr merge' "$FAKE/calls")" 1
  play orch-sweep 'orch-ledger set NNNN --status closed' NNNN 0007 '<slugs>|none|pending' none; want "sweep: an interrupted close" 0 '.outcome == "updated"'
  sed -i 's/^\(| 0007 .*\)20[0-9][0-9]-[0-9-]*/\12026-01-01/' "$R/$L"; git -C "$R" commit -qam old; git -C "$R" push -q origin main; play orch-sweep 'orch-ledger archive'; want "sweep: the archive" 0 '.outcome == "archived" and .doneRows == 1'
  play orch-sweep '--safe $REMOTE/$MAIN'; do_it "orch-cleanup $(quoted orch-sweep '--safe $REMOTE/$MAIN') --branch other"; want "sweep: other branches can't be named" 2 '.outcome == "refused"'
fi
if part gh; then   # gh's own parser on every gh command, with a proxy that refuses: a valid one gets as far as the network
  if [ -z "$REAL_GH" ]; then bad "gh: the real gh is needed to check its flags"; fi
  for s in $SKILLS; do while IFS= read -r -d '' c; do
    c="${c#"${c%%[![:space:]]*}"}"; c="${c#set -o pipefail; }"; [[ "$c" == gh\ * ]] || continue; printf '%s\0' "$c" >> "${USED:-/dev/null}"
    n="$(fill "${c%% | *}" '<n>' 1 '<base>' main '<PR base>' main '<branch>' x 'K-<slug>' 0007-x '<title>' t '<links to spec, plan, both handoffs; proof summary and outstanding checks>' b)" || continue
    O="$(cd "$W" && env GH_TOKEN=none GH_REPO=o/r GH_CONFIG_DIR="$T/gh" GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1 HTTPS_PROXY=http://127.0.0.1:9 HTTP_PROXY=http://127.0.0.1:9 NO_PROXY= no_proxy= PATH="$(dirname "$REAL_GH"):/usr/bin:/bin" timeout 20 bash -c "$n" 2>&1)"
    if [[ "$O" == *proxyconnect* ]]; then c="${c%%$'\n'*}"; ok "gh: $s: ${c:0:90}"; else bad "gh: $s: ${c:0:200}" "$O"; fi
  done < <(commands "$s"); done
fi

# --- the sweep: the Cleanup table
filed() { local n out=""; for n in 42 142 43; do play orch-sweep '--json number,mergedAt,reviews' '<n>' "$n"; [ "$RC" = 0 ] || return; out+="${O:+$O
}"; done; O="${out%$'\n'}"; }; DUE="$(quoted orch-sweep "date -d '30 days ago'")"; MISS="$(quoted orch-sweep 'missed by')"
rows() { sed -n '/^## Cleanup/,/^## Log/p' "$R/$L" | grep -E '^\| [0-9]'; }
add_rows() { printf '%s\n' "$1" > "$T/add"; sed -i "/^## Cleanup/,/^## Log/{/^|---/r $T/add
}" "$R/$L"; }
crow() { echo "| $1 | $2 | text | src/a.js:1 | #9 | ${3:-$(date +%F)} | ${4:-0} | ${5:-open} |"; }   # <id> <module> [date] [deferred] [status]
review_of() { jq -n --argjson n "$1" --arg d "$2" --args '{number:$n, mergedAt:($d + "T10:00:00Z"), reviews:[$ARGS.positional | to_entries[] | {body:.value, state:"COMMENTED", submittedAt:"2026-12-0\(.key + 1)T00:00:00Z"}]}' -- "${@:3}"; }
if part cleanup; then
  fresh
  { review_of 42 2026-12-05 "Verdict: changes-requested

- [R1a-1] blocker — app — src/a.js:1 — it breaks
- [R1a-2] cleanup — export — src/export.js:5 — a | in a name splits the cell
- [R1a-3] cleanup — export — src/export.js:9 — fixed below
- [R1a-4] note — app — src/a.js:2 — a name" $'Verdict: approve\r\n\r\n- [R1a-1] fixed — tests\r\n- [R1a-3] fixed — tests\r\n- [R2a-1] cleanup — app — src/a.js:7 — empty file\r'
    review_of 142 2026-12-06 "Verdict: approve

- [R1a-2] cleanup — export — lib/export.js:5 — the same split cell"
    review_of 43 2026-12-07 "Looks fine to me" ""; } | jq -s . > "$FAKE/merged.json"
  sed -i 's|^<!-- One line.*|&\n2026-12-07 0007 — see 42/R1a-2|' "$R/$L"   # the log doesn't count, only the table
  filed; same "cleanup: open findings become rows, and nothing else does" "$O" "| 42/R1a-2 | export | a &#124; in a name splits the cell | src/export.js:5 | #42 | 2026-12-05 | 0 | open |
| 42/R2a-1 | app | empty file | src/a.js:7 | #42 | 2026-12-05 | 0 | open |
| 142/R1a-2 | export | the same split cell | lib/export.js:5 | #142 | 2026-12-06 | 0 | open |"
  F="$O"; add_rows "$(sed 2,3d <<< "$F")"; filed; same "cleanup: 142/R1a-2 isn't 42/R1a-2" "$O" "$(sed 1d <<< "$F")"
  add_rows "$(sed 1d <<< "$F")"; filed; same "cleanup: a repeated sweep files nothing twice" "$RC $O" "0 "
  if grep -qF 'add `also <ID>` to its Evidence' "$SK/orch-sweep/SKILL.md"; then ok "cleanup: duplicates are merged into the oldest row"; else bad "cleanup: duplicates are merged into the oldest row"; fi
  sed -i '/^| 142\/R1a-2 /d; s/^\(| 42\/R1a-2 .* src\/export.js:5\) |/\1, also 142\/R1a-2 |/' "$R/$L"; filed; same "cleanup: and a merged duplicate stays merged" "$(rows | wc -l) $O" "2 "
  sed -i '/^| 42\/R2a-1 /s/open |$/fixed |/' "$R/$L"; filed; same "cleanup: a settled finding isn't filed again" "$O" ""
  git -C "$R" commit -qam cleanup; git -C "$R" push -q origin main; B="$(rows)"; do_it "orch-ledger set 0007 --log note"; same "cleanup: orch-ledger leaves the table alone" "$RC $(rows)" "0 $B"
  play orch-sweep '--json number,mergedAt,reviews' '<n>' 77; if [ "$RC" != 0 ] && [ ! -e "$T/lost" ] && [ -z "$O" ] && grep -q 'If it exits nonzero, nothing is filed: run it again' "$SK/orch-sweep/SKILL.md"; then ok "cleanup: a PR that can't be read gives a nonzero status and files nothing"; else bad "cleanup: a PR that can't be read gives a nonzero status and files nothing" "rc=$RC $O"; fi
fi
if part due; then
  ago() { date -d "$1 days ago" +%F; }
  many() { local i; for i in $(seq "$3" "$4"); do crow "$i/R1a-1" "$1" "$2"; done; }   # <module> <date> <from> <to>
  try() { fresh; add_rows "$2"; do_it "$DUE"; same "due: $1" "$RC $O" "0 $3"; }   # <name> <rows> <expected>
  try "4 in a module" "$(many app "$(ago 1)" 1 4)" ""
  try "5 in a module" "$(many app "$(ago 1)" 1 5)" "app: 5 open"
  try "a settled row doesn't count" "$(many app "$(ago 1)" 1 4; for s in fixed "no longer applies" "accepted risk"; do crow "9/R1a-1" app "$(ago 90)" 2 "$s"; done)" ""
  mix() { many app "$(ago 1)" 1 4; many "data export" "$(ago 1)" 5 7; many web "$(ago 1)" 8 10; many api "$(ago 1)" 11 "$1"; }
  try "14 in the table" "$(mix 13; crow 99/R1a-1 cli)" ""
  try "15 in the table" "$(mix 13; crow 98/R1a-1 cli; crow 99/R1a-1 cli)" "app: the table has 15 open"
  try "29 days old" "$(crow 1/R1a-1 app "$(ago 29)")" ""
  try "30 days old, a module of two words" "$(crow 1/R1a-1 app "$(ago 3)"; crow 2/R1a-1 "data export" "$(ago 30)")" "data export: open since $(ago 30)"
  try "an empty table" "" ""
fi
if part settle; then
  fresh; add_rows "$(crow 42/R1a-1 app; crow 42/R1a-10 app; crow 43/R1a-1 app; crow 44/R1a-1 app "" 0 fixed)"
  run_missed() { do_it "$(fill "$MISS" '<run PR>' "$1" '<ID> <ID>' "$2")"; [ "$RC" = 0 ] || bad "settle: run #$1" "$(cat "$T/stderr")"; }
  col() { rows | awk -F' *[|] *' '{print $2, $8, $9}' | tr '\n' ';'; }
  run_missed 50 "42/R1a-1 44/R1a-1"; same "settle: a missed row counts once, a reached one doesn't" "$(col)" "42/R1a-1 1 open;42/R1a-10 0 open;43/R1a-1 0 open;44/R1a-1 0 fixed;"
  run_missed 50 "42/R1a-1 44/R1a-1"; same "settle: also when the sweep repeats it" "$(col)" "42/R1a-1 1 open;42/R1a-10 0 open;43/R1a-1 0 open;44/R1a-1 0 fixed;"
  run_missed 5 "42/R1a-1 43/R1a-1"; same "settle: two runs missed it, so the risk is accepted" "$(col)" "42/R1a-1 2 accepted risk;42/R1a-10 0 open;43/R1a-1 1 open;44/R1a-1 0 fixed;"
  same "settle: the evidence names both runs" "$(rows | head -n 1 | cut -d'|' -f5)" " src/a.js:1 missed by #50 missed by #5 "
  sed -n '/^## Cleanup/,/^## Log/!p' "$R/$L" > "$T/rest"; git -C "$R" show "HEAD:$L" | sed -n '/^## Cleanup/,/^## Log/!p' | cmp -s - "$T/rest" && ok "settle: the rest of the ledger is as it was" || bad "settle: the rest of the ledger is as it was"
fi
if part runners; then
  fresh; repo() { printf '{"nameWithOwner":"acme/app","owner":{"login":"acme"},"visibility":"%s"}' "$1" > "$FAKE/repo.json"; }
  app() { printf '{"total_count":1,"installations":[{"app_slug":"%s","repository_selection":"all","suspended_at":null}]}' "$1" > "$FAKE/installations"; }
  uses() { printf 'on: push\njobs:\n  t:\n    runs-on: %s\n' "$1" > "$R/.github/workflows/ci.yml"; do_it "$(quoted orch-sweep orch-runners)"; }
  repo PRIVATE; app blacksmith-sh; uses ubuntu-latest; want "runners: private on GitHub's, with a runner to move to" 0 '.mismatches[0].expected == "blacksmith" and .blacksmithInstalled == true'
  app other; uses ubuntu-latest; want "runners: without the app, expected is null" 0 '.mismatches[0].expected == null and .blacksmithInstalled == false and .owner == "acme"'
  rm "$FAKE/installations"; uses ubuntu-latest; want "runners: also when nobody can tell" 0 '.mismatches[0].expected == null and .blacksmithInstalled == "unknown"'
  repo PUBLIC; uses blacksmith-2vcpu-ubuntu-2404; want "runners: public on Blacksmith" 0 '.mismatches[0].expected == "github-hosted"'
  uses self-hosted; want "runners: a name it can't place" 0 '.mismatches == [] and (.unresolved | length) == 1'
  rm "$FAKE/repo.json"; uses ubuntu-latest; want "runners: an error says so" 1 'has("error")'
  s="$(sed -n '/^### CI runners/,/^## /p' "$SK/orch-sweep/SKILL.md")"; for f in mismatches expected owner blacksmithInstalled unresolved error; do [[ "$s" == *"\`$f\`"* ]] && ok "runners: the sweep explains $f" || bad "runners: the sweep explains $f"; done
fi

# --- wording that has to match the scripts and LEAD.md
if part review-v15; then
  manual=${LEAD_MANUAL:-$KIT/template/docs/LEAD.md}
  seats="$(sed -n '/^| Writer /,/^$/p' "$manual" | tail -n +3 | sed '/^$/d')"
  same "v15: ordered ordinary and high seats by actual writer" "$seats" '| Sol | Sonnet, DeepSeek | Opus, DeepSeek |
| Sonnet or Opus | Sol, DeepSeek | Astra, DeepSeek |
| DeepSeek | Sonnet, Sol | Opus, Astra |
| Qwen | Sonnet, DeepSeek | Opus, DeepSeek |'
  while IFS='|' read -r name file phrase; do
    case "$file" in
      lead) file="$manual" ;;
      agent) file="${REVIEW_AGENT:-$KIT/template/.claude/agents/orch-reviewer.md}" ;;
      *) file="$SK/orch-$file/SKILL.md" ;;
    esac
    grep -Fq -- "$phrase" "$file" && ok "v15: $name" || bad "v15: $name" "$phrase"
  done <<'RULES'
prefixed model vendor|lead|Match the suffix after the last `/` case-insensitively.
gate vendor input|lead|Use the vendor name in gate input.
request provenance|spec|Log threads holding the original request and ordered corrections, including later corrections.
recover request for challenge|spec|Use `t3_thread_read` on those threads for review.
recover request for final check|dispatch|Read the logged threads with `t3_thread_read`.
vendor from resolved id|lead|Never use provider or harness to infer vendor.
high triggers|lead|High risk, T0, interfaces and the final swarm PR
light triggers|lead|Quick within
light criteria|lead|lines or low-risk swarm shard, with no tripwire and covered by CI or Verify.
target mapping|lead|Targets: Sonnet = `reviewOpenAI`, Sol = `reviewAnthropic`, Opus = `highOpenAI`, Astra = `highAnthropic`, DeepSeek = `outside`.
cold plan reader|lead|Break ties for a vendor new to the plan.
ordinary shared-vendor escape|lead|If only a shared vendor resolves for light or standard, label the fresh read and get human approval.
light order|lead|For light, move DeepSeek first if eligible and available.
simple tier|lead|Simple alone never qualifies.
architecture review|lead|Use fresh architecture sessions for high and disclose if the model designed the item.
blind pair launch|dispatch|Start both before either finishes.
blind pair read|dispatch|Withhold peer findings until both return, even from a seat added later.
fresh recovery rounds|dispatch|Each round use a new `delegate_task` per seat
size before seats|dispatch|Except for shards, run `orch-gate size <n> --input <input file>`.
first seat name|dispatch|A single seat is `a`.
full then delta|dispatch|Use full coverage until that seat has a parsed review and its vendor has read the whole PR.
every seat on move|dispatch|Every used seat reviews every new head.
mixed outside first|lead|For OpenAI plus Anthropic use DeepSeek, then fresh Opus if two seats are needed.
mixed outage pair|lead|If DeepSeek and approved outside backups are unavailable, use fresh Opus and Astra together at any size.
mixed opt-in|lead|Only explicit `MIXED_HIGH_SAME_VENDOR: true` permits a shared-vendor high seat.
mixed refusal|lead|Otherwise fill high seats from outside vendors under Backups or hold.
other mixes|lead|For other mixes take non-writing vendors in Opus, Astra, DeepSeek order.
mixed full reads|lead|Every mixed seat reads the whole PR each round.
mixed label|review|Label shared vendors `same-vendor fresh session, not an outside view` under Limitations.
mixed log uses surviving code|dispatch|including retained code from replacements and swarm shards
mixed approval|lead|Every mixed merge into main needs separate human approval of the exact head.
legacy routing|lead|For earlier plans and legacy final exceptions use saved `REVIEW`/`ALT_REVIEW`, eligible `ARCH`/`ARCH_ALT` for high, `EXTRA_REVIEW` first for light and second for pairs.
legacy exemption|lead|Otherwise keep v14 review and log the skipped final check.
outage eligibility|lead|Use it only for confirmed unavailability or exhaustion.
outage no switching for low balance or a lost reply|lead|A lost reply or low balance never triggers a switch.
outage evidence|lead|Recheck independence and log the cause, targets and vendors.
outside-only pair|lead|With one independent vendor log `single-seat` for plans. For PR pairs see Review routing and tiers.
outage hold|lead|If a required seat stays empty, wait and tell the human.
final backup waiver|lead|A non-Opus final backup needs an explicit Opus waiver in its approval.
final plan scope|dispatch|Only plans approved under v15 use the named Final check
final predecessors|dispatch|Wait at `deps: <earlier tasks>` until they land on their planned bases.
final requirement hold|review|Treat unmet requirements as blockers even in landed tasks.
final exact head and original words|dispatch|against the original request and ordered corrections, at the last PR's exact head
final privacy|dispatch|Pass those words privately, with secrets redacted.
final seat|lead|Put final Opus first on a single-vendor PR unless Anthropic wrote it.
final assessment order|lead|For Anthropic run a separate Opus assessment first and keep the outside seats.
mixed final seat|lead|For mixed work use the Opus seat if present, else a separate assessment.
assessment cannot be a review|dispatch|post no review and fill no seat.
assessment skips publishing|review|Skip this section in assessment mode.
assessment reconciliation log|dispatch|Log dispositions and keep unresolved blockers open. Clean up after reconciliation.
assessment evidence|dispatch|Log final clearance by head. For separate assessments also log thread, routing limits and IDs.
assessment findings private|dispatch|Send blockers, cleanups and evidence privately to the lead
blind before assessment|review|When awaiting an assessment, give the lead your blind findings and end the turn before seeing it.
per-ID assessment replies|review|Answer each assessment ID to the lead in prose before posting.
dispute escalation|dispatch|Take rejected assessment blockers to the human before merge.
final holds gate and merge|dispatch|If this PR has the final check, require clearance at this head before gating or merging.
final wake after dependency merge|dispatch|Dispatch newly unblocked tasks (B) and final reviews (E) this turn.
final merge recovery|dispatch|For the final-check PR apply E's hold, also on sweep recovery.
final moved head|dispatch|On a moved head repeat the final check on the delta and open findings, retaining required full reads.
merged gap blocks|dispatch|An unmet original requirement blocks the last PR even in merged work.
merged gap owner|dispatch|The PR writer fixes it within Owns
merged gap extra task|dispatch|otherwise the architect adds a task that lands first.
include landed work in final head|dispatch|Have the writer include landed work in the final head.
landed fix repeats size and review|dispatch|Repeat E on the new head.
one writer|dispatch|The PR's writer fixes its findings, including UI.
mixed UI advice|dispatch|The builder owns inseparable mixed tasks with read-only UI advice.
UI branch|dispatch|Separate UI work goes to `ui` in its own task, branch and PR.
integrated check owner|dispatch|The architect names the integrated check owner and orders dependencies.
launch metadata|lead|Append `role=<name> provider=<instance> model=<resolved id> effort=<value>` to each launch log.
effort fallbacks|lead|Use `none` for no effort option and `unknown` for missing evidence.
keep verdicts|lead|Keep verdicts and report measured usage separately.
capacity priority|lead|Check headroom before new builds and give reviews priority.
capacity windows|lead|Show remaining percent and reset for each visible current Codex window.
capacity warning|lead|Warn at 20% or less, including weekly windows.
usage gaps|lead|Missing or expired readings are unknown.
Claude allowance|lead|Claude token counts give no allowance.
warning advisory|lead|A warning never pauses work or switches routes.
paired review skips discussion|review|Paired seats work blind and skip §4.
light replay limits|review|Light audits the diff and recorded proof; skip Verify and preview replay and say so in Limitations.
pending CI|review|Pending CI is the lead's gate.
review standard default|review|Default `standard`. High uses the standard rubric.
deadlock outside|dispatch|first get one read-only opinion via `outside` (prefer a vendor not yet involved; skip if unavailable)
adopted recovery|sweep|Name every review already on the PR that the gate can't parse, a bot's included, under `Recover:`.
swarm sizes final item|swarm|The gate sizes this PR as the whole item
swarm corrective task|swarm|Only a corrective shard added for the final check can merge into this branch now.
swarm owner|swarm|go to the integration task, which pushes to `orch/NNNN-int`.
assessment sweep cleanup|sweep|a final assessment reconciled
agent preserves mode|agent|Follow the brief's review or assessment mode.
mixed vendors independent by default|lead|Use independent, distinct vendors under Backups.
unknown writer default|lead|For other or unknown writers try the Sol row, then the Sonnet row.
unknown legacy reviewer|lead|Unknown legacy authors start with `REVIEW`.
final role|lead|Use `final` for the check, keeping the tier and seat count.
pair outage target order|lead|For a pair with one independent vendor, use its final or tier target first, then its next eligible target from either tier.
pair same model last resort|lead|If only one target resolves, use two fresh sessions of it.
pair outage label and approval|lead|Label the single-vendor pair and require human merge approval.
assessment own request ID|dispatch|clientRequestId: "K-assess-rN"
assessment same-vendor label|dispatch|Label shared coverage `same-vendor fresh session, not an outside view`.
assessment own namespace|dispatch|Assessment IDs: `A<N>-<n>`.
assessment checkout|dispatch|Checkout: <filled PR checkout instructions>
assessment whole item check|dispatch|Compare the whole item with <private request and corrections> and revisit <earlier assessment findings>.
assessment final line|dispatch|ASSESS K sha=<full sha> verdict=<clear|findings|BLOCKED>
assessment class rubric|dispatch|Use orch-review §3 to class findings.
assessment no PR discussion|dispatch|Read no PR reviews or comments.
assessment blockers|dispatch|Use `findings` for open blockers. Cleanups allow `clear`.
assessment final status|dispatch|Use `BLOCKED` only if the check could not run.
assessment mode source|agent|as the assessment brief says.
replacement runs both commands|dispatch|Give the replacement this brief: PR base, `<head>`, and commands to run in its worktree
individual logs|dispatch|Log each posted review in its own call exactly as below.
unknown authorship disclosure|lead|Disclose unknown authorship and get human approval.
final clearance report|review|Report final clearance and coverage.
standard tier row|lead|| `standard` | Everything else |
assessment blind checkpoint|dispatch|BLIND K sha=<full sha>
assessment checkpoint resume|dispatch|Resume each seat after its blind reply with the assessment findings.
assessment cannot change review IDs|review|Never use `fixed` or `withdrawn` for assessment IDs.
assessment accepted findings|review|Post accepted findings under your own review IDs, including cleanups.
whole item final check|review|Compare the whole item at the pinned head with the request and corrections.
final brief context|dispatch|include private request, corrections, landed heads and earlier final findings.
final review brief privacy|dispatch|earlier final findings. Paraphrase requirements. Never quote or attach the request or corrections in posts.
review privacy|review|Paraphrase requirements. Never quote or attach the request or corrections in posts.
challenge privacy|spec|Paraphrase requirements. Never quote or attach the request or corrections in posts.
swarm corrective wave wait|swarm|`lead: update final head` after a corrective PASS
RULES
  item
  for record in 'role=builder provider=codex model=gpt-6.3-sol effort=high' 'role=highOpenAI provider=claudeAgent model=opus effort=high'; do
    grep -qF "$record" "$R/$L" && ok "v15: launch logs $record" || bad "v15: launch logs $record"
  done
  item
  seat a 1 deepseek
  gated; want "v15: the gate accepts the explicit review vendor" 0 '.outcome == "allowed"'
  input '.reviews[0].vendor="deepseek/deepseek-v4-pro"'
  gated; want "v15: a model ID does not satisfy the gate vendor field" 2 "$(code reviewer-vendor)"
  assessment="$(sed -n '/^Read-only final assessment for K/,/^ASSESS K/p' "$SK/orch-dispatch/SKILL.md")"
  grep -qF 'Paraphrase requirements. Never quote or attach the request or corrections in posts.' <<< "$assessment" &&
    ok "v15: assessment brief keeps the raw request private" || bad "v15: assessment brief keeps the raw request private"
fi
if part simple; then
  dispatch="$SK/orch-dispatch/SKILL.md"
  while IFS='|' read -r name phrase; do
    grep -Fq -- "$phrase" "$dispatch" && ok "simple: $name" || bad "simple: $name" "$phrase"
  done <<'RULES'
qualifying outcome|One specified outcome, existing pattern or reproducer and deterministic local check.
planned eligibility|Planned tasks need `Kind: impl`, `Risk: low` and `Stands alone: yes`.
estimate threshold|Reject estimates above 250 additions plus deletions.
quick eligibility|Check planned candidates and quick fixes against all three tests.
exclusions|No design, UI, contracts, concurrency, data deletion, protected changes, dependencies, tripwires, swarms, reverts or adopted PRs.
atomic work|Keep atomic changes together and preserve related sizing.
route fallback|Use `simple` when enabled and available, otherwise the normal owner.
handoff decision|Record the decision and reason in the dispatch or quick handoff.
blocked return before ordinary completion|Before the actions below apply §S to a simple return.
first failure|After one blocked, partial, out-of-scope or failed attempt (Verify, CI or first blocker)
close before restart|have the original writer run `gh pr close <n>` for any PR it opened and stop.
recheck scope|Confirm closure before dispatch. Recheck scope and the eligibility evidence.
size-only overrun|If size alone exceeds 250, keep the in-scope, passing PR with its writer and review at actual size.
clean branch|Start the chosen builder from the recorded task base on a new branch and PR.
no inherited code|Carry evidence and old findings as context only. Reuse no code from that attempt.
PR-local findings|Start the new PR with a full review and fresh IDs and gate input.
restart dispatch IDs|Use a fresh request ID, update the handoff and row branch, and give the builder the committed handoff by SHA after switching.
restart push and PR|Use the restart branch throughout C.
restart log|Log the old PR, writer, head, cause and rounds. Clear the old PR column.
retry replaces Branch line|In C replace the Branch line with `git switch -c <restart branch> <task base>`, run in the builder's new worktree.
route at launch|Use LEAD.md routing and capacity. Check §S before launching.
protection reference|Check Owns, gate protection and tripwires.
launch logs actual target|Log C with the actual target.
exclude only handoffs|Use only the handoff directory as an exclusion.
return exclusions|On return verify scope, test 3's exclusions, checks and actual size
restart on exclusion breach|Restart on unknown size or any test 3 breach.
fallback branch comes from handoff|Use the PR's headRefName or the current handoff's Branch as <head ref>.
unreadable size|Discard output on nonzero exit.
round stop|Continue round numbering and count earlier rounds towards the three-round stop.
review failure|A first blocker on a simple attempt goes to §S.
candidate failure|For simple Verify or CI failures go to §S when sending back.
RULES
  grep -Fq 'Simple alone never qualifies.' "${LEAD_MANUAL:-$KIT/template/docs/LEAD.md}" &&
    ok "simple: never qualifies for light by itself" || bad "simple: never qualifies for light by itself"
  quick="$(sed -n '/^## Q\./,/^## S\./p' "$dispatch")"
  for rule in 'Add `--autonomy gated` if higher.' '`--safe` is `$REMOTE/$MAIN`'; do
    grep -Fq -- "$rule" <<< "$quick" && ok "simple: quick reuse keeps $rule" || bad "simple: quick reuse keeps $rule"
  done
  item
  lines 251
  sized; want "simple: a passing overrun goes through ordinary sizing at 251" 0 '.size.total == 251 and .reviewsNeeded == 1'
  same "simple: overrun keeps the original open PR" "$(jq -r .state "$FAKE/prs/1.json")" OPEN
  change "printf '\\n# test' >> .github/workflows/ci.yml"
  seat a 1 Anthropic
  gated; want "simple: the gate detects protected changes" 2 "$(code protected-path)"
  AT="$W"
  runs "simple: original writer closes the failed PR" orch-dispatch 'gh pr close <n>' '<n>' 1
  same "simple: verify original PR closed before dispatch" "$(jq -r .state "$FAKE/prs/1.json")" CLOSED
  clone clean-restart
  base="$(git -C "$R" merge-base HEAD "$SHA")"
  runs "simple: chosen builder switches to a clean branch" orch-dispatch 'git switch -c <restart branch>' \
    '<restart branch>' orch/0007-x-r2 '<task base>' "$base"
  same "simple: old code stays behind" "$(git -C "$AT" rev-parse HEAD)" "$base"
  same "simple: new branch is used" "$(git -C "$AT" branch --show-current)" orch/0007-x-r2
  [ ! -e "$AT/src/new.js" ] && ok "simple: original candidate source is absent" || bad "simple: original candidate source is absent"
  same "simple: lead stayed on main" "$(git -C "$R" branch --show-current)" main
  printf 'replacement content\n' > "$AT/src/replacement.js"
  git -C "$AT" add -A && git -C "$AT" commit -qm "builder retry" &&
    git -C "$AT" push -q origin HEAD:refs/heads/orch/0007-x-r2 HEAD:refs/pull/2/head
  new_pr 2 orch/0007-x-r2
  same "simple: replacement is a different open PR" "$(jq -r '[.number,.state,.branch] | @tsv' "$FAKE/prs/2.json")" $'2\tOPEN\torch/0007-x-r2'
  restart_head="$(git -C "$AT" rev-parse HEAD)"
  unset AT
  # A malformed RESULT without a PR must still identify the restart head.
  gives "simple: missing RESULT resolves the branch in the restart handoff" \
    "$restart_head"$'\trefs/heads/orch/0007-x-r2' orch-dispatch 'git ls-remote $REMOTE <head ref>' '<head ref>' orch/0007-x-r2
  fresh
  base="$(git -C "$R" rev-parse HEAD)"
  git -C "$R" switch -qc simple-test
  mkdir -p "$R/docs/handoffs" "$R/tests" "$R/generated"
  seq 250 > "$R/tests/cases"
  seq 5 > "$R/docs/handoffs/attempt.md"
  git -C "$R" add -A && git -C "$R" commit -qm "250 lines and handoff"
  AT="$R"
  simple_size() { play orch-dispatch 'git diff --numstat --no-renames' '<PR base>' "$1" '<head>' "$2" '<DOCS>' docs; }
  simple_size "$base" HEAD; same "simple: include tests and exclude handoff" "$RC $O" "0 250"
  git -C "$R" switch -q main
  seq 17 > "$R/src/base-only"
  git -C "$R" add -- src/base-only && git -C "$R" commit -qm "main moves on"
  git -C "$R" switch -q simple-test
  simple_size main HEAD; same "simple: moving main counts from the merge base" "$RC $O" "0 250"
  AT="$R/generated"
  simple_size main HEAD; same "simple: size from a subfolder still counts the full repository" "$RC $O" "0 250"
  AT="$R"
  mv "$R/tests/cases" "$R/generated/cases"
  git -C "$R" add -A && git -C "$R" commit -qm rename
  first_candidate="$(git -C "$R" rev-parse HEAD^)"
  simple_size "$first_candidate" HEAD; same "simple: count both sides of an exact rename" "$RC $O" "0 500"
  seq 251 > "$R/generated/cases"
  git -C "$R" commit -qam "251 lines"
  simple_size "$base" HEAD; same "simple: 251 exceeds dispatch limit" "$RC $O" "0 251"
  printf '\0\1' > "$R/generated/opaque"
  git -C "$R" add -A && git -C "$R" commit -qm opaque
  simple_size "$base" HEAD; [ "$RC" = 1 ] && ok "simple: binary diff fails" || bad "simple: binary diff fails" "$RC $O"
  simple_size missing HEAD; [ "$RC" != 0 ] && ok "simple: unreadable diff fails" || bad "simple: unreadable diff fails" "$RC $O"

fi
if part wording; then
  D="$SK/orch-dispatch/SKILL.md"; section() { sed -n "/^## $1/,/^## [^$1]/p" "$D"; }; E="$(section E)"
  missing() { local o="" x; while IFS= read -r x; do grep -qF -- "$x" <<< "$2" || o+="$x; "; done <<< "$1"; printf '%s' "$o"; }
  outcomes="$(grep -oE '(report|blocked|failed|verify) (gate|head|checks|verify|main-verify|conflict|merged|refused|error)[a-z-]*' "$KIT/scripts/orch-merge" | cut -d' ' -f2 | grep -v '^early$' | sort -u)"
  same "wording: F has a row for every outcome of orch-merge" "$(wc -w <<< "$outcomes" | awk '{print ($1 >= 10)}') $(missing "$(sed 's/.*/`&`/' <<< "$outcomes")" "$(section F | grep '^   |')")" "1 "
  same "wording: E has a row for every outcome of orch-gate check" "$(missing "$(printf '`%s`\n' allowed human stopped not-ready refused error)" "$(grep '^| ' <<< "$E")")" ""
  codes="$(sed -n '/^# Reason codes/,/^# A finding/p' "$KIT/scripts/orch-gate")"; same "wording: the reason codes it names exist" "$(missing "$(grep -oE '`(review|reviews|checks|band)-[a-z]+`' <<< "$(section E; section F)" | tr -d '`' | grep -vE '^checks-(missing)$' | sort -u)" "$codes")" ""
  order="$(grep -noE 'orch-gate size|\*\*2\. Delegate|orch-gate check <n>|human: approve merge of|\*\*Ask the human\*\*' <<< "$E" | sed 's/^[0-9]*://' | uniq | tr '\n' ' ')"
  same "wording: size, reviews, gate, row, human, in that order" "$order" "orch-gate size **2. Delegate orch-gate check <n> human: approve merge of **Ask the human** "
  brief="$(sed -n '/^You are the reviewer for K/,/^REVIEW K/p' "$D")"
  same "wording: the review brief has what a reviewer needs" "$(missing "$(printf '%s\n' 'round <N>, seat <a|b>' 'one of two reviews of this head' 'Coverage: <full|delta>' 'Previously reviewed SHA:' 'Earlier rounds covered:' 'Open findings:' 'any class I dispute' '`Door:`, `Risk:`, `Tests:`, `Scope:`, `Protected:`' 'Raise only a blocker that isn'"'"'t fixed, something the fix broke, or a new blocker. Everything else is `cleanup`' 'Related PRs, counted in the size:' 'Recover:')" "$brief")" ""
  same "wording: checks still to come go through F step 1, and CI that starts is watched" "$(grep -c '`checks-pending` to fix.*then F step 1' <<< "$E") $(section F | grep -c 'act on `checks-pending`') $(section F | grep -c '^   | `checks-pending` .*`ci`, call `watch_pull_request`')" "1 2 1"
  if grep -qF 'After any new commit, empty `unrelated`' <<< "$E" && grep -qF 'It counts only in an approving review of the current head' "$SK/orch-review/SKILL.md"; then ok "wording: lead and reviewer both know that an exclusion ends with the head"; else bad "wording: lead and reviewer both know that an exclusion ends with the head"; fi
  same "wording: the whole-item check goes through orch-merge, and nothing verifies the item after it" "$(section F | grep -c 'last PR into `$MAIN` adds the plan.s whole-item verification') $(section F | grep -n '' | sed -n '/^[0-9]*:5\. /,$p' | grep -ciE 'whole-item|item verification')" "1 0"
  old="$(grep -nE 'Suggestions \(non-blocking\)|`accept` or `reject`|whatever its size|under the `AUTO_MERGE` limits|write down the threat model|stay under `AUTO_MERGE`' "$SK"/orch-{dispatch,sweep,swarm,spec,grill}/SKILL.md)"; same "wording: nothing is left of v13's rules" "$old" ""
  heads="$(grep -hE '^#{2,3} ' "$KIT/template/docs/LEAD.md" | sed 's/^#* //')"
  cited="$(grep -ohE 'LEAD\.md` §[A-Z][A-Za-z ]+' "$SK"/orch-{dispatch,sweep,swarm,spec,grill}/SKILL.md | sed 's/.*§//' | sort -u)"; o=""
  while IFS= read -r c; do while IFS= read -r h; do [[ "$c" == "$h"* ]] && continue 2; done <<< "$heads"; o+="$c; "; done <<< "$cited"
  same "wording: every LEAD.md section they cite exists" "$(wc -l <<< "$cited" | awk '{print ($1 > 5)}') $o" "1 "
  for s in gated item e2e; do grep -q "^- \`$s\`" "$SK/orch-grill/SKILL.md" && ok "wording: grill explains $s" || bad "wording: grill explains $s"; done
  grep -q 'you still decide its merge' "$SK/orch-grill/SKILL.md" && grep -q 'It never covers the merge' "$SK/orch-spec/SKILL.md" && ok "wording: naming a tripwire doesn't approve its merge" || bad "wording: naming a tripwire doesn't approve its merge"
fi
[ ! -e "$T/lost" ] || fail=$((fail + $(wc -l < "$T/lost")))
echo "TOTAL $pass $fail"
[ "$fail" = 0 ]
