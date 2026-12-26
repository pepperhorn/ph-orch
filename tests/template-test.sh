#!/usr/bin/env bash
# Self-contained tests for the kit's templates and the SessionStart LEAD.md line. Usage: bash tests/template-test.sh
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
O="$T/out"; cp -r "$KIT/template" "$O"
while IFS= read -r f; do
  jq -Rjs --slurpfile v "$T/values.json" 'reduce ($v[0] | to_entries[]) as $e (.; split("{{" + $e.key + "}}") | join($e.value))' "$f" > "$T/r" && cat "$T/r" > "$f"
done < <(find "$O" -type f)
A="$O/AGENTS.md"; L="$O/docs/LEAD.md"; H="$O/docs/handoffs/_TEMPLATE.md"
IMP="$O/.claude/agents/orch-implementer.md"; REV="$O/.claude/agents/orch-reviewer.md"

o="$(grep -rn '{{' "$O")"; [ -z "$o" ] && ok "render: every placeholder has a known key" || bad "render: every placeholder has a known key" "$o"
o="$(grep -ohE '\{\{[A-Z_]+\}\}' -r "$KIT/template" | tr -d '{}' | sort -u | while read -r k; do
  grep -qF "\`$k\`" "$KIT/skills/orch-init/SKILL.md" || grep -qF "\`${k%_*}_*\`" "$KIT/skills/orch-init/SKILL.md" || echo "$k"; done)"
[ -z "$o" ] && ok "render: orch-init defines every key" || bad "render: orch-init defines every key" "$o"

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
n="$(section "$L" Routing | grep -c '| codex | latest:sol |')"; [ "$n" = 11 ] && ok "split: LEAD.md renders all 11 routes" || bad "split: LEAD.md renders all 11 routes" "$n"
section "$L" "Mybuddy relays" | grep -qFx "~/.t3/projects/mybuddy/bin/buddy-verify --marker '[mybuddy #<id>]' --thread '<your own T3 thread id>'" \
  && ok "split: LEAD.md has the exact Mybuddy verifier command" || bad "split: LEAD.md has the exact Mybuddy verifier command"
o="$(for s in 'Look it up' 'Ask only what' 'Suggest, with evidence' "Suggesting isn't doing" 'Blind architecture opinion' 'End reports with next steps' 'Be proactive' 'Where authorisation comes from'; do
  section "$L" Autonomy | grep -qF -- "- **$s" || echo "$s"; done)"
[ -z "$o" ] && ok "split: LEAD.md keeps the §5a rules" || bad "split: LEAD.md keeps the §5a rules" "$o"
for t in light standard high; do
  section "$L" "Review routing and tiers" | grep -qF "| \`$t\` |" && ok "tiers: LEAD.md defines $t" || bad "tiers: LEAD.md defines $t"
done
hasnt "split: CLAUDE.md doesn't cite the old §5a" "$O/CLAUDE.md" '§5a'
has "split: CLAUDE.md sends the lead to LEAD.md" "$O/CLAUDE.md" 'docs/LEAD.md'
has "gemini: GEMINI.md points at AGENTS.md" "$O/GEMINI.md" '@./AGENTS.md'

# --- autonomy --------------------------------------------------------------------------
for l in gated item e2e; do
  section "$L" Autonomy | grep -qF "| \`$l\` |" && ok "autonomy: LEAD.md defines $l" || bad "autonomy: LEAD.md defines $l"
done
o="$(section "$L" Autonomy | grep -F 'Where authorisation comes from')"
[[ "$o" == *"for the autonomy level only"*t3_thread_read*"Any other end-to-end authorisation given there still needs your thread or a verified relay"* ]] \
  && ok "autonomy: a spec session can set the level and nothing else" || bad "autonomy: a spec session can set the level and nothing else" "$o"
o="$(section "$L" Autonomy | grep -F -- '- **Reviewer worktree**')"; [[ "$o" == *"local branch"*"recorded the verdict"* ]] \
  && ok "cleanup: reviewer worktree goes once the verdict is recorded" || bad "cleanup: reviewer worktree goes once the verdict is recorded" "$o"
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
has "agents: spec author may dispatch only the spec review" "$A" 'The one thing it may dispatch is the read-only, different-vendor spec review'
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
unset PH_ORCH_GUARD CLAUDE_PROJECT_DIR CLAUDE_CONFIG_DIR CODEX_HOME
R="$T/repo"; mkdir -p "$R/notes/wip"
git -C "$R" init -q -b main; git -C "$R" config user.email t@t; git -C "$R" config user.name t
jq -n --arg v "$KV" '{MAIN_BRANCH:"main",DOCS:"notes",SWEEP_PRS:false,kitVersion:$v}' > "$R/.ph-orch.json"
cp "$L" "$R/notes/LEAD.md"; cp "$LG" "$R/notes/wip/LEDGER.md"
git -C "$R" add -A; git -C "$R" commit -qm init; git -C "$R" worktree add -q "$T/wt" -b orch/0001-x 2>/dev/null
ss() { jq -n --arg c "$1" --arg t "${2:-}" '{cwd:$c,source:"startup",transcript_path:$t}' | bash "$KIT/hooks/session-start.sh" | jq -r '.hookSpecificOutput.additionalContext // empty'; }
LINE='ph-orch lead: read `notes/LEAD.md` before acting as lead in this checkout.'
o="$(ss "$R")"; [ "$o" = "$LINE" ] && ok "session: lead is told to read LEAD.md, and nothing else on a clean ledger" || bad "session: lead is told to read LEAD.md, and nothing else on a clean ledger" "$o"
[ -d "$T/wt/notes" ] || bad "session: worktree fixture built"
o="$(ss "$T/wt")"; [ -z "$o" ] && ok "session: worktree gets nothing" || bad "session: worktree gets nothing" "$o"
sed -i '/^## Active/,/^## Done/s/^|---.*/&\n| 0001 | x | ready | lead: merge | gated | | | | | | | | | |/' "$R/notes/wip/LEDGER.md"
jq '.kitVersion="v1"' "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"
o="$(ss "$R")"; [ "$(printf '%s\n' "$o" | wc -l)" = 3 ] && [ "$(printf '%s\n' "$o" | sed -n 2p)" = "$LINE" ] && [[ "$o" == *"0001 (ready): lead: merge"* ]] \
  && ok "session: upgrade offer, LEAD.md line and sweep nudge together" || bad "session: upgrade offer, LEAD.md line and sweep nudge together" "$o"
jq --arg v "$KV" '.kitVersion=$v | .LEAD_HARNESS="codex"' "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"
o="$(ss "$R" "$HOME/.claude/projects/x/s.jsonl")"; [ -z "$o" ] && ok "session: a harness that isn't the lead gets nothing" || bad "session: a harness that isn't the lead gets nothing" "$o"
rm "$R/notes/LEAD.md"; jq '.LEAD_HARNESS="any"' "$R/.ph-orch.json" > "$T/c" && cat "$T/c" > "$R/.ph-orch.json"
o="$(ss "$R")"; [[ "$o" != *LEAD.md* && "$o" == *orch-sweep* ]] && ok "session: no pointer to a LEAD.md the repo doesn't have yet" || bad "session: no pointer to a LEAD.md the repo doesn't have yet" "$o"

echo "---"; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
