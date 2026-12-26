#!/usr/bin/env bash
# Exercise the project profile with fake user registrations and session metadata.
set -euo pipefail
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"
unset CLAUDE_CONFIG_DIR CODEX_HOME
mkdir -p "$HOME"/.claude/skills/notes "$HOME/.codex" "$T/repo"/{.claude,.codex}
cd "$T/repo"
git init -q -b main
helper() { bash "$KIT/scripts/context-inventory.sh" "$@"; }

cat > "$HOME/.claude.json" <<'EOF'
{"mcpServers":{"gbrain":{"type":"http"},"t3-code":{},"spare":{}},
 "projects":{"unused":{"mcpServers":{"elsewhere":{}}}}}
EOF
cat > "$HOME/.claude/skills/notes/SKILL.md" <<'EOF'
---
name: notes
description: >
  The notes skill description
  spans two lines.
---
This file's body is not counted.
EOF
cat > "$HOME/.codex/config.toml" <<'EOF'
[mcp_servers.spare]
command = "echo"

[mcp_servers.docs]
url = "http://example.invalid/fixture"

[plugins."extras@test"]
enabled = true

[plugins."gbrain-coding@test"]
enabled = true

[[skills.config]]
name = "user-skill"
enabled = false
EOF
echo 'Keep the Drive connector for this project. GBrain is lead-only. superpowers is mentioned here too.' > AGENTS.md
echo '{"kitVersion":"v7","MAIN_BRANCH":"main"}' > .ph-orch.json
echo '{"mcpServers":{"repo-api":{}}}' > .mcp.json
cat > .claude/settings.json <<'EOF'
{
  "deniedMcpServers": [{"serverName":"manual"}],
  "permissions": {"allow":["Read"],"deny":["mcp__manual__*","mcp__claude_ai_Drive__*"]},
  "enabledPlugins": {"gbrain@test":true,"prior@test":false},
  "skillOverrides": {"other":"user-invocable-only"},
  "model": "keep-model"
}
EOF
echo '{"permissions":{"deny":["mcp__tokeneconomizer__example"]}}' > .claude/settings.local.json
cat > .codex/config.toml <<'EOF'
# Preserve layout and comments
model = "keep-model"

[mcp_servers.manual]
enabled = false
command = "echo"

[[skills.config]]
name = "other"
enabled = false
EOF
cp .claude/settings.json "$T/claude.original"
cp .claude/settings.local.json "$T/local.original"
cp .codex/config.toml "$T/codex.original"
cp "$HOME/.codex/config.toml" "$T/codex.user.original"
cp "$HOME/.claude.json" "$T/claude.user.original"

cat > "$T/init.jsonl" <<'EOF'
{"type":"system","subtype":"init","mcp_servers":[{"name":"claude.ai Drive","source":"claudeai","status":"connected"},{"name":"spare","status":"connected"},{"name":"gbrain","status":"connected"}],"skills":["notes"],"tools":["mcp__claude_ai_Drive__read_file","mcp__spare__list","mcp__gbrain__search","Read"],"plugins":[{"source":"extra@test","path":"fixture"},{"source":"superpowers@test","path":"fixture"}]}
{"type":"result","result":"fixture finished"}
EOF
echo '{"id":1,"result":{"data":[{"name":"spare","tools":{"tool_one":{},"tool_two":{}}}]}}' > "$T/codex-status.jsonl"
helper inventory --claude-init "$T/init.jsonl" --codex-status "$T/codex-status.jsonl" > "$T/inventory"
jq -e '(.profile == {}) and (.items |
  any(.[]; .id == "gbrain" and .protected and .recommendation == "keep") and
  any(.[]; .id == "t3-code" and .protected) and
  any(.[]; .id == "repo-api" and .project and .protected) and
  any(.[]; .id == "notes" and .approx_tokens > 10 and .recommendation == "off") and
  any(.[]; .id == "claude.ai Drive" and .connector and .tool_count == 1 and .approx_tokens > 4 and .recommendation == "keep") and
  any(.[]; .id == "extra@test" and .kind == "plugins") and
  any(.[]; .id == "spare" and .harness == "codex" and .transport == "stdio" and .tool_count == 2) and
  any(.[]; .id == "gbrain@test" and (.protected | not) and .recommendation == "off" and (.reason | contains("one client"))) and
  any(.[]; .id == "superpowers@test" and .recommendation == "off" and (.reason | contains("orch-grill"))) and
  any(.[]; .id == "gbrain-coding@test" and .harness == "codex" and .recommendation == "keep" and (.reason | contains("install.sh"))) and
  all(.[]; .id != "elsewhere")
)' "$T/inventory" >/dev/null
echo "PASS context: inventory, estimates and protected defaults"

