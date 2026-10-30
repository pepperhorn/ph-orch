#!/usr/bin/env bash
# Symlink ph-orch skills into Claude Code and Codex (the same files serve both),
# and register the SessionStart hook that offers orch-init in repos without .ph-orch.json.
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
for s in orch-init orch-dispatch handoff; do
  link "$s" "$HOME/.claude/skills"
  link "$s" "$HOME/.codex/skills"
done

# Register the SessionStart hook (idempotent; appended last so existing Codex hook trust indices don't shift).
HOOK="bash '$KIT/hooks/session-start.sh'"
register() {
  local file="$1" root="$2"
  [ -f "$file" ] || echo '{}' > "$file"
  if jq -e --arg c "$HOOK" "[$root.SessionStart[]?.hooks[]?.command] | index(\$c)" "$file" >/dev/null; then
    echo "hook already in $file"; return 0
  fi
  cp "$file" "$file.bak.$(date +%Y%m%d%H%M%S)"
  jq --arg c "$HOOK" "$root.SessionStart += [{hooks:[{type:\"command\",command:\$c,timeout:5}]}]" "$file" > "$file.tmp" \
    && mv "$file.tmp" "$file" && echo "registered hook in $file"
}
command -v jq >/dev/null || { echo "jq is required to register the hook" >&2; exit 1; }
chmod +x "$KIT/hooks/session-start.sh"
register "$HOME/.claude/settings.json" ".hooks"
[ -d "$HOME/.codex" ] && register "$HOME/.codex/hooks.json" ".hooks" \
  && echo "Codex: approve the new ph-orch hook when Codex asks you to trust it."
exit $fail
