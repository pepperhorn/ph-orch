#!/usr/bin/env bash
# Symlink ph-orch skills into Claude Code and Codex (the same files serve both).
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
exit $fail
