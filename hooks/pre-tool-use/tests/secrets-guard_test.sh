#!/usr/bin/env bash
# Tests for secrets-guard.sh — the PreToolUse guard against the
# secret-materializing one-liners (RUSH-2774): plaintext bundle export,
# bundle-key get, and the non-TTY view --reveal --plaintext escape. Covers BOTH
# spellings during the standalone-CLI transition (PHNX-3989): the embedded
# `agents secrets <verb>` and the extracted standalone `secrets <verb>`.
#
# Hermetic: every case builds its own JSON payload and feeds it to the guard
# over stdin; the "fail closed" case runs the guard with a sandboxed PATH that
# has no jq/node/python on it.

HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../secrets-guard.sh"
SH_BIN="$(command -v sh)"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

pass=0; fail=0

json_escape() {
  python3 -c 'import json, sys; print(json.dumps(sys.argv[1])[1:-1])' "$1"
}

run_guard() {
  local cmdstr="$1" path_override="${2:-}"
  local json esc_cmd errfile
  esc_cmd=$(json_escape "$cmdstr")
  # KEY_STYLE=camel emits a Grok-shaped payload (toolName/toolInput); default
  # snake_case is byte-identical to before.
  if [ "${KEY_STYLE:-snake}" = camel ]; then
    json=$(printf '{"toolName":"Bash","toolInput":{"command":"%s"}}' "$esc_cmd")
  else
    json=$(printf '{"tool_input":{"command":"%s"}}' "$esc_cmd")
  fi
  errfile="$SANDBOX/err.$$.$RANDOM"
  if [ -n "$path_override" ]; then
    OUT=$(printf '%s' "$json" | PATH="$path_override" "$SH_BIN" "$HOOK" 2>"$errfile")
  else
    OUT=$(printf '%s' "$json" | "$SH_BIN" "$HOOK" 2>"$errfile")
  fi
  RC=$?
  ERR=$(cat "$errfile")
  rm -f "$errfile"
}

check_deny() { # name, command-string, expected-stderr-substring
  run_guard "$2"
  if [ "$RC" -ne 2 ]; then
    echo "FAIL - $1: expected rc=2, got rc=$RC"; fail=$((fail+1)); return
  fi
  if [ -z "$ERR" ]; then
    echo "FAIL - $1: rc=2 but stderr is empty (no reason given)"; fail=$((fail+1)); return
  fi
  if [ -n "${3:-}" ] && [ "${ERR#*"$3"}" = "$ERR" ]; then
    echo "FAIL - $1: stderr missing [$3], got: $ERR"; fail=$((fail+1)); return
  fi
  echo "ok   - $1"; pass=$((pass+1))
}

check_allow() { # name, command-string
  run_guard "$2"
  if [ "$RC" -ne 0 ]; then
    echo "FAIL - $1: expected rc=0, got rc=$RC (stderr: $ERR)"; fail=$((fail+1)); return
  fi
  if [ -n "$OUT" ]; then
    echo "FAIL - $1: expected empty stdout (PreToolUse stdout pollutes the prompt), got: $OUT"; fail=$((fail+1)); return
  fi
  echo "ok   - $1"; pass=$((pass+1))
}

echo "secrets-guard"

export AGENTS_DISABLE_FRICTION_LOG=1

# --- denies: the exfiltration one-liners ------------------------------------
check_deny "eval-export idiom (the canonical exfil line)" \
  'eval "$(agents secrets export hetzner.com --plaintext 2>/dev/null)"; crabbox list' \
  "secrets.export-plaintext"
check_deny "bare plaintext export" \
  "agents secrets export npmjs.com --plaintext" \
  "secrets.export-plaintext"
check_deny "plaintext export piped to grep/cut" \
  "agents secrets export npmjs.com --plaintext | grep NPM_TOKEN | cut -d= -f2-" \
  "secrets.export-plaintext"
check_deny "sh -c wrapped export" \
  'sh -c "agents secrets export prod --plaintext"' \
  "secrets.export-plaintext"
check_deny "ag alias" \
  "ag secrets export prod --plaintext" \
  "secrets.export-plaintext"
check_deny "bundle-key get" \
  "agents secrets get npmjs.com NPM_TOKEN" \
  "secrets.get-bundle-key"
check_deny "bundle-key get in a capture" \
  'TOKEN="$(agents secrets get npmjs.com NPM_TOKEN)"' \
  "secrets.get-bundle-key"
# The capture reader removes quoted text, which joins the word; the line skip must not
# drop it. The first line carries the word the payload fast path looks for.
check_deny "a word joined by removing quoted text" \
  "echo secrets
TOKEN=\$(sec'x'rets get npmjs.com NPM_TOKEN)" \
  "secrets.get-bundle-key"
check_deny "a quoted command word in a capture" \
  "TOKEN=\$(ag 'secrets' get npmjs.com NPM_TOKEN)" \
  "secrets.get-bundle-key"
