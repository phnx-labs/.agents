#!/usr/bin/env bash
# Tests for 05-session-start-autosync.sh. `agents` is a PATH stub, HOME is a
# sandbox, and PATH has no `setsid`, as on a stock Mac.
HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../05-session-start-autosync.sh"
SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
STATE="$SANDBOX/.agents/.cache/state"
fail=0
check() { if eval "$2"; then echo "ok   - $1"; else echo "FAIL - $1"; fail=1; fi; }

mkdir -p "$SANDBOX/bin" "$SANDBOX/project/.agents/plugins"
for c in bash cat date dirname mkdir rmdir find rm sleep ps tr; do ln -s "$(command -v "$c")" "$SANDBOX/bin/$c"; done
cat > "$SANDBOX/bin/agents" <<'STUB'
#!/usr/bin/env bash
sleep 1
echo "$*" >> "$HOME/calls"
pwd -P > "$HOME/cwd"
ps -o pgid= -p $$ | tr -d ' ' > "$HOME/pgid"
echo "sync output"
exit "$(cat "$HOME/rc")"
STUB
chmod +x "$SANDBOX/bin/agents"

run_hook() { (cd "$SANDBOX/project" && echo '{}' | env -i HOME="$SANDBOX" PATH="$SANDBOX/bin" bash "$HOOK"); }
calls() { cat "$SANDBOX/calls" 2>/dev/null | wc -l | tr -d ' '; }
wait_for() { local i; for i in $(seq 1 50); do eval "$1" && return 0; sleep 0.1; done; return 1; }

check "setsid is absent from the test PATH" '! PATH="$SANDBOX/bin" command -v setsid >/dev/null'

echo 3 > "$SANDBOX/rc"
out="$(run_hook)"
check "returns before the sync finishes" '[ "$(calls)" = 0 ]'
check "first run says nothing" '[ -z "$out" ]'
check "a failed sync is recorded" 'wait_for "[ -s \"$STATE/last-autosync.failed\" ]"'
check "the sync was really called" '[ "$(cat "$SANDBOX/calls")" = "sync --yes" ]'
check "it runs from home, not the session's project" '[ "$(cat "$SANDBOX/cwd")" = "$(cd "$SANDBOX" && pwd -P)" ]'
check "its output is logged" 'grep -q "sync output" "$STATE/last-autosync.log"'
check "it ran in its own process group" '[ -s "$SANDBOX/pgid" ] && [ "$(cat "$SANDBOX/pgid")" != "$(ps -o pgid= -p $$ | tr -d " ")" ]'
sleep 0.3
left=$(( $(cat "$STATE/last-autosync") + 14400 - $(date +%s) ))
check "a failure retries in about 15 minutes" '[ "$left" -gt 850 ] && [ "$left" -le 900 ]'

out="$(run_hook)"
check "the next session names the failure" 'printf "%s" "$out" | grep -q "on this machine failed: exit 3"'
sleep 1.3
check "and does not retry early" '[ "$(calls)" = 1 ]'

echo 0 > "$SANDBOX/rc"; echo 0 > "$STATE/last-autosync"
run_hook >/dev/null
check "a successful sync clears the failure" 'wait_for "[ ! -e \"$STATE/last-autosync.failed\" ]"'
out="$(run_hook)"
check "then it is silent" '[ -z "$out" ]'
sleep 1.3
check "and throttled for the full interval" '[ "$(calls)" = 2 ]'

echo 0 > "$STATE/last-autosync"; : > "$SANDBOX/calls"
for _ in 1 2 3 4 5 6 7 8; do run_hook >/dev/null & done; wait
sleep 1.5
check "eight sessions at once start one sync" '[ "$(calls)" = 1 ]'

echo 0 > "$STATE/last-autosync"; mkdir "$STATE/last-autosync.lock"; touch -t 202001010000 "$STATE/last-autosync.lock"
run_hook >/dev/null
check "a lock left by a killed hook is cleared" '[ ! -e "$STATE/last-autosync.lock" ]'
run_hook >/dev/null
check "and the next session syncs" 'wait_for "[ \"\$(calls)\" = 2 ]"'

exit "$fail"
