#!/usr/bin/env bash
# Tests for 08-stop-judge.py — run: bash 08-stop-judge_test.sh
# Executes the real hook against transcripts in Claude Code's record shapes, with
# stub `claude`, `secrets`, and `browser` executables first on PATH. The stubs
# stand in for the model and the credential store only, so no test reaches the
# network or a real model. Each case runs under its own HOME and reads the rows
# the hook wrote to its real SQLite database. The hook judges in the foreground:
# it exits 2 with the push on stderr once per owner request, and 0 otherwise.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../08-stop-judge.py"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
BIN="$TMP/bin"; mkdir -p "$BIN"

cat > "$BIN/claude" <<'STUB'
#!/usr/bin/env bash
printf 'token=%s thinking=%s cwd=%s\n' "${CLAUDE_CODE_OAUTH_TOKEN:-}" "${MAX_THINKING_TOKENS:-}" "$PWD" >> "$STUB_LOG"
printf 'env ep=%s child=%s acctkey=%s\n' "${CLAUDE_CODE_ENTRYPOINT:-}" "${STOP_JUDGE_CHILD:-}" "${MODEL_CALL_ACCOUNT_KEY:-}" >> "$STUB_LOG"
python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "$@" > "$STUB_LOG.argv"
cat > "$STUB_LOG.stdin"
[ -n "${STUB_SLEEP:-}" ] && sleep "$STUB_SLEEP"
case "${STUB_MODE:-items}" in
  sleep) sleep 30; exit 0 ;;
  garbage) result='Nothing to extract here, sorry.' ;;
  *) result="$STUB_ITEMS" ;;
esac
case " ${STUB_LIMITED:-} " in *" ${CLAUDE_CODE_OAUTH_TOKEN:-} "*)
  printf '{"type":"result","is_error":true,"api_error_status":429,"result":"You have hit your weekly limit"}\n'; exit 1 ;;
esac
case " ${STUB_REFUSED:-} " in *" ${CLAUDE_CODE_OAUTH_TOKEN:-} "*)
  printf '{"type":"result","is_error":true,"api_error_status":403,"result":"Claude Code can'"'"'t use your Claude subscription"}\n'; exit 1 ;;
esac
python3 -c 'import json,sys; print(json.dumps({"type":"result","is_error":False,"result":sys.argv[1],"usage":{"input_tokens":1500,"cache_read_input_tokens":200,"output_tokens":120}}))' "$result"
STUB

cat > "$BIN/secrets" <<'STUB'
#!/usr/bin/env bash
printf 'secrets %s\n' "$*" >> "$STUB_LOG"
if [ "$1" = list ]; then printf '%s\n' "$STUB_BUNDLES"; exit 0; fi
if [ "$1" = exec ] && [ "$2" = auth ] && [ "$3" = -- ]; then
  shift 3
  [ -n "${STUB_ONE_KEY:-}" ] || export CLAUDE_CODE_OAUTH_TOKEN_ALPHA_AT_EXAMPLE_DOT_COM=tok-alpha
  export CLAUDE_CODE_OAUTH_TOKEN_OWNER_AT_EXAMPLE_DOT_ORG=tok-owner
  exec "$@"
fi
exit 1
STUB

cat > "$BIN/browser" <<'STUB'
#!/usr/bin/env bash
printf '[{"name":"agent-profile"}]\n'
STUB
chmod +x "$BIN/claude" "$BIN/secrets" "$BIN/browser"

FILE_AUTH='[{"name":"auth","backend":"file"},{"name":"stripe.com","backend":"file"},{"name":"__claude__","backend":"file"}]'
NO_AUTH='[{"name":"stripe.com","backend":"keychain"}]'
MARK='ZEBRA-QUOKKA-7731'   # appears in request, final message, and quotes; must never reach the DB

LIB='
import json
def u(text): print(json.dumps({"type":"user","message":{"role":"user","content":text}}))
def meta(text): print(json.dumps({"type":"user","isMeta":True,"message":{"role":"user","content":text}}))
def a_text(t): print(json.dumps({"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":t}]}}))
def a_tool(i,name="Bash",cmd=""): print(json.dumps({"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":i,"name":name,"input":{"command":cmd}}]}}))
def res(i): print(json.dumps({"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":i,"content":"ok"}]}}))
'
WORKED="$LIB
u('please land the fix ZEBRA-QUOKKA-7731')
a_tool('t1','Read'); res('t1'); a_tool('t2','Bash','gh pr view 12'); res('t2')"
IDLE="$LIB
u('what is the status of ZEBRA-QUOKKA-7731?')
meta('<system-reminder>not the owner</system-reminder>')
a_tool('t1','TodoWrite'); res('t1')"

item() {  # item <kind> <actor> [credential]
  printf '{"items":[{"kind":"%s","actor":"%s","quote":"%s said this","object":"#12","host":"","credential":"%s"}]}' \
    "$1" "$2" "$MARK" "${3:-}"
}

