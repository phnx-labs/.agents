#!/usr/bin/env bash
# Tests for 04-session-identity.sh — the merged identity hook. Exercises all
# three jobs against each agent's documented SessionStart delivery shape:
#   1) session metadata write (former 04)
#   2) per-pid registry enrichment (former 08)
#   3) Claude-harness-scoped stdout injection (former 07)
#
# The hook is run via `bash "$HOOK"` so its `$PPID` resolves to THIS test shell
# (matching how Claude invokes the executable directly), letting us assert the
# metadata file keyed by our own pid and pre-seed a launcher registry entry the
# hook's ancestor walk will find.

HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../04-session-identity.sh"

# Hermetic HOME: the hook resolves every path via ~, and its registry ancestor
# walk checks ~/.agents/.cache/terminals/by-pid/<pid>.json. A sandbox HOME with
# no pre-seeded ancestor entries makes the walk deterministic (falls through to
# the parent pid) regardless of any live agent registry above the test process,
# and guarantees the test never touches the real session state.
SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
export HOME="$SANDBOX"
# Live Grok/Claude/Gemini sessions export these. T3/T4 assert "no id anywhere"
# and must not inherit the host session's identity.
unset GROK_SESSION_ID GEMINI_SESSION_ID CLAUDE_SESSION_ID
REG="$HOME/.agents/.cache/terminals/by-pid"
SESS="$HOME/.agents/.cache/state/sessions"
SELF=$$
REG_FILE="$REG/$SELF.json"
META_FILE="$SESS/$SELF.json"
mkdir -p "$REG" "$SESS"
# The launcher/daemon publishes the kernel namespace before PID-keyed writes.
# Use the real namespace, never substitute process inspection or hook tools.
python3 - <<'VIEW'
import json, os, sys
if sys.platform == "linux":
    with open("/proc/sys/kernel/random/boot_id") as f:
        boot = f.read().strip()
    with open(os.path.expanduser("~/.agents/.cache/terminals/process-view.json"), "w") as f:
        with open("/proc/1/stat") as init:
            init_start_ticks = init.read().rsplit(")", 1)[1].split()[19]
        json.dump({"bootId": boot, "pidNamespace": os.readlink("/proc/self/ns/pid"), "initStartTicks": init_start_ticks}, f)
VIEW

run()    { bash "$HOOK"; }   # $HOME is exported, so the hook uses the sandbox
fail=0
seed()   { printf '%s' "$1" > "$REG_FILE"; }
regfld() { python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get(sys.argv[2],""))' "$REG_FILE" "$1" 2>/dev/null; }
metafld(){ python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get(sys.argv[2],""))' "$META_FILE" "$1" 2>/dev/null; }
check()  { if [ "$2" = "$3" ]; then echo "ok   - $1"; else echo "FAIL - $1: expected [$3] got [$2]"; fail=1; fi; }

cleanup() { rm -f "$REG_FILE" "$META_FILE"; }

# --- Job 1: metadata write ------------------------------------------------
cleanup
echo '{"session_id":"sid-meta","cwd":"/work"}' | bash "$HOOK" >/dev/null
check "metadata file written"            "$([ -f "$META_FILE" ] && echo yes)" "yes"
check "metadata session_id recorded"     "$(metafld session_id)"              "sid-meta"
check "metadata cwd recorded"            "$(metafld cwd)"                     "/work"

# --- Job 2: registry enrichment (ported from 08 test) ---------------------
# T1: stdin session_id enriches the launcher entry; launcher fields WIN.
# terminalId + launchId must survive — Factory / --active join keys (RUSH-2192).
seed '{"pid":'"$SELF"',"agent":"codex","cwd":"/orig","tmuxPane":"%9","terminalId":"CX-tab-1","launchId":"LID-spawn-1","actor":"muqsit@example.com","initiatedBy":"human","processIdentity":{"startTicks":"123","bootId":"launch-boot","pidNamespace":"launch-namespace"}}'
echo '{"session_id":"sid-stdin","cwd":"/ignored"}' | bash "$HOOK" >/dev/null
check "stdin session_id recorded"         "$(regfld sessionId)" "sid-stdin"
check "launcher agent preserved on merge" "$(regfld agent)"     "codex"
check "launcher cwd preserved on merge"   "$(regfld cwd)"       "/orig"
check "launcher terminalId preserved"     "$(regfld terminalId)" "CX-tab-1"
check "launcher launchId preserved"       "$(regfld launchId)"   "LID-spawn-1"
check "launcher actor preserved"          "$(regfld actor)"      "muqsit@example.com"
check "launcher initiatedBy preserved"    "$(regfld initiatedBy)" "human"
check "launcher process identity preserved" "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["processIdentity"]["startTicks"])' "$REG_FILE")" "123"