check_deny "a capture as the bundle name" \
  'agents secrets get $(cat name) NPM_TOKEN' \
  "secrets.get-bundle-key"
# A `)` can end the arguments only in a segment that holds a real capture.
check_deny "a name ending in ) with a capture after it" \
  'agents secrets get "b)" NPM_TOKEN $()' \
  "secrets.get-bundle-key"
check_deny "a flag value ending in ) with a quoted opener after it" \
  "agents secrets get -x b) NPM_TOKEN '\$('" \
  "secrets.get-bundle-key"
check_deny "a quoted opener before the command" \
  "A='\$(' agents secrets get \"b)\" NPM_TOKEN" \
  "secrets.get-bundle-key"
check_deny "a blank capture after it" \
  'agents secrets get "b)" NPM_TOKEN $( )' \
  "secrets.get-bundle-key"
check_deny "an outer call around a capture" \
  'agents secrets get npmjs.com "$(echo secrets NPM_TOKEN)"' \
  "secrets.get-bundle-key"
check_deny "view reveal plaintext escape" \
  "agents secrets view r2.backups --reveal --plaintext" \
  "secrets.view-reveal-plaintext"
# The #336 review's bypass repros: a plainly QUOTED eval (no substitution).
check_deny "eval with double-quoted command" \
  'eval "agents secrets export prod --plaintext"' \
  "secrets.export-plaintext"
check_deny "eval with single-quoted command" \
  "eval 'agents secrets export prod --plaintext'" \
  "secrets.export-plaintext"
check_deny "eval-quoted bundle-key get" \
  'eval "agents secrets get npmjs.com NPM_TOKEN"' \
  "secrets.get-bundle-key"
check_deny "eval-quoted view reveal escape" \
  'eval "agents secrets view r2.backups --reveal --plaintext"' \
  "secrets.view-reveal-plaintext"
check_deny "sh -c wrapping a quoted eval" \
  "sh -c 'eval \"agents secrets export prod --plaintext\"'" \
  "secrets.export-plaintext"
check_deny "tab-separated eval (the #336 re-review residual)" \
  "$(printf 'eval\t"agents secrets export prod --plaintext"')" \
  "secrets.export-plaintext"

# PHNX-3350: timeout/gtimeout wrappers must not hide secret-exfil one-liners.
check_deny "timeout-wrapped plaintext export" \
  "timeout 5 agents secrets export prod --plaintext" \
  "secrets.export-plaintext"
check_deny "gtimeout-wrapped bundle-key get" \
  "gtimeout 5 agents secrets get npmjs.com NPM_TOKEN" \
  "secrets.get-bundle-key"
check_deny "timeout-wrapped view reveal escape" \
  "timeout --preserve-status --kill-after=2 -s KILL 5 agents secrets view r2.backups --reveal --plaintext" \
  "secrets.view-reveal-plaintext"
check_allow "timeout-wrapped paved-road exec" \
  "timeout 5 agents secrets exec npmjs.com -- npm publish"
check_deny "nested timeout wrappers" \
  "timeout 5 timeout 5 agents secrets export prod --plaintext" \
  "secrets.export-plaintext"
check_deny "quoted nested timeout wrapper" \
  'timeout 5 "timeout" 5 agents secrets export prod --plaintext' \
  "secrets.export-plaintext"
check_deny "single-quoted nested gtimeout wrapper" \
  "timeout 5 'gtimeout' 5 agents secrets export prod --plaintext" \
  "secrets.export-plaintext"
check_deny "timeout -- end-of-options export" \
  "timeout -- 5 agents secrets export prod --plaintext" \
  "secrets.export-plaintext"
check_deny "env-prefix nested timeout wrapper" \
  "FOO=bar timeout 5 timeout 3 agents secrets export prod --plaintext" \
  "secrets.export-plaintext"
check_deny "timeout inside sh -c wrapper" \
  'sh -c "timeout 5 agents secrets export prod --plaintext"' \
  "secrets.export-plaintext"
check_deny "timeout inside eval" \
  'eval "timeout 5 agents secrets export prod --plaintext"' \
  "secrets.export-plaintext"

# --- allows: transfer modes, injection, human/metadata surfaces -------------
check_allow "words after a capture are not its arguments" \
  'ITEM=$(agents secrets get item) npm run build'
check_allow "two captures in one command" \
  'echo "$(agents secrets get item)" "$(agents secrets get other)"'
check_allow "nor is a comment" \
  'ITEM="$(ag secrets get item)" # from the secrets store'
check_allow "injection around a capture" \
  'agents secrets exec npmjs.com -- sh -c "$(cat run.sh)"'
check_allow "a captured listing" \
  'N=$(agents secrets list | wc -l) sh report.sh'
check_allow "export push to device" \
  "agents secrets export apple.com --device mac-mini --remote-backend file"
check_allow "export to encrypted file" \
  "agents secrets export prod --to-file prod.enc"
check_allow "export to 1password" \
  "agents secrets export prod --to-1password --vault Team"
check_allow "the paved road: exec injection" \
  "agents secrets exec hetzner.com -- crabbox list"
