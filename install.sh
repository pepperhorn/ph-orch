#!/usr/bin/env bash
# Symlink ph-orch skills into Claude Code and Codex (the same files serve both),
# and register the hooks: SessionStart (orch-init offer / lead status), PreToolUse (lead guard), PostToolUse (lead post-check),
# and Stop (outstanding lead work).
# Refuses to replace a real (non-symlink) directory; pass --backup to move it aside first.
set -euo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
BACKUP=0; [ "${1:-}" = "--backup" ] && BACKUP=1
fail=0
link() {
  local src="$KIT/skills/$1" dest="$2/$1"
  mkdir -p "$2"
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    if [ "$BACKUP" = 1 ]; then
      mv "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"; echo "backed up $dest"
    else
      echo "SKIP $dest: it's a real directory, not a symlink. Re-run with --backup to move it aside." >&2
      fail=1; return 0
    fi
  fi
  ln -sfn "$src" "$dest"; echo "linked $dest"
}
for s in orch-init orch-dispatch orch-sweep handoff; do
  link "$s" "$HOME/.claude/skills"
  link "$s" "$HOME/.codex/skills"
done

# Register the hooks (idempotent by exact command; appended last so existing Codex hook trust indices don't shift).
register() {
  local file="$1" event="$2" cmd="$3" timeout="$4"
  [ -f "$file" ] || echo '{}' > "$file"
  if jq -e --arg e "$event" --arg c "$cmd" '[.hooks[$e][]?.hooks[]?.command] | index($c)' "$file" >/dev/null; then
    echo "$event hook already in $file"; return 0
  fi
  cp "$file" "$file.bak.$(date +%Y%m%d%H%M%S)"
  jq --arg e "$event" --arg c "$cmd" --argjson t "$timeout" \
    '.hooks[$e] = ((.hooks[$e] // []) + [{hooks:[{type:"command",command:$c,timeout:$t}]}])' "$file" > "$file.tmp" \
    && mv "$file.tmp" "$file" && echo "registered $event hook in $file"
}
register_all() {
  register "$1" SessionStart "bash '$KIT/hooks/session-start.sh'" 5
  register "$1" PreToolUse "bash '$KIT/hooks/lead-guard.sh'" 10
  register "$1" PostToolUse "bash '$KIT/hooks/lead-post.sh'" 10
  register "$1" Stop "bash '$KIT/hooks/lead-stop.sh'" 10
}
command -v jq >/dev/null || { echo "jq is required to register the hooks" >&2; exit 1; }
chmod +x "$KIT"/hooks/*.sh "$KIT/update.sh"
register_all "$HOME/.claude/settings.json"
# Claude routes failed tool calls to PostToolUseFailure, so lead-post needs that event too (Codex has no such event).
register "$HOME/.claude/settings.json" PostToolUseFailure "bash '$KIT/hooks/lead-post.sh'" 10
if [ -d "$HOME/.codex" ]; then
  register_all "$HOME/.codex/hooks.json"
  echo "Codex: approve the new ph-orch hooks when Codex asks you to trust them."
fi
exit $fail
