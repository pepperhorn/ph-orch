#!/usr/bin/env bash
# Run on a machine whose `gbrain` CLI uses the shared server's database. Mints a GBrain bearer token for one box, writes it to
# that box's ~/.config/ph-orch/gbrain.env (or PH_ORCH_GBRAIN_ENV, if set there; the token is never printed), then runs the kit's
# install.sh there, which registers the `gbrain` MCP server.
#   ./share-gbrain.sh user@host [name]      another box, over SSH
#   ./share-gbrain.sh --local [name]        this machine, which uses the same HTTP client as every other box
# The server is GBRAIN_SHARED_URL, reachable only on the tailnet. To move the brain, set it to the new URL and run this once per
# box. The box's old env file is kept beside the new one. Exits nonzero if the box isn't connected at the end.
# Revoke a box later with: gbrain auth revoke <name>
set -euo pipefail
target="${1:?usage: share-gbrain.sh user@host|--local [token-name]}"
if [ "$target" = --local ]; then host="$(hostname -s)"; else host="${target#*@}"; fi
name="${2:-ph-orch-$host}"
url="${GBRAIN_SHARED_URL:-https://gbrain.piranha-bitterling.ts.net/mcp}"
[[ "$url" =~ ^https?://[A-Za-z0-9._~:/%+,-]+$ ]] || { echo "GBRAIN_SHARED_URL has to be a plain http(s) address, without a user name, password or query" >&2; exit 1; }
command -v gbrain >/dev/null || { echo "gbrain isn't installed here; run this on a machine whose gbrain CLI uses the shared server's database" >&2; exit 1; }
out="$(gbrain auth create "$name" --scopes read,write 2>/dev/null)" || { echo "'gbrain auth create $name' failed (is the name taken? revoke it or pass another)" >&2; exit 1; }
# The token is the one line that holds nothing else, with or without a "token:" label.
tokens="$(sed -nE 's/^[[:space:]]*([Tt]oken:[[:space:]]*)?(gbrain_[A-Za-z0-9_-]+)[[:space:]]*$/\2/p' <<< "$out")" &&
  all="$(grep -oE 'gbrain_[A-Za-z0-9_-]+' <<< "$out" | sort -u)" && [[ "$tokens" =~ ^gbrain_[A-Za-z0-9_-]+$ ]] && [ "$all" = "$tokens" ] ||
  { echo "couldn't tell the token in the output of 'gbrain auth create'; revoke it with 'gbrain auth revoke $name'. Nothing was changed on the box" >&2; exit 1; }

# Runs on the box, in any POSIX shell. The new file is private from the start, complete before it takes the name, and made
# in the folder it ends up in, where a link points. The old one is kept. The last line shows that all of it arrived. Then
# install.sh gets the path that was just written.
there='set -eu; mask="$(umask)"; umask 077
file="${PH_ORCH_GBRAIN_ENV:-$HOME/.config/ph-orch/gbrain.env}"; dir="$(dirname "$file")"; mkdir -p "$dir"
file="$(readlink -f "$file")"; dir="$(dirname "$file")"
new="$(mktemp "$dir/.gbrain.env.XXXXXX")"; trap "rm -f \"\$new\"" EXIT; cat > "$new"
last="$(tail -n 1 "$new")"; [ "$last" = "# end" ] || { echo "the settings arrived incomplete" >&2; exit 1; }
if [ -e "$file" ]; then old="$(mktemp "$file.bak.XXXXXX")"; cat "$file" > "$old"; fi
mv -f "$new" "$file"; echo "# published"
umask "$mask"; export PH_ORCH_GBRAIN_ENV="$file"
'
if [ "$target" = --local ]; then there+="$(printf 'bash %q' "$(dirname "$(readlink -f "$0")")/install.sh")"
else there+='export PATH="$HOME/.local/bin:$HOME/.bun/bin:$HOME/.npm-global/bin:$PATH"; skill="$(readlink -f ~/.claude/skills/orch-init)"; bash "$(dirname "$skill")/../install.sh"'; fi
run_there() { if [ "$target" = --local ]; then sh -c "$1"; else ssh -o BatchMode=yes "$target" "$1"; fi; }
rc=0; log="$(printf 'GBRAIN_URL=%s\nGBRAIN_TOKEN=%s\n# end\n' "$url" "$tokens" | run_there "$there </dev/null 2>&1")" || rc=$?
if ! grep -qx '# published' <<< "$log"; then
  echo "couldn't write the settings ($rc); revoke the unused token with 'gbrain auth revoke $name'" >&2; exit 1
fi
echo "wrote token '$name' to $target"
if [ "$rc" = 0 ]; then grep -i gbrain <<< "$log" || true
else printf '%s\n' "$log" >&2; echo "install.sh failed ($rc). The new settings are in place, so fix the cause and run install.sh there again" >&2; exit 1; fi
