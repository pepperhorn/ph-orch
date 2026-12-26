#!/usr/bin/env bash
# Update this ph-orch kit checkout from origin, then re-run install.sh if anything changed or if its last run failed.
#   ./update.sh          update now (prints what happened)
#   ./update.sh --auto   quiet, at most once per PH_ORCH_UPDATE_INTERVAL seconds (default 3600); the SessionStart hook runs this
# Only fast-forwards, and only when the checkout is on the default branch with no tracked local changes,
# so a dev checkout on a branch or with edits is left alone. Opt out on one machine with `.git/ph-orch-noupdate`,
# or turn off the automatic run with PH_ORCH_AUTOUPDATE=0. Log: ~/.cache/ph-orch/update.log
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
AUTO=0; [ "${1:-}" = "--auto" ] && AUTO=1
[ "$AUTO" = 1 ] && [ "${PH_ORCH_AUTOUPDATE:-1}" = 0 ] && exit 0
STATE="${XDG_CACHE_HOME:-$HOME/.cache}/ph-orch"
mkdir -p "$STATE" 2>/dev/null || exit 0
LOG="$STATE/update.log"; STAMP="$STATE/last-update-check"; RETRY="$STATE/install-failed"   # there until install.sh succeeds
(umask 077; : >> "$LOG") && chmod 600 "$LOG" || exit 1   # it holds the output of install.sh and git
log() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" >> "$LOG"; [ "$AUTO" = 1 ] || echo "$*"; }

if [ "$AUTO" = 1 ]; then
  now="$(date +%s)"; last="$(cat "$STAMP" 2>/dev/null || echo 0)"
  [ "$last" -le "$now" ] 2>/dev/null || last=0   # a stamp from the future (clock fix) or garbage is stale
  [ $((now - last)) -lt "${PH_ORCH_UPDATE_INTERVAL:-3600}" ] && exit 0
  echo "$now" > "$STAMP"
fi
# The lock fd is closed (9>&-) for every child, so a long-lived child (ssh ControlMaster, git gc) cannot hold it.
if command -v flock >/dev/null; then exec 9> "$STATE/update.lock"; flock -n 9 || { log "skip: another update is running"; exit 0; }; fi

cd "$KIT" || exit 1
[ -e "$(git rev-parse --git-dir 2>/dev/null)/ph-orch-noupdate" ] && { log "skip: .git/ph-orch-noupdate"; exit 0; }
main="$(git symbolic-ref --short -q refs/remotes/origin/HEAD 2>/dev/null)"; main="${main#origin/}"; main="${main:-main}"
branch="$(git symbolic-ref --short -q HEAD)"
[ "$branch" = "$main" ] || { log "skip: on branch ${branch:-detached}, not $main"; exit 0; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { log "skip: local changes"; exit 0; }

to=(); command -v timeout >/dev/null && to=(timeout 60)
export GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=15}"
before="$(git rev-parse HEAD)"
"${to[@]}" git fetch -q origin "$main" 2>> "$LOG" 9>&- </dev/null || { log "fail: git fetch origin $main"; exit 1; }
git -c gc.auto=0 merge -q --ff-only "origin/$main" 2>> "$LOG" 9>&- || { log "skip: local commits, can't fast-forward"; exit 0; }
after="$(git rev-parse HEAD)"
[ "$before" = "$after" ] && [ ! -e "$RETRY" ] && { log "up to date at ${after:0:7}"; exit 0; }
if [ "$before" = "$after" ]; then log "up to date at ${after:0:7}, but the last install failed, running it again"; else log "updated ${before:0:7}..${after:0:7}"; fi
: > "$RETRY"
if bash "$KIT/install.sh" >> "$LOG" 2>&1 9>&- </dev/null; then rm -f "$RETRY"; log "install.sh ok"; else log "install.sh reported problems and runs again next time, see $LOG"; exit 1; fi
