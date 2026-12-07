#!/bin/bash
# The shadow runner must never change the guard's answer, and the binary must never
# allow what the shell guard denies. Needs cc; without one only the fallback is tested.
set -u
DIR=$(cd "$(dirname "$0")" && pwd)
ENTRY="$DIR/../../../hooks/pre-tool-use/main-branch-guard.sh"
T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
export HOME="$T/home" AGENTS_NO_AUTO_WORKTREE=1 GIT_FACTS_TTL_SEC=0
unset AGENTS_REAL_HOME
mkdir -p "$HOME" "$T/plain"
git init -q -b main "$T/repo"
STATE="$HOME/.agents/.cache/state/hooks/main-branch-guard"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "  FAIL $1"; fi; }
logged() { for _ in $(seq 50); do [ "$(tail -1 "$STATE/shadow.log" 2>/dev/null)" = "$1" ] && return 0; sleep 0.1; done; return 1; }
run() { printf '{"tool_name":"Bash","cwd":"%s","tool_input":{"command":"%s"}}' "$1" "$2" | sh "$ENTRY" 2>"$T/err"; }

run "$T/repo" 'git add f'; rc=$?
check "first call, no binary yet: shell guard denies" '[ $rc -eq 2 ] && grep -q "PRIMARY working tree" "$T/err"'

if command -v cc >/dev/null 2>&1; then
  for _ in $(seq 100); do [ -x "$STATE/allow" ] && break; sleep 0.1; done
  check "binary built in the background" '[ -x "$STATE/allow" ]'
  run "$T/repo" 'git add f'; rc=$?
  check "with the binary: still denied, message kept" '[ $rc -eq 2 ] && grep -q "PRIMARY working tree" "$T/err"'
  check "logged as deferred" 'logged "3 2 git-primary"'
  run "$T/repo" 'ls -la | head -3'; rc=$?
  check "allowed by both" '[ $rc -eq 0 ] && logged "0 0 "'

  printf '#!/bin/sh\ncat >/dev/null\nexit 0\n' > "$STATE/allow"
  run "$T/repo" 'git add f'; rc=$?
  check "a binary that allows everything changes nothing" '[ $rc -eq 2 ]'
  check "and its payload is kept, private" 'logged "0 2 " && sleep 0.2 && [ -z "$(find "$STATE" -name "wrong-allow.*" -perm +077 2>/dev/null || find "$STATE" -name "wrong-allow.*" -perm /077)" ] && grep -q "git add f" "$STATE"/wrong-allow.*'
  printf '#!/bin/sh\nkill -SEGV $$\n' > "$STATE/allow"
  run "$T/repo" 'git add f'; rc=$?
  check "a crashing binary changes nothing" '[ $rc -eq 2 ]'

  printf '#!/bin/sh\nsleep 30\n' > "$STATE/allow"
  start=$(date +%s); out=$(run "$T/repo" 'git add f' 2>&1); rc=$?; took=$(( $(date +%s) - start ))
  check "a hanging binary delays nothing, even with the output captured (${took}s)" '[ $rc -eq 2 ] && [ $took -lt 4 ]'

  printf '#!/bin/sh\nexec yes\n' > "$STATE/allow"
  before=$(wc -l < "$STATE/shadow.log"); run "$T/repo" 'git add f'; rc=$?
  for _ in $(seq 50); do [ "$(wc -l < "$STATE/shadow.log")" -gt "$before" ] && break; sleep 0.1; done
  check "endless output is cut off" '[ $rc -eq 2 ] && [ "$(wc -l < "$STATE/shadow.log")" -gt "$before" ] && [ "$(wc -c < "$STATE/shadow.log")" -lt 2000 ]'

  mkdir -p "$T/slow"; printf '#!/bin/sh\necho x >> "%s/compilers"\nexec sleep 5\n' "$T" > "$T/slow/cc"; chmod +x "$T/slow/cc"
  rm -f "$STATE/allow" "$STATE/tried"
  for _ in 1 2 3 4 5; do PATH="$T/slow:$PATH" run "$T/repo" 'ls'; done
  check "a slow compiler is started once" '[ "$(wc -l < "$T/compilers")" -eq 1 ]'

  cc -std=c11 -D_DEFAULT_SOURCE -D_DARWIN_C_SOURCE -O2 -o "$T/allow" "$DIR/main-branch-guard.c"
  if ! python3 "$DIR/main-branch-guard-diff.py" "$T/allow" --count "${MBG_DIFF_COUNT:-300}" > "$T/diff" 2>&1; then cat "$T/diff"; fi
  check "no wrong allow on generated commands" 'tail -1 "$T/diff" | grep -qx "0 wrong allows"'
fi
echo "main-branch-guard-shadow: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
