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

o="$(section "$L" Autonomy | grep -F -- '- **Swarms.**')"; [[ "$o" == *"covers merging that item's shards into"*"final PR to"*"AUTO_MERGE"* ]] \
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
echo '# mine' >> "$P/.claude/agents/orch-reviewer.md"; git -C "$P" commit -qam custom
o="$(up)"; rc=$?
[ "$rc" = 2 ] && seen "$o" '.outcome == "refused" and (.needs | length == 2 and any(startswith("REQUIRED_CHECKS")) and any(startswith("WORKTREE_SETUP")))' && [ -z "$(git -C "$P" status --porcelain)" ] \
  && ok "upgrade: refuses, writing nothing, until the settings are right" || bad "upgrade: refuses, writing nothing, until the settings are right" "$rc $o"
jq '.REQUIRED_CHECKS=[] | .WORKTREE_SETUP="npm ci  # secrets are in the main checkout"' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"
o="$(up)"
check "upgrade: done from v12, asking only about the customised file and the ledger" "$o" '.outcome == "done" and .from == "v12" and .customised == [".claude/agents/orch-reviewer.md"] and .ledger == "needs-column"'
[ "$(tail -1 "$P/.claude/agents/orch-reviewer.md")" = "# mine" ] && git -C "$P" diff --quiet -- docs/wip .claude/agents/orch-reviewer.md \
  && ok "upgrade: a customised file and the ledger wait for the user" || bad "upgrade: a customised file and the ledger wait for the user"
o="$(grep -rnE '\{\{[A-Z_]+\}\}' "$P" --include='*.md')"; [ -z "$o" ] && ok "upgrade: no placeholder left" || bad "upgrade: no placeholder left" "$o"
o="$(for f in AGENTS.md CLAUDE.md GEMINI.md docs/LEAD.md; do [ "$(grep -c "^<!-- ph-orch:begin $KV " "$P/$f")$(grep -c 'ph-orch:begin' "$P/$f")$(grep -c 'ph-orch:end' "$P/$f")" = 111 ] || echo "$f"; done)"
[ -z "$o" ] && ok "upgrade: one managed block per file" || bad "upgrade: one managed block per file" "$o"
[ "$(head -1 "$P/AGENTS.md")" = "# Before" ] && [ "$(tail -2 "$P/AGENTS.md")" = $'# House rules\nkeep me' ] && ok "upgrade: text outside the block is intact" || bad "upgrade: text outside the block is intact"
check "upgrade: settings" "$(cat "$P/.ph-orch.json")" ".kitVersion == \"$KV\" and .SWARM_MAX == 4 and .REQUIRED_CHECKS == []"
jq -r .WORKTREE_SETUP "$P/.ph-orch.json" | bash -n && ok "upgrade: WORKTREE_SETUP is valid shell" || bad "upgrade: WORKTREE_SETUP is valid shell"
[ -f "$P/docs/PRODUCT.md" ] && [ ! -e "$P/docs/wip/LEDGER-archive.md" ] && [ ! -e "$P/docs/decisions" ] && ok "upgrade: new files go where the project keeps them" || bad "upgrade: new files go where the project keeps them"
grep -qF 'Self-check:' "$P/.claude/agents/orch-implementer.md" && grep -qF 'Self-check' "$P/docs/handoffs/_TEMPLATE.md" && ok "upgrade: files nobody changed are updated" || bad "upgrade: files nobody changed are updated"
needs() { (. "$KIT/hooks/lib.sh"; PH_ROOT="$P" PH_CFG="$P/.ph-orch.json"; ph_ledger_needs_lead); }
before="$(needs)"; o="$(up --ledger)"
check "upgrade: --ledger adds only the column" "$o" '.ledger == "upgraded" and .written == ["docs/wip/LEDGER.md"]'
PL="$P/docs/wip/LEDGER.md"
grep -qxF '| 0001 | a \| b | ready | lead: merge | gated | codex | | #5 | | | | | | |' "$PL" && grep -qxF '| 0002 | short | planned | | gated | | | | | | | | | |' "$PL" \
  && [ "$(grep '^| K | Title | Status' "$PL")" = "$(grep '^| K | Title | Status' "$LG")" ] && ok "upgrade: Active rows are gated under the new column" || bad "upgrade: Active rows are gated under the new column" "$(grep '^| ' "$PL" | head -4)"