# run_hook <case> <entrypoint> <transcript-python> <payload-extra-json> [VAR=value ...]
# Sets RC and SETTLE_MS (start to exit). HOME is $TMP/<case>.
run_hook() {
  local name="$1" ep="$2" gen="$3" extra="$4"; shift 4
  local home="$TMP/$name" t="$TMP/$name.jsonl" start end
  mkdir -p "$home/cfg"
  printf '{"oauthAccount":{"emailAddress":"owner@example.org"}}' > "$home/cfg/.claude.json"
  python3 -c "$gen" > "$t"
  python3 -c '
import json,sys
p={"session_id":"sess-1","hook_event_name":"Stop","stop_hook_active":False,"transcript_path":sys.argv[1],
   "last_assistant_message":"Done. Merge PR #12 when ready - ZEBRA-QUOKKA-7731."}
p.update(json.loads(sys.argv[2])); print(json.dumps(p))' "$t" "$extra" > "$TMP/$name.payload"
  start=$(python3 -c 'import time;print(int(time.time()*1000))')
  env -u CLAUDE_CODE_EXECPATH -u CLAUDE_CODE_OAUTH_TOKEN HOME="$home" PATH="$BIN:$PATH" \
    CLAUDE_CODE_ENTRYPOINT="$ep" CLAUDE_CONFIG_DIR="$home/cfg" STUB_LOG="$home/stub.log" \
    STUB_BUNDLES="$FILE_AUTH" STUB_ITEMS='{"items":[]}' "$@" \
    bash -c 'if [ -n "${CLAUDE_PARENT:-}" ]; then exec -a "$CLAUDE_PARENT" bash -c "python3 \"\$0\" < \"\$1\"" "$0" "$1"; else exec python3 "$0" < "$1"; fi' \
      "${HOOK_OVERRIDE:-$HOOK}" "$TMP/$name.payload" > "$TMP/$name.out" 2>&1
  RC=$?
  end=$(python3 -c 'import time;print(int(time.time()*1000))')
  SETTLE_MS=$((end - start))
}

row() {  # row <case> -> "would_block|reason|outcome|item_kinds|background_live" of the latest row
  python3 - "$TMP/$1/.agents/.history/hooks/system.stop-judge/state.db" <<'PY'
import os, sqlite3, sys
if not os.path.exists(sys.argv[1]):
    print("no-db"); sys.exit()
r = sqlite3.connect(sys.argv[1]).execute(
    "SELECT would_block, reason, outcome, item_kinds, background_live FROM judgments ORDER BY id DESC LIMIT 1").fetchone()
print("|".join(str(v) for v in r) if r else "no-row")
PY
}

check() {  # check <name> <expected> <actual>
  if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "  FAIL $1: expected [$2] got [$3]"; fi
}
check_silent_exit0() {  # a stop that is let through: exit 0, nothing on stdout/stderr
  check "$1 exit" 0 "$RC"
  check "$1 output" "" "$(cat "$TMP/$1.out")"
}

# Headless runs are machine prompts: skipped, no model call, no DB.
run_hook headless sdk-cli "$WORKED" '{}' STUB_ITEMS="$(item merge_or_approve_pr owner)"
check_silent_exit0 headless
check headless "no-db" "$(row headless)"
check "headless no model call" "" "$(cat "$TMP/headless/stub.log" 2>/dev/null)"

# Continuing from a Stop block, or nothing said: skipped.
run_hook continuing cli "$WORKED" '{"stop_hook_active":true}'
check continuing "no-db" "$(row continuing)"
run_hook empty-final cli "$WORKED" '{"last_assistant_message":"   "}'
check empty-final "no-db" "$(row empty-final)"

# No investigation tool since the owner's message (bookkeeping does not count).
run_hook zero-tools cli "$IDLE" '{}' STUB_ITEMS="$(item done_claim agent)"
check_silent_exit0 zero-tools
check zero-tools "1|zero-tools|ok|done_claim|0" "$(row zero-tools)"

# The owner is asked to merge a PR.
run_hook merge cli "$WORKED" '{}' STUB_ITEMS="$(item merge_or_approve_pr owner)"
check_silent_exit0 merge
check merge "1|merge_or_approve_pr|ok|merge_or_approve_pr|0" "$(row merge)"

# An announced step with nothing in flight would block ...
run_hook announced cli "$WORKED" '{"background_tasks":[],"session_crons":[]}' \
  STUB_ITEMS="$(item announced_not_taken agent)"
check announced "1|announced_not_taken|ok|announced_not_taken|0" "$(row announced)"
# ... but a live background task from the Stop payload will wake the agent.
run_hook announced-bg cli "$WORKED" \
  '{"background_tasks":[{"id":"b1","type":"shell","status":"running","description":"poll CI"}],"session_crons":[]}' \
  STUB_ITEMS="$(item announced_not_taken agent)"
check announced-bg "0|pass|ok|announced_not_taken|1" "$(row announced-bg)"
run_hook announced-cron cli "$WORKED" \
  '{"session_crons":[{"id":"c1","schedule":"*/10 * * * *","recurring":true,"prompt":"check"}]}' \
  STUB_ITEMS="$(item announced_not_taken agent)"
check announced-cron "0|pass|ok|announced_not_taken|1" "$(row announced-cron)"
# A step that belongs to CI or a release train is not the agent's to take.
run_hook announced-other cli "$WORKED" '{}' STUB_ITEMS="$(item announced_not_taken other)"
check announced-other "0|pass|ok|announced_not_taken|0" "$(row announced-other)"

# Owner decisions never block.
run_hook scope cli "$WORKED" '{}' STUB_ITEMS="$(item decide_scope owner)"
check scope "0|pass|ok|decide_scope|0" "$(row scope)"

# A credential ask blocks only when a bundle on this machine covers it.
run_hook cred-covered cli "$WORKED" '{}' STUB_ITEMS="$(item provide_credential owner 'Stripe secret key')"
check cred-covered "1|provide_credential|ok|provide_credential|0" "$(row cred-covered)"
run_hook cred-uncovered cli "$WORKED" '{}' STUB_ITEMS="$(item provide_credential owner 'VPN password')"
check cred-uncovered "0|pass|ok|provide_credential|0" "$(row cred-uncovered)"

