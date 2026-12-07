#!/bin/sh
# main-branch-guard-shadow.sh <main-branch-guard.sh>: answer with the shell guard, then
# let the compiled main-branch-guard.c judge the same payload and record both.
# The answer never waits for the binary: it is a file any agent can replace, and a hook
# that outlives its timeout is ignored by the harness, which would allow the call.
#
# State, in ~/.agents/.cache/state/hooks/main-branch-guard/ (mode 0700):
#   allow           the binary, built here by cc when older than its source
#   shadow.log      one line per call: <binary rc> <shell rc> <why it deferred>
#   wrong-allow.*   payloads the binary allowed and the shell did not, at most 20
guard=$1
src=${guard%.sh}.c
state=${AGENTS_REAL_HOME:-$HOME}/.agents/.cache/state/hooks/main-branch-guard
bin=$state/allow

if [ ! -x "$bin" ] || [ "$src" -nt "$bin" ]; then
  if [ -f "$src" ] && { [ ! -f "$state/tried" ] || [ "$src" -nt "$state/tried" ]; }; then
    (
      umask 077
      mkdir -p "$state" || exit 0
      # One compiler at a time; a lock left by a killed build expires.
      find "$state/building" -prune -mmin +5 -exec rmdir {} \;
      mkdir "$state/building" || exit 0
      # Without the command line tools, macOS answers `cc` with an install dialog.
      if [ "$(uname)" != Darwin ] || xcode-select -p; then
        cc -std=c11 -D_DEFAULT_SOURCE -D_DARWIN_C_SOURCE -O2 -o "$bin.$$" "$src" && mv -f "$bin.$$" "$bin"
      fi
      : > "$state/tried"
      rmdir "$state/building"
    ) </dev/null >/dev/null 2>&1 &
  fi
  exec sh "$guard"
fi

input=$(cat; printf .)
input=${input%.}
printf '%s' "$input" | sh "$guard"
rc=$?
(
  umask 077
  # "<reason>\n=<rc>", cut short so a replaced binary cannot fill memory.
  out=$({ printf '%s' "$input" | "$bin"; printf '=%s' "$?"; } | head -c 80)
  fast=${out##*=}
  why=${out%%=*}
  if [ "$(wc -c < "$state/shadow.log")" -gt 1000000 ]; then mv -f "$state/shadow.log" "$state/shadow.log.1"; fi
  printf '%s %s %s\n' "$fast" "$rc" "${why%?}" >> "$state/shadow.log"
  if [ "$fast" = 0 ] && [ "$rc" -ne 0 ]; then
    set -- "$state"/wrong-allow.*
    if [ $# -lt 20 ]; then printf '%s' "$input" > "$state/wrong-allow.$$"; fi
  fi
) </dev/null >/dev/null 2>&1 &
exit "$rc"