# T1b: the tmux socket rides beside the pane; pane ids are per tmux server.
seed '{"pid":'"$SELF"',"agent":"claude","tmuxPane":"%0","tmuxSocket":"/launcher.sock"}'
echo '{"session_id":"sid-sock"}' | TMUX="/other.sock,1,0" bash "$HOOK" >/dev/null
check "launcher tmuxSocket preserved"     "$(regfld tmuxSocket)" "/launcher.sock"
seed '{"pid":'"$SELF"',"agent":"claude"}'
echo '{"session_id":"sid-sock"}' | TMUX="/user.sock,42,0" TMUX_PANE="%0" bash "$HOOK" >/dev/null
check "tmuxSocket from TMUX env"          "$(regfld tmuxSocket)" "/user.sock"
check "tmuxPane from TMUX_PANE env"       "$(regfld tmuxPane)"   "%0"

# T2: Grok delivers the id only via env.
seed '{"pid":'"$SELF"',"agent":"grok","terminalId":"GK-tab-9","launchId":"LID-grok"}'
GROK_SESSION_ID="sid-grok" bash "$HOOK" < /dev/null >/dev/null
check "grok env session id recorded"      "$(regfld sessionId)" "sid-grok"
check "grok agent preserved"              "$(regfld agent)"     "grok"
check "grok terminalId preserved"         "$(regfld terminalId)" "GK-tab-9"
check "grok launchId preserved"           "$(regfld launchId)"   "LID-grok"

# T2b: no prior registry — pull terminalId/launchId from launcher env.
cleanup
rm -f "$REG_FILE"
ls "$REG" 2>/dev/null | sort > "/tmp/reg-before-env.$$"
GROK_SESSION_ID="sid-env" AGENT_TERMINAL_ID="GK-from-env" AGENT_LAUNCH_ID="LID-from-env" \
  bash "$HOOK" < /dev/null >/dev/null
ls "$REG" 2>/dev/null | sort > "/tmp/reg-after-env.$$"
new_env="$(comm -13 "/tmp/reg-before-env.$$" "/tmp/reg-after-env.$$" | head -1)"
rm -f "/tmp/reg-before-env.$$" "/tmp/reg-after-env.$$"
NEW_ENV="$REG/$new_env"
check "env fallback: terminalId from AGENT_TERMINAL_ID" \
  "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("terminalId",""))' "$NEW_ENV" 2>/dev/null)" "GK-from-env"
check "env fallback: launchId from AGENT_LAUNCH_ID" \
  "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("launchId",""))' "$NEW_ENV" 2>/dev/null)" "LID-from-env"
[ -n "$new_env" ] && rm -f "$NEW_ENV"

# T3: no id anywhere -> must NOT invent one.
seed '{"pid":'"$SELF"',"agent":"codex"}'
printf '' | bash "$HOOK" >/dev/null
check "empty stdin leaves no sessionId"   "$(regfld sessionId)" ""

# T4: malformed JSON -> exit 0, no sessionId.
seed '{"pid":'"$SELF"',"agent":"codex"}'
echo 'not json {{' | bash "$HOOK" >/dev/null
check "malformed json leaves no sessionId" "$(regfld sessionId)" ""

# T5: no prior entry — hook creates a fresh entry keyed by an ephemeral pid and
# infers the agent from the env source. Find it via before/after diff.
rm -f "$REG_FILE"
ls "$REG" 2>/dev/null | sort > "/tmp/reg-before.$$"
GROK_SESSION_ID="sid-g2" bash "$HOOK" < /dev/null >/dev/null
ls "$REG" 2>/dev/null | sort > "/tmp/reg-after.$$"
newf="$(comm -13 "/tmp/reg-before.$$" "/tmp/reg-after.$$" | head -1)"
rm -f "/tmp/reg-before.$$" "/tmp/reg-after.$$"
NEW="$REG/$newf"
check "no prior entry: grok inferred"     "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("agent",""))' "$NEW" 2>/dev/null)"     "grok"
check "no prior entry: id recorded"       "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("sessionId",""))' "$NEW" 2>/dev/null)" "sid-g2"
[ -n "$newf" ] && rm -f "$NEW"

