#!/usr/bin/env bash
# Symlink ph-orch skills into Claude Code, Codex and (if ~/.gemini exists) Gemini CLI, and the lead scripts into
# ~/.local/bin (or PH_ORCH_BIN_DIR). Register the hooks: SessionStart (orch-init offer / lead status), PreToolUse (lead
# guard), PostToolUse (lead post-check) and Stop (outstanding lead work); Gemini gets no hooks. Connect every harness to
# the shared GBrain server, and install the TokenEconomizer plugin for Claude and Codex (see below).
# Refuses to replace a real (non-symlink) file or directory; pass --backup to move it aside first.
set -euo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
BACKUP=0; [ "${1:-}" = "--backup" ] && BACKUP=1
fail=0
link() { # <path in the kit> <folder>
  local src="$KIT/$1" dest="$2/${1##*/}"
  [ -e "$src" ] || { echo "SKIP $dest: $src is missing from this kit checkout" >&2; fail=1; return 0; }
  mkdir -p "$2"
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    if [ "$BACKUP" = 1 ]; then
      mv "$dest" "$dest.bak.$(date +%Y%m%d%H%M%S)"; echo "backed up $dest"
    else
      echo "SKIP $dest: it isn't a symlink. Re-run with --backup to move it aside." >&2
      fail=1; return 0
    fi
  fi
  ln -sfn "$src" "$dest"; echo "linked $dest"
}
for s in orch-init orch-context orch-dispatch orch-swarm orch-spec orch-grill orch-sweep orch-review orch-deslop orch-fix handoff; do
  link "skills/$s" "$HOME/.claude/skills"
  link "skills/$s" "$HOME/.codex/skills"
  if [ -d "$HOME/.gemini" ]; then link "skills/$s" "$HOME/.gemini/skills"; fi
done
BIN="${PH_ORCH_BIN_DIR:-$HOME/.local/bin}"
for s in orch-ledger orch-merge orch-cleanup; do link "scripts/$s" "$BIN"; done
case ":$PATH:" in *":$BIN:"*) ;; *) echo "NOTE: $BIN isn't on PATH here. The lead calls orch-ledger, orch-merge and orch-cleanup by name, so add it to your shell profile." >&2 ;; esac