[ -n "$before" ] && [ "$(needs)" = "$before" ] && ok "upgrade: the hooks see the same rows" || bad "upgrade: the hooks see the same rows" "$before / $(needs)"
has "upgrade: ledger legend" "$PL" '> Autonomy: `gated` · `item` · `e2e`'
git -C "$P" add -A; git -C "$P" commit -qm v13
o="$(up --ledger)"; [ -z "$(git -C "$P" status --porcelain)" ] && seen "$o" '.written == [] and .ledger == "current"' && ok "upgrade: a second run changes nothing" || bad "upgrade: a second run changes nothing" "$o"
git init -q --bare "$T/p.git"; git -C "$P" remote add origin "$T/p.git"; git -C "$P" push -q -u origin main 2>/dev/null
o="$(cd "$P" && bash "$KIT/scripts/orch-ledger" set 0002 --autonomy item)"; check "upgrade: orch-ledger works on the upgraded ledger" "$o" '.outcome == "updated"'
o="$(cd "$P" && bash "$KIT/scripts/orch-ledger" archive)"; check "upgrade: orch-ledger archive works on it" "$o" '.outcome == "archived"'
jq '.SWARM_MAX=8' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; up >/dev/null
[ "$(jq .SWARM_MAX "$P/.ph-orch.json")" = 8 ] && ok "upgrade: a SWARM_MAX of 8 chosen after v13 stays" || bad "upgrade: a SWARM_MAX of 8 chosen after v13 stays"
jq '.kitVersion="v99"' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"; o="$(up)"
check "upgrade: refuses to take a newer project back" "$o" '.outcome == "refused" and (.error | contains("update.sh"))'

P="$T/p12b"; v12_project "$P"; cp "$LG" "$P/docs/wip/LEDGER.md"
jq '.REQUIRED_CHECKS=["test"] | .WORKTREE_SETUP="npm ci"' "$P/.ph-orch.json" > "$T/c" && cat "$T/c" > "$P/.ph-orch.json"
o="$(up)"; check "upgrade: nothing to ask on a project that changed no kit file" "$o" '.outcome == "done" and .customised == [] and .ledger == "current" and .notes == []'
echo '<!-- ph-orch:begin v1 -->' >> "$P/CLAUDE.md"; git -C "$P" add -A; git -C "$P" commit -qm two; o="$(up)"
check "upgrade: refuses a file with two blocks" "$o" '.outcome == "refused" and .needs == ["CLAUDE.md"]'

P="$T/fresh"; mkdir -p "$P"; git -C "$P" init -q -b main; jq '.REQUIRED_CHECKS=null' "$T/values.json" > "$P/.ph-orch.json"
printf '@AGENTS.md\nmine\n' > "$P/CLAUDE.md"; o="$(up)"
check "init: a new project gets every file" "$o" '.outcome == "done" and .from == "none" and .ledger == "new" and .customised == [] and (.written | length == 15)'
[ "$(grep -c '^@AGENTS.md' "$P/CLAUDE.md")" = 1 ] && [ "$(tail -1 "$P/CLAUDE.md")" = mine ] && ok "init: AGENTS.md is imported once" || bad "init: AGENTS.md is imported once"

# --- install.sh and share-gbrain.sh, with fake CLIs --------------------------------------------
B="$T/bin"; IH="$T/ihome"; mkdir -p "$B" "$IH/.codex" "$IH/.gemini" "$IH/.config/ph-orch"
cat > "$B/claude" <<'EOF'
#!/usr/bin/env bash
f="$HOME/.claude.json"; [ -f "$f" ] || echo '{}' > "$f"
case "$1 $2" in
  "mcp add") jq --arg u "$8" --arg h "${10#Authorization: }" '.mcpServers.gbrain = {type:"http",url:$u,headers:{Authorization:$h}}' "$f" > "$f.t" && mv "$f.t" "$f"; echo "added with ${10}"; echo add >> "$HOME/calls" ;;
  "mcp remove") jq 'del(.mcpServers.gbrain)' "$f" > "$f.t" && mv "$f.t" "$f"; echo remove >> "$HOME/calls" ;;
  "mcp get") exit 1 ;;