# The plugin is only redundant while the gbrain server works in that harness, after every override.
codex_plugin() { helper inventory "$@" | jq -r '.items[] | select(.id == "gbrain-coding@test" and .harness == "codex").recommendation'; }
claude_plugin() { helper inventory "$@" | jq -r '.items[] | select(.id == "gbrain@test" and .harness == "claude").recommendation'; }
expect() { [ "$2" = "$3" ] || { echo "FAIL context: $1: $2, not $3" >&2; exit 1; }; }
printf '\n[mcp_servers.gbrain]\nurl = "http://example.invalid/brain"\n' >> "$HOME/.codex/config.toml"
expect "Codex with a server" "$(codex_plugin)" off
printf '\n[mcp_servers.gbrain]\nenabled = false\n' >> .codex/config.toml
expect "Codex with the server off in the project" "$(codex_plugin)" keep
expect "Claude with a server" "$(claude_plugin)" off
jq --arg r "$PWD" '.projects[$r].disabledMcpServers = ["gbrain"]' "$T/claude.user.original" > "$HOME/.claude.json"
expect "Claude with the server disabled in the project" "$(claude_plugin)" keep
cp "$T/claude.user.original" "$HOME/.claude.json"
jq '.deniedMcpServers += [{"serverName":"gbrain"}]' "$T/claude.original" > .claude/settings.json
expect "Claude with the server denied" "$(claude_plugin)" keep
cp "$T/claude.original" .claude/settings.json
echo '{"type":"system","subtype":"init","mcp_servers":[{"name":"gbrain","status":"failed"}]}' > "$T/failed.jsonl"
expect "Claude with a server that failed" "$(claude_plugin --claude-init "$T/failed.jsonl")" keep
# init <tools JSON> [servers JSON]: a session where the server is connected
ON='[{"name":"gbrain","status":"connected"}]'
init() { jq -nc --argjson t "$1" --argjson s "${2:-$ON}" '{type:"system",subtype:"init",mcp_servers:$s,tools:$t}' > "$T/run.jsonl"; }
init '["mcp__gbrain__search"]'; expect "Claude with a tool in the session" "$(claude_plugin --claude-init "$T/run.jsonl")" off
init '["Read","mcp__gbrain_x__search"]'; expect "Claude with a connected server and none of its tools" "$(claude_plugin --claude-init "$T/run.jsonl")" keep
init '["Read"]' '[]'; expect "Claude with a session that doesn't have the server" "$(claude_plugin --claude-init "$T/run.jsonl")" keep
init '["mcp__gbrain__search"]'
for rule in 'mcp__gbrain__*' mcp__gbrain 'mcp__*' '*'; do
  jq --arg r "$rule" '.permissions.deny += [$r]' "$T/claude.original" > .claude/settings.json
  expect "Claude with every tool denied by $rule" "$(claude_plugin) $(claude_plugin --claude-init "$T/run.jsonl")" "keep keep"
done
jq '.permissions.deny += ["mcp__gbrain__put_page","mcp__gbrain__put*","mcp__gbrain_x__*","Bash(*)"]' "$T/claude.original" > .claude/settings.json
expect "Claude with some tools denied" "$(claude_plugin)" off
helper inventory | jq -e 'all(.items[]; .kind | IN("mcp","plugins","skills"))' >/dev/null
cp "$T/claude.original" .claude/settings.json; cp "$T/codex.original" .codex/config.toml
echo '{"result":{"data":[{"name":"gbrain","tools":{"search":{}}}]}}' > "$T/run.jsonl"
expect "Codex with a tool in its status" "$(codex_plugin --codex-status "$T/run.jsonl")" off
echo '{"result":{"data":[{"name":"gbrain","tools":{}}]}}' > "$T/run.jsonl"
expect "Codex with no tools in its status" "$(codex_plugin --codex-status "$T/run.jsonl")" keep
echo 'enabled_tools = []' >> "$HOME/.codex/config.toml"
expect "Codex with no tools enabled" "$(codex_plugin)" keep
cp "$T/codex.user.original" "$HOME/.codex/config.toml"
echo "PASS context: the gbrain plugin stays while its server is off or unavailable"

cat > "$T/profile.json" <<'EOF'
{"claude":{"mcp":["manual","claude.ai Drive","claude.ai Gmail","spare"],"plugins":["extra@test","prior@test"],"skills":{"notes":"name-only"}},
 "codex":{"mcp":["manual","spare","docs"],"plugins":["extras@test"]}}
EOF
helper apply "$T/profile.json" > "$T/apply.log"
grep -Eq '/mcp.*claude.ai Gmail' "$T/apply.log"
jq -e '
  .model == "keep-model" and .permissions.allow == ["Read"] and
  (.permissions.deny | sort) == ["mcp__claude_ai_Drive__*","mcp__claude_ai_Gmail__*","mcp__manual__*"] and
  ([.deniedMcpServers[].serverName] | sort) == ["claude.ai Drive","claude.ai Gmail","manual","spare"] and
  .enabledPlugins == {"gbrain@test":true,"extra@test":false,"prior@test":false} and
  .skillOverrides == {"other":"user-invocable-only","notes":"name-only"}
