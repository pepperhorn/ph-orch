#!/usr/bin/env bash
# Run on the brain host (make-1). Mints a GBrain bearer token for one box, writes it to that box's
# ~/.config/ph-orch/gbrain.env over SSH (the token is never printed), then re-runs the kit's install.sh there.
#   ./share-gbrain.sh t3box@100.91.168.52 [name]
# Revoke a box later with: gbrain auth revoke <name>
set -euo pipefail
target="${1:?usage: share-gbrain.sh user@host [token-name]}"
name="${2:-ph-orch-${target#*@}}"
url="${GBRAIN_SHARED_URL:-https://make-1.piranha-bitterling.ts.net:8448/mcp}"
command -v gbrain >/dev/null || { echo "gbrain isn't installed here; run this on the brain host" >&2; exit 1; }
out="$(gbrain auth create "$name" --scopes read,write 2>/dev/null)"
token="$(printf '%s\n' "$out" | grep -oE 'gbrain_[A-Za-z0-9_-]+' | head -1)"
[ -n "$token" ] || { echo "couldn't read a token from 'gbrain auth create'" >&2; exit 1; }
printf 'GBRAIN_URL=%q\nGBRAIN_TOKEN=%q\n' "$url" "$token" | ssh -o BatchMode=yes "$target" \
  'umask 077; mkdir -p ~/.config/ph-orch && cat > ~/.config/ph-orch/gbrain.env && chmod 600 ~/.config/ph-orch/gbrain.env'
echo "wrote token '$name' to $target:~/.config/ph-orch/gbrain.env"
ssh -o BatchMode=yes "$target" 'export PATH="$HOME/.local/bin:$HOME/.bun/bin:$HOME/.npm-global/bin:$PATH"; kit="$(dirname "$(readlink -f ~/.claude/skills/orch-init)")/.."; bash "$kit/install.sh"' | grep -i gbrain || true