# W1: Claude runs hooks as `/bin/sh -c <command>`; dash forks the command, so
# the hook's $PPID is a wrapper that exits with it. State must key on the
# wrapper's parent (the agent), never the wrapper. The trailing `:` forces the
# fork in any sh. Linux only: the unwrap reads /proc.
if [ "$(uname -s)" = Linux ]; then
  cleanup
  echo '{"session_id":"sid-dash","cwd":"/w"}' | sh -c "bash \"$HOOK\"; :" >/dev/null
  check "sh -c wrapper: registry keyed on agent" "$(regfld sessionId)"  "sid-dash"
  check "sh -c wrapper: metadata keyed on agent" "$(metafld session_id)" "sid-dash"

  # W2: an option cluster ending in c (`bash -lc`) is the same wrapper.
  cleanup
  echo '{"session_id":"sid-lc","cwd":"/w"}' | bash -lc "bash \"$HOOK\"; :" >/dev/null
  check "bash -lc wrapper: registry keyed on agent" "$(regfld sessionId)" "sid-lc"

  # W3: a wrapper the launcher registered is the agent, so it stays the key and
  # keeps its launcher fields; nothing is written for its parent.
  cleanup
  wrapped="$(echo '{"session_id":"sid-reg","cwd":"/w"}' | REG="$REG" HOOK="$HOOK" sh -c '
    printf "{\"pid\":%s,\"agent\":\"codex\",\"terminalId\":\"W-tab\"}" $$ > "$REG/$$.json"
    bash "$HOOK" >/dev/null
    cat "$REG/$$.json"; rm -f "$REG/$$.json"; :')"
  check "registered wrapper: keeps its session" "$(printf '%s' "$wrapped" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("sessionId",""))')" "sid-reg"
  check "registered wrapper: keeps launcher terminalId" "$(printf '%s' "$wrapped" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("terminalId",""))')" "W-tab"
  check "registered wrapper: parent not written" "$([ -f "$REG_FILE" ] && echo yes || echo no)" "no"

  # N1: an agent that already reported its SessionStart runs a nested agent
  # (`claude -p` through its shell). The nested hook must leave the agent's entry
  # alone and must not take its inherited terminal/launch ids: on yosemite-s0
  # this rewrote the tab agent to the headless run's session (2026-10-19).
  cleanup
  nested="$(REG="$REG" SESS="$SESS" HOOK="$HOOK" AGENT_TERMINAL_ID="tab-7" AGENT_LAUNCH_ID="launch-7" sh -c '
    printf "{\"pid\":%s,\"agent\":\"claude\",\"sessionId\":\"sid-tab\",\"terminalId\":\"tab-7\",\"launchId\":\"launch-7\"}" $$ > "$REG/$$.json"
    printf "{\"session_id\":\"sid-tab\",\"pid\":%s,\"ts\":%s}" $$ "$(date +%s)" > "$SESS/$$.json"
    child="$(python3 -c "import subprocess,os,sys
p=subprocess.run([\"bash\",os.environ[\"HOOK\"]],input=b\"{\\\"session_id\\\":\\\"sid-headless\\\",\\\"cwd\\\":\\\"/tmp\\\"}\",stdout=subprocess.DEVNULL)
print(os.getpid())")"
    cat "$REG/$$.json"; echo; cat "$REG/$child.json" 2>/dev/null; echo
    rm -f "$REG/$$.json" "$SESS/$$.json" "$REG/$child.json" "$SESS/$child.json"; :')"
  tab_entry="$(printf '%s\n' "$nested" | sed -n 1p)"
  child_entry="$(printf '%s\n' "$nested" | sed -n 2p)"
  check "nested agent: tab agent keeps its session" "$(printf '%s' "$tab_entry" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("sessionId",""))')" "sid-tab"
  check "nested agent: own entry carries its session" "$(printf '%s' "$child_entry" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("sessionId",""))' 2>/dev/null)" "sid-headless"
  check "nested agent: no inherited terminalId" "$(printf '%s' "$child_entry" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("terminalId",""))' 2>/dev/null)" ""
  check "nested agent: no inherited launchId" "$(printf '%s' "$child_entry" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("launchId",""))' 2>/dev/null)" ""
fi

# --- Job 3: Claude-harness-scoped stdout injection -------------------------
# I1: CLAUDECODE set -> emit additionalContext carrying the session id.
cleanup
out="$(echo '{"session_id":"sid-inject","transcript_path":"/t.jsonl"}' | CLAUDECODE=1 bash "$HOOK")"
got_sid="$(printf '%s' "$out" | python3 -c 'import json,sys;print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])' 2>/dev/null)"
check "claude: injects session id"  "$got_sid" "Your current session id is sid-inject. Session transcript: /t.jsonl"

# I2: CLAUDECODE unset -> no stdout (non-Claude agents must not see the JSON).
cleanup
out="$(echo '{"session_id":"sid-x","cwd":"/w"}' | env -u CLAUDECODE bash "$HOOK")"
check "non-claude: no stdout injection" "$out" ""

cleanup
[ "$fail" = 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit "$fail"
