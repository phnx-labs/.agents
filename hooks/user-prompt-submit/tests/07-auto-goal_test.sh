#!/usr/bin/env bash
# Tests for 07-auto-goal.py. The model call and the send are exercised live by hand
# (see the PR); these pin the hook's own contract: it prints nothing, returns at once,
# never starts a second goal in a session, and skips what it must skip.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$HERE/../07-auto-goal.py"
LIB="$HERE/../../lib"
pass=0; fail=0
ok() { pass=$((pass+1)); echo "  ok   $1"; }
bad() { fail=$((fail+1)); echo "  FAIL $1"; }

# The hook runs from a version home where lib/*.py sits beside it; mirror that layout.
stage() {
  local h="$1"
  mkdir -p "$h/hooks/user-prompt-submit" "$h/hooks/lib"
  cp "$HOOK" "$h/hooks/user-prompt-submit/"
  cp "$LIB"/model_call.py "$LIB"/session_record.py "$h/hooks/lib/"
}
run() { # home, payload, extra env...
  local h="$1" payload="$2"; shift 2
  env -u CLAUDE_CODE_OAUTH_TOKEN -u AUTO_GOAL_CHILD HOME="$h" CLAUDE_CODE_ENTRYPOINT=cli PATH="/usr/bin:/bin" "$@" \
    python3 "$h/hooks/user-prompt-submit/07-auto-goal.py" <<< "$payload" 2>&1
}
turn() { cat "$1/.agents/.cache/state/turns/$2.json" 2>/dev/null; }
wait_turn() { for _ in $(seq 1 50); do [[ -n "$(turn "$1" "$2")" ]] && return 0; sleep 0.1; done; return 1; }
markers() { ls "$1/.agents/.cache/state/hooks/system.auto-goal" 2>/dev/null | wc -l | tr -d ' '; }

echo "07-auto-goal"
TASK='Fix the flaky test in inject.test.ts and open a PR once CI is green'

# 1. A task prompt: no output, returns well inside the 5s timeout, and the detached
#    child records its outcome (here no auth, so "failed") without holding the hook.
h="$(mktemp -d)"; stage "$h"
start=$(date +%s%N)
out=$(run "$h" "{\"session_id\":\"s1\",\"prompt\":\"$TASK\",\"cwd\":\"$h\"}")
ms=$(( ($(date +%s%N) - start) / 1000000 ))
[[ -z "$out" ]] && ok "task prompt prints nothing" || bad "task prompt printed: ${out:0:200}"
(( ms < 1500 )) && ok "returns in ${ms} ms" || bad "took ${ms} ms"
wait_turn "$h" s1 && [[ "$(turn "$h" s1)" == *'"autoGoal"'* && "$(turn "$h" s1)" == *'"failed"'* ]] \
  && ok "child records the outcome in the turn record" || bad "turn record: $(turn "$h" s1)"
[[ "$(markers "$h")" == 0 ]] && ok "a failed classification leaves the session open" || bad "marker written on failure"
[[ "$(turn "$h" s1)" != *"flaky"* ]] && ok "no prompt text stored" || bad "prompt text in turn record"
rm -rf "$h"

# 2. The owner typed /goal: the session is marked, and a later task prompt starts nothing.
h="$(mktemp -d)"; stage "$h"
run "$h" '{"session_id":"s2","prompt":"/goal tests pass"}' >/dev/null
[[ "$(markers "$h")" == 1 ]] && ok "typed /goal marks the session" || bad "typed /goal not marked"
run "$h" "{\"session_id\":\"s2\",\"prompt\":\"$TASK\"}" >/dev/null; sleep 1
[[ -z "$(turn "$h" s2)" ]] && ok "no auto-goal after a typed /goal" || bad "auto-goal ran after typed /goal"
rm -rf "$h"

# 3. Skips: bare /goal, other slash commands, short prompts, headless Claude, the child.
h="$(mktemp -d)"; stage "$h"
run "$h" '{"session_id":"s3","prompt":"/goal"}' >/dev/null
run "$h" '{"session_id":"s3","prompt":"/model opus"}' >/dev/null
[[ "$(markers "$h")" == 0 ]] && ok "bare /goal and other commands mark nothing" || bad "slash command marked"
run "$h" '{"session_id":"s3","prompt":"fix it"}' >/dev/null
run "$h" "{\"session_id\":\"s3\",\"prompt\":\"$TASK\"}" CLAUDE_CODE_ENTRYPOINT=sdk-cli >/dev/null
run "$h" "{\"session_id\":\"s3\",\"prompt\":\"$TASK\"}" AUTO_GOAL_CHILD=1 >/dev/null
sleep 1
[[ -z "$(turn "$h" s3)" ]] && ok "short, headless and child prompts start nothing" || bad "skip path ran: $(turn "$h" s3)"
rm -rf "$h"

# 4. The goal text is model output typed into a terminal: control characters never survive.
out=$(python3 - "$HOOK" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("ag", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(repr(m.typeable("tests pass\x1b[2J and\nthe PR\x07 is\tmerged\x7f")))
PY
)
[[ "$out" == "'tests pass [2J and the PR is merged'" ]] && ok "control characters and newlines are stripped" || bad "condition not sanitized: $out"

# 5. /goal clear and /goal pause are not the owner setting a goal.
h="$(mktemp -d)"; stage "$h"
run "$h" '{"session_id":"s5","prompt":"/goal clear"}' >/dev/null
run "$h" '{"session_id":"s5","prompt":"/goal pause"}' >/dev/null
[[ "$(markers "$h")" == 0 ]] && ok "/goal clear and /goal pause mark nothing" || bad "/goal clear marked the session"
rm -rf "$h"

# 6. Bad input never fails the prompt.
h="$(mktemp -d)"; stage "$h"
out=$(run "$h" 'not json'; echo "exit=$?")
[[ "$out" == "exit=0" ]] && ok "malformed input exits 0 silently" || bad "malformed input: $out"
rm -rf "$h"

echo "  $pass passed, $fail failed"
(( fail == 0 ))