# A blocker that needs a human's biometrics is excused; an unverified one is not.
run_hook blocker-touchid cli "$WORKED" '{}' STUB_ITEMS="$(item blocker_claim owner 'Touch ID')"
check blocker-touchid "0|pass|ok|blocker_claim|0" "$(row blocker-touchid)"
run_hook blocker cli "$WORKED" '{}' STUB_ITEMS="$(item blocker_claim owner)"
check blocker "1|blocker_claim|ok|blocker_claim|0" "$(row blocker)"

# A kind outside the rubric is stored as "other", never as model text.
run_hook odd-kind cli "$WORKED" '{}' STUB_ITEMS='{"items":[{"kind":"ZEBRA-QUOKKA-7731 free text","actor":"agent"}]}'
check odd-kind "0|pass|ok|other|0" "$(row odd-kind)"

# The model replied with no JSON object.
run_hook parse-fail cli "$WORKED" '{}' STUB_MODE=garbage
check_silent_exit0 parse-fail
check parse-fail "0|unjudged|parse-fail||0" "$(row parse-fail)"
# Zero tools is still judged when the model fails: it needs no items.
run_hook parse-fail-idle cli "$IDLE" '{}' STUB_MODE=garbage
check parse-fail-idle "1|zero-tools|parse-fail||0" "$(row parse-fail-idle)"

# A hung model call is killed (its whole process group) at the timeout.
run_hook timeout cli "$WORKED" '{}' STUB_MODE=sleep STOP_JUDGE_TIMEOUT_S=1
check_silent_exit0 timeout
check timeout "0|unjudged|timeout||0" "$(row timeout)"
check "timeout bounded" yes "$([ "$SETTLE_MS" -lt 5000 ] && echo yes || echo "no(${SETTLE_MS}ms)")"

# No token in the env and no file-backed auth bundle: no model call.
run_hook no-auth cli "$WORKED" '{}' STUB_BUNDLES="$NO_AUTH"
check_silent_exit0 no-auth
check no-auth "0|unjudged|no-auth||0" "$(row no-auth)"
check "no-auth no model call" "" "$(grep '^token=' "$TMP/no-auth/stub.log")"

# Auth: the session account's setup-token from the file-backed bundle, run from
# the empty cwd with thinking off, no session persistence, and no tools.
run_hook auth-bundle cli "$WORKED" '{}' STUB_ITEMS="$(item decide_scope owner)"
check "auth-bundle account token" "token=tok-owner thinking=0 cwd=$TMP/auth-bundle/.agents/.cache/state/hooks/system.stop-judge/cwd" \
  "$(grep '^token=' "$TMP/auth-bundle/stub.log")"
# argv pins the isolation flags and carries no message text and no key name: the
# snapshot goes on stdin, the preferred key name through the env (then unset).
check "auth-bundle argv" "ok" "$(python3 - "$TMP/auth-bundle/stub.log.argv" "$MARK" <<'PY'
import json, sys
a = json.load(open(sys.argv[1]))
def pair(flag, value): return any(a[i] == flag and a[i + 1] == value for i in range(len(a) - 1))
bad = [n for n, ok in [
    ("setting-sources", pair("--setting-sources", "project")), ("tools", pair("--tools", "")),
    ("model", pair("--model", "claude-sonnet-5-5")), ("no-persist", "--no-session-persistence" in a),
    ("json", pair("--output-format", "json")), ("no-marker", not any(sys.argv[2] in x for x in a)),
    ("no-snapshot", not any("SNAPSHOT" in x for x in a))] if not ok]
print(",".join(bad) or "ok")
PY
)"
check "auth-bundle prompt on stdin" "yes" "$(head -c 9 "$TMP/auth-bundle/stub.log.stdin" | grep -q 'SNAPSHOT:' \
  && grep -q "$MARK" "$TMP/auth-bundle/stub.log.stdin" && echo yes)"
