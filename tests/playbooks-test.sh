#!/usr/bin/env bash
# Self-contained tests for the lead's playbooks: orch-dispatch, orch-sweep, orch-swarm, orch-spec and orch-grill.
# Usage: bash tests/playbooks-test.sh [part]
# The commands and the gate's input are taken from the skills themselves, filled in and run with the kit's real scripts,
# in the fixture repo and with the fake gh of tests/gate-test.sh. Nothing reaches the network. A command that isn't in
# the skill any more, or has a placeholder this doesn't know, is a failure. PLAYBOOKS=<folder> tests other skills.
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; SK="${PLAYBOOKS:-$KIT/skills}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PARTS="policy shadow relay evidence conditions pending stopped broken group pair dispute refused swarm quick cleanup due settle runners wording"; PART="${1:-}"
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
same() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "$2"; fi; }   # <name> <got> <expected>

# --- what the skills say
# quoted <skill> <text>: the one command that has the text: a ```bash block, or `code` on a line
quoted() {
  local got
  got="$(TEXT="$2" perl -0777 -ne '
    my ($want, @c) = $ENV{TEXT};
    while (/^ *```bash\n(.*?)^ *```$/msg) { push @c, $1 }
    s/^ *```.*?^ *```$//msg; push @c, $1 while /`([^`\n]+)`/g;
    my %s; @c = grep { index($_, $want) >= 0 && !$s{$_}++ } @c;
    if (@c == 1) { print $c[0] } else { print STDERR scalar(@c); exit 1 }' "$SK/$1/SKILL.md" 2>"$T/found")" ||
    { bad "QUOTE: $1 has one command with: $2" "$(cat "$T/found") of them"; return 1; }
  printf '%s' "$got"
}
# fill <command> [<placeholder> <value>]…: every <placeholder> has to be known
fill() {
  local c="$1"; shift
  while [ $# -gt 0 ]; do c="${c//"$1"/"$2"}"; shift 2; done
  if grep -qE '<[A-Za-z][^<>]*>' <<< "$c"; then bad "FILL: a placeholder nobody knows" "$c"; return 1; fi
  printf '%s' "$c"
}
do_it() { O="$(cd "$R" && MAIN=main REMOTE=origin LEDGER="$L" bash -c "$1" 2>"$T/stderr")"; RC=$?; }   # a command, as the lead runs it

# --- the fixture of gate-test.sh, up to the line that builds it
sed -n '/^export HOME=/,/^template$/p' "$KIT/tests/gate-test.sh" | sed '$d' > "$T/fixture.sh"
grep -q '^template()' "$T/fixture.sh" || { bad "tests/gate-test.sh has the fixture"; echo "TOTAL 0 1"; exit 1; }
. "$T/fixture.sh"
mkdir "$T/first"; export PATH="$T/first:$T/kit/scripts:$PATH"
cat > "$T/first/gh" <<'EOG'
#!/usr/bin/env bash
# What the other fake doesn't know: the merged PRs of $FAKE/merged.json with the fields asked for, and the repo for orch-runners
opt() { local want="$1"; shift; while [ $# -gt 0 ]; do [ "$1" != "$want" ] || { echo "$2"; return; }; shift; done; }
case "$*" in
  "pr list "*) [ "$(opt --state "$@")" = merged ] || { echo '[]'; exit; }
    jq -c --arg f "$(opt --json "$@")" --argjson n "$(opt --limit "$@")" '($f | split(",")) as $f | .[:$n] | map(with_entries(select(.key | IN($f[]))))' "$FAKE/merged.json" ;;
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
row_is() { same "$1" "$(cell "$K" 4), $(cell "$K" 5)" "$2"; }   # <name> <status, waiting on>
INPUT_JSON="$(perl -0777 -ne 'print $1 if /^```json\n(\{"key".*?)^```$/ms' "$SK/orch-dispatch/SKILL.md")"
[ -n "$INPUT_JSON" ] || bad "QUOTE: orch-dispatch shows the gate's input"
input_json() { # <round> <seat> <coverage> <thread> <vendor> <quote>: the skill's block, filled in
  fill "$INPUT_JSON" '<K>' "$K" '<planned|quick|adopted>' "${KIND:-planned}" '<gated|item|e2e>' "${LEVEL:-gated}" '<N>' "$1" '<a|b>' "$2" '<full|delta>' "$3" '<childThreadId>' "$4" '<vendor>' "$5" \
    '<full sha>' "$SHA" '<review url>' "${RURL:-}" '<thread, or [mybuddy #id]>' "${SOURCE:-thread}" '<their exact words>' "$6" '<n>' 1
}
launched() { # the implementer is dispatched and opens PR 1, both recorded as in C and D
  do_it "$(fill "$(quoted orch-dispatch 'orch-ledger set <K> --status dispatched')" '<K>' "$K" '<clientRequestId>' "$K-impl-r1" '<taskId>' task:1 '<childThreadId>' "${1:-thread:impl}" '<model id>' gpt-6.3-sol '<vendor>' "${2:-OpenAI}" '<path>' /w '<t3/… branch>' t3/x)"
  is 0 '.outcome == "updated"' || bad "C: record the launch" "$O"
  do_it "$(fill "$(quoted orch-dispatch 'orch-ledger set <K> --status in-review')" '<K>' "$K" '<url>' "$URL" '<clientRequestId>' "$K-review-r1-a" '<head sha>' "$SHA" '<local branch>' "orch/$K-x" '<assumptions>' 0 '<tier>' standard \
    '<taskId>' task:2 '<childThreadId>' thread:rev-a1 '<model id>' opus '<vendor>' Anthropic '<path>' /w2 '<t3/… branch>' t3/y)"
  is 0 '.outcome == "updated"' || bad "D: record the PR and its review" "$O"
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
merged() { do_it "$(fill "$(quoted orch-dispatch 'orch-merge <n> --sha')" '<n>' 1 '<full reviewed sha>' "$SHA" '<command>' true)"; }
code() { echo "any(.reasons[]; .code == \"$1\")"; }

# --- the decisions, in the order of the plan's table
if part policy; then   # 7: nothing stands in the way
  item; sized; want "size: before any review, one is needed" 0 '.outcome == "sized" and .reviewsNeeded == 1 and .size.total == 10 and .size.related == []'
  seat a 1 Anthropic; gated; want "allowed: by the policy" 0 '.outcome == "allowed" and .by == "policy" and .reasons == []'
  ready; row_is "allowed: the row is ready to merge" "ready, lead: merge"
  merged; want "allowed: the merge goes through and verifies" 0 '.outcome == "merged" and .evidence.gate.by == "policy" and (.evidence.verified | last.commands) == ["true"]'
  do_it "$(fill "$(quoted orch-dispatch 'orch-ledger set <K> --status closed')" '<K>' "$K" '<slugs>|none|pending' none '<PR url>' "$URL" '<commands>' true '<last evidence.verified entry, item verification>' true '<rollout checks, or none>' none '<paths, or none>' none '<MAIN>' main)"
  want "allowed: and the row closes" 0 '.outcome == "updated"'; if sed -n '/^## Done/,/^## S/p' "$R/$L" | grep -q '^| 0007 |'; then ok "allowed: into Done"; else bad "allowed: into Done"; fi
fi
if part shadow; then   # 4 and 6: the human decides
  item settings 'del(.AUTO_MERGE_STAGE)'; seat a 1 Anthropic; gated; want "shadow: the human decides, and the answer says what the gate would do" 2 ".outcome == \"human\" and .would == \"allowed\" and $(code stage-shadow)"
  ask; want "shadow: the wait is recorded" 0 '.outcome == "updated"'; row_is "shadow: worded so that orch-ledger knows a merge wait" "ready, human: approve merge of $URL"
  if grep -q "gate human at $SHA, would be allowed: stage-shadow" "$R/$L"; then ok "shadow: the log says what the gate would have decided"; else bad "shadow: the log says what the gate would have decided" "$(sed -n '/^## Log/,$p' "$R/$L")"; fi
  same "shadow: the row names one PR" "$(cell "$K" 9)" "$URL"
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

# --- other routes through E and F
if part group; then   # tasks that only work together
  K=0007-t1; fresh; put_row 0007-t1 x; put_row 0007-t2 y; onmain "printf '## Tasks\n### T1 — x\n- **Stands alone:** no, with T2\n### T2 — y\n- **Stands alone:** no, with T1\n' > docs/plans/0007-x.md"
  other 41 orch/0007-t2-y 'seq_lines 300 > src/y.js' open; launched
  sized; want "group: size names a task that was left out" 2 "$(code group-incomplete)"
  entry() { quoted orch-dispatch "$1"; }
  input --argjson g "$(entry '"T2", "pr": 41')" '.group = [$g]'; sized; want "group: and a PR its row doesn't name" 2 ".outcome == \"not-ready\""
  do_it "$(fill "$(quoted orch-dispatch 'orch-ledger set <K> --status in-review')" '<K>' 0007-t2 '<url>' https://github.com/o/r/pull/41 '<clientRequestId>' r '<head sha>' s '<local branch>' b '<assumptions>' 0 '<tier>' t '<taskId>' t '<childThreadId>' t2 '<model id>' m '<vendor>' v '<path>' p '<t3/… branch>' b)"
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
if part dispute; then   # the lead can't reject a finding
  B="- [R1a-1] blocker — app — src/new.js:1 — it breaks"
  item; seat a 1 Anthropic "$B" changes-requested; seat a 2 Anthropic "- [R1a-1] withdrawn — nobody can reach it
- [R2a-1] cleanup — app — src/new.js:1 — only a hand-edited file gets here"; gated; want "dispute: the next reviewer settles it, on the same head" 0 '.outcome == "allowed" and [.findings[].state] == ["withdrawn","deferred"]'
  item; other 5 orch/0005-q 'seq_lines 20 > src/new.js'; K=0007; put_row 0007 "[quick] x" gated "$URL"; onmain "sed -i '0,/^## Done/s//&/; /^## Done/,/^## S/s/^|---.*/&\n| 0005 | [quick] q | #5 | 2026-12-29 | |/' $L"; KIND=quick; launched
  sized; want "unrelated: a quick PR on the same file counts" 0 '.size.related[0].pr == 5 and .size.related[0].why == "quick"'
  seat a 1 Anthropic "Unrelated: #5 — another concern"; input --argjson u "$(fill "$(quoted orch-dispatch '"url": "<review url>"}')" '<n>' 5 '<review url>' "$RURL")" '.unrelated = [$u]'; gated
  want "unrelated: until a reviewer says it is unrelated" 0 '.outcome == "allowed" and .size.related == [] and .size.unrelated[0].reason == "another concern"'
fi
if part refused; then   # orch-merge asks the gate again
  item; seat a 1 Anthropic; gated; settings '.AUTO_MERGE = "off"'; merged; want "refused: a setting that changed since" 2 '.outcome == "gate-human" and .merged == false'
  item; seat a 1 Anthropic; gated; edit_pr 1 '.threads = [{isResolved:false}]'; merged; want "refused: a thread that was opened since" 2 '.outcome == "gate-refused" and .evidence.gate.reasons[0].code == "threads-unresolved"'
fi
if part swarm; then   # the final PR is the whole item, under the item's key
  whole() { onmain "printf '## Tasks\n### T1 — x\n- **Stands alone:** yes\n### T2 — y\n- **Stands alone:** yes\n' > docs/plans/0007-x.md"; edit_pr 1 '.branch = "orch/0007-int"'; }
  fresh; whole; launched; do_it "$(fill "$(quoted orch-swarm 'orch-ledger set NNNN --pr')" NNNN 0007 '<url>' "$URL")"; want "swarm: the item row gets the final PR" 0 '.outcome == "updated"'
  seat a 1 Anthropic; gated; want "swarm: and the gate takes the item's key" 0 '.outcome == "allowed"'
  c="$(quoted orch-swarm 'orch-merge <PR> --sha')"; case "$c" in *'--base orch/NNNN-int --verify '*) ok "swarm: a shard names its base and its verify" ;; *) bad "swarm: a shard names its base and its verify" "$c" ;; esac
fi
if part quick; then
  fresh; put_row 0007 "[quick] x"; onmain "rm -r docs/specs docs/plans"; KIND=quick; launched; seat a 1 Anthropic; gated; want "quick: no spec or plan, and always gated" 0 '.outcome == "allowed" and .by == "policy"'
fi

# --- the sweep: the Cleanup table
FILE="$(quoted orch-sweep 'gh pr list --state merged')"; DUE="$(quoted orch-sweep "date -d '30 days ago'")"; MISS="$(quoted orch-sweep 'missed by')"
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
  do_it "$FILE"; same "cleanup: open findings become rows, and nothing else does" "$O" "| 42/R1a-2 | export | a &#124; in a name splits the cell | src/export.js:5 | #42 | 2026-12-05 | 0 | open |
| 42/R2a-1 | app | empty file | src/a.js:7 | #42 | 2026-12-05 | 0 | open |
| 142/R1a-2 | export | the same split cell | lib/export.js:5 | #142 | 2026-12-06 | 0 | open |"
  F="$O"; add_rows "$(sed 2,3d <<< "$F")"; do_it "$FILE"; same "cleanup: 142/R1a-2 isn't 42/R1a-2" "$O" "$(sed 1d <<< "$F")"
  add_rows "$(sed 1d <<< "$F")"; do_it "$FILE"; same "cleanup: a repeated sweep files nothing twice" "$RC $O" "0 "
  if grep -qF 'add `also <ID>` to its Evidence' "$SK/orch-sweep/SKILL.md"; then ok "cleanup: duplicates are merged into the oldest row"; else bad "cleanup: duplicates are merged into the oldest row"; fi
  sed -i '/^| 142\/R1a-2 /d; s/^\(| 42\/R1a-2 .* src\/export.js:5\) |/\1, also 142\/R1a-2 |/' "$R/$L"; do_it "$FILE"; same "cleanup: and a merged duplicate stays merged" "$(rows | wc -l) $O" "2 "
  sed -i '/^| 42\/R2a-1 /s/open |$/fixed |/' "$R/$L"; do_it "$FILE"; same "cleanup: a settled finding isn't filed again" "$O" ""
  git -C "$R" commit -qam cleanup; git -C "$R" push -q origin main; B="$(rows)"; do_it "orch-ledger set 0007 --log note"; same "cleanup: orch-ledger leaves the table alone" "$RC $(rows)" "0 $B"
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
  same "wording: the review brief has what a reviewer needs" "$(missing "$(printf '%s\n' 'round <N>, seat <a|b>' 'one of two reviews of this head' 'Coverage: <full|delta>' 'Previously reviewed SHA:' 'Earlier rounds covered:' 'Open findings:' 'any class I dispute' 'Related PRs, counted in the size:' 'Recover:')" "$brief")" ""
  old="$(grep -nE 'Suggestions \(non-blocking\)|`accept` or `reject`|whatever its size|under the `AUTO_MERGE` limits|write down the threat model|stay under `AUTO_MERGE`' "$SK"/orch-{dispatch,sweep,swarm,spec,grill}/SKILL.md)"; same "wording: nothing is left of v13's rules" "$old" ""
  heads="$(grep -hE '^#{2,3} ' "$KIT/template/docs/LEAD.md" | sed 's/^#* //')"
  cited="$(grep -ohE 'LEAD\.md` §[A-Z][A-Za-z ]+' "$SK"/orch-{dispatch,sweep,swarm,spec,grill}/SKILL.md | sed 's/.*§//' | sort -u)"; o=""
  while IFS= read -r c; do while IFS= read -r h; do [[ "$c" == "$h"* ]] && continue 2; done <<< "$heads"; o+="$c; "; done <<< "$cited"
  same "wording: every LEAD.md section they cite exists" "$(wc -l <<< "$cited" | awk '{print ($1 > 5)}') $o" "1 "
  for s in gated item e2e; do grep -q "^- \`$s\`" "$SK/orch-grill/SKILL.md" && ok "wording: grill explains $s" || bad "wording: grill explains $s"; done
  grep -q 'you still decide its merge' "$SK/orch-grill/SKILL.md" && grep -q 'It never covers the merge' "$SK/orch-spec/SKILL.md" && ok "wording: naming a tripwire doesn't approve its merge" || bad "wording: naming a tripwire doesn't approve its merge"
fi
echo "TOTAL $pass $fail"
[ "$fail" = 0 ]