esac
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$B/codex"; cp "$B/codex" "$B/gemini"
printf '#!/usr/bin/env bash\n[ "$1 $2" = "auth create" ] && echo "token: gbrain_FAKE_minted"\n' > "$B/gbrain"
printf '#!/usr/bin/env bash\necho "$*" >> "%s/ssh.log"\ncase "$*" in *gbrain.env*) cat > "%s/ssh.env" ;; esac\n' "$T" "$T" > "$B/ssh"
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
o="$(HOME="$IH" PATH="$IH/.local/bin:/usr/bin:/bin" bash -c 'command -v orch-ledger orch-merge orch-cleanup' | wc -l)"
[ "$o" = 3 ] && ok "install: the three scripts are on PATH" || bad "install: the three scripts are on PATH" "$o"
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
o="$(find "$IH" -type f -exec grep -l gbrain_FAKE {} + | while read -r f; do [ "$(stat -c %a "$f")" = 600 ] || [ "$f" = "$IH/.claude.json" ] || echo "$f"; done)"
[[ "$out" != *gbrain_FAKE* ]] && [ -z "$o" ] && ok "gbrain: no token in the output, and files that hold one are private" || bad "gbrain: no token in the output, and files that hold one are private" "$o"
printf 'mcp_servers = { gbrain = { command = "x" } }\n' > "$IH/.codex/config.toml"; cp "$IH/.codex/config.toml" "$T/toml"; o="$(inst)"
! python3 -c 'import tomllib' 2>/dev/null || { cmp -s "$T/toml" "$IH/.codex/config.toml" && [[ "$o" == *"can't replace"* ]]; } && ok "gbrain: never leaves Codex with a config it can't load" || bad "gbrain: never leaves Codex with a config it can't load" "$o"
rm "$IH/.codex/config.toml"
share() { HOME="$IH" PATH="$IH/.local/bin:$B:$PATH" PH_ORCH_TOKENECONOMIZER=0 bash "$KIT/share-gbrain.sh" "$@" 2>&1; }
o="$(GBRAIN_SHARED_URL=https://three.example/mcp share --local)"; r="$(regs https://three.example/mcp gbrain_FAKE_minted)"
[ -z "$r" ] && [[ "$o" != *gbrain_FAKE* ]] && [ "$(stat -c %a "$IH/.config/ph-orch/gbrain.env")" = 600 ] && ok "share: --local connects the brain host like any other box" || bad "share: --local connects the brain host like any other box" "$r $o"
o="$(GBRAIN_SHARED_URL=https://three.example/mcp share me@box)"
grep -qx 'GBRAIN_URL=https://three.example/mcp' "$T/ssh.env" && grep -q gbrain_FAKE_minted "$T/ssh.env" && [[ "$o" != *gbrain_FAKE* ]] && ! grep -q gbrain_FAKE "$T/ssh.log" \
  && ok "share: another box gets the URL and token over stdin" || bad "share: another box gets the URL and token over stdin" "$o"

# --- wording that has to match across the kit ----------------------------------------------------
o="$(cd "$KIT" && grep -rnE 'ts\.net|:8448' README.md install.sh update.sh share-gbrain.sh skills template hooks scripts | grep -v '^share-gbrain.sh:[0-9]*:url="${GBRAIN_SHARED_URL:-')"
[ -z "$o" ] && ok "kit: the brain's URL is only a default GBRAIN_SHARED_URL overrides" || bad "kit: the brain's URL is only a default GBRAIN_SHARED_URL overrides" "$o"
SK="$KIT/skills"
o="$(grep '^\*\*Scripts\*\*' "$SK/orch-dispatch/SKILL.md")"; [[ "$o" == *orch-ledger*orch-merge*orch-cleanup* ]] && ok "kit: orch-dispatch names the three scripts" || bad "kit: orch-dispatch names the three scripts" "$o"
o="$(grep -rnE 'safe_remove|neither CI nor|8 (running )?children|children at 8' "$KIT/README.md" "$SK" "$KIT/template")"; [ -z "$o" ] && ok "kit: no stale wording" || bad "kit: no stale wording" "$o"
[ "$(cat "$KIT/VERSION")" = v13 ] && grep -qF '**Kit v13**' "$KIT/README.md" && ok "kit: v13 in VERSION and the README" || bad "kit: v13 in VERSION and the README"

echo "---"; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