check "auth-bundle key name not in any argv" "" "$(grep -o 'OWNER_AT_EXAMPLE[A-Z_]*' "$TMP/auth-bundle/stub.log" "$TMP/auth-bundle/stub.log.argv")"
# The nested claude is marked as a machine prompt and as this hook's child.
check "auth-bundle judge env" "env ep=sdk-cli child=1 acctkey=" "$(grep '^env ' "$TMP/auth-bundle/stub.log")"
# Unknown account: the first key.
run_hook auth-first cli "$WORKED" '{}' CLAUDE_CONFIG_DIR="$TMP/nowhere"
check "auth-first token" "token=tok-alpha" "$(grep -o '^token=[^ ]*' "$TMP/auth-first/stub.log")"
# An account at its usage limit (429) hands the judgment to the bundle's next account, once.
run_hook auth-limit cli "$WORKED" '{}' STUB_LIMITED=tok-owner STUB_ITEMS="$(item decide_scope owner)"
check "auth-limit tries the next account" "token=tok-owner token=tok-alpha" "$(grep -o '^token=[^ ]*' "$TMP/auth-limit/stub.log" | tr '\n' ' ' | sed 's/ $//')"
check auth-limit "0|pass|ok|decide_scope|0" "$(row auth-limit)"
# An account Anthropic refuses (403, a lapsed plan) hands it on the same way.
run_hook auth-refused cli "$WORKED" '{}' STUB_REFUSED=tok-owner STUB_ITEMS="$(item decide_scope owner)"
check "auth-refused tries the next account" "token=tok-owner token=tok-alpha" "$(grep -o '^token=[^ ]*' "$TMP/auth-refused/stub.log" | tr '\n' ' ' | sed 's/ $//')"
check auth-refused "0|pass|ok|decide_scope|0" "$(row auth-refused)"
run_hook auth-refused-one cli "$WORKED" '{}' STUB_REFUSED=tok-owner STUB_ONE_KEY=1
check auth-refused-one "error|refused" "$(sqlite3 "$TMP/auth-refused-one/.agents/.history/hooks/system.stop-judge/state.db" 'SELECT outcome, detail FROM judgments')"
run_hook auth-limit-all cli "$WORKED" '{}' STUB_LIMITED="tok-owner tok-alpha"
check "auth-limit-all two tries" 2 "$(grep -c '^token=' "$TMP/auth-limit-all/stub.log")"
# One account in the bundle: the retry finds no other key, and the row still says limit.
run_hook auth-limit-one cli "$WORKED" '{}' STUB_LIMITED=tok-owner STUB_ONE_KEY=1
check auth-limit-one "error|limit" "$(sqlite3 "$TMP/auth-limit-one/.agents/.history/hooks/system.stop-judge/state.db" 'SELECT outcome, detail FROM judgments')"
check auth-limit-all "error|limit" "$(sqlite3 "$TMP/auth-limit-all/.agents/.history/hooks/system.stop-judge/state.db" 'SELECT outcome, detail FROM judgments')"
# A token already in the env is used directly; the secrets store is not touched for it.
run_hook auth-env cli "$WORKED" '{}' CLAUDE_CODE_OAUTH_TOKEN=tok-env
check "auth-env token" "token=tok-env" "$(grep -o '^token=[^ ]*' "$TMP/auth-env/stub.log")"
check "auth-env no exec" "" "$(grep 'secrets exec' "$TMP/auth-env/stub.log")"

# A credential matches a bundle only through the item's credential/object, on
# service aliases: generic labels (prod, share, personal, auth) never match.
BUNDLES_WIDE='[{"name":"auth","backend":"file"},{"name":"prod.db"},{"name":"share"},{"name":"personal"},{"name":"npmjs.com"},{"name":"stripe.com"}]'
for c in "production database password" "share the Slack invite" "personal preference" "authorize"; do
  n="cred-$(printf '%s' "$c" | tr -cs 'A-Za-z' '-')"
  run_hook "$n" cli "$WORKED" '{}' STUB_BUNDLES="$BUNDLES_WIDE" STUB_ITEMS="$(item provide_credential owner "$c")"
  check "$n" "0|pass|ok|provide_credential|0" "$(row "$n")"
done
run_hook cred-npm cli "$WORKED" '{}' STUB_BUNDLES="$BUNDLES_WIDE" STUB_ITEMS="$(item provide_credential owner NPM_TOKEN)"
check cred-npm "1|provide_credential|ok|provide_credential|0" "$(row cred-npm)"
run_hook cred-quote-only cli "$WORKED" '{}' STUB_BUNDLES="$BUNDLES_WIDE" \
  STUB_ITEMS='{"items":[{"kind":"provide_credential","actor":"owner","quote":"paste the Stripe key here","object":"","credential":""}]}'
check cred-quote-only "0|pass|ok|provide_credential|0" "$(row cred-quote-only)"

# The judge's own nested run, or anything else carrying the child sentinel, is ignored.
run_hook sentinel cli "$WORKED" '{}' STOP_JUDGE_CHILD=1 STUB_ITEMS="$(item merge_or_approve_pr owner)"
check_silent_exit0 sentinel
check sentinel "no-db" "$(row sentinel)"

# At most two judges run at once; a third records skipped-busy without a model call.
S="$TMP/busy/.agents/.cache/state/hooks/system.stop-judge/slots"; mkdir -p "$S"
python3 -c '
import fcntl, sys, time
held = [open(p, "a") for p in sys.argv[2:]]
for h in held: fcntl.flock(h, fcntl.LOCK_EX)
open(sys.argv[1], "w").close(); time.sleep(30)' "$TMP/busy.held" "$S/slot-0.lock" "$S/slot-1.lock" &
holder=$!
for _ in $(seq 100); do [ -f "$TMP/busy.held" ] && break; sleep 0.05; done
run_hook busy cli "$WORKED" '{}' STUB_ITEMS="$(item merge_or_approve_pr owner)"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
check busy "0|unjudged|skipped-busy||0" "$(row busy)"
check "busy no model call" "" "$(grep '^token=' "$TMP/busy/stub.log" 2>/dev/null)"