# Register the hooks (idempotent by exact command; appended last so existing Codex hook trust indices don't shift).
register() {
  local file="$1" event="$2" cmd="$3" timeout="$4"
  [ -f "$file" ] || echo '{}' > "$file"
  # Take over this hook from another ph-orch checkout on this machine (a second clone, or a deleted one this
  # installer recorded), so two clones don't run every hook twice. The last install wins. Ownership needs proof:
  # an absolute path that is a ph-orch checkout now, or one listed in $KITS. Anything else is left alone.
  # Codex trusts hooks by (group, handler) index, so the first stale entry in an unscoped group (no matcher) is
  # rewritten in place and later ones are removed only from the end, where nothing shifts; any others are reported
  # for manual cleanup. A stale entry in a matcher-scoped group is never reused, so the guard is never narrowed.
  local script="${cmd##*/hooks/}" other dir stale=() codex=false
  script="${script%\'}"
  case "$file" in */.codex/*) codex=true ;; esac
  while IFS= read -r other; do
    [ "$other" = "$cmd" ] && continue
    dir="${other#bash \'}"; dir="${dir%/hooks/$script\'}"
    [ "$other" = "bash '$dir/hooks/$script'" ] && [ "${dir#/}" != "$dir" ] || continue
    if [ -f "$dir/skills/orch-init/SKILL.md" ] || { [ ! -e "$dir" ] && grep -qxF "$dir" "$KITS" 2>/dev/null; }; then stale+=("$other"); fi
  done < <(jq -r --arg e "$event" '.hooks[$e][]?.hooks[]?.command // empty' "$file")
  if [ "${#stale[@]}" -gt 0 ]; then
    cp "$file" "$file.bak.$(date +%Y%m%d%H%M%S)"
    jq --arg e "$event" --arg c "$cmd" --argjson t "$timeout" --argjson codex "$codex" --args '
      def st: . as $x | $ARGS.positional | index($x) != null;
      def trim: if (.hooks[$e] | length) == 0 then .
        else .hooks[$e][-1].hooks as $h
          | if ($h | length) > 0 and ($h[-1].command | st) then
              (if ($h | length) == 1 then .hooks[$e] |= .[:-1] else .hooks[$e][-1].hooks |= .[:-1] end) | trim
            else . end end;
      (if ([.hooks[$e][]? | select((.matcher // "*") | IN("", "*")) | .hooks[]?.command] | index($c)) != null then .
       else ([.hooks[$e] | to_entries[] | select((.value.matcher // "*") | IN("", "*")) | .key as $g
              | .value.hooks | to_entries[] | select(.value.command | st) | [$g, .key]] | first) as $p
         | if $p then .hooks[$e][$p[0]].hooks[$p[1]] |= (.command = $c | .timeout = $t) else . end end)
      | if $codex then trim
        else .hooks[$e] |= map(if any(.hooks[]; .command | st) then (.hooks |= map(select(.command | st | not))) | select(.hooks | length > 0) else . end) end
    ' "${stale[@]}" < "$file" > "$file.tmp" && mv "$file.tmp" "$file" && echo "took over $event hook from another ph-orch checkout in $file"
    local left
    left="$(jq -r --arg e "$event" --args '.hooks[$e][]?.hooks[]?.command | select(. as $x | $ARGS.positional | index($x) != null)' "${stale[@]}" < "$file")"
    [ -z "$left" ] || printf 'NOTE %s: %s still has an old ph-orch hook (removing it would reset Codex trust for hooks after it): %s\n' "$file" "$event" "$left" >&2
  fi
  # Installed means present in an unscoped group; a copy under a matcher covers only some tools.
  if jq -e --arg e "$event" --arg c "$cmd" '[.hooks[$e][]? | select((.matcher // "*") | IN("", "*")) | .hooks[]?.command] | index($c)' "$file" >/dev/null; then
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
KITS="$HOME/.config/ph-orch/kits"   # every checkout that ran this installer, so a deleted one's hooks can be taken over
{ mkdir -p "${KITS%/*}" && { grep -qxF "$KIT" "$KITS" || echo "$KIT" >> "$KITS"; }; } 2>/dev/null \
  || echo "warning: couldn't record this checkout in $KITS; hooks of deleted checkouts won't be taken over" >&2
command -v jq >/dev/null || { echo "jq is required to register the hooks" >&2; exit 1; }
chmod +x "$KIT"/hooks/*.sh "$KIT/update.sh"
register_all "$HOME/.claude/settings.json"
# Claude routes failed tool calls to PostToolUseFailure, so lead-post needs that event too (Codex has no such event).
register "$HOME/.claude/settings.json" PostToolUseFailure "bash '$KIT/hooks/lead-post.sh'" 10
if [ -d "$HOME/.codex" ]; then
  register_all "$HOME/.codex/hooks.json"
  echo "Codex: approve the new ph-orch hooks when Codex asks you to trust them."
fi

# TokenEconomizer (microsoft/TokenEconomizer): per-repo micro-skills, tool pruning, and a failure-loop guard.
# Cloned to PH_ORCH_TE_DIR (default ~/TokenEconomizer) and installed as a Claude Code and Codex plugin from that clone.
# Optional: problems here print a warning and never fail the kit install. Skip it with PH_ORCH_TOKENECONOMIZER=0.
te_warn() { echo "TokenEconomizer: $*" >&2; }
install_tokeneconomizer() {
  local dir="${PH_ORCH_TE_DIR:-$HOME/TokenEconomizer}" url="https://github.com/microsoft/TokenEconomizer.git"
  local id="tokeneconomizer@tokeneconomizer" to=() before="" after=""
  command -v timeout >/dev/null && to=(timeout 120)
  python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2>/dev/null \
    || { te_warn "needs Python 3.10+ on PATH, skipped"; return 0; }
  if [ -d "$dir/.git" ]; then
    git -C "$dir" remote get-url origin 2>/dev/null | grep -qi 'microsoft/TokenEconomizer' \
      || { te_warn "$dir isn't a microsoft/TokenEconomizer clone, skipped"; return 0; }
    before="$(git -C "$dir" rev-parse HEAD)"
    GIT_TERMINAL_PROMPT=0 "${to[@]}" git -C "$dir" pull -q --ff-only </dev/null 2>/dev/null || te_warn "git pull in $dir failed, using the current checkout"
  elif [ -e "$dir" ]; then
    te_warn "$dir exists but isn't a git clone, skipped"; return 0
  else
    GIT_TERMINAL_PROMPT=0 "${to[@]}" git clone -q "$url" "$dir" </dev/null || { te_warn "git clone failed, skipped"; return 0; }
    echo "cloned TokenEconomizer to $dir"
  fi
  after="$(git -C "$dir" rev-parse HEAD)"
  if command -v claude >/dev/null; then
    claude plugin marketplace list 2>/dev/null | grep -q tokeneconomizer \
      || claude plugin marketplace add "$dir" </dev/null >/dev/null || te_warn "claude plugin marketplace add failed"
    if claude plugin list 2>/dev/null | grep -q "$id"; then
      echo "TokenEconomizer already installed for Claude"
    elif claude plugin install "$id" </dev/null >/dev/null; then
      echo "installed TokenEconomizer for Claude (run /tokeneconomizer:toolprune refresh-catalog once in a session)"
    else te_warn "claude plugin install failed"; fi
  fi
  if command -v codex >/dev/null; then
    codex plugin marketplace list 2>/dev/null | grep -q tokeneconomizer \
      || codex plugin marketplace add "$dir" </dev/null >/dev/null || te_warn "codex plugin marketplace add failed"
    # Codex copies the plugin into its cache, so it needs `plugin add` again after every pull.
    if [ "$before" = "$after" ] && codex plugin list 2>/dev/null | grep "$id" | grep -q installed; then
      echo "TokenEconomizer already installed for Codex"
    elif codex plugin add "$id" </dev/null >/dev/null; then
      echo "installed TokenEconomizer for Codex (approve its hooks when Codex asks)"
    else te_warn "codex plugin add failed"; fi
  fi
}
[ "${PH_ORCH_TOKENECONOMIZER:-1}" = 0 ] || install_tokeneconomizer

# Shared GBrain: one client everywhere, the HTTP MCP server named `gbrain`, on the brain host too (share-gbrain.sh writes
# the env file). Reads GBRAIN_URL and GBRAIN_TOKEN from ~/.config/ph-orch/gbrain.env (mode 600, never committed). No file:
# nothing to do. To move a box to another server or token, change that file and re-run this script: an entry named gbrain
# that differs is replaced. Nothing here prints the token, and the files and backups that hold it are mode 600.
gb_warn() { echo "GBrain: $*" >&2; }
backup() { local to; to="$1.bak.$(date +%Y%m%d%H%M%S)"; (umask 077; cp "$1" "$to"); }
put() { chmod 600 "$1" && mv -f "$1" "$(readlink -f "$2")"; }   # through a symlinked config, not over it

gbrain_claude() {
  local cfg="${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json" have=absent
  command -v claude >/dev/null || return 0
  if [ -f "$cfg" ]; then
    have="$(jq -r '.mcpServers.gbrain | if . == null then "absent" elif .type == "http" and .url == env.GBRAIN_URL
      and .headers.Authorization == "Bearer " + env.GBRAIN_TOKEN then "current" else "other" end' "$cfg" 2>/dev/null)" ||
      { gb_warn "can't read $cfg, skipped Claude"; return 0; }
  fi
  if [ "$have" = absent ] && claude mcp get gbrain </dev/null 2>/dev/null | grep -F "$GBRAIN_URL" >/dev/null; then have=current; fi
  [ "$have" != current ] || { echo "GBrain already connected for Claude"; return 0; }
  if [ "$have" = other ]; then
    claude mcp remove -s user gbrain </dev/null >/dev/null 2>&1 || { gb_warn "couldn't replace Claude's old gbrain entry; run 'claude mcp remove -s user gbrain' and re-run"; return 0; }
  fi
  if claude mcp add -s user -t http gbrain "$GBRAIN_URL" -H "Authorization: Bearer $GBRAIN_TOKEN" </dev/null >/dev/null 2>&1; then
    echo "connected Claude to GBrain at $GBRAIN_URL"
  else gb_warn "claude mcp add failed, so Claude has no user-scope gbrain server. Is there a 'gbrain' entry in another scope?"; fi
}

# The [mcp_servers.gbrain] table is rewritten in place: our two lines go under its header, and the old connection keys
# and header/env subtables go. Other keys and subtables stay, such as `enabled` and per-tool approvals.
gbrain_codex() {
  local cfg="$HOME/.codex/config.toml" new
  if ! command -v codex >/dev/null && [ ! -d "$HOME/.codex" ]; then return 0; fi
  mkdir -p "$HOME/.codex"; [ -e "$cfg" ] || (umask 077; : > "$cfg")
  new="$(umask 077; mktemp "$HOME/.codex/.gbrain.XXXXXX")"
  awk '
    function lines() { printf "url = \"%s\"\nhttp_headers = { Authorization = \"Bearer %s\" }\n", ENVIRON["GBRAIN_URL"], ENVIRON["GBRAIN_TOKEN"] }
    /^[ \t]*\[\[?[^]]+\]\]?[ \t]*(#.*)?$/ {
      h = $0; gsub(/[ \t"]/, "", h); sub(/#.*/, "", h); drop = 0
      ours = (h == "[mcp_servers.gbrain]")
      gone = (h ~ /^\[mcp_servers\.gbrain\.(http_headers|env_http_headers|env)\]$/)
      if (gone) next
      print; if (ours) { lines(); found = 1 }
      next
    }
    gone { next }
    /^[ \t]*(#.*)?$/ { drop = 0 }
    ours && /^[ \t]*[A-Za-z0-9_"-]+[ \t]*=/ {
      k = $0; sub(/=.*/, "", k); gsub(/[ \t"]/, "", k)
      drop = (k ~ /^(url|http_headers|env_http_headers|bearer_token_env_var|command|args|env|env_vars|cwd)$/)
    }
    ours && drop { next }
    { print }
    END { if (!found) { if (NR) print ""; print "[mcp_servers.gbrain]"; lines() } }
  ' "$cfg" > "$new" || { rm -f "$new"; gb_warn "can't read $cfg, skipped Codex"; return 0; }
  if cmp -s "$new" "$cfg"; then rm -f "$new"; echo "GBrain already configured for Codex"; return 0; fi
  # A gbrain entry in another TOML form would now be defined twice, and Codex wouldn't start.
  if python3 -c 'import tomllib' 2>/dev/null && ! python3 -c 'import sys, tomllib; tomllib.load(open(sys.argv[1], "rb"))' "$new" 2>/dev/null; then
    rm -f "$new"; gb_warn "$cfg defines gbrain in a form this script can't replace, or isn't valid TOML. Remove that entry and re-run"; return 0
  fi
  backup "$cfg"; put "$new" "$cfg"; echo "connected Codex to GBrain at $GBRAIN_URL"
}

gbrain_gemini() {
  local cfg="$HOME/.gemini/settings.json" new
  [ -d "$HOME/.gemini" ] || return 0
  [ -s "$cfg" ] || (umask 077; echo '{}' > "$cfg")
  new="$(umask 077; mktemp "$HOME/.gemini/.gbrain.XXXXXX")"
  jq '.mcpServers.gbrain |= (((. // {}) | del(.command, .args, .env, .cwd, .httpUrl))
    + {type:"http",url:env.GBRAIN_URL,headers:{Authorization:("Bearer " + env.GBRAIN_TOKEN)}})' "$cfg" > "$new" 2>/dev/null ||
    { rm -f "$new"; gb_warn "can't edit $cfg (comments in it?), skipped Gemini"; return 0; }
  if [ "$(jq -S . "$new")" = "$(jq -S . "$cfg")" ]; then rm -f "$new"; echo "GBrain already configured for Gemini"; return 0; fi
  backup "$cfg"; put "$new" "$cfg"; echo "connected Gemini to GBrain at $GBRAIN_URL"
}

install_gbrain_client() (   # a subshell, so the exported token reaches only the commands in here
  env_file="${PH_ORCH_GBRAIN_ENV:-$HOME/.config/ph-orch/gbrain.env}"; GBRAIN_URL="" GBRAIN_TOKEN=""
  [ -f "$env_file" ] || exit 0
  # shellcheck disable=SC1090
  . "$env_file"
  { [ -n "$GBRAIN_URL" ] && [ -n "$GBRAIN_TOKEN" ]; } || { gb_warn "$env_file needs GBRAIN_URL and GBRAIN_TOKEN, skipped"; exit 0; }
  case "$GBRAIN_URL$GBRAIN_TOKEN" in *[\"\\[:cntrl:][:space:]]*) gb_warn "$env_file has a quote, backslash or space in a value, skipped"; exit 0 ;; esac
  export GBRAIN_URL GBRAIN_TOKEN
  gbrain_claude; gbrain_codex; gbrain_gemini
)
install_gbrain_client

exit $fail