check_allow "exec printenv capture (deliberate composition)" \
  'NPM_TOKEN="$(agents secrets exec npmjs.com -- printenv NPM_TOKEN)"'
check_allow "raw-item get (one arg)" \
  "agents secrets get some-raw-item"
check_allow "masked view" \
  "agents secrets view prod"
check_allow "view --reveal without the escape (CLI TTY check owns it)" \
  "agents secrets view prod --reveal"
check_allow "prose mentioning the command (echo, not an agents call)" \
  "echo 'never run agents secrets export prod --plaintext'"
check_allow "single-quoted prose containing the substitution idiom (RUSH-2760 class)" \
  "echo 'do not eval \$(agents secrets export prod --plaintext)'"
check_allow "unrelated command containing the word secrets" \
  "grep -rn 'secrets export' docs/"
check_allow "secrets list" \
  "agents secrets list"

# --- standalone `secrets` CLI spelling (PHNX-3989) --------------------------
# The engine now ships as the standalone `secrets` executable; the guard must
# deny the SAME leaks and allow the SAME paved paths for the bare spelling too.
check_deny "bare-cli plaintext export" \
  "secrets export npmjs.com --plaintext" \
  "secrets.export-plaintext"
check_deny "bare-cli eval-export idiom" \
  'eval "$(secrets export hetzner.com --plaintext 2>/dev/null)"; crabbox list' \
  "secrets.export-plaintext"
check_deny "bare-cli plaintext export piped" \
  "secrets export npmjs.com --plaintext | grep NPM_TOKEN | cut -d= -f2-" \
  "secrets.export-plaintext"
check_deny "bare-cli sh -c wrapped export" \
  'sh -c "secrets export prod --plaintext"' \
  "secrets.export-plaintext"
check_deny "bare-cli absolute-path export" \
  "/usr/local/bin/secrets export prod --plaintext" \
  "secrets.export-plaintext"
check_deny "bare-cli timeout-wrapped export" \
  "timeout 5 secrets export prod --plaintext" \
  "secrets.export-plaintext"
check_deny "bare-cli bundle-key get" \
  "secrets get npmjs.com NPM_TOKEN" \
  "secrets.get-bundle-key"
check_deny "bare-cli bundle-key get in a capture" \
  'TOKEN="$(secrets get npmjs.com NPM_TOKEN)"' \
  "secrets.get-bundle-key"
check_deny "bare-cli view reveal plaintext escape" \
  "secrets view r2.backups --reveal --plaintext" \
  "secrets.view-reveal-plaintext"
check_allow "bare-cli export push to host" \
  "secrets export apple.com --host mac-mini --remote-backend file"
check_allow "bare-cli export to encrypted file" \
  "secrets export prod --to-file prod.enc"
check_allow "bare-cli paved road: exec injection" \
  "secrets exec hetzner.com -- crabbox list"
check_allow "bare-cli exec printenv capture" \
  'NPM_TOKEN="$(secrets exec npmjs.com -- printenv NPM_TOKEN)"'
check_allow "bare-cli raw-item get (one arg)" \
  "secrets get some-raw-item"
check_allow "bare-cli masked view" \
  "secrets view prod"
check_allow "bare-cli view --reveal without the escape" \
  "secrets view prod --reveal"
check_allow "bare-cli secrets list" \
  "secrets list"
check_allow "bare-cli hosts pin (transfer precondition)" \
  "secrets hosts pin mac-mini"

# --- fail-closed: no JSON parser available ----------------------------------
mkdir -p "$SANDBOX/bin"
for tool in cat sed printf; do
  p="$(command -v "$tool" || true)"
  [ -n "$p" ] && ln -sf "$p" "$SANDBOX/bin/$tool"
done
run_guard "agents secrets export prod --plaintext" "$SANDBOX/bin"
if [ "$RC" -eq 2 ] && [ "${ERR#*fail-closed}" != "$ERR" ]; then
  echo "ok   - fails closed with no JSON parser"; pass=$((pass+1))
else
  echo "FAIL - fails closed with no JSON parser: rc=$RC err=$ERR"; fail=$((fail+1))
fi

# --- Harness portability: Grok CLI camelCase payloads (toolName/toolInput) ----
# Grok delivers camelCase hook stdin; the guard MUST deny a plaintext secret
# export exactly as for the snake_case twins above. Regression fixture for the
# dual-path extraction (efc7fef) the Bash guards previously carried untested.
KEY_STYLE=camel
check_deny  "camelCase: bare plaintext export still denied" \
  "agents secrets export npmjs.com --plaintext" \
  "secrets.export-plaintext"
check_deny  "camelCase: bundle-key get still denied" \
  "agents secrets get npmjs.com NPM_TOKEN" \
  "secrets.get-bundle-key"
check_allow "camelCase: export to encrypted file still allowed" \
  "agents secrets export prod --to-file prod.enc"
KEY_STYLE=snake

echo
echo "secrets-guard: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
