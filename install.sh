#!/usr/bin/env bash
# Symlink ph-orch skills into Claude Code and Codex (the same files serve both).
set -euo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
link() { mkdir -p "$2"; ln -sfn "$KIT/skills/$1" "$2/$1"; echo "linked $2/$1"; }
for s in orch-init orch-dispatch handoff; do
  link "$s" "$HOME/.claude/skills"
  [ -d "$HOME/.codex" ] && link "$s" "$HOME/.codex/skills"
done
