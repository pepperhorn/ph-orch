#!/usr/bin/env bash
# Run on the brain host. Mints a GBrain bearer token for one box, writes it to that box's ~/.config/ph-orch/gbrain.env
# (the token is never printed), then runs the kit's install.sh there, which registers the `gbrain` MCP server.
#   ./share-gbrain.sh user@host [name]      another box, over SSH
#   ./share-gbrain.sh --local [name]        this machine: the brain host uses the same HTTP client as every other box
# The server is GBRAIN_SHARED_URL. To move the brain, set it to the new URL and run this once per box.
# Revoke a box later with: gbrain auth revoke <name>
set -euo pipefail
target="${1:?usage: share-gbrain.sh user@host|--local [token-name]}"
if [ "$target" = --local ]; then host="$(hostname -s)"; else host="${target#*@}"; fi
name="${2:-ph-orch-$host}"
url="${GBRAIN_SHARED_URL:-https://make-1.piranha-bitterling.ts.net:8448/mcp}"
command -v gbrain >/dev/null || { echo "gbrain isn't installed here; run this on the brain host" >&2; exit 1; }
out="$(gbrain auth create "$name" --scopes read,write 2>/dev/null)" || { echo "'gbrain auth create $name' failed (is the name taken? revoke it or pass another)" >&2; exit 1; }
token="$(printf '%s\n' "$out" | grep -oE 'gbrain_[A-Za-z0-9_-]+' | head -1)" || true
[ -n "$token" ] || { echo "couldn't read a token from 'gbrain auth create'" >&2; exit 1; }
write='umask 077; mkdir -p ~/.config/ph-orch && cat > ~/.config/ph-orch/gbrain.env && chmod 600 ~/.config/ph-orch/gbrain.env'
env_lines() { printf 'GBRAIN_URL=%q\nGBRAIN_TOKEN=%q\n' "$url" "$token"; }
if [ "$target" = --local ]; then
  env_lines | bash -c "$write"
  echo "wrote token '$name' to ~/.config/ph-orch/gbrain.env"
  bash "$(dirname "$(readlink -f "$0")")/install.sh" 2>&1 | grep -i gbrain || true
else
  env_lines | ssh -o BatchMode=yes "$target" "$write"
  echo "wrote token '$name' to $target:~/.config/ph-orch/gbrain.env"
  ssh -o BatchMode=yes "$target" 'export PATH="$HOME/.local/bin:$HOME/.bun/bin:$HOME/.npm-global/bin:$PATH"; kit="$(dirname "$(readlink -f ~/.claude/skills/orch-init)")/.."; bash "$kit/install.sh" 2>&1' | grep -i gbrain || true
fi
