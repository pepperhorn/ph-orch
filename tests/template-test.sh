#!/usr/bin/env bash
# Self-contained tests for the kit's templates, the SessionStart lead lines, the orch-init upgrade script, and install.sh with
# share-gbrain.sh. Everything runs under a temp HOME with fake harness CLIs. Usage: bash tests/template-test.sh
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '     got: %s\n' "$2"; }
has()   { grep -qF -- "$3" "$2" && ok "$1" || bad "$1" "missing: $3"; }
hasnt() { local o; o="$(grep -niE -- "$3" "$2")" && bad "$1" "$o" || ok "$1"; }
# section <file> <heading> → the body of one "## " section
section() { awk -v h="## $2" '$0 == h { on = 1; next } /^## / { on = 0 } on' "$1"; }

# --- render with sample values ---------------------------------------------------
# WORKTREE_SETUP is as long as the longest one in use, so the size check leaves room for a real repo.
jq -n '{DOCS:"docs",DECISIONS:"docs/decisions",LEDGER:"docs/wip/LEDGER.md",DECISIONS_REL:"decisions",LEDGER_REL:"wip/LEDGER.md",
  MAIN_BRANCH:"main",LEAD_HARNESS:"any",VERIFY_CMD:"npm run lint && npm run typecheck && npm test && npm run build",
  WORKTREE_SETUP:"npm ci && cp \"$(git worktree list | head -1 | cut -d\u0027 \u0027 -f1)/.env\" .env  # secrets (CMS URL and tokens, object storage, mail) live only in the main checkout\u0027s .env, sourced from the shared secret store",
  PORT_BASE:"5200",REMOTE:"origin",MERGE:"squash",GBRAIN_PROJECT:"projects/sample",AUTO_MERGE:"small",AUTO_MERGE_MAX_LINES:"50"}
  + ([("SPEC","IMPL","ALT","UI","UI_ALT","ARCH","ARCH_ALT","PERF","REVIEW","ALT_REVIEW","EXTRA_REVIEW")
      | {(. + "_PROVIDER"):"codex",(. + "_MODEL"):"latest:sol",(. + "_OPTIONS"):"{\"reasoningEffort\":\"high\"}"}] | add)' > "$T/values.json"
O="$T/out"; SAMPLE="$T/sample"
git init -q -b main "$SAMPLE"
jq '.REQUIRED_CHECKS=null' "$T/values.json" > "$SAMPLE/.ph-orch.json"
o="$(cd "$SAMPLE" && bash "$KIT/skills/orch-init/upgrade.sh" --render "$O")"
jq -e '.outcome == "done"' <<< "$o" >/dev/null && ok "render: real renderer previews the templates" || bad "render: real renderer previews the templates" "$o"
A="$O/AGENTS.md"; L="$O/docs/LEAD.md"; H="$O/docs/handoffs/_TEMPLATE.md"
IMP="$O/.claude/agents/orch-implementer.md"; REV="$O/.claude/agents/orch-reviewer.md"

o="$(grep -rn '{{' "$O")"; [ -z "$o" ] && ok "render: every placeholder has a known key" || bad "render: every placeholder has a known key" "$o"
o="$(grep -ohE '\{\{[A-Z_]+\}\}' -r "$KIT/template" | tr -d '{}' | sort -u | while read -r k; do
  grep -qF "\`$k\`" "$KIT/skills/orch-init/SKILL.md" || grep -qF "\`${k%_*}_*\`" "$KIT/skills/orch-init/SKILL.md" || echo "$k"; done)"
[ -z "$o" ] && ok "render: orch-init defines every key" || bad "render: orch-init defines every key" "$o"