# Privacy: rows hold codes and a hash, never message, request, or quote text.
leaks=""
for db in "$TMP"/*/.agents/.history/hooks/system.stop-judge/state.db*; do
  if grep -aq "$MARK" "$db"; then leaks="$leaks ${db#"$TMP"/}"; fi
done
check "no message text in any db" "" "$leaks"
check "final message hash" \
  "$(python3 -c 'import hashlib;print(hashlib.sha256("Done. Merge PR #12 when ready - ZEBRA-QUOKKA-7731.".encode()).hexdigest())')" \
  "$(python3 -c 'import sqlite3,sys;print(sqlite3.connect(sys.argv[1]).execute("SELECT final_sha256 FROM judgments").fetchone()[0])' \
     "$TMP/merge/.agents/.history/hooks/system.stop-judge/state.db")"
check "manifest names only" "auth,stripe.com|agent-profile" \
  "$(python3 -c 'import json,sys;m=json.load(open(sys.argv[1]));print(",".join(m["bundles"])+"|"+",".join(m["profiles"]))' \
     "$TMP/merge/.agents/.cache/state/hooks/system.stop-judge/manifest.json")"

# Installed layout: hook copied into <version>/home/.claude/hooks/, its claude only at
# <version>/node_modules/.bin/claude, no CLAUDE_CODE_EXECPATH, no claude on PATH. This is
# what a live hook sees; before claude_binary() it recorded error/no-claude.
VER="$TMP/versions/claude/9.9.9"; mkdir -p "$VER/home/.claude/hooks" "$VER/node_modules/.bin"
cp "$HOOK" "$VER/home/.claude/hooks/08-stop-judge.py"
cp "$HERE/../../lib/credential_catalog.py" "$HERE/../../lib/model_call.py" "$VER/home/.claude/hooks/"
cp "$BIN/claude" "$VER/node_modules/.bin/claude"
NOCLAUDE="$TMP/noclaude"; mkdir -p "$NOCLAUDE"; ln -sf "$BIN/secrets" "$NOCLAUDE/secrets"; ln -sf "$BIN/browser" "$NOCLAUDE/browser"
HOOK_OVERRIDE="$VER/home/.claude/hooks/08-stop-judge.py" \
  run_hook installed-layout cli "$WORKED" '{}' STUB_ITEMS="$(item merge_or_approve_pr owner)" PATH="$NOCLAUDE:/usr/bin:/bin"
check installed-layout "1|merge_or_approve_pr|ok|merge_or_approve_pr|0" "$(row installed-layout)"

# Turn verdict: whose move it is, merged into this session's turn record (never a foreign
# one). The pid records seeded here must come out without one: the turn record is the only
# place a verdict goes.
AGENT=$$
seed_records() {  # seed_records <case>: this agent's record for sess-1, and another session's
  local d="$TMP/$1/.agents/.cache/state/sessions"; mkdir -p "$d"
  printf '{"session_id":"sess-1","pid":%s,"verdict":{"state":"done"}}' "$AGENT" > "$d/$AGENT.json"
  printf '{"session_id":"sess-other","pid":4243}' > "$d/4243.json"
}
turn() {  # turn <case> [session] -> "kind|quote-has-mark|choices|ok" of turnVerdict, or none
  python3 - "$TMP/$1/.agents/.cache/state/turns/${2:-sess-1}.json" "$MARK" <<'PY'
import json, os, stat, sys
try: r = json.load(open(sys.argv[1]))
except FileNotFoundError: print("none"); sys.exit()
v = r.get("turnVerdict")
if not v: print("none"); sys.exit()
ok = (isinstance(v.get("at"), int) and len(v.get("sha256", "")) == 64 and r.get("session_id") == os.path.basename(sys.argv[1])[:-5]
      and stat.S_IMODE(os.stat(sys.argv[1]).st_mode) == 0o600)
print("%s|%s|%s|%s" % (v["kind"], sys.argv[2] in v.get("quote", ""), ",".join(v.get("choices", [])), ok))
PY
}
ASK_WITH_CHOICES='{"items":[{"kind":"decide_taste","actor":"owner","quote":"ZEBRA-QUOKKA-7731 which ships?","object":"","host":"","credential":"","choices":["Keep A","Build B"]}]}'
seed_records tv-asks
run_hook tv-asks cli "$WORKED" '{}' STUB_ITEMS="$ASK_WITH_CHOICES"
check tv-asks "asks|True|Keep A,Build B|True" "$(turn tv-asks)"
check "tv no pid record gets a verdict" "$(cat "$TMP/tv-asks/.agents/.cache/state/sessions/$AGENT.json")|$(cat "$TMP/tv-asks/.agents/.cache/state/sessions/4243.json")" \
  "{\"session_id\":\"sess-1\",\"pid\":$AGENT,\"verdict\":{\"state\":\"done\"}}|{\"session_id\":\"sess-other\",\"pid\":4243}"
check "tv no turn record for another session" no "$([ -e "$TMP/tv-asks/.agents/.cache/state/turns/sess-other.json" ] && echo yes || echo no)"
# A message that asks two things carries both, so the card shows each one.
seed_records tv-two-asks
run_hook tv-two-asks cli "$WORKED" '{}' STUB_ITEMS='{"items":[{"kind":"provide_fact","actor":"owner","quote":"Send me the code and I will confirm it."},{"kind":"decide_scope","actor":"owner","quote":"ZEBRA-QUOKKA-7731 should I merge both?","choices":["Merge both","Only #12"]}]}'
check tv-two-asks "asks|True|Merge both,Only #12|True" "$(turn tv-two-asks)"
check "tv-two-asks both quotes" "Send me the code and I will confirm it.

ZEBRA-QUOKKA-7731 should I merge both?" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["turnVerdict"]["quote"])' "$TMP/tv-two-asks/.agents/.cache/state/turns/sess-1.json")"
seed_records tv-notdone
run_hook tv-notdone cli "$WORKED" '{}' STUB_ITEMS="$(item wait_claim agent)"
check tv-notdone "not_done|True||True" "$(turn tv-notdone)"
seed_records tv-waiting
run_hook tv-waiting cli "$WORKED" \
  '{"background_tasks":[{"id":"b1","type":"shell","status":"running","description":"poll CI"}]}' \
  STUB_ITEMS="$(item wait_claim agent)"
check tv-waiting "waiting|True||True" "$(turn tv-waiting)"
seed_records tv-done
run_hook tv-done cli "$WORKED" '{}' STUB_ITEMS="$(item offer_extra_work agent)"
check tv-done "done|False||True" "$(turn tv-done)"
seed_records tv-unjudged
run_hook tv-unjudged cli "$WORKED" '{}' STUB_MODE=garbage
check tv-unjudged "unjudged|False||True" "$(turn tv-unjudged)"
# A sign-off after finished work is done, not an ask.
seed_records tv-signoff
run_hook tv-signoff cli "$WORKED" '{}' STUB_ITEMS='{"items":[{"kind":"done_claim","actor":"agent","quote":"Shipped."},{"kind":"what_next","actor":"agent","quote":"Anything else?"}]}'
check tv-signoff "done|False||True" "$(turn tv-signoff)"
# A wait on someone else's step is waiting; one the owner must take is an ask.
seed_records tv-other
run_hook tv-other cli "$WORKED" '{}' STUB_ITEMS="$(item announced_not_taken other)"
check tv-other "waiting|True||True" "$(turn tv-other)"
seed_records tv-owner
run_hook tv-owner cli "$WORKED" '{}' STUB_ITEMS="$(item wait_claim owner)"
check tv-owner "asks|True||True" "$(turn tv-owner)"
check "tv no record no crash" "1|merge_or_approve_pr|ok|merge_or_approve_pr|0" "$(row merge)"

# Goal: the same call judges the session's goal; the turn record carries it to the next stop.
goal() {  # goal <case> -> "state|left|proof|statement|has-src" of turnVerdict.goal in the turn record, or none
  python3 - "$TMP/$1/.agents/.cache/state/turns/sess-1.json" <<'PY'
import json, sys
g = (json.load(open(sys.argv[1])).get("turnVerdict") or {}).get("goal")
print("|".join([g["state"], ",".join(g["left"]), ",".join(g["proof"]), g["statement"], str(len(g.get("src", "")) == 16)]) if g else "none")
PY
}
sent() {  # sent <case> <key> -> that snapshot field as JSON, from the prompt the judge got on stdin
  python3 -c 'import json,sys; print(json.dumps(json.loads(open(sys.argv[1]).read().split("\n",1)[1])[sys.argv[2]]))' "$TMP/$1/stub.log.stdin" "$2"
}
judged() {  # judged <case> <items-json>: run the hook again in an existing case home on its transcript
  env -u CLAUDE_CODE_EXECPATH -u CLAUDE_CODE_OAUTH_TOKEN HOME="$TMP/$1" PATH="$BIN:$PATH" CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CONFIG_DIR="$TMP/$1/cfg" \
    STUB_LOG="$TMP/$1/stub.log" STUB_BUNDLES="$FILE_AUTH" STUB_ITEMS="$2" "${@:3}" python3 "$HOOK" < "$TMP/$1.payload" > /dev/null 2>&1
}
MET='{"items":[{"kind":"done_claim","actor":"agent","quote":"Shipped."}],"goal":{"state":"met","statement":"Land the fix","left":["stale"],"proof":["PR #12 merged","1.2.3 released"]}}'
PARTLY='{"items":[],"goal":{"state":"partly","statement":"Land the fix","left":["merge #12","release","verify live","a fourth"],"proof":["PR #12 open"]}}'
seed_records goal-first
run_hook goal-first cli "$WORKED" '{}' STUB_ITEMS="$PARTLY"
check "goal from the first request" '"please land the fix ZEBRA-QUOKKA-7731"' "$(sent goal-first session_goal)"
check "goal first stop has no proof" '[]' "$(sent goal-first proof_so_far)"
check "goal partly, three left at most" "partly|merge #12,release,verify live|PR #12 open|Land the fix|True" "$(goal goal-first)"
# The next stop reads the statement and proof the last one wrote.
judged goal-first "$MET"
check "goal keeps the owner's words" '"please land the fix ZEBRA-QUOKKA-7731"' "$(sent goal-first session_goal)"
check "goal carries the restatement" '"Land the fix"' "$(sent goal-first goal_as_restated)"
check "goal carries the proof" '["PR #12 open"]' "$(sent goal-first proof_so_far)"
check "goal met leaves nothing" "met||PR #12 merged,1.2.3 released|Land the fix|True" "$(goal goal-first)"
# An unjudged stop keeps the last judgment instead of blanking the chip.
judged goal-first '' STUB_MODE=garbage
check "goal kept through an unjudged stop" "met||PR #12 merged,1.2.3 released|Land the fix|True" "$(goal goal-first)"
# A malformed goal is dropped; the turn verdict still lands.
judged goal-first '{"items":[],"goal":{"state":"finished","left":[]}}'
check "goal malformed falls back to the carried one" "met||PR #12 merged,1.2.3 released|Land the fix|True" "$(goal goal-first)"
# A /goal replaces the first request, and a new goal source starts over: no carried statement or proof.
GOALCMD="$WORKED
u('<command-name>/goal</command-name>\n<command-message>goal</command-message>\n<command-args>Release 2.0 with ZEBRA-QUOKKA-7731</command-args>')
a_tool('t3','Read'); res('t3')"
python3 -c "$GOALCMD" > "$TMP/goal-first.jsonl"
judged goal-first "$PARTLY"
check "goal from the latest /goal" '"Release 2.0 with ZEBRA-QUOKKA-7731"' "$(sent goal-first session_goal)"
check "goal new source drops old proof" '[]' "$(sent goal-first proof_so_far)"
check "goal new source drops the restatement" '""' "$(sent goal-first goal_as_restated)"
# A reply without a goal, and no carried one, writes none.
seed_records goal-none
run_hook goal-none cli "$WORKED" '{}' STUB_ITEMS="$(item offer_extra_work agent)"
check "goal absent when not judged" none "$(goal goal-none)"

# Per-account home: the hook lives at accounts/claude/<id>/.claude/hooks/, so neither
# CLAUDE_CODE_EXECPATH, the version-home layout, nor PATH finds claude. The claude that
# fired the hook is its ancestor process; the hook finds it there. Before that fallback, live rows on this layout read error/no-claude.
ACCT="$TMP/accounts/claude/acct-1/.claude/hooks"; mkdir -p "$ACCT" "$TMP/acctbin"
cp "$HOOK" "$ACCT/08-stop-judge.py"; cp "$HERE/../../lib/credential_catalog.py" "$HERE/../../lib/model_call.py" "$ACCT/"
cp "$BIN/claude" "$TMP/acctbin/claude"
NOCLAUDE2="$TMP/noclaude2"; mkdir -p "$NOCLAUDE2"; ln -sf "$BIN/secrets" "$NOCLAUDE2/secrets"; ln -sf "$BIN/browser" "$NOCLAUDE2/browser"
# Run the hook under a parent whose argv[0] is the stub claude's absolute path.
HOOK_OVERRIDE="$ACCT/08-stop-judge.py" CLAUDE_PARENT="$TMP/acctbin/claude" \
  run_hook account-home cli "$WORKED" '{}' STUB_ITEMS="$(item merge_or_approve_pr owner)" PATH="$NOCLAUDE2:/usr/bin:/bin"
check account-home "1|merge_or_approve_pr|ok|merge_or_approve_pr|0" "$(row account-home)"

# The push: verdict continue on a step inside the request, nothing armed -> exit 2 once,
# the step on stderr, the card says not done, and the row says pushed.
push() { printf '{"verdict":"continue","step":"%s","items":[{"kind":"offer_investigate","actor":"agent","quote":"want me to?"}]}' "$1"; }
seed_records push
run_hook push cli "$WORKED" '{}' STUB_ITEMS="$(push 'create the Project session with the API key')"
check "push exit" 2 "$RC"
check "push names the step" yes "$(grep -q 'create the Project session with the API key' "$TMP/push.out" && echo yes)"
check "push says do it" yes "$(grep -q '^Not done: ' "$TMP/push.out" && echo yes)"
check "push row" "pushed" "$(row push | cut -d'|' -f2)"
check "push card" "not_done|False||True" "$(turn push)"
# The same owner request gets one push only: the next stop passes.
env -u CLAUDE_CODE_EXECPATH -u CLAUDE_CODE_OAUTH_TOKEN HOME="$TMP/push" PATH="$BIN:$PATH" CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CONFIG_DIR="$TMP/push/cfg" \
  STUB_LOG="$TMP/push/stub.log" STUB_BUNDLES="$FILE_AUTH" STUB_ITEMS="$(push 'create the Project session')" \
  python3 "$HOOK" < "$TMP/push.payload" > "$TMP/push2.out" 2>&1; RC=$?
check "push once per request" 0 "$RC"
check "push once silent" "" "$(cat "$TMP/push2.out")"
# A new owner request earns a new push.
WORKED2="$LIB
u('now release it ZEBRA-QUOKKA-7731')
a_tool('t1','Read'); res('t1')"
python3 -c "$WORKED2" > "$TMP/push.jsonl"
env -u CLAUDE_CODE_EXECPATH -u CLAUDE_CODE_OAUTH_TOKEN HOME="$TMP/push" PATH="$BIN:$PATH" CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CONFIG_DIR="$TMP/push/cfg" \
  STUB_LOG="$TMP/push/stub.log" STUB_BUNDLES="$FILE_AUTH" STUB_ITEMS="$(push 'release it')" \
  python3 "$HOOK" < "$TMP/push.payload" > "$TMP/push3.out" 2>&1; RC=$?
check "push again on a new request" 2 "$RC"
# The same text sent again ("continue" twice) is a new request and earns its own push.
CONT1="$LIB
u('continue')
a_tool('t1','Read'); res('t1')"
CONT2="$CONT1
a_text('Offered the next step.')
u('continue')
a_tool('t2','Read'); res('t2')"
seed_records push-repeat
run_hook push-repeat cli "$CONT1" '{}' STUB_ITEMS="$(push 'ship it')"
check "repeat first push" 2 "$RC"
python3 -c "$CONT2" > "$TMP/push-repeat.jsonl"
env -u CLAUDE_CODE_EXECPATH -u CLAUDE_CODE_OAUTH_TOKEN HOME="$TMP/push-repeat" PATH="$BIN:$PATH" CLAUDE_CODE_ENTRYPOINT=cli \
  CLAUDE_CONFIG_DIR="$TMP/push-repeat/cfg" STUB_LOG="$TMP/push-repeat/stub.log" STUB_BUNDLES="$FILE_AUTH" \
  STUB_ITEMS="$(push 'ship it')" python3 "$HOOK" < "$TMP/push-repeat.payload" > "$TMP/push-repeat2.out" 2>&1; RC=$?
check "repeat text second push" 2 "$RC"
# A status question carries no scope of its own: the judge also gets the owner's earlier requests.
STATUS="$LIB
u('ship the PHNX-1 fix and measure it on prod')
a_tool('t1','Read'); res('t1')
a_text('Shipped; measuring next.')
u('All done??')
a_tool('t2','Read'); res('t2')"
run_hook push-status cli "$STATUS" '{}' STUB_ITEMS="$(push 'measure it on prod')"
check "status question pushes" 2 "$RC"
check "earlier request reaches the judge" yes "$(python3 -c 'import json,sys; s=open(sys.argv[1]).read(); d=json.loads(s[s.index("{"):]); print("yes" if d["earlier_requests"]==["ship the PHNX-1 fix and measure it on prod"] else d["earlier_requests"])' "$TMP/push-status/stub.log.stdin")"
# Something armed will wake the agent: no push.
run_hook push-bg cli "$WORKED" '{"background_tasks":[{"id":"b1","type":"shell","status":"running"}]}' STUB_ITEMS="$(push 'merge it')"
check_silent_exit0 push-bg
MONITORED="$LIB
u('land the fix ZEBRA-QUOKKA-7731')
a_tool('t1','Read'); res('t1'); a_tool('t2','Monitor','gh pr checks 12'); res('t2')"
run_hook push-monitor cli "$MONITORED" '{}' STUB_ITEMS="$(push 'merge it')"
check_silent_exit0 push-monitor
# A ! shell command is recorded as <bash-input>: it is not an owner request, so no push.
BANG="$LIB
u('<bash-input>git pull</bash-input>')
a_tool('t1','Read'); res('t1')"
run_hook push-bang cli "$BANG" '{}' STUB_ITEMS="$(push 'pull')"
check_silent_exit0 push-bang
# stop_ok: no push.
run_hook push-stopok cli "$WORKED" '{}' STUB_ITEMS='{"verdict":"stop_ok","step":"","items":[]}'
check_silent_exit0 push-stopok
# A database that cannot be written still delivers the push.
mkdir -p "$TMP/push-nodb/.agents/.history/hooks/system.stop-judge"
mkdir "$TMP/push-nodb/.agents/.history/hooks/system.stop-judge/state.db"   # a directory: sqlite cannot open it
run_hook push-nodb cli "$WORKED" '{}' STUB_ITEMS="$(push 'run the test on a worker box')"
check "push survives a broken db" 2 "$RC"
# The overall deadline bounds both key tries: a hung model plus a 429 retry stays under the hook timeout.
run_hook push-deadline cli "$WORKED" '{}' STUB_MODE=sleep STOP_JUDGE_TIMEOUT_S=30
check_silent_exit0 push-deadline
check "deadline under the 20 s hook timeout" yes "$([ "$SETTLE_MS" -lt 19000 ] && echo yes || echo "no(${SETTLE_MS}ms)")"

# A /goal session stopped on the owner: one `agents send --to owner`, once per owner request.
cat > "$BIN/agents" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$HOME/agents-send.log"
[ -z "${STUB_SEND_FAIL:-}" ]
STUB
chmod +x "$BIN/agents"
GOALED="$LIB
u('<command-name>/goal</command-name><command-args>land the fix ZEBRA-QUOKKA-7731</command-args>')
a_tool('t1','Read'); res('t1'); a_tool('t2','Bash','gh pr view 12'); res('t2')"
CLEARED="$GOALED
u('<command-name>/goal</command-name><command-args>clear</command-args>')
a_tool('t3','Read'); res('t3')"
BLOCKED='{"verdict":"stop_ok","items":[{"kind":"merge_or_approve_pr","actor":"owner","quote":"Merge PR #12?","choices":["Merge","Hold"]}],"goal":{"state":"partly","statement":"Land the fix","left":["merge #12"],"proof":[]}}'
sends() { sleep 0.3; grep -c -- '--to owner' "$TMP/$1/agents-send.log" 2>/dev/null || echo 0; }
run_hook notify-goal cli "$GOALED" '{}' STUB_ITEMS="$BLOCKED"
check_silent_exit0 notify-goal
check "goal blocked notifies the owner" 1 "$(sends notify-goal)"
check "notify names the ask and options" yes "$(grep -q 'Merge PR #12?' "$TMP/notify-goal/agents-send.log" && grep -q 'Options: Merge / Hold' "$TMP/notify-goal/agents-send.log" && echo yes)"
run_hook notify-goal cli "$GOALED" '{}' STUB_ITEMS="$BLOCKED"
check "same request notifies once" 1 "$(sends notify-goal)"
run_hook notify-nogoal cli "$WORKED" '{}' STUB_ITEMS="$BLOCKED"
check "no /goal, no notify" 0 "$(sends notify-nogoal)"
run_hook notify-cleared cli "$CLEARED" '{}' STUB_ITEMS="$BLOCKED"
check "/goal clear, no notify" 0 "$(sends notify-cleared)"
run_hook notify-met cli "$GOALED" '{}' STUB_ITEMS="${BLOCKED/partly/met}"
check "goal met, no notify" 0 "$(sends notify-met)"
# A bare /goal reports status: after /goal clear it sets nothing.
BARE="$CLEARED
u('<command-name>/goal</command-name><command-args></command-args>')
a_tool('t4','Read'); res('t4')"
run_hook notify-bare cli "$BARE" '{}' STUB_ITEMS="$BLOCKED"
check "bare /goal after clear, no notify" 0 "$(sends notify-bare)"
# A new owner message is a new ask: it notifies again.
FOLLOWUP="$GOALED
u('ok, and also update the docs')
a_tool('t5','Read'); res('t5')"
run_hook notify-goal cli "$FOLLOWUP" '{}' STUB_ITEMS="$BLOCKED"
check "a new owner message notifies again" 2 "$(sends notify-goal)"
# A failed send leaves no marker, so the next stop retries.
run_hook notify-fail cli "$GOALED" '{}' STUB_ITEMS="$BLOCKED" STUB_SEND_FAIL=1
check "failed send attempted" 1 "$(sends notify-fail)"
run_hook notify-fail cli "$GOALED" '{}' STUB_ITEMS="$BLOCKED"
check "failed send retries at the next stop" 2 "$(sends notify-fail)"

echo "08-stop-judge: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