' .claude/settings.json >/dev/null
jq -e '.MAIN_BRANCH == "main" and .kitVersion == "v7" and
  .context.managedClaude.deny == ["mcp__claude_ai_Gmail__*"] and
  .context.managedCodex == {mcp:{spare:"stdio",docs:"http"},plugins:["extras@test"]}' .ph-orch.json >/dev/null
python3 - <<'PY'
import pathlib, tomllib
config = tomllib.loads(pathlib.Path(".codex/config.toml").read_text())
assert config["model"] == "keep-model"
assert config["skills"]["config"] == [{"name": "other", "enabled": False}]
for key in ("manual", "spare", "docs"):
    assert config["mcp_servers"][key]["enabled"] is False
assert config["mcp_servers"]["spare"]["command"] == "false"
assert config["mcp_servers"]["docs"]["url"].startswith("http://127.0.0.1:")
assert config["plugins"]["extras@test"]["enabled"] is False
PY
echo "PASS context: merge, transport placeholders and ownership"

cp .claude/settings.json "$T/claude.applied"
cp .ph-orch.json "$T/project.applied"
cp .codex/config.toml "$T/codex.applied"
helper apply "$T/profile.json" >/dev/null
cmp .claude/settings.json "$T/claude.applied"
cmp .ph-orch.json "$T/project.applied"
cmp .codex/config.toml "$T/codex.applied"
HOME="$T/other-home" helper apply "$T/profile.json" >/dev/null
cmp .codex/config.toml "$T/codex.applied"
helper inventory |
  jq -e '.items | any(.[]; .id == "claude.ai Gmail" and .current == "off" and .connector)' >/dev/null
echo "PASS context: reapply is stable and re-run retains hidden connectors"

reject() {
  printf '%s\n' "$1" > "$T/rejected.json"
  if helper apply "$T/rejected.json" > "$T/rejected.log" 2>&1; then
    echo "FAIL context: unexpectedly applied $1" >&2
    exit 1
  fi
  grep -Eq "$2" "$T/rejected.log"
  cmp .ph-orch.json "$T/project.applied"
  cmp .claude/settings.json "$T/claude.applied"
  cmp .codex/config.toml "$T/codex.applied"
}
reject '{"claude":{"mcp":["repo-api"]}}' 'protected items'
reject '{"codex":{"mcp":["gbrain"]}}' 'protected items'
reject '{"claude":{"plugins":["gbrain@test"]}}' 'conflicts'   # the project's own settings turn it on
reject '{"claude":{"skills":{"orch-context":"off"}}}' 'protected items'
reject '{"claude":{"mcp":["gbrain"]}}' 'protected items'
reject '{"claude":{"plugins":["tokeneconomizer@tokeneconomizer"]}}' 'protected items'
reject '{"codex":{"plugins":["tokeneconomizer@tokeneconomizer"]}}' 'protected items'
reject '{"claude":{"plugins":["gbrain@other"],"mcp":17}}' 'Invalid profile'
reject '{"claude":{"skills":{"other":"off"}}}' 'already|conflicts'
reject '{"codex":{"mcp":["not-installed"]}}' 'cannot infer transport'
reject '{"codex":{"skills":["other"]}}' 'Invalid profile'
echo "PASS context: invalid, protected and conflicting selections leave settings untouched"

jq '.claude.plugins += ["gbrain-coding@gbrain","superpowers@official"] | .codex.plugins += ["gbrain-coding@test"]' "$T/profile.json" > "$T/overlap.json"
helper apply "$T/overlap.json" >/dev/null
jq -e '.enabledPlugins["gbrain-coding@gbrain"] == false and .enabledPlugins["superpowers@official"] == false' .claude/settings.json >/dev/null
echo "PASS context: the overlapping plugins can be turned off, the gbrain server can't"

echo '{}' > "$T/reset.json"
helper apply "$T/reset.json"
cmp .codex/config.toml "$T/codex.original"
diff -u <(jq -S . "$T/claude.original") <(jq -S . .claude/settings.json)
cmp .claude/settings.local.json "$T/local.original"
cmp "$HOME/.codex/config.toml" "$T/codex.user.original"
cmp "$HOME/.claude.json" "$T/claude.user.original"
jq -e '.context.profile.claude.mcp == [] and .context.managedCodex == {}' .ph-orch.json >/dev/null
echo "PASS context: undo preserves project, local and user rules"

echo '{}' > .claude/settings.json
printf 'model = "no-trailing-newline"' > .codex/config.toml
cp .codex/config.toml "$T/codex.no-newline"
echo '{"claude":{"mcp":["claude.ai Gmail"]},"codex":{"mcp":["spare"]}}' > "$T/empty-settings.json"
helper apply "$T/empty-settings.json" >/dev/null
helper apply "$T/reset.json"
jq -e '. == {}' .claude/settings.json >/dev/null
cmp .codex/config.toml "$T/codex.no-newline"
echo "PASS context: undo removes newly created keys and preserves TOML bytes"
