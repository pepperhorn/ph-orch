#!/usr/bin/env bash
# Run on the brain host. Mints a GBrain bearer token for one box, writes it to that box's ~/.config/ph-orch/gbrain.env
# (the token is never printed), then runs the kit's install.sh there, which registers the `gbrain` MCP server.
#   ./share-gbrain.sh user@host [name]      another box, over SSH
#   ./share-gbrain.sh --local [name]        this machine: the brain host uses the same HTTP client as every other box
# The server is GBRAIN_SHARED_URL. To move the brain, set it to the new URL and run this once per box. The box's old env
# file is kept beside the new one. Exits nonzero if the box isn't connected at the end.
# Revoke a box later with: gbrain auth revoke <name>
set -euo pipefail
target="${1:?usage: share-gbrain.sh user@host|--local [token-name]}"
if [ "$target" = --local ]; then host="$(hostname -s)"; else host="${target#*@}"; fi
name="${2:-ph-orch-$host}"
url="${GBRAIN_SHARED_URL:-https://make-1.piranha-bitterling.ts.net:8448/mcp}"
[[ "$url" =~ ^https?://[A-Za-z0-9._~:/?\&=%+,@-]+$ ]] || { echo "GBRAIN_SHARED_URL isn't a plain http(s) address" >&2; exit 1; }
command -v gbrain >/dev/null || { echo "gbrain isn't installed here; run this on the brain host" >&2; exit 1; }
out="$(gbrain auth create "$name" --scopes read,write 2>/dev/null)" || { echo "'gbrain auth create $name' failed (is the name taken? revoke it or pass another)" >&2; exit 1; }
# The token is the one line that holds nothing else, with or without a "token:" label.
tokens="$(sed -nE 's/^[[:space:]]*([Tt]oken:[[:space:]]*)?(gbrain_[A-Za-z0-9_-]+)[[:space:]]*$/\2/p' <<< "$out")" &&
  all="$(grep -oE 'gbrain_[A-Za-z0-9_-]+' <<< "$out" | sort -u)" && [[ "$tokens" =~ ^gbrain_[A-Za-z0-9_-]+$ ]] && [ "$all" = "$tokens" ] ||
  { echo "couldn't tell the token in the output of 'gbrain auth create'; revoke it with 'gbrain auth revoke $name'. Nothing was changed on the box" >&2; exit 1; }

# Runs on the box, in any POSIX shell: the new file is private from the start, complete before it takes the name, and the
# old one is kept. The last line shows that all of it arrived.
write='set -eu; umask 077; dir="$HOME/.config/ph-orch"; file="$dir/gbrain.env"; mkdir -p "$dir"
new="$(mktemp "$dir/.gbrain.env.XXXXXX")"; trap "rm -f \"\$new\"" EXIT; cat > "$new"
[ "$(tail -n 1 "$new")" = "# end" ] || { echo "the settings arrived incomplete" >&2; exit 1; }
if [ -e "$file" ]; then old="$(mktemp "$file.bak.XXXXXX")"; cat "$file" > "$old"; file="$(readlink -f "$file")"; fi
mv -f "$new" "$file"'
run_there() { if [ "$target" = --local ]; then sh -c "$1"; else ssh -o BatchMode=yes "$target" "$1"; fi; }
printf 'GBRAIN_URL=%s\nGBRAIN_TOKEN=%s\n# end\n' "$url" "$tokens" | run_there "$write" ||
  { echo "couldn't write the settings; revoke the unused token with 'gbrain auth revoke $name'" >&2; exit 1; }
echo "wrote token '$name' to ~/.config/ph-orch/gbrain.env ($target)"

if [ "$target" = --local ]; then install="$(printf 'bash %q' "$(dirname "$(readlink -f "$0")")/install.sh")"
else install='export PATH="$HOME/.local/bin:$HOME/.bun/bin:$HOME/.npm-global/bin:$PATH"; skill="$(readlink -f ~/.claude/skills/orch-init)" && bash "$(dirname "$skill")/../install.sh"'; fi
rc=0; log="$(run_there "$install 2>&1")" || rc=$?
if [ "$rc" = 0 ]; then grep -i gbrain <<< "$log" || true
else printf '%s\n' "$log" >&2; echo "install.sh failed ($rc). The new settings are in place, so fix the cause and run install.sh there again" >&2; exit 1; fi
