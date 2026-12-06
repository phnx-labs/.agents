#!/usr/bin/env bash
# Unit test for hooks/lib/session_record.py. merge_fields: it merges into this
# session's existing record only, keeps every other field, and never creates,
# rewrites, or crashes on a missing, corrupt, non-object, or foreign record.
# HOME is a sandbox so the real ~/.agents/.cache never leaks in.
set -u
DIR=$(cd "$(dirname "$0")" && pwd)
LIB="$DIR/.."
pass=0
fail=0
SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT
SESS="$SANDBOX/.agents/.cache/state/sessions"
mkdir -p "$SESS"

check() { if [ "$2" = "$3" ]; then echo "ok   - $1"; pass=$((pass+1)); else echo "FAIL - $1: expected [$3] got [$2]"; fail=$((fail+1)); fi; }
merge() {   # $1 pid -> prints merge_fields' return
  HOME="$SANDBOX" python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import session_record as s; print(s.merge_fields(int(sys.argv[2]), "sid-1", {"verdict": {"state": "done"}}))' "$LIB" "$1"
}

printf '{"session_id":"sid-1","cwd":"/w","pid":11,"ts":1}' > "$SESS/11.json"
check "merges into this session's record" "$(merge 11)" "True"
check "keeps every other field" "$(python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); print(r["cwd"], r["ts"], r["verdict"]["state"])' "$SESS/11.json")" "/w 1 done"

check "missing record is refused" "$(merge 12)" "False"
check "missing record stays missing" "$([ -e "$SESS/12.json" ] && echo yes || echo no)" "no"

for case in 'corrupt:{not json' 'list:[1,2]' 'foreign:{"session_id":"sid-2","pid":13}'; do
  name=${case%%:*}; body=${case#*:}
  printf '%s' "$body" > "$SESS/13.json"
  check "$name record is refused" "$(merge 13)" "False"
  check "$name record is left untouched" "$(cat "$SESS/13.json")" "$body"
done

# merge_turn: the turn record is keyed on the session id, created at the first stop,
# keeps the other hook's field, refuses an id that is not a plain file name, and
# replaces a record that is unreadable or names another session.
TURNS="$SANDBOX/.agents/.cache/state/turns"
turn() {   # $1 session id, $2 JSON fields -> prints merge_turn's return
  HOME="$SANDBOX" python3 -I -c 'import json, sys; sys.path.insert(0, sys.argv[1]); import session_record as s; print(s.merge_turn(sys.argv[2], json.loads(sys.argv[3])))' "$LIB" "$1" "$2"
}
field() { python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); print(r["session_id"], " ".join(sorted(k for k in r if k != "session_id")))' "$1"; }
check "the first stop creates the turn record" "$(turn sid-t1 '{"verdict": {"state": "open"}}')" "True"
check "the turn verdict joins the done verdict" "$(turn sid-t1 '{"turnVerdict": {"kind": "asks"}}')" "True"
check "both verdicts stand in one record" "$(field "$TURNS/sid-t1.json")" "sid-t1 turnVerdict verdict"
check "the record is owner-only" "$(stat -c %a "$TURNS/sid-t1.json" 2>/dev/null || stat -f %Lp "$TURNS/sid-t1.json")" "600"
for bad in '' '../x' 'a/b' '.hidden' 'a..b'; do
  check "id [$bad] is refused" "$(turn "$bad" '{"verdict": {}}')" "False"
done
check "nothing escaped the turns directory" "$(ls "$SANDBOX/.agents/.cache/state" | tr '\n' ' ')" "sessions turns "
printf '{not json' > "$TURNS/sid-t2.json"
check "a corrupt record is replaced" "$(turn sid-t2 '{"verdict": {"state": "done"}}')" "True"
check "the replacement holds only this session" "$(field "$TURNS/sid-t2.json")" "sid-t2 verdict"
printf '{"session_id":"other","turnVerdict":{"kind":"done"}}' > "$TURNS/sid-t3.json"
turn sid-t3 '{"verdict": {"state": "open"}}' >/dev/null
check "a record naming another session is replaced" "$(field "$TURNS/sid-t3.json")" "sid-t3 verdict"
check "the lock is owner-only" "$(stat -c %a "$TURNS/sid-t1.json.lock" 2>/dev/null || stat -f %Lp "$TURNS/sid-t1.json.lock")" "600"
# A new session's first record prunes records and locks untouched for 30 days; a stop
# on an existing session does not scan.
touch -d '40 days ago' "$TURNS/sid-t2.json" "$TURNS/sid-t2.json.lock" 2>/dev/null || touch -t "$(date -v-40d +%Y%m%d%H%M)" "$TURNS/sid-t2.json" "$TURNS/sid-t2.json.lock"
turn sid-t1 '{"verdict": {"state": "done"}}' >/dev/null
check "a stop on a known session prunes nothing" "$([ -e "$TURNS/sid-t2.json" ] && echo kept || echo gone)" "kept"
turn sid-t4 '{"verdict": {"state": "done"}}' >/dev/null
check "a new session prunes a 40-day-old record" "$([ -e "$TURNS/sid-t2.json" ] && echo kept || echo gone)" "gone"
check "and its lock" "$([ -e "$TURNS/sid-t2.json.lock" ] && echo kept || echo gone)" "gone"
check "and keeps a current one" "$([ -e "$TURNS/sid-t1.json" ] && echo kept || echo gone)" "kept"
# read_turn: the stop judge reads the last stop's goal from here.
read_turn() { HOME="$SANDBOX" python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import session_record as s; r = s.read_turn(sys.argv[2]); print(sorted(r))' "$LIB" "$1"; }
check "read_turn returns this session's record" "$(read_turn sid-t1)" "['session_id', 'turnVerdict', 'verdict']"
check "read_turn of a missing record is empty" "$(read_turn sid-none)" "[]"
printf '{"session_id":"other"}' > "$TURNS/sid-t5.json"
check "read_turn refuses a record naming another session" "$(read_turn sid-t5)" "[]"
check "read_turn refuses a path-like id" "$(read_turn ../sid-t1)" "[]"

# started_own_session: this live shell ($$) reported its own SessionStart only
# when its record names it, carries an id, and was written after it started.
if [ "$(uname -s)" = Linux ]; then
  own() { HOME="$SANDBOX" python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import session_record as s; print(s.started_own_session(int(sys.argv[2])))' "$LIB" "$$"; }
  now=$(date +%s)
  printf '{"session_id":"sid-own","pid":%s,"ts":%s}' "$$" "$now" > "$SESS/$$.json"
  check "a current record is its own session" "$(own)" "True"
  printf '{"session_id":"sid-own","pid":%s,"ts":1}' "$$" > "$SESS/$$.json"
  check "a record older than the process is not (pid reuse)" "$(own)" "False"
  printf '{"session_id":"sid-own","pid":%s,"ts":%s}' "$(($$ + 1))" "$now" > "$SESS/$$.json"
  check "a record naming another pid is not" "$(own)" "False"
  printf '{"session_id":"","pid":%s,"ts":%s}' "$$" "$now" > "$SESS/$$.json"
  check "a record without a session id is not" "$(own)" "False"
  rm -f "$SESS/$$.json"
  check "no record is not" "$(own)" "False"
fi

echo "session_record: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
