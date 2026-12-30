#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
START="$PWD"
ROOT="$(git rev-parse --show-toplevel)"
cd "$ROOT"
CFG=.ph-orch.json
CLAUDE=.claude/settings.json
CODEX=.codex/config.toml
CC_HOME="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
CX_HOME="${CODEX_HOME:-$HOME/.codex}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

die() { echo "orch-context: $*" >&2; exit 1; }
read_json() { if [ -f "$1" ]; then cat "$1"; else echo '{}'; fi; }
input_path() { case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$START" "$1" ;; esac; }
toml() { python3 "$DIR/context-toml.py" "$@"; }

read_json "$CFG" | jq -e 'select(type == "object")' > "$tmp/project"
read_json .mcp.json | jq -e '(.mcpServers // {}) | keys' > "$tmp/repo-mcp"

# Keep the names, not the connection settings, from every inventory source.
claude_sources() {
  local global="$HOME/.claude.json"
  [ -z "${CLAUDE_CONFIG_DIR:-}" ] || global="$CC_HOME/.claude.json"
  read_json "$global" | jq -c --arg root "$ROOT" '
    def servers: keys[]? | {harness:"claude",kind:"mcp",id:.};
    (.mcpServers // {} | servers),
    (.projects[$root].mcpServers // {} | servers),
    (.projects[$root].disabledMcpServers[]? | {harness:"claude",kind:"mcp",id:.,enabled:false})'
  jq -c '.[] | {harness:"claude",kind:"mcp",id:.,project:true}' "$tmp/repo-mcp"
  read_json "$CC_HOME/plugins/installed_plugins.json" | jq -c '
    .plugins // {} | to_entries[] | {harness:"claude",kind:"plugins",id:.key,
      paths:[.value[]?.installPath | strings]}'
  for settings in "$CC_HOME/settings.json" "$CLAUDE" .claude/settings.local.json; do
    read_json "$settings" | jq -c '
      (.enabledPlugins // {} | to_entries[] | {harness:"claude",kind:"plugins",id:.key,enabled:.value}),
      (.deniedMcpServers[]?.serverName? // empty | {harness:"claude",kind:"mcp",id:.,enabled:false}),
      (.permissions.deny[]? | {harness:"claude",kind:"deny",id:.})'
  done
}

skill_rows() {
  local harness="$1" location="$2" dir="$3" file
  [ -d "$dir" ] || return 0
  while IFS= read -r -d '' file; do
    awk -f "$DIR/context-skill-meta.awk" "$file" |
      jq -Rc --arg harness "$harness" --arg location "$location" '
        split("\t") | select(length == 2)
        | {harness:$harness,kind:"skills",id:.[0],chars:(.[1]|tonumber),
          project:($location=="project")}'
  done < <(find -L "$dir" -type f -name SKILL.md -print0)
}

read_init() {
  jq -sc '
    map(select(.type=="system" and .subtype=="init")) | last
    | if . == null then error("No Claude system/init event") else . end
    | . as $init
    | {harness:"claude",kind:"runtime",id:"init"},
      ( .mcp_servers[]? | .name as $id
        | [$init.tools[]? | select(startswith("mcp__"+($id|gsub("[^A-Za-z0-9_-]";"_"))+"__"))] as $tools
        | {harness:"claude",kind:"mcp",id:$id,status:.status,
            connector:(.source == "claudeai" or ($id|startswith("claude.ai "))),
            tool_count:($tools|length),chars:([$id] + $tools | join("\n")|length)} ),
      ( .skills[]? | {harness:"claude",kind:"skills",id:.,status:"loaded"} ),
      ( .plugins[]? | select(.source != null) | {harness:"claude",kind:"plugins",id:.source,
          builtin:(.path == "builtin"),status:"loaded"} )' "$1"
}

read_codex_status() {
  jq -sc '
    map(.result.data? // .data? // empty) | if length == 0 then error("No Codex MCP status result") else add end
    | {harness:"codex",kind:"runtime",id:"status"}, (.[] | .name as $id | (.tools // {} | keys) as $tools
    | {harness:"codex",kind:"mcp",id:$id,status:"listed",tool_count:($tools|length),
       chars:([$id] + $tools | join("\n") | length)})' "$1"
}

inventory() {
  claude_sources > "$tmp/items"
  local cfg id path
  for cfg in "$CX_HOME/config.toml" "$CODEX"; do
    toml inventory "$cfg" | jq -c '.[]' >> "$tmp/items"
  done
  {
    skill_rows claude user "$CC_HOME/skills"
    skill_rows claude project .claude/skills
    skill_rows codex user "$HOME/.agents/skills"
    skill_rows codex user "$CX_HOME/skills"
    skill_rows codex project .agents/skills
  } >> "$tmp/items"
  : > "$tmp/guidance"
  for cfg in AGENTS.md CLAUDE.md; do [ ! -f "$cfg" ] || cat "$cfg" >> "$tmp/guidance"; done
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --claude-init) [ "$#" -ge 2 ] || die "missing init path"; read_init "$(input_path "$2")" >> "$tmp/items" ;;
      --codex-status) [ "$#" -ge 2 ] || die "missing status path"; read_codex_status "$(input_path "$2")" >> "$tmp/items" ;;
      *) die "unknown inventory option: $1" ;;
    esac
    shift 2
  done
  # Plugin skill costs are a subtotal under the owning plugin, not standalone skill choices.
  jq -r 'select(.harness=="claude" and .kind=="plugins")|.id as $id|.paths[]?|[$id,.]|@tsv' "$tmp/items" |
    while IFS=$'\t' read -r id path; do
      skill_rows claude plugin "$path/skills" |
        jq -sc --arg id "$id" '{harness:"claude",kind:"plugins",id:$id,
          plugin_chars:(map(.chars) | add // 0)}'
    done >> "$tmp/plugin-items"
  if [ -d "$CX_HOME/plugins/cache" ]; then
    jq -r 'select(.harness=="codex" and .kind=="plugins") | .id' "$tmp/items" | sort -u |
      while IFS= read -r id; do
        [[ "$id" == *@* && "$id" != */* ]] || continue
        for path in "$CX_HOME/plugins/cache/${id#*@}/${id%@*}/"*; do
          [ -d "$path/skills" ] || continue
          skill_rows codex plugin "$path/skills" |
            jq -sc --arg id "$id" '{harness:"codex",kind:"plugins",id:$id,
              plugin_chars:(map(.chars) | add // 0)}'
        done
      done >> "$tmp/plugin-items"
  fi
  jq -c '
    (.context.profile // {}) | to_entries[] | .key as $h
    | .value | to_entries[] | .key as $k
    | .value | if type == "object" then keys[] else .[] end
    | {harness:$h,kind:$k,id:.}' "$tmp/project" > "$tmp/saved-items"
  jq -L "$DIR" -s --slurpfile project "$tmp/project" --rawfile guidance "$tmp/guidance" \
    -f "$DIR/context-inventory.jq" "$tmp/saved-items" "$tmp/items" "$tmp/plugin-items"
}

apply() {
  [ "$#" -eq 1 ] || die "apply requires a reviewed profile JSON file"
  [ -f "$CFG" ] || die "run orch-init first to create $CFG"
  local path
  for path in "$CFG" .claude "$CLAUDE" .codex "$CODEX"; do
    [ ! -L "$path" ] || die "refusing to write through symlink: $path"
  done
  jq -L "$DIR" -es --slurpfile repo "$tmp/repo-mcp" -f "$DIR/context-profile.jq" "$(input_path "$1")" > "$tmp/profile"
  read_json "$CLAUDE" > "$tmp/claude-input"
  jq -L "$DIR" -e --slurpfile project "$tmp/project" --slurpfile profile "$tmp/profile" \
    --slurpfile repo "$tmp/repo-mcp" -f "$DIR/context-claude.jq" "$tmp/claude-input" > "$tmp/claude"
  jq -n --slurpfile project "$tmp/project" --slurpfile profile "$tmp/profile" \
    '{old:($project[0].context.managedCodex // {}),new:$profile[0].codex}' |
    toml apply "$CODEX" "$CX_HOME/config.toml" > "$tmp/codex"
  jq --slurpfile profile "$tmp/profile" --slurpfile claude "$tmp/claude" --slurpfile codex "$tmp/codex" '
    .context = ((.context // {}) + {profile:$profile[0],
      managedClaude:$claude[0].owned,managedCodex:$codex[0].owned})' "$tmp/project" > "$tmp/config"
  jq -rj '.content' "$tmp/codex" > "$tmp/toml"
  jq '.settings' "$tmp/claude" > "$tmp/settings"
  if jq -e --slurpfile output "$tmp/settings" '. != $output[0]' "$tmp/claude-input" >/dev/null; then
    write_file "$tmp/settings" "$CLAUDE"
  fi
  if [ -s "$tmp/toml" ] || [ -e "$CODEX" ]; then write_file "$tmp/toml" "$CODEX"; fi
  write_file "$tmp/config" "$CFG"
  jq -r '.claude.mcp[] | select(startswith("claude.ai ")) |
    "If still connected in a fresh Claude session, use /mcp → " + . + " → Disable in each checkout."' "$tmp/profile"
}

write_file() {
  local from="$1" to="$2" stage
  cmp -s "$from" "$to" && return 0
  mkdir -p "$(dirname "$to")"
  stage="$(mktemp "$(dirname "$to")/.orch-context.XXXXXX")"
  if [ -f "$to" ]; then chmod --reference="$to" "$stage"; fi
  cat "$from" > "$stage"
  mv -f "$stage" "$to"
}

case "${1:-}" in
  inventory) shift; inventory "$@" ;;
  apply) shift; apply "$@" ;;
  *) die "usage: $0 inventory [--claude-init FILE] [--codex-status FILE] | apply PROFILE.json" ;;
esac
