#!/usr/bin/env bash
# Symlink ph-orch skills into Claude Code, Codex and (if ~/.gemini exists) Gemini CLI, and the lead scripts into
# ~/.local/bin (or PH_ORCH_BIN_DIR). Register the hooks: SessionStart (orch-init offer / lead status), PreToolUse (lead
# guard), PostToolUse (lead post-check) and Stop (outstanding lead work); Gemini gets no hooks. Connect every harness to
# the shared GBrain server, and install the TokenEconomizer plugin for Claude and Codex (see below).
# Refuses to replace a real (non-symlink) file or directory; pass --backup to move it aside first.
set -euo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
# While this file is missing or names another commit, update.sh runs this script again. So it goes now, and is written at
# the end if everything worked. It is per checkout, because two of them can share this home directory.
# update.sh names it the same way, and that folder holds nothing else. Without a name for this checkout, an older record
# couldn't be withdrawn if this run failed, so nothing is touched.
ID="$(cd "$KIT" && pwd -P | sha256sum)" && ID="${ID%% *}" && [[ "$ID" =~ ^[0-9a-f]{64}$ ]] ||
  { echo "install.sh: sha256sum gave no usable hash of this checkout's path, so nothing was installed or changed. Fix that and run it again" >&2; exit 1; }
RECORD="$HOME/.config/ph-orch/installed/$ID"; rm -f "$RECORD"
REV="$(git -C "$KIT" rev-parse HEAD 2>/dev/null)" && [[ "$REV" =~ ^[0-9a-f]{40}$ ]] || REV=""
BACKUP=0; [ "${1:-}" = "--backup" ] && BACKUP=1
fail=0
# spare <path> → a name for its backup that nothing has yet
spare() { local base n=1 to; base="$1.bak.$(date +%Y%m%d%H%M%S)"; to="$base"; while [ -e "$to" ] || [ -L "$to" ]; do to="$base.$n"; n=$((n + 1)); done; printf '%s' "$to"; }
link() { # <path in the kit> <folder>
  local src="$KIT/$1" dest="$2/${1##*/}"
  [ -e "$src" ] || { echo "SKIP $dest: $src is missing from this kit checkout" >&2; fail=1; return 0; }
  mkdir -p "$2"
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    if [ "$BACKUP" = 1 ]; then
      mv "$dest" "$(spare "$dest")"; echo "backed up $dest"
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
for s in orch-ledger orch-gate orch-merge orch-cleanup orch-runners; do link "scripts/$s" "$BIN"; done
case ":$PATH:" in *":$BIN:"*) ;; *) echo "NOTE: $BIN isn't on PATH here. The lead calls orch-ledger, orch-gate, orch-merge, orch-cleanup and orch-runners by name, so add it to your shell profile." >&2 ;; esac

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
    cp -p "$file" "$(spare "$file")"; cp -p "$file" "$file.tmp"   # the copy keeps the file's mode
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
  cp -p "$file" "$(spare "$file")"; cp -p "$file" "$file.tmp"   # the copy keeps the file's mode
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
# te_cli <claude|codex> <args>: a plugin call can hang, so it gets 30 seconds where `timeout` exists. Returns 124 if it ran out.
te_cli() {
  local rc=0
  if command -v timeout >/dev/null; then timeout -k 5 30 "$@" </dev/null || rc=$?; else "$@" </dev/null || rc=$?; fi
  [ "$rc" != 137 ] || rc=124   # it ignored TERM and was killed
  return "$rc"
}
install_tokeneconomizer() {
  local dir="${PH_ORCH_TE_DIR:-$HOME/TokenEconomizer}" url="https://github.com/microsoft/TokenEconomizer.git"
  local id="tokeneconomizer@tokeneconomizer" to=() before="" after="" list="" rc=0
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
    rc=0; list="$(te_cli claude plugin marketplace list 2>/dev/null)" || rc=$?
    if [ "$rc" = 124 ]; then te_warn "claude plugin marketplace list timed out, so no marketplace was added"
    elif ! grep -q tokeneconomizer <<< "$list"; then
      te_cli claude plugin marketplace add "$dir" >/dev/null || te_warn "claude plugin marketplace add failed or timed out"
    fi
    rc=0; list="$(te_cli claude plugin list 2>/dev/null)" || rc=$?
    if [ "$rc" = 124 ]; then te_warn "claude plugin list timed out, so the plugin was left as it is"
    elif grep -q "$id" <<< "$list"; then
      echo "TokenEconomizer already installed for Claude"
    elif te_cli claude plugin install "$id" >/dev/null; then
      echo "installed TokenEconomizer for Claude (run /tokeneconomizer:toolprune refresh-catalog once in a session)"
    else te_warn "claude plugin install failed or timed out"; fi
  fi
  if command -v codex >/dev/null; then
    rc=0; list="$(te_cli codex plugin marketplace list 2>/dev/null)" || rc=$?
    if [ "$rc" = 124 ]; then te_warn "codex plugin marketplace list timed out, so no marketplace was added"
    elif ! grep -q tokeneconomizer <<< "$list"; then
      te_cli codex plugin marketplace add "$dir" >/dev/null || te_warn "codex plugin marketplace add failed or timed out"
    fi
    # Codex copies the plugin into its cache, so it needs `plugin add` again after every pull, whatever the list says.
    rc=0; list=""; [ "$before" != "$after" ] || list="$(te_cli codex plugin list 2>/dev/null)" || rc=$?
    if [ "$rc" = 124 ]; then te_warn "codex plugin list timed out, so the plugin was left as it is"
    elif grep "$id" <<< "$list" | grep -q installed; then
      echo "TokenEconomizer already installed for Codex"
    elif te_cli codex plugin add "$id" >/dev/null; then
      echo "installed TokenEconomizer for Codex (approve its hooks when Codex asks)"
    else te_warn "codex plugin add failed or timed out. To finish, run: codex plugin add $id"; fi
  fi
}
[ "${PH_ORCH_TOKENECONOMIZER:-1}" = 0 ] || install_tokeneconomizer

# Shared GBrain: one client everywhere, the HTTP MCP server named `gbrain`, on the brain host too (share-gbrain.sh writes
# the env file). ~/.config/ph-orch/gbrain.env holds GBRAIN_URL and GBRAIN_TOKEN (mode 600, never committed). No file:
# nothing to do. To move a box to another server or token, change that file and re-run this script.
install_gbrain_client() {
  local env_file="${PH_ORCH_GBRAIN_ENV:-$HOME/.config/ph-orch/gbrain.env}"
  [ -e "$env_file" ] || [ -L "$env_file" ] || return 0
  command -v python3 >/dev/null || { echo "GBrain: python3 is needed to connect the harnesses, skipped" >&2; return 1; }
  python3 -I "$KIT/scripts/gbrain-client.py" "$env_file"
}
install_gbrain_client || fail=1

[ "$fail" = 1 ] || [ ! -e "$KIT/.git" ] || { [ -n "$REV" ] && mkdir -p "${RECORD%/*}" && echo "$REV" > "$RECORD"; } 2>/dev/null ||
  echo "warning: couldn't record that this commit is installed, so update.sh will run this again" >&2

exit $fail
