#!/usr/bin/env bash
# SessionStart hook: make this machine current (config repos + secrets + sessions
# -> reconcile) so nobody has to type `agents sync`. Part of epic #363.
#
# Three properties keep this safe to run on EVERY session start for every agent:
#   1. THROTTLED    — at most once per AGENTS_AUTOSYNC_INTERVAL (default 4h). The
#                     stamp is claimed under a lock before the sync runs, so
#                     sessions opened together start one sync between them; a
#                     failed sync retries after 15 min.
#   2. NON-BLOCKING — the sync runs in its own process group (`set -m`) with HUP
#                     ignored. Not `setsid`: macOS does not ship it.
#   3. VISIBLE      — output goes to last-autosync.log, and a failed sync is named
#                     on stdout at each session start until one succeeds.
#
# Stdout is otherwise empty, because it is injected into the model context.
#
# Opt out per-machine with: export AGENTS_NO_AUTOSYNC=1
set -euo pipefail

# Drain stdin (the SessionStart payload) so the agent isn't left writing to a
# closed pipe; we don't need its contents.
cat >/dev/null 2>&1 || true

[ -n "${AGENTS_NO_AUTOSYNC:-}" ] && exit 0
command -v agents >/dev/null 2>&1 || exit 0

interval="${AGENTS_AUTOSYNC_INTERVAL:-14400}"   # seconds; default 4h
stamp="${HOME}/.agents/.cache/state/last-autosync"
failed="${stamp}.failed"
log="${stamp}.log"
now="$(date +%s)"

if [ -s "$failed" ]; then
  printf 'The last automatic config sync (`agents sync`) on this machine failed: %s. Log: %s\n' "$(cat "$failed")" "$log"
fi

due() {
  local last
  last="$(cat "$stamp" 2>/dev/null || echo 0)"
  case "$last" in (''|*[!0-9]*) last=0 ;; esac
  [ $(( now - last )) -ge "$interval" ]
}
due || exit 0

mkdir -p "$(dirname "$stamp")"
lock="${stamp}.lock"
if ! mkdir "$lock" 2>/dev/null; then
  # Held for milliseconds, so an old one belongs to a hook that was killed.
  find "$lock" -maxdepth 0 -mmin +1 -exec rmdir {} + 2>/dev/null || true
  exit 0
fi
# Another session may have claimed the stamp between the check and the lock.
if ! due; then rmdir "$lock"; exit 0; fi
printf '%s' "$now" > "$stamp"
rmdir "$lock"

set -m
(
  trap '' HUP
  rc=0
  # From a project folder, sync copies that project's plugins into every agent.
  { cd "$HOME" && agents sync --yes; } || rc=$?
  if [ "$rc" -eq 0 ]; then
    rm -f "$failed"
  else
    printf 'exit %s at %s' "$rc" "$(date '+%Y-%m-%d %H:%M')" > "$failed"
    printf '%s' "$(( $(date +%s) - interval + 900 ))" > "$stamp"
  fi
) </dev/null >"$log" 2>&1 &

exit 0
