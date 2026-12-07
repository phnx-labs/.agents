#!/bin/sh
# main-branch-guard-shadow.sh <main-branch-guard.sh>: run the shell guard, whose
# answer is the only one used, beside the compiled main-branch-guard.c, and record
# both. The binary decides nothing until its log shows no wrong allow.
#
# State, in ~/.agents/.cache/state/hooks/main-branch-guard/ (mode 0700):
#   allow           the binary, built here by cc when older than its source
#   shadow.log      one line per call: <binary rc> <shell rc> <why it deferred>
#   wrong-allow.*   the payload of each call the binary allowed and the shell did not
guard=$1
src=${guard%.sh}.c
state=${AGENTS_REAL_HOME:-$HOME}/.agents/.cache/state/hooks/main-branch-guard
bin=$state/allow

if [ ! -x "$bin" ] || [ "$src" -nt "$bin" ]; then
  # Built in the background, at most once per source version; this call does not wait.
  if [ -f "$src" ] && { [ ! -f "$state/tried" ] || [ "$src" -nt "$state/tried" ]; }; then
    (
      umask 077
      mkdir -p "$state" && : > "$state/tried" || exit 0
      # Without the command line tools, macOS answers `cc` with an install dialog.
      [ "$(uname)" != Darwin ] || xcode-select -p || exit 0
      cc -std=c11 -D_DEFAULT_SOURCE -D_DARWIN_C_SOURCE -O2 -o "$bin.$$" "$src" && mv -f "$bin.$$" "$bin"
    ) </dev/null >/dev/null 2>&1 &
  fi
  exec sh "$guard"
fi

input=$(cat; printf .)
input=${input%.}
why=$(printf '%s' "$input" | "$bin" 2>/dev/null)
fast=$?
printf '%s' "$input" | sh "$guard"
rc=$?
{
  umask 077
  printf '%s %s %s\n' "$fast" "$rc" "$why" >> "$state/shadow.log"
  if [ "$fast" -eq 0 ] && [ "$rc" -ne 0 ]; then printf '%s' "$input" > "$state/wrong-allow.$$"; fi
} 2>/dev/null
exit "$rc"