# The same long setup fixture must fit with every stack line selected.
jq '.STACK=["db","js","web"]' "$SAMPLE/.ph-orch.json" > "$T/stack-config"
cp "$T/stack-config" "$SAMPLE/.ph-orch.json"
o="$(cd "$SAMPLE" && bash "$KIT/skills/orch-init/upgrade.sh" --render "$T/full-stack")"
n="$(wc -c < "$T/full-stack/AGENTS.md")"
stack_placeholder='{{STACK_LINES}}'
stack_delta=$((n - $(wc -c < "$A") - ${#stack_placeholder}))
[ "$(grep -c '^- Stack ' "$T/full-stack/AGENTS.md")" = 3 ] && [ "$n" -le 8192 ] &&
  ok "stack: all three lines fit the long fixture ($n bytes)" || bad "stack: all three lines fit the long fixture" "$n $o"
has "stack: JS defaults" "$T/full-stack/AGENTS.md" 'pnpm for JavaScript packages, TypeScript for code, Zod for validation.'
has "stack: web defaults" "$T/full-stack/AGENTS.md" 'Astro for web and PWAs, React for components.'
has "stack: PostgreSQL thresholds" "$T/full-stack/AGENTS.md" 'SQLite first. Propose PostgreSQL for multi-host writes or repeatable misses of agreed concurrent-write latency or error targets.'
has "stack: Directus needs both services" "$T/full-stack/AGENTS.md" 'Use Directus when both a database admin UI and authentication are needed.'
for edit in '.STACK=null' '.STACK="js"' '.STACK=["js","js"]' '.STACK=["other"]' '.STACK=[1]' '.STACK_LINES="fake"'; do
  jq "$edit" "$T/stack-config" > "$SAMPLE/.ph-orch.json"
  o="$(cd "$SAMPLE" && bash "$KIT/skills/orch-init/upgrade.sh" --render "$T/invalid-stack")"
  jq -e '.outcome == "refused" and (.needs | any(startswith("STACK")))' <<< "$o" >/dev/null && [ ! -e "$T/invalid-stack" ] &&
    ok "stack: invalid selection is refused before rendering ($edit)" || bad "stack: invalid selection is refused ($edit)" "$o"
done
jq 'del(.STACK)' "$T/stack-config" > "$SAMPLE/.ph-orch.json"

# --- managed blocks ----------------------------------------------------------------
KV="$(cat "$KIT/VERSION")"
for f in AGENTS.md CLAUDE.md GEMINI.md docs/LEAD.md; do
  [ "$(grep -c 'ph-orch:begin' "$O/$f")" = 1 ] && [ "$(grep -c 'ph-orch:end' "$O/$f")" = 1 ] \
    && head -1 "$O/$f" | grep -qF "<!-- ph-orch:begin $KV —" && [ "$(tail -1 "$O/$f")" = "<!-- ph-orch:end -->" ] \
    && ok "block: $f has one managed block at $KV" || bad "block: $f has one managed block at $KV" "$(grep -n 'ph-orch:' "$O/$f")"
done

# --- the AGENTS.md split -------------------------------------------------------------
n="$(wc -c < "$A")"; [ "$n" -le 8192 ] && ok "split: AGENTS.md is 8KB or less ($n bytes)" || bad "split: AGENTS.md is 8KB or less" "$n bytes"
hasnt "split: AGENTS.md has no routing table" "$A" 'providerInstanceId|latest:|implement \((default|alt)\)|canRunChildTask'
hasnt "split: AGENTS.md has no §5a text" "$A" '5a|AUTO_MERGE|Merge without asking|Suggesting isn|End-to-end authorisation|Be proactive|tripwire'
hasnt "split: AGENTS.md has no Mybuddy relay text" "$A" 'mybuddy|buddy-verify|relay'
hasnt "split: AGENTS.md has no ledger status flow" "$A" 'proposed →|Waiting on'
has "split: AGENTS.md sends the lead to LEAD.md" "$A" 'docs/LEAD.md'
has "split: only the lead reads the ledger" "$A" 'Only the lead reads the ledger.'
o="$(grep '^## ' "$L" | paste -sd'|')"
[ "$o" = "## Routing|## Review routing and tiers|## Ledger rules|## Autonomy|## Tripwires|## Mybuddy relays|## GBrain" ] && ok "split: LEAD.md has the pinned headings" || bad "split: LEAD.md has the pinned headings" "$o"
n="$(section "$L" Routing | grep -Ec '^\| (lead|architect|ui|builder|simple|reviewOpenAI|reviewAnthropic|outside|challenge|final|highOpenAI|highAnthropic) \|')"; [ "$n" = 12 ] && ok "split: LEAD.md renders all 12 roles" || bad "split: LEAD.md renders all 12 roles" "$n"
section "$L" "Mybuddy relays" | grep -qFx "~/.t3/projects/mybuddy/bin/buddy-verify --marker '[mybuddy #<id>]' --thread '<your own T3 thread id>'" \
  && ok "split: LEAD.md has the exact Mybuddy verifier command" || bad "split: LEAD.md has the exact Mybuddy verifier command"
o="$(for s in 'Look it up' 'Ask only what' 'Suggest, with evidence' "Suggesting isn't doing" 'Blind architecture opinion' 'End reports with next steps' 'Be proactive' 'Where authorisation comes from'; do
  section "$L" Autonomy | grep -qF -- "- **$s" || echo "$s"; done)"
[ -z "$o" ] && ok "split: LEAD.md keeps the §5a rules" || bad "split: LEAD.md keeps the §5a rules" "$o"
for t in light standard high; do
  section "$L" "Review routing and tiers" | grep -qF "| \`$t\` |" && ok "tiers: LEAD.md defines $t" || bad "tiers: LEAD.md defines $t"
done
# --- merge policy, findings and cleanup ---------------------------------------------------
# sub <heading> → the body of one "### " section of LEAD.md
sub() { awk -v h="### $1" '$0 == h { on = 1; next } /^##/ { on = 0 } on' "$L"; }
o="$(grep '^### ' "$L" | paste -sd'|')"
[ "$o" = "### What you own|### Routes (customise in \`.ph-orch.json\`; T3 \`delegate_task\` targets)|### Who answers|### Findings|### Merge policy|### Human approval|### Stops" ] \
  && ok "policy: LEAD.md has the subsections" || bad "policy: LEAD.md has the subsections" "$o"
sub "Merge policy" > "$T/policy"; sub "Human approval" > "$T/approval"; sub Stops > "$T/stops"; sub Findings > "$T/findings"
while IFS= read -r row; do has "policy: row: $(cut -d'|' -f2,3 <<< "$row" | xargs)" "$T/policy" "$row"; done <<'ROWS'
| up to 250 | one review | one review | human |
| 251–500 | one review, targeted regression tests | human | human |
| 501–1,000 | two reviews, targeted regression tests, your written justification | human | human |
| over 1,000, item at `item` or `e2e` | as for 501–1,000 | human | human |
| over 1,000, anything else | human | human | human |
| `AUTO_MERGE` | `off`, or missing | the human decides every merge, at every autonomy level |
| | `small` | the limits above, up to `AUTO_MERGE_MAX_LINES` and never above 250 |
| | `policy` | the limits above in full |
| `AUTO_MERGE_STAGE` | `shadow`, or missing | the gate records what it would decide, and the human decides every merge |
| | `first` | low-risk PRs of up to 250 lines, only with `MERGE_DEPLOYS: no` |
| | `full` | everything `AUTO_MERGE` allows |
ROWS
o="$(for c in Review Findings Tests Record; do grep -qF -- "- **$c:**" "$T/policy" || echo "$c"; done)"
[ -z "$o" ] && grep -qF 'Nobody can waive these, the human included' "$T/policy" && ok "policy: every condition, and none can be waived" || bad "policy: every condition, and none can be waived" "$o"
o="$(for k in AUTO_MERGE AUTO_MERGE_MAX_LINES AUTO_MERGE_STAGE AUTO_MERGE_RESUMED MERGE_DEPLOYS VERIFY_CONFIRMED PROTECTED_PATHS REQUIRED_CHECKS VERIFY_CMD; do grep -qF "\`$k\`" "$T/policy" || echo "$k"; done)"
[ -z "$o" ] && ok "policy: names every gate setting" || bad "policy: names every gate setting" "$o"
has "policy: over 500 lines, two approvals whatever the risk" "$T/policy" 'or from two when the total is over 500 lines, whatever the risk'
section "$L" "Review routing and tiers" > "$T/routing"; has "policy: one independent vendor can give both reviews if the human decides" "$T/routing" 'If only one target resolves, use two fresh sessions of it. Label the single-vendor pair and require human merge approval.'
has "policy: above 250 lines only Tests: targeted counts" "$T/policy" "didn't answer \`Tests: targeted\`, \`Scope: inside\` and \`Protected: none\`. Up to 250 lines, \`Tests: relevant\` is enough"
has "policy: without CI, the confirmed command runs real tests" "$T/policy" 'confirmed that `VERIFY_CMD` runs real tests, not only lint'
has "policy: deploys on merge wait for stage full" "$T/policy" 'At stage `full`, `yes` allows only low-risk PRs of up to 250 lines'
has "policy: loosening quotes the human" "$T/policy" 'Human: "<quote>"'
has "policy: human approval is for one PR and SHA" "$T/approval" 'one PR at one full SHA, and lapses when the head moves. It never lifts a condition.'
has "policy: a later pass doesn't clear a stop" "$T/stops" "A later pass doesn't clear a stop."
has "policy: a revert PR names what it reverts" "$T/stops" '`Reverts: #<n>`'
has "policy: an approved revert still meets every condition" "$T/stops" "lets the gate consider that PR while it's stopped. Every condition still applies, and the stop stays."
has "policy: the human clears a stop" "$T/stops" '`AUTO_MERGE_RESUMED`'
section "$L" Tripwires > "$T/trip"; has "policy: a tripwire in the spec doesn't approve the merge" "$T/trip" "It doesn't cover the merge, which the human still decides."
hasnt "policy: no v13 merge limits left" "$L" 'AUTO_MERGE. limits|with no line limit|lifts the .AUTO_MERGE'
for c in blocker cleanup note; do has "findings: LEAD.md says what to do with a $c" "$T/findings" "| \`$c\` |"; done
has "findings: the lead can't close a blocker" "$T/findings" "You can't close or reject a blocker."
has "findings: stop sign" "$T/findings" 'a simpler design or a smaller scope, not another patch'
o="$(for l in Door Risk Tests Scope Protected; do grep -qF "\`$l:\`" "$REV" || echo "$l"; done)"
[ -z "$o" ] && ok "findings: the reviewer agent names every rating line" || bad "findings: the reviewer agent names every rating line" "$o"
has "findings: the implementer leaves cleanup alone" "$IMP" 'a `cleanup` one only if your brief asks for it'
has "findings: AGENTS.md says what blocks" "$A" 'A `blocker` finding stops the merge.'
awk '/^## /{on=($0=="## Cleanup")} on' "$O/docs/wip/LEDGER.md" > "$T/cleanup"
has "cleanup: ledger columns" "$T/cleanup" '| ID | Module | Finding | Evidence | PR | Date | Deferred | Status |'
has "cleanup: ledger statuses" "$T/cleanup" '`open` · `fixed` · `no longer applies` · `accepted risk`'
o="$(grep '^|' "$T/cleanup" | tr -cd '|\n' | sort -u | wc -l)"; [ "$o" = 1 ] && ok "cleanup: header and separator match" || bad "cleanup: header and separator match" "$o"
o="$(awk '/^##/{t = /^### T[0-9]/ ? $2 : ""; if (t) n[t] = 0} t == "T1" && /^- \*\*Stands alone:\*\* yes$/{n[t]++} t == "T2" && /^- \*\*Stands alone:\*\* yes \| no, with <tasks>$/{n[t]++} END{for (t in n) print t "=" n[t]}' "$O/docs/plans/_TEMPLATE.md" | sort | paste -sd' ')"
[ "$o" = "T1=1 T2=1" ] && ok "plan: each task has one Stands alone line" || bad "plan: each task has one Stands alone line" "$o"

hasnt "split: CLAUDE.md doesn't cite the old §5a" "$O/CLAUDE.md" '§5a'
plan="$O/docs/plans/_TEMPLATE.md"
has "plan: last task into main is named" "$plan" '- **Final check:** T2'
has "spec: gate-readable draft starts the Status value" "$O/docs/specs/_TEMPLATE.md" '- **Status:** draft'
has "spec: the architect is the author" "$O/docs/specs/_TEMPLATE.md" '- **Author:** <architect>'
has "simple: plan has a qualifying 250-line example" "$plan" '- **Simple:** yes — 250 — add cases following the existing table — pnpm test'
has "simple: plan shows the normal route" "$plan" '- **Simple:** no'
has "simple: plan rejects 251" "$plan" '251 is too large.'
has "simple: handoff records route evidence" "$H" 'eligible or normal route, with reason from dispatch §S'
has "review: AGENTS distinguishes posting and private replies" "$A" 'Assessments and blind replies stay private.'
has "review: Claude follows dispatch and linked handoff" "$O/CLAUDE.md" 'follow the dispatch brief and its linked handoff.'
has "review: Claude keeps checkpoints private" "$O/CLAUDE.md" 'Return assessments and blind checkpoints privately.'
hasnt "plan: new tasks have no v14 overrides" "$plan" '^-[[:space:]]+\*\*Route:|Kind:.*(arch|perf)'
has "split: CLAUDE.md sends the lead to LEAD.md" "$O/CLAUDE.md" 'docs/LEAD.md'
has "gemini: GEMINI.md points at AGENTS.md" "$O/GEMINI.md" '@./AGENTS.md'

# --- autonomy --------------------------------------------------------------------------
for l in gated item e2e; do
  section "$L" Autonomy | grep -qF "| \`$l\` |" && ok "autonomy: LEAD.md defines $l" || bad "autonomy: LEAD.md defines $l"
done
o="$(section "$L" Autonomy | grep -F 'Where authorisation comes from')"
[[ "$o" == *"for the autonomy level only"*t3_thread_read*"Any other end-to-end authorisation given there still needs your thread or a verified relay"* ]] \
  && ok "autonomy: a spec session can set the level and nothing else" || bad "autonomy: a spec session can set the level and nothing else" "$o"
o="$(section "$L" Autonomy | grep -F -- '- **Reviewer worktree**')"; [[ "$o" == *"local branch"*"for PRs remove them"*"after recording the verdict"*"For challenges wait until reconciliation"* ]] \
  && ok "cleanup: PR reviewers stay through verdict and challengers through reconciliation" || bad "cleanup: PR reviewers stay through verdict and challengers through reconciliation" "$o"
o="$(section "$L" Autonomy | grep -F -- '- **Implementer worktree**')"; [[ "$o" == *'`t3/…`'*"only after the PR has merged"*"contained in the reviewed SHA"*'`changes-requested` included, never removes'* ]] \
  && ok "cleanup: implementer worktree goes only after the merge" || bad "cleanup: implementer worktree goes only after the merge" "$o"
o="$(section "$L" "Ledger rules")"; [[ "$o" == *"read its ledger row and every document the row links"*"missing, stop"* ]] \
  && ok "ledger: the lead reads the row and its links first" || bad "ledger: the lead reads the row and its links first"
has "autonomy: the lead sets the column with orch-ledger" "$L" 'orch-ledger set <K> --autonomy <level>'
n="$(section "$L" Tripwires | grep -c '^- ')"; [ "$n" = 6 ] && ok "autonomy: LEAD.md lists the 6 change tripwires" || bad "autonomy: LEAD.md lists the 6 change tripwires" "$n"
o="$(section "$L" Tripwires)"; [[ "$o" == *"third review round"* && "$o" == *"verify fails"* ]] && ok "autonomy: review-round and verify stops" || bad "autonomy: review-round and verify stops" "$o"
has "autonomy: spec header field" "$O/docs/specs/_TEMPLATE.md" '- **Autonomy:** gated | item | e2e'
LG="$O/docs/wip/LEDGER.md"
has "autonomy: ledger column follows Waiting on" "$LG" '| Waiting on | Autonomy | Owner'
o="$(awk '/^## /{on=($0=="## Active")} on && /^\|/{print gsub(/\|/,"")}' "$LG" | sort -u)"
[ "$(printf '%s\n' "$o" | wc -l)" = 1 ] && ok "ledger: Active header and separator match" || bad "ledger: Active header and separator match" "$o"
has "ledger: Autonomy legend" "$LG" '> Autonomy: `gated` · `item` · `e2e`'
has "ledger: GBrain close legend" "$LG" 'GBrain: <slugs> | none | pending'
tbl() { awk '/^## /{on=($0=="## Done / closed")} on && /^\|/' "$1"; }
[ -n "$(tbl "$LG")" ] && [ "$(tbl "$LG")" = "$(tbl "$O/docs/wip/LEDGER-archive.md")" ] && ok "ledger: archive Done table matches" || bad "ledger: archive Done table matches"

o="$(section "$L" Autonomy | grep -F -- '- **Swarms.**')"; [[ "$o" == *"covers merging that item's shards into"*"final PR to"*"merge policy at its full size"* ]] \
  && ok "autonomy: a swarm yes covers shard merges, not the final PR" || bad "autonomy: a swarm yes covers shard merges, not the final PR" "$o"
o="$(section "$L" Autonomy | grep -F -- '- **Reviewer worktree**')"; [[ "$o" == *orch-cleanup* ]] && ok "cleanup: LEAD.md names orch-cleanup" || bad "cleanup: LEAD.md names orch-cleanup" "$o"
has "verdict: AGENTS.md names the token" "$A" '`Verdict: approve` or `Verdict: changes-requested`'
has "verdict: LEAD.md names the token" "$L" "A PR review's verdict is \`approve\` or \`changes-requested\`"
hasnt "verdict: no template uses approved as the PR verdict" "$L" 'verdict (is|of) .?approved'
has "plan: a swarm's per-wave Verify field" "$O/docs/plans/_TEMPLATE.md" '- **Wave verify:**'

# --- children: assume and flag, GBrain, communication --------------------------------------
RESULT='RESULT <K> outcome=<done|partial|blocked> pr=<url|none> head=<sha> handoff=<path> assumptions=<n>'
REVIEW='REVIEW <K> verdict=<approve|changes-requested|APPROVED|REVISE|BLOCKED> sha=<sha> url=<url|none>'
QUESTION='QUESTION <K>: <question> | default: <what I will do> | blocks: <what waits on this>'
section "$A" "7. Assume and flag, or stop" > "$T/s7"
for f in "$T/s7" "$IMP" "$REV"; do
  name="$(basename "$f")"; [ "$name" = s7 ] && name="AGENTS.md §7"
  has "assume: $name records Assumed" "$f" 'Assumed: <choice> — <why>'
  o="$(for c in 'Blocked:' 'scope growth' "own" 'contract change' 'irreversible' 'contradicts the spec'; do grep -qF -- "$c" "$f" || echo "$c"; done)"
  [ -z "$o" ] && ok "assume: $name lists the cases that block" || bad "assume: $name lists the cases that block" "$o"
done
sed -n '/^## Return/,$p' "$H" > "$T/ret"
has "handoff: Return has Self-check" "$T/ret" '- **Self-check:**'
has "handoff: Return has Assumed" "$T/ret" 'Assumed: <choice> — <why>'
has "handoff: Return has the RESULT line" "$T/ret" "$RESULT"
has "handoff: lead thread field" "$H" '- **Lead thread:**'
has "handoff: bulletin path" "$H" 'docs/handoffs/NNNN-notes.md'
has "agents: implementer RESULT line" "$IMP" "$RESULT"
has "agents: implementer QUESTION line" "$IMP" "$QUESTION"
has "agents: AGENTS.md QUESTION line" "$T/s7" "$QUESTION"
has "agents: architect owns docs, lead launches challenges" "$A" 'Writes only those and its spec handoffs. The lead launches reviews.'
o="$(grep -E '^7\. ' "$IMP")"; [[ "$o" == *"bulletin again"*"repeat steps 5 and 6"* ]] && grep -qE '^5\. \*\*Self-check' "$IMP" && grep -qE '^6\. .*orch-deslop' "$IMP" \
  && ok "agents: a bulletin edit repeats self-check and deslop" || bad "agents: a bulletin edit repeats self-check and deslop" "$o"
has "agents: implementer self-check" "$IMP" 'Self-check: <n> found and fixed'
has "agents: reviewer REVIEW line" "$REV" "$REVIEW"
for f in "$IMP" "$REV"; do
  name="$(basename "$f" .md)"
  has "agents: $name reads the bulletin" "$f" 'git show <remote>/<main>:<bulletin path>'
  has "gbrain: $name never calls it" "$f" 'ever call GBrain, to search or to write'
done
section "$A" "8. GBrain (cross-project memory)" > "$T/s8"
has "gbrain: AGENTS.md §8 is lead-only" "$T/s8" 'Only the lead reads and writes GBrain.'
o="$(grep -rniE 'everyone reads|GBrain: unavailable' "$O")"; [ -z "$o" ] && ok "gbrain: no template tells a child to search" || bad "gbrain: no template tells a child to search" "$o"
o="$(for h in 'Users and their jobs' 'Problem and status quo' Success Anti-goals 'Taste and quality bar' Constraints 'Open bets'; do grep -qFx "## $h" "$O/docs/PRODUCT.md" || echo "$h"; done)"
[ -z "$o" ] && ok "product: PRODUCT.md has every section" || bad "product: PRODUCT.md has every section" "$o"

# --- SessionStart names LEAD.md for the lead only ---------------------------------------------
export PH_ORCH_AUTOUPDATE=0   # no real kit update from the hook
unset PH_ORCH_GUARD CLAUDE_PROJECT_DIR CLAUDE_CONFIG_DIR CODEX_HOME GEMINI_CLI_HOME
R="$T/repo"; mkdir -p "$R/notes/wip"
git -C "$R" init -q -b main; git -C "$R" config user.email t@t; git -C "$R" config user.name t
jq -n --arg v "$KV" '{MAIN_BRANCH:"main",DOCS:"notes",SWEEP_PRS:false,kitVersion:$v}' > "$R/.ph-orch.json"
cp "$L" "$R/notes/LEAD.md"; cp "$LG" "$R/notes/wip/LEDGER.md"
git -C "$R" add -A; git -C "$R" commit -qm init; git -C "$R" worktree add -q "$T/wt" -b orch/0001-x 2>/dev/null
ss() { jq -n --arg c "$1" --arg t "${2:-}" '{cwd:$c,source:"startup",transcript_path:$t}' | bash "$KIT/hooks/session-start.sh" | jq -r '.hookSpecificOutput.additionalContext // empty'; }
LINE='ph-orch lead: read `notes/LEAD.md` before acting as lead in this checkout.'
o="$(ss "$R")"; [[ "$o" == "$LINE"$'\n'*"first direct human request"* && "$o" != *orch-sweep* ]] &&
  ok "session: clean ledger startup shows the manual and routing reminder" || bad "session: clean ledger startup shows the manual and routing reminder" "$o"
[ -d "$T/wt/notes" ] || bad "session: worktree fixture built"
o="$(ss "$T/wt")"; [ -z "$o" ] && ok "session: worktree gets nothing" || bad "session: worktree gets nothing" "$o"
sed -i '/^## Active/,/^## Done/s/^|---.*/&\n| 0001 | x | ready | lead: merge | gated | | | | | | | | | |/' "$R/notes/wip/LEDGER.md"
jq '.kitVersion="v1"' "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"
o="$(ss "$R")"; [ "$(printf '%s\n' "$o" | wc -l)" = 4 ] && [ "$(printf '%s\n' "$o" | sed -n 2p)" = "$LINE" ] && [[ "$o" == *"0001 (ready): lead: merge"* ]] \
  && ok "session: upgrade offer, LEAD.md line and sweep nudge together" || bad "session: upgrade offer, LEAD.md line and sweep nudge together" "$o"
jq --arg v "$KV" '.kitVersion=$v | .LEAD_HARNESS="codex"' "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"
o="$(ss "$R" "$HOME/.claude/projects/x/s.jsonl")"; [[ "$o" == *'LEAD_HARNESS excludes'*'`claude`'* && "$o" != *"first direct human request"* && "$o" != *"before acting as lead"* && "$o" != *"Run the orch-sweep skill"* ]] &&
  ok "session: other harness sees routing correction without a sweep" || bad "session: other harness sees routing correction without a sweep" "$o"
rm "$R/notes/LEAD.md"; jq '.LEAD_HARNESS="any"' "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"
o="$(ss "$R")"; [[ "$o" != *LEAD.md* && "$o" == *orch-sweep* ]] && ok "session: no pointer to a LEAD.md the repo doesn't have yet" || bad "session: no pointer to a LEAD.md the repo doesn't have yet" "$o"

jq '.LEAD_HARNESS="any"' "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"; cp "$LG" "$R/notes/wip/LEDGER.md"

# An older repo is upgraded without a question. A newer one is never taken back to this machine's older kit.
setv() { jq --arg v "$1" '.kitVersion=$v' "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"; }
setv v12; o="$(ss "$R")"; [[ "$o" == *"set up with kit v12"*"run the orch-init skill to upgrade it. Don't ask whether to"* && "$o" != *"ask the user once"* ]] \
  && ok "session: upgrades without asking" || bad "session: upgrades without asking" "$o"
setv v99; o="$(ss "$R")"; [[ "$o" == *"update.sh"*"Don't run orch-init"* ]] && ok "session: an older kit doesn't touch a newer repo" || bad "session: an older kit doesn't touch a newer repo" "$o"
setv "$KV"
printf '%s\n' "2026-12-03 0007 — wrote it back. GBrain: projects/x" "- 2026-12-02 0008 merged→closed — y. GBrain: pending" \
  "2026-12-01 0007 merged→closed — x. GBrain: pending" "2026-12-01 0009 merged→closed — z. GBrain: none" >> "$R/notes/wip/LEDGER.md"
o="$(ss "$R")"; [[ "$o" == *"1 closed row(s) owe a GBrain write-back (0008)"*orch-sweep* ]] && ok "session: lists closes with GBrain: pending until they're settled" || bad "session: lists closes with GBrain: pending until they're settled" "$o"

sed -i "0,/^2026-12-03 0007/s//2026-12-04 0008 — wrote it. GBrain: pending-project\/decisions\n&/" "$R/notes/wip/LEDGER.md"; echo "2026-12-01 0010 merged→closed — w. GBrain: pending" >> "$R/notes/wip/LEDGER.md"
o="$(ss "$R")"; [[ "$o" == *"1 closed row(s) owe a GBrain write-back (0010)"* ]] && ok "session: a slug that starts with pending is settled" || bad "session: a slug that starts with pending is settled" "$o"

sweep_awk="$(grep '^awk .*GBrain' "$KIT/skills/orch-sweep/SKILL.md")"
o="$(LEDGER="$R/notes/wip/LEDGER.md" bash -c "$sweep_awk")"; [ "$o" = 0010 ] && ok "sweep: lists the same owed write-backs as the hook" || bad "sweep: lists the same owed write-backs as the hook" "$o"

# Under any shell flags the hook exits 0 and says nothing about what it couldn't read.
HF="$T/hookfaults"; mkdir -p "$HF"
hook() { # <flags>: output, then the exit status
  jq -n --arg c "$R" '{cwd:$c,source:"startup"}' | PATH="$HF:$PATH" bash ${1:-} "$KIT/hooks/session-start.sh" 2>&1; echo "rc=$?"
}
cp "$R/.ph-orch.json" "$T/cfg.good"; cp "$R/notes/wip/LEDGER.md" "$T/ledger.good"; cp "$L" "$R/notes/LEAD.md"
for m in "" "-e" "-o pipefail" "-euo pipefail"; do
  o="$(hook "$m")"; [[ "$o" == *"(0010)"*"rc=0" ]] && ok "session: works under bash $m" || bad "session: works under bash $m" "$o"
  echo '{"kitVersion":' > "$R/.ph-orch.json"; o="$(hook "$m")"; [ "$o" = rc=0 ] && ok "session: silent on a broken config under bash $m" || bad "session: silent on a broken config under bash $m" "$o"
  for c in ' ' '' '{"kitVersion":"v99"} {"kitVersion":"v12"}' '[]'; do printf '%s\n' "$c" > "$R/.ph-orch.json"; o="$(hook "$m")"; [ "$o" = rc=0 ] || break; done
  [ "$o" = rc=0 ] && ok "session: silent unless the config is exactly one object, under bash $m" || bad "session: silent unless the config is exactly one object, under bash $m" "$c: $o"
  cp "$T/cfg.good" "$R/.ph-orch.json"; rm "$R/notes/wip/LEDGER.md"; o="$(hook "$m")"
  [[ "$o" == *LEAD.md* && "$o" != *orch-sweep* && "$o" == *rc=0 ]] && ok "session: a missing ledger is no error under bash $m" || bad "session: a missing ledger is no error under bash $m" "$o"
  cp "$T/ledger.good" "$R/notes/wip/LEDGER.md"
  printf '#!/usr/bin/env bash\necho 7777\nexit 7\n' > "$HF/awk"; chmod +x "$HF/awk"; o="$(hook "$m")"; rm "$HF/awk"
  [[ "$o" != *7777* && "$o" != *orch-sweep* && "$o" == *LEAD.md*rc=0 ]] && ok "session: drops a scan that failed under bash $m" || bad "session: drops a scan that failed under bash $m" "$o"
done
setv garbage; o="$(hook)"; [[ "$o" != *orch-init* && "$o" == *rc=0 ]] && ok "session: an unreadable kitVersion starts no upgrade" || bad "session: an unreadable kitVersion starts no upgrade" "$o"
setv v12; mkdir "$R/.git/ph-orch-upgrade-skip"; o="$(hook)"; rmdir "$R/.git/ph-orch-upgrade-skip"
[[ "$o" != *orch-init* && "$o" == *rc=0 ]] && ok "session: an unreadable skip file starts no upgrade" || bad "session: an unreadable skip file starts no upgrade" "$o"
printf '#!/usr/bin/env bash\ncase "$*" in */VERSION) echo v1; exit 7 ;; esac\nexec %q "$@"\n' "$(command -v cat)" > "$HF/cat"; chmod +x "$HF/cat"; o="$(hook)"; rm "$HF/cat"
[[ "$o" != *"set up with kit"* && "$o" == *rc=0 ]] && ok "session: a failed VERSION read starts no upgrade" || bad "session: a failed VERSION read starts no upgrade" "$o"
setv "$KV"

# --- orch-init upgrade script, on a project set up with kit v12 --------------------------------
UP="$KIT/skills/orch-init/upgrade.sh"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
V12=f187230   # the commit that released v12
mkdir -p "$T/k12"; git -C "$KIT" archive "$V12" template 2>/dev/null | tar -x -C "$T/k12" 2>/dev/null
[ -f "$T/k12/template/AGENTS.md" ] && ok "upgrade: v12 templates found in the kit's history" || bad "upgrade: v12 templates found in the kit's history" "is this a shallow clone?"
v12_project() { # <dir>: decisions in docs/adr, notes outside the blocks, two Active rows
  local f to; mkdir -p "$1"; git -C "$1" init -q -b main
  jq '. + {kitVersion:"v12",DECISIONS:"docs/adr",DECISIONS_REL:"adr",SWARM_MAX:8,WORKTREE_SETUP:"npm ci (secrets are in the main checkout)"}' "$T/values.json" > "$1/.ph-orch.json"
  while IFS= read -r f; do
    to="$1/${f/docs\/decisions/docs/adr}"; mkdir -p "$(dirname "$to")"
    jq -Rjs --slurpfile v "$1/.ph-orch.json" 'reduce ($v[0] | to_entries[]) as $e (.; split("{{" + $e.key + "}}") | join($e.value | tostring))' "$T/k12/template/$f" > "$to"
  done < <(cd "$T/k12/template" && find . -type f | sed 's|^\./||')
  { echo '# Before'; cat "$1/AGENTS.md"; echo '# House rules'; echo 'keep me'; } > "$1/a" && mv "$1/a" "$1/AGENTS.md"
  sed -i '/^## Active/,/^## Done/s/^|---.*/&\n| 0001 | a \\| b | ready | lead: merge | codex | | #5 | | | | | | |\n| 0002 | short | planned |/' "$1/docs/wip/LEDGER.md"
  git -C "$1" add -A; git -C "$1" commit -qm v12
}
up() { (cd "$P" && bash "$UP" "$@"); }
seen() { printf '%s' "$1" | jq -e "$2" >/dev/null 2>&1; }
check() { seen "$2" "$3" && ok "$1" || bad "$1" "$2"; }
P="$T/p12"; v12_project "$P"
sed -i '/^<!-- ph-orch:end -->/i\  Keep two leading spaces.\nUse "double quotes" and \x5cpaths.' "$P/AGENTS.md"
echo '# mine' >> "$P/.claude/agents/orch-reviewer.md"; git -C "$P" commit -qam custom
o="$(up)"; rc=$?
[ "$rc" = 2 ] && seen "$o" '.outcome == "refused" and (.needs | length == 2 and any(startswith("REQUIRED_CHECKS")) and any(startswith("WORKTREE_SETUP")))' && [ -z "$(git -C "$P" status --porcelain)" ] \
  && ok "upgrade: refuses, writing nothing, until the settings are right" || bad "upgrade: refuses, writing nothing, until the settings are right" "$rc $o"
jq '.REQUIRED_CHECKS=[] | .PORT_BASE=9000 | .WORKTREE_SETUP="npm ci  # secrets are in the main checkout"' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"
BP="$T/cfg.v12"; git -C "$P" show HEAD:.ph-orch.json > "$BP"; o="$(up)"; report="$o"
check "upgrade: done from v12, asking only about the customised file" "$o" '.outcome == "done" and .from == "v12" and .customised == [".claude/agents/orch-reviewer.md"] and .ledger == "upgraded" and (.written | index("docs/wip/LEDGER.md"))'
check "upgrade: reports only project lines inside the old block" "$o" '.droppedRules == [{file:"AGENTS.md", lines:["  Keep two leading spaces.", "Use \"double quotes\" and \\paths."]}]'
[ "$(tail -1 "$P/.claude/agents/orch-reviewer.md")" = "# mine" ] && git -C "$P" diff --quiet -- .claude/agents/orch-reviewer.md \
  && ok "upgrade: a customised file waits for the user" || bad "upgrade: a customised file waits for the user"
o="$(grep -rnE '\{\{[A-Z_]+\}\}' "$P" --include='*.md')"; [ -z "$o" ] && ok "upgrade: no placeholder left" || bad "upgrade: no placeholder left" "$o"
o="$(for f in AGENTS.md CLAUDE.md GEMINI.md docs/LEAD.md; do [ "$(grep -c "^<!-- ph-orch:begin $KV " "$P/$f")$(grep -c 'ph-orch:begin' "$P/$f")$(grep -c 'ph-orch:end' "$P/$f")" = 111 ] || echo "$f"; done)"
[ -z "$o" ] && ok "upgrade: one managed block per file" || bad "upgrade: one managed block per file" "$o"
[ "$(head -1 "$P/AGENTS.md")" = "# Before" ] && [ "$(tail -2 "$P/AGENTS.md")" = $'# House rules\nkeep me' ] && ok "upgrade: text outside the block is intact" || bad "upgrade: text outside the block is intact"
check "upgrade: settings" "$(cat "$P/.ph-orch.json")" ".kitVersion == \"$KV\" and .SWARM_MAX == 4 and .REQUIRED_CHECKS == []"
jq -r .WORKTREE_SETUP "$P/.ph-orch.json" | bash -n && ok "upgrade: WORKTREE_SETUP is valid shell" || bad "upgrade: WORKTREE_SETUP is valid shell"
[ -f "$P/docs/PRODUCT.md" ] && [ ! -e "$P/docs/wip/LEDGER-archive.md" ] && [ ! -e "$P/docs/decisions" ] && ok "upgrade: new files go where the project keeps them" || bad "upgrade: new files go where the project keeps them"
grep -qF 'Self-check:' "$P/.claude/agents/orch-implementer.md" && grep -qF 'Self-check' "$P/docs/handoffs/_TEMPLATE.md" && ok "upgrade: files nobody changed are updated" || bad "upgrade: files nobody changed are updated"
needs() { (. "$KIT/hooks/lib.sh"; PH_ROOT="$P" PH_CFG="$P/.ph-orch.json"; ph_ledger_needs_lead); }
save() { git -C "$P" add -A && git -C "$P" commit -qm "${1:-save}"; }
git -C "$P" diff --cached --quiet && [ "$(git -C "$P" status --porcelain | cut -c4- | sort)" = "$(jq -r '.written[]' <<< "$report" | sort)" ] \
  && ok "upgrade: lists what it wrote and stages nothing" || bad "upgrade: lists what it wrote and stages nothing" "$(git -C "$P" status --porcelain)"
PL="$P/docs/wip/LEDGER.md"; git -C "$P" show HEAD:docs/wip/LEDGER.md > "$T/ledger.v12"
before="$(P="$T/before"; mkdir -p "$P/docs/wip"; cp "$BP" "$P/.ph-orch.json"; cp "$T/ledger.v12" "$P/docs/wip/LEDGER.md"; needs)"
# without its new cells and the two legend lines, the new ledger is the old one, but for a short row filled up to the header
o="$(sed -E '/^## Cleanup$/,/^## Log/{/^## Log/!d}; /^> (Autonomy|GBrain):/d; /^## Active/,/^## Done/{s/(\| Waiting on \|) Autonomy \|/\1/; s/^(\| 000[12] .*\|) gated \|/\1/; s/^\|---\|/|/}' "$PL" | diff "$T/ledger.v12" - | grep '^[<>]')"
[ "$o" = "$(printf '< | 0002 | short | planned |\n> | 0002 | short | planned | | | | | | | | | | |')" ] && ok "upgrade: the ledger gains the column and loses nothing" || bad "upgrade: the ledger gains the column and loses nothing" "$o"
grep -qxF '| 0001 | a \| b | ready | lead: merge | gated | codex | | #5 | | | | | | |' "$PL" && grep -qxF '| 0002 | short | planned | | gated | | | | | | | | | |' "$PL" \
  && [ "$(grep '^| K | Title | Status' "$PL")" = "$(grep '^| K | Title | Status' "$LG")" ] && ok "upgrade: Active rows are gated under the new column" || bad "upgrade: Active rows are gated under the new column" "$(grep '^| ' "$PL" | head -4)"
[ -n "$before" ] && [ "$(needs)" = "$before" ] && ok "upgrade: the hooks see the same rows" || bad "upgrade: the hooks see the same rows" "$before / $(needs)"
has "upgrade: ledger legend" "$PL" '> Autonomy: `gated` · `item` · `e2e`'
save v14
o="$(up)"; [ -z "$(git -C "$P" status --porcelain)" ] && seen "$o" '.written == [] and .ledger == "current"' && ok "upgrade: a second run changes nothing" || bad "upgrade: a second run changes nothing" "$o"
git init -q --bare "$T/p.git"; git -C "$P" remote add origin "$T/p.git"; git -C "$P" push -q -u origin main 2>/dev/null
o="$(cd "$P" && bash "$KIT/scripts/orch-ledger" set 0002 --autonomy item)"; check "upgrade: orch-ledger works on the upgraded ledger" "$o" '.outcome == "updated"'
o="$(cd "$P" && bash "$KIT/scripts/orch-ledger" archive)"; check "upgrade: orch-ledger archive works on it" "$o" '.outcome == "archived"'
jq '.SWARM_MAX=8' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; up >/dev/null
[ "$(jq .SWARM_MAX "$P/.ph-orch.json")" = 8 ] && ok "upgrade: a SWARM_MAX of 8 chosen after v13 stays" || bad "upgrade: a SWARM_MAX of 8 chosen after v13 stays"
jq '.kitVersion="v99"' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; o="$(up)"
check "upgrade: refuses to take a newer project back" "$o" '.outcome == "refused" and (.error | contains("update.sh"))'

P="$T/p12b"; v12_project "$P"; cp "$LG" "$P/docs/wip/LEDGER.md"; save
jq '.REQUIRED_CHECKS=["test"] | .WORKTREE_SETUP="npm ci"' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"
o="$(up)"; check "upgrade: nothing to ask on a project that changed no kit file" "$o" '.outcome == "done" and .customised == [] and .ledger == "current" and .droppedRules == []'
save
jq '.kitVersion="v0.123"' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"
sed -i 's/ph-orch:begin v[0-9.]*/ph-orch:begin v0.123/' "$P/AGENTS.md"
git -C "$P" commit -qam 'unknown kit version'
o="$(up)"
check "upgrade: reports an unavailable comparison and still upgrades" "$o" '.outcome == "done" and .droppedRules == [{file:"AGENTS.md",lines:null,reason:"could not compare the old block with the kit template for v0.123"}]'
git -C "$KIT" show 5e5d7b8:template/AGENTS.md > "$T/v9-agents"   # this template changed between version bumps
jq -Rjs --slurpfile v "$P/.ph-orch.json" 'reduce ($v[0] | to_entries[]) as $e (.; split("{{" + $e.key + "}}") | join($e.value | tostring))' "$T/v9-agents" > "$P/AGENTS.md"
save
o="$(up)"
check "upgrade: recognises kit lines that changed without a version bump" "$o" '.outcome == "done" and .droppedRules == []'
save; echo '<!-- ph-orch:begin v1 -->' >> "$P/CLAUDE.md"; git -C "$P" add -A; git -C "$P" commit -qm two; o="$(up)"
check "upgrade: refuses a file with two blocks" "$o" '.outcome == "refused" and .needs == ["CLAUDE.md"]'

P="$T/fresh"; mkdir -p "$P"; git -C "$P" init -q -b main; jq '.REQUIRED_CHECKS=null' "$T/values.json" > "$P/.ph-orch.json"
printf '@AGENTS.md\nmine\n' > "$P/CLAUDE.md"; o="$(up)"
check "init: refuses to mix uncommitted work into its commit" "$o" '.outcome == "refused" and .needs == ["CLAUDE.md: not committed"]'
git -C "$P" add CLAUDE.md; git -C "$P" commit -qm mine; o="$(up)"
check "init: a new project gets every file" "$o" '.outcome == "done" and .from == "none" and .ledger == "new" and .customised == [] and (.written | length == 15)'
[ "$(grep -c '^@AGENTS.md' "$P/CLAUDE.md")" = 1 ] && [ "$(tail -1 "$P/CLAUDE.md")" = mine ] && ok "init: AGENTS.md is imported once" || bad "init: AGENTS.md is imported once"

# Failed reads, late edits and odd paths. Every case starts from the same committed v12 project and must leave its files,
# kitVersion included, as they were. "breaks <command> <pattern> <action>" puts a command on PATH that runs the action
# when its arguments match, and the real command otherwise.
BASE="$T/base"; v12_project "$BASE"; printf 'house rule\n' > "$BASE/CLAUDE.md"
jq '.REQUIRED_CHECKS=[] | .WORKTREE_SETUP="npm ci"' "$BASE/.ph-orch.json" > "$T/c" && cat "$T/c" > "$BASE/.ph-orch.json"
P="$BASE"; save
F="$T/faults"
again() { P="$T/case"; rm -rf "$P" "$F"; cp -r "$BASE" "$P"; mkdir -p "$F"; }
breaks() { printf '#!/usr/bin/env bash\nreal=%q\ncase "$*" in %s) %s ;; esac\nexec "$real" "$@"\n' "$(command -v "$1")" "$2" "$3" > "$F/$1"; chmod +x "$F/$1"; }
fup() { (cd "$P" && PATH="$F:$PATH" bash "$UP" "$@"); }
intact() { [ -z "$(git -C "$P" status --porcelain --untracked-files=all)" ]; }
holds() { # <test> <output> [jq test]: it says so, and changed nothing
  if seen "$2" "(.outcome == \"refused\" or (.outcome == \"error\" and (.next | contains(\"git status\")))) and (${3:-true})" && intact; then ok "$1"; else bad "$1" "$2 $(git -C "$P" status --porcelain | head -3)"; fi
}
for m in "" "-e" "-o pipefail" "-euo pipefail"; do
  again; o="$(cd "$P" && bash $m "$UP")"; rc=$?
  [ "$rc" = 0 ] && seen "$o" '.outcome == "done"' && [ "$(tail -1 "$P/CLAUDE.md")" = "house rule" ] && ok "upgrade: done under bash $m" || bad "upgrade: done under bash $m" "$rc $o"
  again; breaks cat '*CLAUDE.md*' 'exit 5'; o="$(cd "$P" && PATH="$F:$PATH" bash $m "$UP")"; holds "upgrade: a file it can't read stops it under bash $m" "$o"
done
again; breaks jq '*--arg\ k\ kitVersion*' 'exit 5'; holds "upgrade: a failed kitVersion lookup isn't an old project" "$(fup)"
again; breaks find '*-type*' 'echo ./AGENTS.md; exit 7'; holds "upgrade: a cut-short template list stops it" "$(fup)"
again; breaks find '*-type*' 'echo ./AGENTS.md; exit 0'; holds "upgrade: a template list without LEAD.md stops it" "$(fup)"
again; jq 'del(.SPEC_MODEL)' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; save; holds "upgrade: a missing setting is named" "$(fup)" '.needs == ["SPEC_MODEL: missing"]'
for c in 'jq *scan*' 'jq *reduce*' 'grep *A-Z_*' 'git *status*' 'git *ls-files*' 'git *check-ignore*' 'git *log*--raw*' 'git *rev-parse*--verify*' 'git *ls-tree*' 'sed *Cleanup*' 'cmp *' 'awk *' 'realpath *docs*' 'sort *' 'cp *'; do
  again; breaks "${c%% *}" "${c#* }" 'exit 5'; holds "upgrade: a failing ${c%% *} (${c#* }) stops it" "$(fup)"
done
again; breaks cat '*docs/wip/LEDGER.md' '"$real" "$@" | head -c 40; exit 5'; holds "upgrade: half a ledger isn't a ledger" "$(fup)"
again; mkdir "$T/full"; echo x > "$T/full/keep"; breaks ls '*' 'exit 5'; o="$(fup --render "$T/full")"; o+="$(up --render "$T/full")"
[ "$(ls "$T/full")" = keep ] && [[ "$o" == *'"error"'*'"refused"'* ]] && ok "upgrade: --render needs a folder proven empty" || bad "upgrade: --render needs a folder proven empty" "$o"
set_cfg() { jq "$1" "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; save; }
mkdir -p "$T/rend/elsewhere" "$T/rend/out"; echo mine > "$T/rend/elsewhere/LEAD.md"
render_refuses() { # <test> <config edit> <what needs says>
  again; set_cfg "$2"; o="$(up --render "$T/rend/out")"
  seen "$o" ".outcome == \"refused\" and (.needs | any(contains(\"$3\")))" && [ "$(cat "$T/rend/elsewhere/LEAD.md") $(ls -A "$T/rend/out" | wc -l) $(ls "$T/rend/elsewhere" | wc -l)" = "mine 0 1" ] && ok "$1" || bad "$1" "$o"
}
render_refuses "upgrade: --render stays inside its folder" '.DOCS="../elsewhere"' '../elsewhere/LEAD.md'
render_refuses "upgrade: --render refuses one path for two files" '.LEDGER="docs/LEAD.md"' 'docs/LEAD.md: used for two files'
render_refuses "upgrade: --render refuses a file where a folder goes" '.LEDGER="docs/plans"' 'docs/plans: used for a file and for the folder'
again; ln -s "$T/rend/out" "$T/rend/link"; o="$(up --render "$T/rend/link")"; check "upgrade: --render resolves its folder first" "$o" ".outcome == \"done\" and .rendered == \"$T/rend/out\""
[ "$(find "$T/rend/out" -type f | wc -l)" = "$(find "$KIT/template" -type f | wc -l)" ] && ok "upgrade: --render writes every template" || bad "upgrade: --render writes every template"
o="$(up --render "$P/new")"; holds "upgrade: --render refuses a folder in the project" "$o"; [ ! -e "$P/new" ] || bad "upgrade: --render made a folder in the project"
again; breaks chmod '*AGENTS.md*' 'echo late >> CLAUDE.md'; o="$(fup)"
check "upgrade: an edit made while it runs stops it" "$o" '.outcome == "error" and (.error | contains("CLAUDE.md changed")) and (has("written") | not) and (.next | contains("git status"))'
[ "$(git -C "$P" status --porcelain)" = " M CLAUDE.md" ] && [ "$(tail -1 "$P/CLAUDE.md")" = late ] && ok "upgrade: that edit is still there" || bad "upgrade: that edit is still there" "$(git -C "$P" status --porcelain)"
again; breaks cat '*new/AGENTS.md*' 'printf "# Bef"; exit 5'; holds "upgrade: a failed write leaves every file whole" "$(fup)"
again; breaks mv '*docs/LEAD.md' 'exit 5'; o="$(fup)"; check "upgrade: a failed rename says to look at git status" "$o" '.outcome == "error" and (.next | contains("may have been written") and contains("git status"))'
[ "$(jq -r .kitVersion "$P/.ph-orch.json")" = v12 ] && ok "upgrade: kitVersion goes last" || bad "upgrade: kitVersion goes last"
again; breaks chmod '*' 'kill -TERM $PPID; sleep 1'; holds "upgrade: so does an interrupted run" "$(fup)" '.error | contains("interrupted")'
again; breaks cat '*CLAUDE.md*' 'exit 5'; breaks jq '-cn\ *' 'exit 5'; holds "upgrade: so does a report it can't build" "$(fup)" '.outcome == "error"'
for c in ' ' '' '{"kitVersion":"v99"} {"kitVersion":"v12"}' '[]'; do again; printf '%s\n' "$c" > "$P/.ph-orch.json"; save; holds "upgrade: a config of '$c' isn't exactly one object" "$(up)" '.outcome == "refused"'; done
again; echo CLAUDE.md > "$P/.gitignore"; git -C "$P" rm -q --cached CLAUDE.md; save; cp "$P/CLAUDE.md" "$T/mine"; o="$(up)"
holds "upgrade: refuses to replace an ignored file, which has no copy in git" "$o" '.needs | any(startswith("CLAUDE.md"))'; cmp -s "$P/CLAUDE.md" "$T/mine" && ok "upgrade: and leaves it as it was" || bad "upgrade: and leaves it as it was"
for f in docs/LEAD.md docs/PRODUCT.md .ph-orch.json; do
  again; echo "$f" > "$P/.gitignore"; [ "$f" != .ph-orch.json ] || git -C "$P" rm -q --cached "$f"; save; holds "upgrade: refuses while git ignores $f" "$(up)" ".needs == [\"$f: ignored by git\"]"
  [ "$(jq -r .kitVersion "$P/.ph-orch.json")" = v12 ] || bad "upgrade: kitVersion moved while git ignores $f"
done
again; echo x >> "$P/AGENTS.md"; o="$(up)"; check "upgrade: refuses uncommitted changes" "$o" '.outcome == "refused" and .needs == ["AGENTS.md"]'
[ "$(git -C "$P" status --porcelain)" = " M AGENTS.md" ] && ok "upgrade: they stay as they were" || bad "upgrade: they stay as they were"
again; echo x > "$P/docs/PRODUCT.md"; o="$(up)"; check "upgrade: refuses an untracked file in its way" "$o" '.outcome == "refused" and .needs == ["docs/PRODUCT.md: not committed"]'
again; echo x > "$P/unrelated"; o="$(up)"; check "upgrade: an untracked file elsewhere is no problem" "$o" '.outcome == "done"'
[ "$(git -C "$P" status --porcelain -- unrelated)" = "?? unrelated" ] && ok "upgrade: and stays as it was" || bad "upgrade: and stays as it was"
again; git -C "$P" update-index --assume-unchanged AGENTS.md; echo hidden >> "$P/AGENTS.md"; o="$(up)"
check "upgrade: refuses an edit git status can't see" "$o" '.outcome == "refused" and (.needs[0] | startswith("AGENTS.md"))'
again; git -C "$P" checkout -q -b feature; holds "upgrade: refuses another branch" "$(up)" '.error | contains("main")'
again; jq '.DOCS="../elsewhere" | .DECISIONS="../elsewhere/adr" | .LEDGER="../elsewhere/L.md"' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; save; o="$(up)"
holds "upgrade: refuses paths outside the repository" "$o" '.needs | length > 5 and all(.[]; startswith("../elsewhere"))'; [ ! -e "$T/elsewhere" ] && ok "upgrade: and writes nothing there" || bad "upgrade: and writes nothing there"
again; jq '.LEDGER="docs/README.md"' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; save; holds "upgrade: refuses one path for two files" "$(up)" '.needs[0] | contains("used for two files")'
# upgrade.sh accepts a ledger path exactly when orch-ledger does
for c in docs/LEDGER.md docs/a..b/LEDGER.md status/LEDGER.md docs2/wip/LEDGER.md LEDGER.md; do
  again; mkdir -p "$P/$(dirname "$c")"; git -C "$P" mv docs/wip/LEDGER.md "$c"; set_cfg ".LEDGER=\"$c\""
  rm -rf "$T/lp.git"; git init -q --bare "$T/lp.git"; git -C "$P" remote add origin "$T/lp.git"; git -C "$P" push -q origin main 2>/dev/null
  w="$(cd "$P" && bash "$KIT/scripts/orch-ledger" set 0001 --log x)"; git -C "$P" reset -q --hard; o="$(up)"
  case "$c" in
    docs/*) seen "$w" '.outcome == "updated"' && seen "$o" '.outcome == "done" and .ledger == "upgraded"' && ok "upgrade: takes the ledger path $c, as orch-ledger does" || bad "upgrade: takes the ledger path $c, as orch-ledger does" "$w $o" ;;
    *) seen "$w" '.outcome == "refused" and (.error | contains("inside docs/"))' || bad "upgrade: orch-ledger refuses $c" "$w"
      holds "upgrade: refuses the ledger path $c, as orch-ledger does" "$o" ".needs == [\"LEDGER: $c isn't inside docs/\"]" ;;
  esac
done
# The documented move of a ledger into DOCS, under the real lead-guard: pushed while LEDGER still names the old path
again; mkdir "$P/status"; git -C "$P" mv docs/wip/LEDGER.md status/LEDGER.md; cp "$KIT/template/docs/wip/LEDGER-archive.md" "$P/status/"; set_cfg '.LEDGER="status/LEDGER.md"'
rm -rf "$T/lp.git"; git init -q --bare "$T/lp.git"; git -C "$P" remote add origin "$T/lp.git"; git -C "$P" push -q -u origin main 2>/dev/null
guard_push() { jq -n --arg c "$P" '{cwd:$c,tool_name:"Bash",tool_input:{command:"git push origin main"}}' | (cd "$P" && bash "$KIT/hooks/lead-guard.sh") | jq -r '.hookSpecificOutput.permissionDecision // empty'; }
git -C "$P" mv status/LEDGER.md status/LEDGER-archive.md docs/wip/; git -C "$P" commit -qm move; [ -z "$(guard_push)" ] && ok "upgrade: lead-guard lets the ledger move be pushed before LEDGER changes" || bad "upgrade: lead-guard lets the ledger move be pushed before LEDGER changes"
cp "$P/.ph-orch.json" "$T/c.old"; jq '.LEDGER="docs/wip/LEDGER.md"' "$T/c.old" > "$P/.ph-orch.json"; [ "$(guard_push)" = deny ] && ok "upgrade: and denies it afterwards, so the order matters" || bad "upgrade: and denies it afterwards, so the order matters"
git -C "$P" push -q origin main 2>/dev/null; o="$(up)"; save v14; [ -z "$(guard_push)" ] && git -C "$P" push -q origin main 2>/dev/null; w="$(cd "$P" && bash "$KIT/scripts/orch-ledger" set 0001 --log x)"
seen "$o" '.outcome == "done"' && seen "$w" '.outcome == "updated"' && ok "upgrade: the moved ledger is upgraded, pushed and usable" || bad "upgrade: the moved ledger is upgraded, pushed and usable" "$o $w"
# An interrupted close of a several-task item leaves the item row for the lead
sed -i 's/^| 0002 | short | planned | |/| 0002 | short | dispatched | deps: 0002-t1 |/; /^| 0002 /a | 0002-t1 | x | ready | lead: merge | gated | | | | | | | | | |' "$P/docs/wip/LEDGER.md"; save rows; git -C "$P" push -q origin main 2>/dev/null
(cd "$P"; for a in '0002 --waiting lead:\ close' '0002-t1 --status closed --gbrain none'; do eval "bash '$KIT/scripts/orch-ledger' set $a"; done) > "$T/closes"
[ "$(jq -r .outcome "$T/closes" | sort | uniq -c | tr -s ' ')" = " 2 updated" ] && [[ "$(needs)" == *"0002 (dispatched): lead: close"* ]] && ok "ledger: an interrupted close still shows the item row" || bad "ledger: an interrupted close still shows the item row" "$(needs) $(cat "$T/closes")"
again; mv "$P/AGENTS.md" "$P/rules.md"; ln -s rules.md "$P/AGENTS.md"; save; holds "upgrade: a linked AGENTS.md doesn't count as upgraded" "$(up)" '.needs | length == 1 and (.[0] | startswith("AGENTS.md: a link"))'
again; jq '.SWARM_MAX=null' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; save; holds "upgrade: SWARM_MAX null isn't 4" "$(up)"
again; jq 'del(.SWARM_MAX)' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; up >/dev/null; [ "$(jq .SWARM_MAX "$P/.ph-orch.json")" = 4 ] && ok "upgrade: SWARM_MAX defaults to 4" || bad "upgrade: SWARM_MAX defaults to 4"
again; chmod 755 "$P/AGENTS.md"; save; up >/dev/null; [ "$(stat -c %a "$P/AGENTS.md")" = 755 ] && ok "upgrade: keeps a file's mode" || bad "upgrade: keeps a file's mode"

# --- changes to routing, through the real renderer and project history ---------------------------
routes_project() {
  P="$(mktemp -d "$T/routes.XXXXXX")"; git -C "$P" init -q -b main
  jq '. + {REQUIRED_CHECKS:["test"],LEAD_HARNESS:"any",
    SPEC_PROVIDER:"codex",SPEC_MODEL:"gpt-6.3-astra",SPEC_OPTIONS:{reasoningEffort:"xhigh"},
    UI_PROVIDER:"claudeAgent",UI_MODEL:"claude-opus-4-6",UI_OPTIONS:{effort:"high"},
    IMPL_MODEL:"gpt-6.2-sol",REVIEW_PROVIDER:"claudeAgent",REVIEW_MODEL:"latest:sonnet",REVIEW_OPTIONS:{effort:"high"},
    ARCH_MODEL:"latest:astra",ARCH_OPTIONS:{reasoningEffort:"xhigh"},
    ARCH_ALT_PROVIDER:"claudeAgent",ARCH_ALT_MODEL:"latest:opus",ARCH_ALT_OPTIONS:{effort:"high"},
    EXTRA_REVIEW_PROVIDER:"",EXTRA_REVIEW_MODEL:"",EXTRA_REVIEW_OPTIONS:"{}"}' "$T/values.json" > "$P/.ph-orch.json"
}
role_settings() {
  jq '
    def target($p; $m; $o): {providerInstanceId:$p,model:$m,options:$o};
    def sol: target("codex"; "latest:sol"; {reasoningEffort:"high"});
    def opus: target("claudeAgent"; "latest:opus"; {effort:"high"});
    .ROLES = {
      lead:sol, architect:target("codex";"latest:astra";{reasoningEffort:"xhigh"}), ui:opus, builder:sol,
      simple:target("claudeAgent_alibaba";"qwen4-max";{}),
      reviewOpenAI:target("claudeAgent";"latest:sonnet";{effort:"high"}), reviewAnthropic:sol,
      outside:target("claudeAgent_alibaba";"deepseek-v4-pro-0813";{})
    }' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"
}
routes_edit() { jq "$1" "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; }
role_row() {
  local n
  n="$(grep -Fc -- "$2" "$P/docs/LEAD.md")"
  [ "$n" = 1 ] && ok "$1" || bad "$1" "$n matches for $2"
}
routes_preview() {
  local dest="$T/routes-preview" report
  rm -rf "$dest"; report="$(up --render "$dest")"
  if seen "$report" '.outcome == "done"' &&
    cmp -s "$dest/docs/LEAD.md" <(sed -n '/^<!-- ph-orch:begin/,/^<!-- ph-orch:end -->/p' "$P/docs/LEAD.md"); then
    ok "$1: preview and installed block match"
  else
    bad "$1: preview and installed block match" "$report"
  fi
}
# Work on copies to preserve the full config and file histories in each case.
for mode in legacy roles; do
  routes_project
  [ "$mode" = legacy ] || role_settings
  o="$(up)"; check "$mode: initialise through upgrade.sh" "$o" '.outcome == "done"'
  printf '
Keep this project note.
' >> "$P/docs/LEAD.md"; save initial
  routes_preview "$mode setup"
  start="$P"
  if [ "$mode" = legacy ]; then edit='.IMPL_MODEL'; else edit='.ROLES.builder.model'; fi
  for history in render-first config-first restored-row rendered-file-first local-rule; do
    P="$(mktemp -d "$T/history.XXXXXX")"; cp -a "$start/." "$P/"
    routes_edit "$edit = \"gpt-6.4-sol\""
    case "$history" in
      render-first) ;;
      config-first) save settings ;;
      restored-row)
        save settings
        cp "$P/docs/LEAD.md" "$T/old-lead"
        sed -i 's/gpt-6.2-sol/edited-sol/g; s/latest:sol/edited-sol/g' "$P/docs/LEAD.md"; save edited
        cp "$T/old-lead" "$P/docs/LEAD.md"; save restored ;;
      rendered-file-first)
        o="$(up)"; check "$mode: first render before either commit" "$o" '.outcome == "done" and .droppedRules == []'
        git -C "$P" commit -qm rendered -- docs/LEAD.md; save settings
        routes_edit "$edit = \"gpt-6.5-sol\""; save settings ;;
      local-rule)
        save settings
        sed -i '/^<!-- ph-orch:end/i Keep a genuine local rule.' "$P/docs/LEAD.md"; save local ;;
    esac
    expected='[]'
    [ "$history" != local-rule ] || expected='[{file:"docs/LEAD.md",lines:["Keep a genuine local rule."]}]'
    o="$(up)"; check "$mode $history: only genuine local rules surface" "$o" ".outcome == \"done\" and .gateSettings == \"same\" and .droppedRules == $expected"
    pin=gpt-6.4-sol; [ "$history" != rendered-file-first ] || pin=gpt-6.5-sol
    role_row "$mode $history: current builder row appears once" "| builder | codex | $pin |"
    hasnt "$mode $history: stale rows and local rules are absent from the managed block" "$P/docs/LEAD.md" 'gpt-6.2-sol|edited-sol|Keep a genuine local rule'
    has "$mode $history: text outside the block stays" "$P/docs/LEAD.md" 'Keep this project note.'
    routes_preview "$mode $history"
    save rendered
    o="$(up)"; check "$mode $history: clean repeat" "$o" '.outcome == "done" and .written == [] and .droppedRules == [] and .gateSettings == "same"'
    intact || bad "$mode $history: clean Git tree after repeat"
  done
done

routes_project
o="$(up)"; check "legacy: saved routes render without opt-in" "$o" '.outcome == "done"'
role_row "legacy: OpenAI spec author gets an Anthropic challenge" '| challenge | claudeAgent | latest:sonnet | {"effort":"high"} | disabled |'
role_row "legacy: high for OpenAI work uses ARCH_ALT" '| highOpenAI | claudeAgent | latest:opus | {"effort":"high"} | disabled |'
role_row "legacy: high for Anthropic work uses ARCH" '| highAnthropic | codex | latest:astra | {"reasoningEffort":"xhigh"} | disabled |'
role_row "legacy: the pinned Opus UI route gives a final seat" '| final | claudeAgent | claude-opus-4-6 | {"effort":"high"} | disabled |'
role_row "legacy: empty extra review is disabled" '| outside | disabled | - | - | disabled |'
role_row "legacy: lead choice is unset" '| lead | unset | - | - | disabled |'
save installed
cp "$P/.ph-orch.json" "$T/routes-before"
for choice in decline silence; do
  o="$(up)"; check "legacy $choice: rendering keeps saved routes" "$o" '.outcome == "done" and .written == [] and .droppedRules == []'
  cmp -s "$P/.ph-orch.json" "$T/routes-before" || bad "legacy $choice: config changed"
done
routes_edit '
  [.ARCH_PROVIDER,.ARCH_MODEL,.ARCH_OPTIONS] as $a |
  [.ARCH_ALT_PROVIDER,.ARCH_ALT_MODEL,.ARCH_ALT_OPTIONS] as $b |
  .ARCH_PROVIDER=$b[0] | .ARCH_MODEL=$b[1] | .ARCH_OPTIONS=$b[2] |
  .ARCH_ALT_PROVIDER=$a[0] | .ARCH_ALT_MODEL=$a[1] | .ARCH_ALT_OPTIONS=$a[2] |
  .SPEC_MODEL="CLAUDE-SONNET-4" | .ALT_REVIEW_MODEL="gpt-6.2-sol"'
o="$(up)"; check "legacy: swapped high routes render" "$o" '.outcome == "done" and .droppedRules == []'
role_row "legacy: swapped ARCH wins for OpenAI work" '| highOpenAI | claudeAgent | latest:opus | {"effort":"high"} | disabled |'
role_row "legacy: swapped ARCH_ALT wins for Anthropic work" '| highAnthropic | codex | latest:astra | {"reasoningEffort":"xhigh"} | disabled |'
role_row "legacy: a Claude author on a Codex provider gets an OpenAI challenge" '| challenge | codex | gpt-6.2-sol | {"reasoningEffort":"high"} | disabled |'
save swapped
routes_edit '.SPEC_MODEL="custom-pin" | .UI_MODEL="other-pin"'
o="$(up)"; check "legacy: unknown pins are allowed" "$o" '.outcome == "done" and .droppedRules == []'
role_row "legacy: unknown spec pin is displayed" '| architect | codex | custom-pin |'
for key in challenge final; do role_row "legacy: unknown pins leave $key unset" "| $key | unset | - | - | disabled |"; done
save unknown
routes_edit 'del(.EXTRA_REVIEW_OPTIONS, .UI_PROVIDER, .SPEC_MODEL)'
save missing
o="$(up)"; holds "legacy: all missing keys are named before any writes" "$o" '.outcome == "refused" and (.needs | sort) == ["EXTRA_REVIEW_OPTIONS: missing","SPEC_MODEL: missing","UI_PROVIDER: missing"]'

routes_project
o="$(up)"; check "history: install before removing config" "$o" '.outcome == "done"'
save installed
cp "$P/.ph-orch.json" "$T/old-config"
git -C "$P" rm -q .ph-orch.json; save removed
git -C "$P" config log.showRoot false
cp "$T/old-config" "$P/.ph-orch.json"
routes_edit '.IMPL_MODEL="gpt-6.4-sol"'
o="$(up)"; check "history: a missing HEAD config uses prior renders and an empty gate baseline" "$o" '
  .outcome == "done" and .droppedRules == [] and .gateSettings == "looser"'
role_row "history: restored config renders the current builder once" '| builder | codex | gpt-6.4-sol |'

routes_project
o="$(up)"; check "history: install before damaged config commits" "$o" '.outcome == "done"'
save installed
cp "$P/.ph-orch.json" "$T/valid-config"
printf '{invalid\n' > "$P/.ph-orch.json"; save malformed
printf '[]\n' > "$P/.ph-orch.json"; save nonobject
cp "$T/valid-config" "$P/.ph-orch.json"
routes_edit '.IMPL_MODEL="gpt-6.3-sol"'; save unreadable
bad_blob="$(git -C "$P" rev-parse HEAD:.ph-orch.json)"
routes_edit '.IMPL_MODEL="gpt-6.4-sol"'
sed -i '/^<!-- ph-orch:end/i Keep this local rule.' "$P/docs/LEAD.md"
save repaired
start="$P"
P="$(mktemp -d "$T/unreadable.XXXXXX")"; cp -a "$start/." "$P/"
o="$(up)"; check "history: skip invalid commits and report only the genuine local rule" "$o" '
  .outcome == "done" and .gateSettings == "same" and
  .droppedRules == [{file:"docs/LEAD.md",lines:["Keep this local rule."]}]'
P="$start"
F="$T/damaged-history-faults"; mkdir "$F"
breaks git "*cat-file\ blob\ $bad_blob*" 'exit 5'
o="$(fup)"; check "history: skip only the unreadable blob and name the genuine rule with a warning" "$o" '
  .outcome == "done" and .gateSettings == "same" and (.droppedRules | length == 1 and
  (.[0] | .file == "docs/LEAD.md" and .lines == ["Keep this local rule."] and (.reason | contains("incomplete"))))'
rm -f "$F/git"
routes_project
o="$(up)"; check "history: install before a shallow clone" "$o" '.outcome == "done"'
save installed
routes_edit '.IMPL_MODEL="gpt-6.4-sol"'; save config_first
git clone -q --depth 1 "file://$P" "$T/shallow"
P="$T/shallow"
o="$(up)"; check "history: shallow comparison flags possibly generated lines instead of losing them" "$o" '
  .outcome == "done" and .gateSettings == "same" and (.droppedRules | length == 1 and
  (.[0] | .file == "docs/LEAD.md" and (.lines | length == 1 and (.[0] | contains("gpt-6.2-sol"))) and
  (.reason | contains("incomplete"))))'

routes_project
routes_edit '.DECISIONS="docs/decisions-\uFFFD" | .DECISIONS_REL="decisions-\uFFFD"'
o="$(up)"; check "history: install before docs move" "$o" '.outcome == "done"'
# The README looks identical after jq decodes the invalid byte. Only a byte match qualifies.
LC_ALL=C sed -i $'s/\xef\xbf\xbd/\xff/g' "$P/docs/README.md"
cp "$P/docs/README.md" "$T/custom-readme"
save installed
git -C "$P" mv docs notes
routes_edit '.DOCS="notes" | .DECISIONS="notes/decisions" | .DECISIONS_REL="decisions" | .LEDGER="notes/wip/LEDGER.md"'
save move
o="$(up)"; check "history: update an untouched file rendered with the old config" "$o" '
  .outcome == "done" and .droppedRules == [] and (.written | index("notes/handoffs/_TEMPLATE.md"))'
has "history: regenerated handoff uses the new docs path" "$P/notes/handoffs/_TEMPLATE.md" '`notes/handoffs/NNNN-notes.md`'
check "history: customised file requires a byte match" "$o" '.customised == ["notes/README.md"]'
cmp -s "$T/custom-readme" "$P/notes/README.md" || bad "history: the customised file changed"

routes_project
role_settings
routes_edit 'with_entries(select(.key | test("_(MODEL|OPTIONS|PROVIDER)$") | not))'
o="$(up)"; check "roles: new setup needs no legacy triples" "$o" '.outcome == "done"'
role_row "roles: recommended simple model" '| simple | claudeAgent_alibaba | qwen4-max | {} | disabled |'
role_row "roles: challenge derives from UI" '| challenge | claudeAgent | latest:opus | {"effort":"high"} | disabled |'
role_row "roles: final derives from UI" '| final | claudeAgent | latest:opus | {"effort":"high"} | disabled |'
role_row "roles: highOpenAI derives from UI" '| highOpenAI | claudeAgent | latest:opus | {"effort":"high"} | disabled |'
role_row "roles: highAnthropic derives from architect" '| highAnthropic | codex | latest:astra | {"reasoningEffort":"xhigh"} | disabled |'
save defaults
row_bytes="$(grep -E '^\| (lead|architect|ui|builder|simple|reviewOpenAI|reviewAnthropic|outside|challenge|final|highOpenAI|highAnthropic) \|' "$P/docs/LEAD.md" | wc -c)"
[ "$row_bytes" = 878 ] && ok "size: default roles expand to 878 bytes" || bad "size: default roles expand to 878 bytes" "$row_bytes"
kit_bytes="$(wc -c "$KIT/template/AGENTS.md" "$KIT/template/docs/LEAD.md" "$KIT"/skills/*/SKILL.md | awk 'END {print $1}')"
placeholder_bytes="$(printf '%s\n' '{{ROLE_ROWS}}' | wc -c)"
charged_bytes=$((kit_bytes + row_bytes - placeholder_bytes))
[ "$charged_bytes" -le 186349 ] && ok "size: templates and skills with the default rows fit the 186349-byte cap" ||
  bad "size: templates and skills with the default rows fit the 186349-byte cap" "$charged_bytes"
stack_charged_bytes=$((charged_bytes + stack_delta))
[ "$stack_charged_bytes" -le 186349 ] &&
  ok "size: default role rows and all stack lines fit the cap ($stack_charged_bytes bytes)" ||
  bad "size: default role rows and all stack lines fit the cap" "$stack_charged_bytes"
routes_edit '.ROLES.simple=null | .ROLES.outside=null | .MIXED_HIGH_SAME_VENDOR=true |
  .FALLBACKS={final:{providerInstanceId:"test|instance",model:"test-model",options:{z:0,a:"a|b"}}}'
o="$(up)"; check "roles: explicit consent and approved backup render" "$o" '.outcome == "done" and .droppedRules == []'
role_row "roles: explicit null disables simple" '| simple | disabled | - | - | disabled |'
role_row "roles: stable compact fallback with escaped pipes" '| final | claudeAgent | latest:opus | {"effort":"high"} | {"model":"test-model","options":{"a":"a\|b","z":0},"providerInstanceId":"test\|instance"} |'
routes_preview "roles with backup"
save backup
routes_edit 'del(.ROLES.simple,.ROLES.outside)'
o="$(up)"; check "roles: absent optional choices are unset" "$o" '.outcome == "done" and .droppedRules == []'
role_row "roles: missing simple differs from explicitly disabled" '| simple | unset | - | - | disabled |'
role_row "roles: missing outside differs from explicitly disabled" '| outside | unset | - | - | disabled |'
save unset
for invalid in '.ROLES=null' 'del(.ROLES.builder)' '.ROLES.ui=null' '.ROLES.architect.options="{}"' '.ROLES.lead.model=""' \
  '.ROLES.extra=.ROLES.ui' '.FALLBACKS.final=null' '.FALLBACKS.extra=.ROLES.ui' '.MIXED_HIGH_SAME_VENDOR="true"' '.ROLE_ROWS="fake"'; do
  routes_edit "$invalid"; save invalid
  o="$(up)"; holds "roles: rejects $invalid before writing" "$o" '.outcome == "refused" and (.needs | length > 0)'
  git -C "$P" reset -q --hard HEAD^
done

routes_project
role_settings
o="$(up)"; check "roles: install before testing derived seat eligibility" "$o" '.outcome == "done"'
save defaults
for pair in 'latest:astra latest:astra' 'latest:opus latest:opus' 'custom-ui custom-architect'; do
  read -r ui_model architect_model <<< "$pair"
  routes_edit ".ROLES.ui.model=\"$ui_model\" | .ROLES.architect.model=\"$architect_model\""
  o="$(up)"; check "roles: preserve pins with derived-seat constraints ($pair)" "$o" '.outcome == "done" and .droppedRules == []'
  role_row "roles: keep the UI pin ($pair)" "| ui | claudeAgent | $ui_model |"
  role_row "roles: keep the architect pin ($pair)" "| architect | codex | $architect_model |"
  case "$architect_model" in
    latest:astra) challenger='| challenge | claudeAgent | latest:sonnet |' ;;
    latest:opus) challenger='| challenge | codex | latest:sol |' ;;
    *) challenger='| challenge | unset | - | - | disabled |' ;;
  esac
  role_row "roles: the challenge route stays independent ($pair)" "$challenger"
  if [ "$ui_model" != latest:opus ]; then
    role_row "roles: unavailable Opus leaves final unset ($pair)" '| final | unset | - | - | disabled |'
    role_row "roles: same or unknown UI vendor leaves highOpenAI unset ($pair)" '| highOpenAI | unset | - | - | disabled |'
  fi
  if [ "$architect_model" != latest:astra ]; then
    role_row "roles: same or unknown architect vendor leaves highAnthropic unset ($pair)" '| highAnthropic | unset | - | - | disabled |'
  fi
  save configured
done

# --- install.sh and share-gbrain.sh, with fake CLIs --------------------------------------------
B="$T/bin"; IH="$T/ihome"; mkdir -p "$B" "$IH/.codex" "$IH/.gemini" "$IH/.config/ph-orch"
cat > "$B/claude" <<'EOF'
#!/usr/bin/env bash
f="${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json"; [ -e "$f" ] || echo '{}' > "$f"
[ -s "$f" ] || exit 1   # as the real one does
case "${FAKE_FAIL:-} $2" in   # wrong: it reports success and writes something else
  "add add"|"remove remove") exit 9 ;;
  "cut add") printf '{' > "$f"; exit 9 ;;
  "lost add") exit 0 ;;
  "wrong add") jq '.mcpServers.gbrain = {type:"http",url:"https://wrong.example"}' "$f" > "$f.t" && mv "$f.t" "$f"; exit 0 ;;
esac
case "$1 $2" in
  "mcp add") jq --arg u "$8" --arg h "${10#Authorization: }" '.mcpServers.gbrain = {type:"http",url:$u,headers:{Authorization:$h}}' "$f" > "$f.t" && mv "$f.t" "$f"; echo "added with ${10}"; echo add >> "$HOME/calls"; [ "${FAKE_FAIL:-}" != late ] || exit 9 ;;
  "mcp remove") jq 'del(.mcpServers.gbrain)' "$f" > "$f.t" && mv "$f.t" "$f"; echo remove >> "$HOME/calls" ;;
  "mcp get") [ -n "${FAKE_GET:-}" ] && echo "$FAKE_GET" || exit 1 ;;
esac
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$B/codex"; cp "$B/codex" "$B/gemini"
printf '#!/usr/bin/env bash\n[ "$1 $2" = "auth create" ] && echo "${FAKE_AUTH:-token: gbrain_FAKE_minted}"\n' > "$B/gbrain"
# ssh runs the command on "the other box", another home directory, unless the connection fails
printf '#!/usr/bin/env bash\necho "$*" >> "%s/ssh.log"; [ -z "${FAKE_SSH:-}" ] || exit "$FAKE_SSH"\nHOME="%s/box" exec sh -c "${@: -1}"\n' "$T" "$T" > "$B/ssh"
chmod +x "$B"/*
inst() { HOME="$IH" PATH="$IH/.local/bin:$B:$PATH" PH_ORCH_TOKENECONOMIZER=0 bash "$KIT/install.sh" 2>&1; }
env_file() { (umask 077; printf 'GBRAIN_URL=%s\nGBRAIN_TOKEN=%s\n' "$1" "$2" > "$IH/.config/ph-orch/gbrain.env"); }
regs() { # <url> <token>: each harness has exactly this one gbrain entry
  jq -e --arg u "$1" --arg h "Bearer $2" '[.mcpServers | to_entries[] | select(.key | test("gbrain"))] | length == 1 and .[0].value == {type:"http",url:$u,headers:{Authorization:$h}}' "$IH/.claude.json" >/dev/null || echo claude
  jq -e --arg u "$1" --arg h "Bearer $2" '.mcpServers.gbrain | .type == "http" and .url == $u and .headers.Authorization == $h and (has("command") | not)' "$IH/.gemini/settings.json" >/dev/null || echo gemini
  [ "$(grep -c '^\[mcp_servers\.gbrain\]' "$IH/.codex/config.toml")$(grep -cxF "url = \"$1\"" "$IH/.codex/config.toml")$(grep -c "Bearer $2" "$IH/.codex/config.toml")$(grep -c Bearer "$IH/.codex/config.toml")" = 1111 ] || echo codex
}
# The brain host's old setup: a local stdio server in every harness
echo '{"mcpServers":{"gbrain":{"command":"gbrain","args":["serve"]},"other":{}}}' > "$IH/.claude.json"
echo '{"theme":"x","mcpServers":{"gbrain":{"command":"gbrain","args":["serve"]}}}' > "$IH/.gemini/settings.json"
printf 'model = "m"\n\n[mcp_servers.gbrain]\ncommand = "gbrain"\nargs = [\n  "serve",\n]\nenabled = true\n\n[mcp_servers.gbrain.env]\nA = "b"\n\n[mcp_servers.gbrain.tools.search]\napproval_mode = "approve"\n\n[tui]\nk = 1\n' > "$IH/.codex/config.toml"
out="$(inst)"; [ ! -e "$IH/calls" ] && ok "install: without the env file, GBrain is left alone" || bad "install: without the env file, GBrain is left alone"
o="$(HOME="$IH" PATH="$IH/.local/bin:/usr/bin:/bin" bash -c 'command -v orch-ledger orch-gate orch-merge orch-cleanup orch-runners' | wc -l)"
[ "$o" = 5 ] && ok "install: the five scripts are on PATH" || bad "install: the five scripts are on PATH" "$o"
o="$(HOME="$IH" PATH="$IH/.local/bin:$PATH" orch-cleanup | jq -r .outcome)"; [ "$o" = error ] && ok "install: a script runs through its link" || bad "install: a script runs through its link" "$o"
[ "$(readlink "$IH/.gemini/skills/orch-fix")" = "$KIT/skills/orch-fix" ] && ! grep -qs hooks "$IH/.gemini/settings.json" && ok "install: Gemini gets skills and no hooks" || bad "install: Gemini gets skills and no hooks"
env_file https://one.example/mcp gbrain_FAKE_one; out+="$(inst)"
o="$(regs https://one.example/mcp gbrain_FAKE_one)"; [ -z "$o" ] && ok "gbrain: one HTTP entry per harness, replacing a local server" || bad "gbrain: one HTTP entry per harness, replacing a local server" "$o"
o="$(cat "$IH/.codex/config.toml")"; [[ "$o" == *'enabled = true'*'[mcp_servers.gbrain.tools.search]'*'approval_mode'*'[tui]'* && "$o" != *'"serve"'* && "$o" != *'A = "b"'* ]] \
  && [ "$(jq -r .theme "$IH/.gemini/settings.json")" = x ] && ok "gbrain: other settings stay" || bad "gbrain: other settings stay" "$(sed 's/Bearer.*/Bearer …/' "$IH/.codex/config.toml")"
cp "$IH/.codex/config.toml" "$T/toml"; : > "$IH/calls"; o="$(inst)"; out+="$o"
[ ! -s "$IH/calls" ] && cmp -s "$T/toml" "$IH/.codex/config.toml" && [ "$(grep -c '^GBrain already' <<< "$o")" = 3 ] && ok "gbrain: a second install changes nothing" || bad "gbrain: a second install changes nothing" "$o"
env_file https://two.example/mcp gbrain_FAKE_two; out+="$(inst)"
o="$(regs https://two.example/mcp gbrain_FAKE_two)"; [ -z "$o" ] && ok "gbrain: moving the server takes one env change" || bad "gbrain: moving the server takes one env change" "$o"
o="$(find "$IH" -type f -exec grep -l gbrain_FAKE {} + | while read -r f; do [ "$(stat -c %a "$f")" = 600 ] || echo "$f"; done)"
[[ "$out" != *gbrain_FAKE* && "$out" != *.example* ]] && [ -z "$o" ] && ok "gbrain: no token or address in the output, and files that hold one are private" || bad "gbrain: no token or address in the output, and files that hold one are private" "$o"
# toml_ok <before> <after> <url> <token>: an independent check. The result is valid TOML, the entry connects to exactly this
# server, the token is nowhere else, and everything but the entry's connection keys is as it was.
toml_ok() { python3 - "$@" <<'PY'
import json, sys, tomllib
before, after = (tomllib.load(open(name, "rb")) for name in sys.argv[1:3])
url, token = sys.argv[3:]
def split(config):
    entry = config.get("mcp_servers", {}).pop("gbrain", {})
    link = {k: entry.pop(k) for k in ("url", "http_headers", "env_http_headers", "bearer_token_env_var", "command", "args", "env", "env_vars", "cwd") if k in entry}
    if not config.get("mcp_servers", 1): del config["mcp_servers"]
    return link, entry, config
_, entry, rest = split(before)
link, entry2, rest2 = split(after)
if link != {"url": url, "http_headers": {"Authorization": "Bearer " + token}}: sys.exit("connection")
if (entry, rest) != (entry2, rest2): sys.exit("something else changed")
if token in json.dumps([entry2, rest2], default=str): sys.exit("token elsewhere")
PY
}
CT="$IH/.codex/config.toml"; U2=https://two.example/mcp K2=gbrain_FAKE_two
printf 'model = "m"\n[mcp_servers.gbrain]\nurl = "%s"\nhttp_headers = { Authorization = "Bearer %s" }\n' "$U2" "$K2" > "$T/good.toml"; echo 'model = "m"' > "$T/was.toml"
o=""; toml_ok "$T/was.toml" "$T/good.toml" "$U2" "$K2" 2>/dev/null || o+="rejects a good config; "
sed 's/^model.*/model = "other"/' "$T/good.toml" > "$T/bad.toml"; toml_ok "$T/was.toml" "$T/bad.toml" "$U2" "$K2" 2>/dev/null && o+="misses another key's change; "
{ cat "$T/good.toml"; echo '[mcp_servers.gbrain]'; } > "$T/bad.toml"; toml_ok "$T/was.toml" "$T/bad.toml" "$U2" "$K2" 2>/dev/null && o+="misses invalid TOML; "
[ -z "$o" ] && ok "codex: the TOML check itself catches invalid output and stray changes" || bad "codex: the TOML check itself catches invalid output and stray changes" "$o"
codex_case() { # <test> <config>: it's connected and nothing else changed
  local rc; printf '%s' "$2" > "$CT"; cp "$CT" "$T/was.toml"; o="$(inst)"; rc=$?
  o="$(toml_ok "$T/was.toml" "$CT" "$U2" "$K2" 2>&1)" && [ "$rc" = 0 ] && ok "$1" || bad "$1" "$rc $o"
}
Q='"""'
codex_case "codex: example config inside instructions stays text" "developer_instructions = $Q
Example:
[mcp_servers.gbrain]
command = \"gbrain\"

$Q
model = \"m\"
"
codex_case "codex: a table named gbrain.env is another server" '[mcp_servers."gbrain.env"]
command = "x"
[mcp_servers."gbrain.env".env]
A = "b"
[mcp_servers.gbrain]
command = "gbrain"
enabled = true
'
codex_case "codex: quoted, spaced and commented headers, and multi-line values" "notes = '''
[mcp_servers.gbrain]
'''
[ mcp_servers . \"gbrain\" ] # the brain
command = \"gbrain\"
args = [
  \"[tui]\", # not a table
  \"serve\",
]
# keep this comment
startup_timeout_sec = 5
env.A = \"b\"
[mcp_servers.gbrain.env_http_headers]
X = \"Y\"
[mcp_servers.gbrain.tools.search]
approval_mode = \"approve\"
[[skills.config]]
name = \"s\""
grep -qF '# keep this comment' "$CT" && ok "codex: comments stay" || bad "codex: comments stay"
codex_case "codex: an empty config" ""
codex_case "codex: subtables without the entry's own table" '[mcp_servers.gbrain.tools.search]
approval_mode = "approve"
'
# A gbrain entry the user disabled is brought up to date and stays disabled. That is reported, and is no failure.
for c in 'enabled = false' 'enabled_tools = []'; do
  codex_case "codex: an entry with $c stays disabled" $'[mcp_servers.gbrain]\ncommand = "gbrain"\n'"$c"$'\ndisabled_tools = ["x"]\n'; first="$(inst)"; rc=$?
  printf '[mcp_servers.gbrain]\ncommand = "gbrain"\n%s\n' "$c" > "$CT"; o="$(inst)"
  [ "$rc" = 0 ] && for m in "$o" "$first"; do [[ "$m" == *"gbrain is configured for Codex but disabled"* && "$m" != *"connected Codex"* && "$m" != *"configured for Codex ("* ]] || rc=1; done
  [ "$rc" = 0 ] && ok "codex: $c is reported as disabled, not as connected" || bad "codex: $c is reported as disabled, not as connected" "$(grep -i 'gbrain.*codex\|codex.*gbrain' <<< "$first$o")"
done
refused() { # <test> <config>: the file stays as it was, and install.sh says so and fails
  local rc; printf '%s' "$2" > "$CT"; cp "$CT" "$T/was.toml"; o="$(inst)"; rc=$?
  [ "$rc" != 0 ] && cmp -s "$T/was.toml" "$CT" && [[ "$o" == *"GBrain: Codex:"* && "$o" != *gbrain_FAKE* ]] && ok "$1" || bad "$1" "$rc $(grep GBrain <<< "$o")"
}
refused "codex: an inline entry it can't replace is left alone" 'mcp_servers = { gbrain = { command = "x" } }
'
refused "codex: a dotted entry it can't replace is left alone" 'mcp_servers.gbrain.command = "x"
'
refused "codex: invalid TOML is left alone" 'model = "m
'
refused "codex: a non-breaking space isn't an empty config" $'\u00a0\n'
refused "codex: an array of servers is left alone" $'[[mcp_servers]]\na = 1\nb = 2\n'
refused "codex: a gbrain that isn't a table is left alone" $'[mcp_servers]\ngbrain = 1\n'
codex_case "codex: a blank config is edited, not replaced" $' \n\n'
printf '#!/usr/bin/env bash\n[ "$1" != -I ] || shift\n[ "$1" != -c ] || exec %q "$@"\nexec %q -c '"'"'import runpy, sys; sys.modules["tomllib"] = None; sys.argv = sys.argv[1:]; runpy.run_path(sys.argv[0], run_name="__main__")'"'"' "$@"\n' "$(command -v python3)" "$(command -v python3)" > "$B/python3"; chmod +x "$B/python3"
refused "codex: without a TOML parser an existing config is left alone" 'model = "m"
'
refused "codex: without a TOML parser even a blank config is left alone" $' \n'
codex_case "codex: without a TOML parser an empty config can still be written" ""
rm "$B/python3"

# Backups, permissions and failed replacements
rm -f "$CT"; rm -f "$IH"/.codex/*.bak.* "$IH"/.gemini/*.bak.* "$IH"/.claude*.bak.*
old_setup() {
  echo '{"keep":1,"mcpServers":{"gbrain":{"command":"gbrain","args":["serve"],"env":{"A":"b"}},"other":{}}}' > "$IH/.claude.json"
  echo '{"theme":"x","mcpServers":{"gbrain":{"command":"gbrain","args":["serve"]}}}' > "$IH/.gemini/settings.json"
  printf '[mcp_servers.gbrain]\ncommand = "gbrain"\nargs = ["serve"]\n' > "$CT"; chmod 644 "$CT" "$IH/.claude.json" "$IH/.gemini/settings.json"
}
printf '#!/usr/bin/env bash\necho 20260101000000\n' > "$B/date"; chmod +x "$B/date"
old_setup; for u in one two three; do env_file "https://$u.example/mcp" gbrain_FAKE_two; inst >/dev/null; done; rm "$B/date"
o="$(for d in "$IH/.codex/config.toml" "$IH/.gemini/settings.json" "$IH/.claude.json"; do [ "$(ls "$d".bak.* | wc -l) $(grep -lE 'command' "$d".bak.* | wc -l)" = "3 1" ] || echo "$d"; done)"
[ -z "$o" ] && ok "gbrain: every replacement has its own backup, Claude's too" || bad "gbrain: every replacement has its own backup, Claude's too" "$o"
o="$(find "$IH" -name '*.bak.*' -path '*' \( -name '.claude.json*' -o -name 'config.toml*' -o -path '*/.gemini/*' \) ! -perm 600)"; [ -z "$o" ] && ok "gbrain: backups are private" || bad "gbrain: backups are private" "$o"
chmod 644 "$CT" "$IH/.claude.json" "$IH/.gemini/settings.json" "$IH/.config/ph-orch/gbrain.env"; o="$(inst)"
[ "$(grep -c '^GBrain already' <<< "$o") $(stat -c %a "$CT" "$IH/.claude.json" "$IH/.gemini/settings.json" "$IH/.config/ph-orch/gbrain.env" | sort -u)" = "3 600" ] && ok "gbrain: a current entry's file is made private too" || bad "gbrain: a current entry's file is made private too" "$o"
chmod 700 "$CT" "$IH/.claude.json" "$IH/.gemini/settings.json" "$IH/.config/ph-orch/gbrain.env"; o="$(inst)"
[ "$(grep -c '^GBrain already' <<< "$o") $(stat -c %a "$CT" "$IH/.claude.json" "$IH/.gemini/settings.json" "$IH/.config/ph-orch/gbrain.env" | sort -u)" = "3 600" ] && ok "gbrain: private means exactly 600" || bad "gbrain: private means exactly 600" "$o"
rm -f "$IH"/.claude.json.bak.*; env_file "$U2" "$K2"
for c in add remove wrong late cut lost; do   # late: it writes the entry and fails, cut: it breaks the file and fails, lost: it reports success and writes nothing
  old_setup; cp "$IH/.claude.json" "$T/claude.was"; o="$(FAKE_FAIL=$c inst)"; rc=$?
  [ "$rc" != 0 ] && cmp -s "$IH/.claude.json" "$T/claude.was" && [[ "$o" == *"GBrain: Claude: the gbrain entry couldn't be set, so its settings are as they were"* && "$o" != *gbrain_FAKE* ]] \
    && ok "claude: a failed replacement ($c) puts the settings back and fails the install" || bad "claude: a failed replacement ($c) puts the settings back and fails the install" "$rc $(cat "$IH/.claude.json")"
  [ "$(for f in "$IH"/.claude.json.bak.*; do cmp -s "$f" "$T/claude.was" && stat -c %a "$f"; done | sort -u)" = 600 ] || bad "claude: no private copy of the whole file ($c)"
  echo '{"keep":1,"mcpServers":{"other":{}}}' > "$IH/.claude.json"; cp "$IH/.claude.json" "$T/claude.was"; FAKE_FAIL=$c inst >/dev/null; rc=$?
  [ "$c" = remove ] || { [ "$rc" != 0 ] && cmp -s "$IH/.claude.json" "$T/claude.was"; } && ok "claude: a failed first add ($c) leaves no entry" || bad "claude: a failed first add ($c) leaves no entry" "$rc $(cat "$IH/.claude.json")"
done
rm "$IH/.claude.json"; FAKE_FAIL=late inst >/dev/null; rc=$?; [ "$rc" != 0 ] && [ ! -e "$IH/.claude.json" ] && ok "claude: a failed first add leaves no file that wasn't there" || bad "claude: a failed first add leaves no file that wasn't there" "$rc"
FAKE_GET="$(printf 'gbrain:\n  URL: %s\n  Authorization: Bearer %s' "$U2" "$K2")" FAKE_FAIL=lost inst >/dev/null; rc=$?; [ "$rc" != 0 ] && ok "claude: only the user entry in its settings counts as connected" || bad "claude: only the user entry in its settings counts as connected"
regs "$U2" "$K2" | grep -q gemini && bad "claude: its failure doesn't stop the others" || ok "claude: its failure doesn't stop the others"
jq -n --arg h "$HOME" --arg u "$U2" --arg k "Bearer $K2" '{projects:{($h):{mcpServers:{gbrain:{type:"http",url:$u,headers:{Authorization:$k}}}}}}' > "$IH/.claude.json"; inst >/dev/null
o="$(regs "$U2" "$K2")"; [ -z "$o" ] && ok "claude: a project's entry isn't the user's" || bad "claude: a project's entry isn't the user's" "$o"
cp "$IH/.claude.json" "$T/claude.good"
for f in .gemini/settings.json .claude.json; do   # anything but an absent or zero-byte file has to have the right shape
  for c in '{"a":1,}' ' ' $'\u00a0' '[]' '{} {}' '{"mcpServers":[]}' '{"mcpServers":null}' '{"mcpServers":{"gbrain":[]}}' '{"mcpServers":{"gbrain":null}}'; do
    printf '%s\n' "$c" > "$IH/$f"; cp "$IH/$f" "$T/g"; o="$(inst)"; rc=$?
    [ "$rc" != 0 ] && cmp -s "$T/g" "$IH/$f" && [[ "$o" == *"$f"* ]] || { bad "gbrain: $f that isn't settings is left alone" "$c: $rc"; c=""; break; }
  done; [ -z "$c" ] || ok "gbrain: $f that isn't settings is left alone"
  cp "$T/claude.good" "$IH/.claude.json"
done
: > "$IH/.gemini/settings.json"; : > "$IH/.claude.json"; inst >/dev/null; o="$(regs "$U2" "$K2")"; [ -z "$o" ] && ok "gbrain: zero-byte settings are a fresh start" || bad "gbrain: zero-byte settings are a fresh start" "$o"

# An address that could hold a secret is refused, and none is printed
for c in https://me:gbrain_FAKE_url@x.example/mcp 'https://x.example/mcp?access_token=gbrain_FAKE_url' 'https://x.example?gbrain_FAKE_url' 'https://x.example/mcp#gbrain_FAKE_url' https://gbrain_FAKE_url@x.example; do
  env_file "$c" "$K2"; cp "$CT" "$T/was.toml"; o="$(inst)"; rc=$?; o+="$(GBRAIN_SHARED_URL="$c" HOME="$IH" PATH="$B:$PATH" bash "$KIT/share-gbrain.sh" --local 2>&1)" && rc=0
  [ "$rc" != 0 ] && cmp -s "$CT" "$T/was.toml" && [[ "$o" != *FAKE_url* && "$o" != *x.example* ]] || { bad "gbrain: an address with a secret in it is refused" "$c $rc"; c=""; break; }
done; [ -z "$c" ] || ok "gbrain: an address with a secret in it is refused"

# The harnesses' own settings folders are followed, and named
mkdir -p "$T/prof/claude" "$T/prof/g/.gemini"; cp "$CT" "$T/was.toml"; cp "$IH/.gemini/settings.json" "$T/g"; cp "$IH/.claude.json" "$T/claude.was"; env_file https://six.example/mcp gbrain_FAKE_six
o="$(export CLAUDE_CONFIG_DIR="$T/prof/claude" CODEX_HOME="$T/prof/codex" GEMINI_CLI_HOME="$T/prof/g"; inst)"; rc=$?
[ "$rc $(grep -l gbrain_FAKE_six "$T/prof/claude/.claude.json" "$T/prof/codex/config.toml" "$T/prof/g/.gemini/settings.json" | xargs stat -c %a | tr '\n' ' ')" = "0 600 600 600 " ] &&
  cmp -s "$CT" "$T/was.toml" && cmp -s "$IH/.gemini/settings.json" "$T/g" && cmp -s "$IH/.claude.json" "$T/claude.was" && ok "gbrain: CLAUDE_CONFIG_DIR, CODEX_HOME and GEMINI_CLI_HOME are followed" || bad "gbrain: CLAUDE_CONFIG_DIR, CODEX_HOME and GEMINI_CLI_HOME are followed" "$rc $(grep GBrain <<< "$o")"
[[ "$o" == *"connected Claude to GBrain ($T/prof/claude/"*"connected Codex to GBrain ($T/prof/codex/"*"connected Gemini to GBrain ($T/prof/g/"* && "$o" != *gbrain_FAKE* ]] && ok "gbrain: it says which settings it changed" || bad "gbrain: it says which settings it changed" "$(grep GBrain <<< "$o")"

# A refused credential file is made private all the same
E="$IH/.config/ph-orch/gbrain.env"
for c in "GBRAIN_URL=$U2?client=codex" "GBRAIN_URL= $U2" "GBRAIN_URL=ftp://x" "" $'\xff'; do
  printf '%s\nGBRAIN_TOKEN=%s\n' "$c" "$K2" > "$E"; chmod 644 "$E"; inst >/dev/null; rc=$?
  [ "$rc $(stat -c %a "$E")" = "1 600" ] || { bad "gbrain: a refused env file is made private" "$c: $rc $(stat -c %a "$E")"; c=stop; break; }
done; [ "$c" = stop ] || ok "gbrain: a refused env file is made private"

# A malformed credential file is never run or quoted
for c in 'GBRAIN_TOKEN= gbrain_FAKE_two' 'GBRAIN_TOKEN=gbrain_FAKE_two; touch '"$T/ran" 'gbrain_FAKE_two' 'GBRAIN_TOKEN=$(touch '"$T/ran"')gbrain_FAKE_two'; do
  printf 'GBRAIN_URL=%s\n%s\n' "$U2" "$c" > "$IH/.config/ph-orch/gbrain.env"; cp "$CT" "$T/was.toml"; o="$(inst)"; rc=$?
  [ "$rc" != 0 ] && [ ! -e "$T/ran" ] && cmp -s "$CT" "$T/was.toml" && [[ "$o" == *"line 2 of"* && "$o" != *FAKE_two* ]] || { bad "gbrain: a malformed env file is reported by line only" "$c"; c=""; break; }
done; [ -z "$c" ] || ok "gbrain: a malformed env file is reported by line only"
rm "$CT"; env_file "$U2" "$K2"
o="$(for _ in 1 2; do echo '{"hooks":{}}' > "$IH/.codex/hooks.json"; chmod 600 "$IH/.codex/hooks.json"; inst >/dev/null; done; stat -c %a "$IH/.codex/hooks.json"; grep -lx '{"hooks":{}}' "$IH"/.codex/hooks.json.bak.* | wc -l)"
[ "$o" = $'600\n2' ] && ok "install: registering hooks keeps the first backup and the file's mode" || bad "install: registering hooks keeps the first backup and the file's mode" "$o"

share() { HOME="$IH" PATH="$IH/.local/bin:$B:$PATH" PH_ORCH_TOKENECONOMIZER=0 bash "$KIT/share-gbrain.sh" "$@" 2>&1; }
o="$(GBRAIN_SHARED_URL=https://three.example/mcp share --local)"; r="$(regs https://three.example/mcp gbrain_FAKE_minted)"
[ -z "$r" ] && [[ "$o" != *gbrain_FAKE* ]] && [ "$(stat -c %a "$IH/.config/ph-orch/gbrain.env")" = 600 ] && ok "share: --local connects the brain host like any other box" || bad "share: --local connects the brain host like any other box" "$r $o"
mkdir -p "$T/box/.claude/skills"; ln -s "$KIT/skills/orch-init" "$T/box/.claude/skills/orch-init"
o="$(GBRAIN_SHARED_URL=https://three.example/mcp share me@box)"
grep -qx 'GBRAIN_URL=https://three.example/mcp' "$T/box/.config/ph-orch/gbrain.env" && grep -q gbrain_FAKE_minted "$T/box/.config/ph-orch/gbrain.env" && grep -q gbrain_FAKE_minted "$T/box/.claude.json" && [[ "$o" != *gbrain_FAKE* ]] && ! grep -q gbrain_FAKE "$T/ssh.log" \
  && ok "share: another box gets the URL and token over stdin" || bad "share: another box gets the URL and token over stdin" "$o"

E="$IH/.config/ph-orch/gbrain.env"; env_file https://old.example/mcp gbrain_FAKE_old; cp "$E" "$T/env.was"
o="$(FAKE_AUTH=$'alias gbrain_FAKE_alias\n  gbrain_FAKE_minted' share --local)"; rc=$?
[ "$rc" != 0 ] && cmp -s "$E" "$T/env.was" && [[ "$o" == *"gbrain auth revoke"* && "$o" != *gbrain_FAKE* ]] && ok "share: two possible tokens is no token" || bad "share: two possible tokens is no token" "$rc $o"
chmod 644 "$E"; rm -f "$E".bak.*
printf '#!/usr/bin/env bash\ncase "$*" in *gbrain.env) for f in "${@:$#-1:1}" "$HOME"/.config/ph-orch/*.bak.*; do stat -c "%%a %%n" "$f" >> %q; done ;; esac\nexec %q "$@"\n' "$T/modes" "$(command -v mv)" > "$B/mv"; chmod +x "$B/mv"
o="$(share --local)"; rm "$B/mv"
[ "$(cut -d' ' -f1 "$T/modes" | sort -u)" = 600 ] && [ "$(stat -c %a "$E")" = 600 ] && cmp -s "$E".bak.* "$T/env.was" && ok "share: the new file is private before it takes the name, and the old one is kept" || bad "share: the new file is private before it takes the name, and the old one is kept" "$(cat "$T/modes") $o"
echo '{broken' > "$IH/.claude/settings.json"; share --local >/dev/null; rc=$?; rm "$IH/.claude/settings.json"
[ "$rc" != 0 ] && ok "share: fails when install.sh does" || bad "share: fails when install.sh does"
o="$(FAKE_SSH=3 share me@box)"; rc=$?; [ "$rc" != 0 ] && [[ "$o" == *"couldn't write the settings (3)"* ]] && ok "share: fails when the other box can't be reached" || bad "share: fails when the other box can't be reached" "$rc $o"
echo '{broken' > "$T/box/.claude/settings.json"; o="$(share me@box)"; rc=$?; rm "$T/box/.claude/settings.json"; [ "$rc" != 0 ] && [[ "$o" == *"install.sh failed"* ]] && ok "share: fails when install.sh does on the other box" || bad "share: fails when install.sh does on the other box" "$rc $o"
env_file https://old.example/mcp gbrain_FAKE_old; cp "$E" "$T/env.was"; printf '#!/usr/bin/env bash\necho "# end"; exit 7\n' > "$B/tail"; chmod +x "$B/tail"
for m in "" "-e" "-o pipefail" "-euo pipefail"; do
  o="$(HOME="$IH" PATH="$B:$PATH" PH_ORCH_TOKENECONOMIZER=0 bash $m "$KIT/share-gbrain.sh" --local 2>&1)"; rc=$?
  [ "$rc" != 0 ] && cmp -s "$E" "$T/env.was" && [[ "$o" == *"couldn't write the settings"* ]] && ok "share: a failed look at the new file publishes nothing under bash $m" || bad "share: a failed look at the new file publishes nothing under bash $m" "$rc"
done; rm "$B/tail"
o="$(export PH_ORCH_GBRAIN_ENV="$IH/else where/brain.env" GBRAIN_SHARED_URL=https://four.example/mcp; share --local)"; r="$(regs https://four.example/mcp gbrain_FAKE_minted)"
[ -z "$r" ] && [ "$(stat -c %a "$IH/else where/brain.env")" = 600 ] && cmp -s "$E" "$T/env.was" && ok "share: install.sh reads the file that was written" || bad "share: install.sh reads the file that was written" "$r $o"
mkdir -p "$IH/vault"; mv "$E" "$IH/vault/real.env"; ln -s "$IH/vault/real.env" "$E"
printf '#!/usr/bin/env bash\ncase "$*" in *.gbrain.env.*) echo "${@:$#-1}" > %q ;; esac\nexec %q "$@"\n' "$T/moved" "$(command -v mv)" > "$B/mv"; chmod +x "$B/mv"
o="$(GBRAIN_SHARED_URL=https://five.example/mcp share --local)"; rm "$B/mv"; r="$(regs https://five.example/mcp gbrain_FAKE_minted)"
[ -z "$r" ] && [ -L "$E" ] && grep -q five.example "$IH/vault/real.env" && [[ "$(cat "$T/moved")" == "$IH/vault/.gbrain.env."*" $IH/vault/real.env" ]] && ok "share: a linked file is replaced where it is, by a rename in its folder" || bad "share: a linked file is replaced where it is, by a rename in its folder" "$r $(cat "$T/moved") $o"

# Without a hash of the checkout's path, nothing is deleted or claimed. The credential file may have any name.
L="$IH/.config/ph-orch/installed-laptop.env"
laptop() { rm -f "$L"*; (umask 077; printf 'GBRAIN_URL=https://seven.example/mcp\nGBRAIN_TOKEN=gbrain_FAKE_seven\n' > "$L"; echo '# older' | cat - "$L" > "$L.bak.1"); cp "$L" "$T/l"; cp "$L.bak.1" "$T/l.bak"; }
for c in 'exit 7' 'exit 0' 'echo "abc  -"'; do
  printf '#!/usr/bin/env bash\n%s\n' "$c" > "$B/sha256sum"; chmod +x "$B/sha256sum"
  laptop; o="$(PH_ORCH_GBRAIN_ENV="$L" inst)"; rc=$?
  [ "$rc" != 0 ] && cmp -s "$L" "$T/l" && cmp -s "$L.bak.1" "$T/l.bak" && [[ "$o" == *"nothing was installed"* && "$o" != *"connected "* ]] && ok "install: no usable hash ($c) deletes nothing and claims nothing" || bad "install: no usable hash ($c) deletes nothing and claims nothing" "$rc $(ls "$L"*) $o"
  laptop; o="$(PH_ORCH_GBRAIN_ENV="$L" share --local)"; rc=$?
  [ "$rc" != 0 ] && grep -q gbrain_FAKE_minted "$L" && cmp -s "$L.bak.1" "$T/l.bak" && [ "$(for f in "$L".bak.*; do cmp -s "$f" "$T/l" && echo same; done)" = same ] && [[ "$o" == *"install.sh failed"* && "$o" != *"connected "* && "$o" != *gbrain_FAKE* ]] \
    && ok "share: no usable hash ($c) keeps the new file and both backups, and fails" || bad "share: no usable hash ($c) keeps the new file and both backups, and fails" "$rc $(ls "$L"*) $o"
done; rm "$B/sha256sum"
laptop; o="$(PH_ORCH_GBRAIN_ENV="$L" inst)"; rc=$?; r="$(regs https://seven.example/mcp gbrain_FAKE_seven)"
[ "$rc$r" = 0 ] && cmp -s "$L" "$T/l" && cmp -s "$L.bak.1" "$T/l.bak" && [ "$(ls "$IH/.config/ph-orch/installed" | grep -cE '^[0-9a-f]{64}$')" = 1 ] && ok "install: only its own record is replaced" || bad "install: only its own record is replaced" "$rc $r"

# --- update.sh: from the v12 updater, with this kit as the new version, until install.sh has worked ------
UO="$T/uo.git"; UC="$T/uc"; UH="$T/uh"; git init -q --bare -b main "$UO"
git clone -q "$KIT" "$UC" 2>/dev/null; git -C "$UC" checkout -q -B main 3c1026d; git -C "$UC" remote set-url origin "$UO"
rm -rf "$UC"/*; (cd "$KIT" && git ls-files -z --cached --others --exclude-standard | tar -c --null -T -) | tar -x -C "$UC"; git -C "$UC" add -A; git -C "$UC" commit -qm "$KV"
git -C "$UC" push -q origin main 2>/dev/null; git -C "$UC" remote set-head origin main 2>/dev/null; git -C "$UC" reset -q --hard 3c1026d
mkdir -p "$UH/.config/ph-orch" "$UH/.cache/ph-orch"; echo old > "$UH/.cache/ph-orch/update.log"; chmod 664 "$UH/.cache/ph-orch/update.log"
printf 'GBRAIN_URL=%s\nGBRAIN_TOKEN=%s\n' "$U2" "$K2" > "$UH/.config/ph-orch/gbrain.env"
upd() { HOME="$UH" XDG_CACHE_HOME="$UH/.cache" PH_ORCH_TOKENECONOMIZER=0 PATH="$B:$PATH" bash ${MODE:-} "$UC/update.sh" >/dev/null 2>&1; echo $?; }
grep -q gbrain-client "$UC/install.sh" && bad "update: the test starts from the old kit" || ok "update: the test starts from the old kit"
o="$(FAKE_FAIL=add upd)"; o+=" $(cat "$UC/VERSION") $(FAKE_FAIL=add upd)"; [ "$o" = "1 $KV 1" ] && ok "update: a failed first install of $KV is still a failure next time" || bad "update: a failed first install of $KV is still a failure next time" "$o"
o="$(upd)"; [ "$o $(jq -r .mcpServers.gbrain.url "$UH/.claude.json")" = "0 $U2" ] && ok "update: it runs again at the same commit until it works" || bad "update: it runs again at the same commit until it works" "$o"
: > "$UH/calls"; rm "$UH/.claude.json"; o="$(upd)"; [ "$o" = 0 ] && [ ! -s "$UH/calls" ] && ok "update: and then it doesn't" || bad "update: and then it doesn't" "$o"
HOME="$UH" PH_ORCH_TOKENECONOMIZER=0 PATH="$B:$PATH" FAKE_FAIL=add bash "$UC/install.sh" >/dev/null 2>&1; upd >/dev/null; [ -s "$UH/calls" ] && ok "update: a failed install by hand is tried again too" || bad "update: a failed install by hand is tried again too"
# A commit or record that can't be read, or isn't a full commit id, runs the installer and claims nothing
upd >/dev/null; rec="$(ls "$UH"/.config/ph-orch/installed/*)"; o=""
ran() { # <case>: the next update runs install.sh, works and doesn't say it is up to date
  : > "$UH/.cache/ph-orch/update.log"; [ "$(upd)" = 0 ] && grep -q 'install.sh ok' "$UH/.cache/ph-orch/update.log" && ! grep -q 'up to date' "$UH/.cache/ph-orch/update.log" || o+="$1; "
}
real="$(command -v git)"
for c in 'exit 7' 'echo; exit 0' 'echo abc1234; exit 0' 'exec "$real" "$@" --verify --short'; do
  printf '#!/usr/bin/env bash\nreal=%q\n[ "$*" != "rev-parse HEAD" ] || { %s; }\nexec "$real" "$@"\n' "$real" "$c" > "$B/git"; chmod +x "$B/git"; for MODE in "" "-e" "-o pipefail" "-euo pipefail"; do ran "bash $MODE, rev-parse: $c"; done; MODE=""; rm "$B/git"
done
for c in 'exit 7' 'echo abc1234; exit 0' 'exec "$real" "$@" --verify --short'; do   # only the first read
  printf '#!/usr/bin/env bash\nreal=%q first=%q\n[ "$*" != "rev-parse HEAD" ] || [ ! -e "$first" ] || { rm "$first"; %s; }\nexec "$real" "$@"\n' "$real" "$T/first" "$c" > "$B/git"; chmod +x "$B/git"
  for MODE in "" "-e" "-o pipefail" "-euo pipefail"; do touch "$T/first"; ran "bash $MODE, first rev-parse: $c"; [ ! -e "$T/first" ] || o+="the first read wasn't reached; "; done; MODE=""; rm "$B/git"
done
for c in "" abc1234 "$(git -C "$UC" rev-parse HEAD) x" "$(git -C "$UC" rev-parse HEAD | cut -c1-39)"; do printf '%s\n' "$c" > "$rec"; ran "record: $c"; done
printf '#!/usr/bin/env bash\ncase "$*" in */installed/*) exec %q "$@"; esac\nexec %q "$@"\n' "$(command -v false)" "$(command -v cat)" > "$B/cat"; chmod +x "$B/cat"; ran "record: unreadable"; rm "$B/cat"
[ -z "$o" ] && ok "update: a commit or record it can't read means install again" || bad "update: a commit or record it can't read means install again" "$o"
[ "$(upd)" = 0 ] && tail -1 "$UH/.cache/ph-orch/update.log" | grep -q 'up to date' && ok "update: a good record is believed" || bad "update: a good record is believed"
mkdir -p "$T/w/work"; cp -r "$UC" "$T/w/work/kit"; cp -r "$UC" "$T/w/work-kit"
two() { HOME="$UH" XDG_CACHE_HOME="$UH/.cache" PH_ORCH_TOKENECONOMIZER=0 PATH="$B:$PATH" bash "$T/w/$1" >/dev/null 2>&1; echo $?; }
rm -f "$UH/.claude.json"; o="$(FAKE_FAIL=add two work/kit/install.sh)$(PH_ORCH_GBRAIN_ENV="$T/none" two work-kit/install.sh)$(two work/kit/update.sh)"
[ "$o" = 100 ] && [ -e "$UH/.claude.json" ] && [ "$(readlink "$UH/.claude/skills/orch-init")" = "$T/w/work/kit/skills/orch-init" ] && ok "update: work/kit and work-kit have records of their own" || bad "update: work/kit and work-kit have records of their own" "$o"
[ "$(stat -c %a "$UH/.cache/ph-orch/update.log")" = 600 ] && ! grep -qE 'gbrain_FAKE|two\.example' "$UH/.cache/ph-orch/update.log" && ok "update: the log is private, with no token or address" || bad "update: the log is private, with no token or address"

# --- wording that has to match across the kit ----------------------------------------------------
o="$(cd "$KIT" && grep -rnE 'ts\.net|:8448' README.md install.sh update.sh share-gbrain.sh skills template hooks scripts | grep -vE '^share-gbrain\.sh:[0-9]+:url="\$\{GBRAIN_SHARED_URL:-https://gbrain\.piranha-bitterling\.ts\.net/mcp\}"$')"
[ -z "$o" ] && ok "kit: the brain's URL is only a default GBRAIN_SHARED_URL overrides, and the current one" || bad "kit: the brain's URL is only a default GBRAIN_SHARED_URL overrides, and the current one" "$o"
SK="$KIT/skills"
o="$(grep '^\*\*Scripts\*\*' "$SK/orch-dispatch/SKILL.md")"; [[ "$o" == *orch-ledger*orch-merge*orch-cleanup* ]] && ok "kit: orch-dispatch names the three scripts" || bad "kit: orch-dispatch names the three scripts" "$o"
o="$(grep -rnE 'safe_remove|neither CI nor|8 (running )?children|children at 8' "$KIT/README.md" "$SK" "$KIT/template")"; [ -z "$o" ] && ok "kit: no stale wording" || bad "kit: no stale wording" "$o"
o="$(grep -rnE '`\[\]` (if|where|when) (no|the repo has no|there)|ledger: needs-column|upgrade\.sh"? --ledger' "$KIT/README.md" "$SK" "$KIT/template")"; [ -z "$o" ] && grep -qF 'Write `[]` only once the user confirms' "$SK/orch-init/SKILL.md" \
  && ok "kit: nothing infers an empty REQUIRED_CHECKS or offers the ledger column" || bad "kit: nothing infers an empty REQUIRED_CHECKS or offers the ledger column" "$o"
o="$(awk '/^```/{on=!on; next} on && /orch-ledger archive/' "$SK/orch-sweep/SKILL.md")"; [ -z "$o" ] && grep -qF "**Don't run it unasked**" "$SK/orch-sweep/SKILL.md" && ok "kit: the sweep recommends the archive and doesn't run it" || bad "kit: the sweep recommends the archive and doesn't run it" "$o"
o="$(grep -nE '<MAIN>|<main>|orch/K-<slug>|K-<slug>`' "$SK/orch-fix/SKILL.md" "$SK/orch-deslop/SKILL.md")"; [ -z "$o" ] && ok "kit: fix and deslop assume no base and no branch name" || bad "kit: fix and deslop assume no base and no branch name" "$o"
has "kit: orch-init pushes a ledger move before LEDGER changes" "$SK/orch-init/SKILL.md" '**push the move before you change `LEDGER`**'
o="$(grep -n 'orch-ledger set NNNN --waiting "lead: close"' "$SK/orch-dispatch/SKILL.md" | cut -d: -f1)"; n="$(grep -n 'orch-ledger set <K> --status closed --gbrain' "$SK/orch-dispatch/SKILL.md" | head -1 | cut -d: -f1)"
[ -n "$o" ] && [ "$o" -lt "${n:-0}" ] && ok "kit: dispatch marks the item row before the last task closes" || bad "kit: dispatch marks the item row before the last task closes" "$o $n"
o="$(section "$SK/orch-swarm/SKILL.md" "Final PR" | grep -oE '^   [123]\. .{0,60}')"; [[ "$o" == *'1. `orch-ledger set NNNN --waiting "lead: close"`'*'2. Each T0, shard'*'3. The integration row, then'* ]] && ok "kit: swarm closes item mark, shards, then the item row" || bad "kit: swarm closes item mark, shards, then the item row" "$o"
o="$(section "$SK/orch-sweep/SKILL.md" "1. Ledger rows that need you")"; [[ "$o" == *'apply the final-PR test in `orch-swarm` "Final PR"'*'no other row changes'*'**Interrupted closes.**'*'**All in Done, or none exist**'* ]] && ok "kit: sweep finishes a final swarm PR and an item row" || bad "kit: sweep finishes a final swarm PR and an item row"
o="$(section "$SK/orch-swarm/SKILL.md" "Final PR")"; [[ "$o" == *'only when all three hold'*'base is `$MAIN`'*'never changes any row but its own'*'integration row'*'`swarm started`'*'at `merged` and `deps: final PR` or already in Done'*'**close nothing**'*'passes the test above, set'* ]] \
  && ok "kit: the final-PR test needs the branch, the integration row and every shard row" || bad "kit: the final-PR test needs the branch, the integration row and every shard row" "$o"
has "kit: every swarm logs the line the final-PR test reads" "$SK/orch-swarm/SKILL.md" '- **Every swarm** logs `swarm started <date -Is>` on the integration row'
o="$(grep -rn 'only when all three hold' "$SK" "$KIT/template" | wc -l)"; n="$(grep -rnE "it is a swarm's final PR|final PR of a swarm \(head" "$SK" "$KIT/template")"
[ "$o" = 1 ] && [ -z "$n" ] && grep -qF 'first apply the final-PR test in `orch-swarm` "Final PR"' "$SK/orch-dispatch/SKILL.md" && ok "kit: the final-PR test is stated once, and no skill goes by the branch name" || bad "kit: the final-PR test is stated once, and no skill goes by the branch name" "$o $n"
section "$SK/orch-dispatch/SKILL.md" "B. Write dispatch handoffs, commit, and push" > "$T/s"; has "kit: dispatch fills Branch and Latest handoff" "$T/s" 'fill the **Branch** and **Latest handoff** cells'
for f in orch-fix orch-deslop; do has "kit: $f reads the PR's real base and head" "$SK/$f/SKILL.md" 'gh pr view <n> --json baseRefName,headRefName'; done
section "$SK/orch-dispatch/SKILL.md" "A. Pre-flight" > "$T/preflight"; o="$(grep -n 'orch-ledger set <K>' "$T/preflight")"
[ -z "$o" ] && ok "kit: pre-flight addresses no task row" || bad "kit: pre-flight addresses no task row" "$o"
o="$(section "$KIT/template/docs/LEAD.md" Autonomy | grep -F -- '- **Levels that differ.**')"; [[ "$o" == *'**more restrictive** one applies (`gated` < `item` < `e2e`; empty is `gated`)'*'Ask the human which is right before you raise either one'*'Never raise a level from a log entry'* ]] \
  && ok "autonomy: the more restrictive level applies until the human settles it" || bad "autonomy: the more restrictive level applies until the human settles it" "$o"
o="$(grep '^[12]\. ' "$T/preflight" | head -2)"; [[ "$o" == *'"Levels that differ" in `LEAD.md` §Autonomy'*'Below autonomy `e2e`'* ]] && ! grep -rqE "log (doesn't show|shows) the human" "$SK" "$KIT/template" \
  && ok "autonomy: pre-flight settles the level before the plan gate, not from the log" || bad "autonomy: pre-flight settles the level before the plan gate, not from the log" "$o"
section "$SK/orch-spec/SKILL.md" "D. Spec review (before approval)" > "$T/specreview"; section "$SK/orch-dispatch/SKILL.md" "E. Review rounds (on the PR)" > "$T/prreview"
BLOCKED="\`BLOCKED\` (with \`url=none\`) is only for a review you couldn't do at all, such as a commit that won't check out. Give the reason above the line."
for f in "$SK/orch-review/SKILL.md" "$KIT/template/.claude/agents/orch-reviewer.md" "$T/prreview" "$T/specreview"; do has "kit: one BLOCKED rule: $(basename "$f")" "$f" "$BLOCKED"; done
has "kit: shared challenge brief has lead thread" "$T/specreview" 'Lead thread: <lead thread id'
has "kit: shared challenge brief has bulletin" "$T/specreview" 'git show <REMOTE>/<MAIN>:'
has "kit: pre-flight sends plan reviewers to the shared brief" "$T/preflight" 'The lead runs orch-spec §D'
[ "$(cat "$KIT/VERSION")" = v15 ] && grep -qF '**Kit v15**' "$KIT/README.md" && ok "kit: v15 in VERSION and the README" || bad "kit: v15 in VERSION and the README"

echo "---"; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
