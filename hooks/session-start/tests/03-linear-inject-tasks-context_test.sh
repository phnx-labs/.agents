#!/usr/bin/env bash
# Tests for 03-linear-inject-tasks-context.sh — the SessionStart Linear brief.
# curl and agents are stubbed via PATH shims; no network, no keychain, no broker.
# Critical-path assertions:
#   - credentials come from the Linear CLI's plaintext config.json
#     (LINEAR_CLI_CONFIG fixture); env vars still win
#   - the hook resolves the cwd's project via `agents projects`, but NEVER
#     touches `secrets` or the standalone `secrets` CLI (no keychain /
#     Touch ID / broker path)
#   - Active initiatives render first as ranked Goals, then the company week goal
#     (named cycle only) and the key owner's Weekly and Daily goal with to-dos, or
#     a nudge when no day goal is set, all inside the first 2 KB Claude Code previews
#   - at most five tickets follow: this agent's native delegations in the cwd's
#     project, by priority, never one assigned to another person
#   - what `linear tasks` answers on demand (team, milestones, descriptions) stays out

HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK="$HERE/../03-linear-inject-tasks-context.sh"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

fail=0
check_contains() { if printf '%s' "$2" | grep -qF -- "$3"; then echo "ok   - $1"; else echo "FAIL - $1: output missing [$3]"; fail=1; fi; }
check_absent()   { if printf '%s' "$2" | grep -qF -- "$3"; then echo "FAIL - $1: output contains [$3]"; fail=1; else echo "ok   - $1"; fi; }

# --- stubs -------------------------------------------------------------------
mkdir -p "$SANDBOX/bin"

# agents: the hook resolves the cwd's project through `agents projects`, so the
# binary IS invoked — what must never happen is a SECRETS-shaped invocation,
# which is the path that can reach the keychain, pop Touch ID, or block on the
# broker. Any `secrets …` call is recorded and fails the run; the
# read-only `projects` subcommands answer from ~/.agents/projects/*.yaml.
# (08-inject-repo-inflight.sh already shells `agents ps` from
# SessionStart on the same budget, so calling the CLI here is established.)
#
# `view` deliberately answers with no match by default: these fixtures set the
# cwd by basename, which is what exercises the fallback fuzz. The project-def
# path gets its own case below (AGENTS_VIEW_JSON).
cat > "$SANDBOX/bin/agents" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  secrets) echo "agents-secrets-invoked: $*" >> "$AGENTS_CALLS"; exit 1 ;;
esac
if [ "$1" = "projects" ] && [ "$2" = "view" ]; then
  printf '%s\n' "${AGENTS_VIEW_JSON:-{\"name\":null\}}"
  exit 0
fi
exit 1
STUB

# The secrets engine now also ships as the standalone `secrets` executable
# (PHNX-3989). A SessionStart hook must never reach it in EITHER spelling, so the
# bare `secrets` command is stubbed to record and fail exactly like the
# `secrets` twin above; the same assertion (section 7) covers both.
cat > "$SANDBOX/bin/secrets" <<'STUB'
#!/usr/bin/env bash
echo "secrets-invoked: $*" >> "$AGENTS_CALLS"; exit 1
STUB

# Default curl stub: rich multi-project payload used by most tests.
# Overridden per-test via CURL_PAYLOAD when needed.
export CURL_PAYLOAD="$SANDBOX/payload.json"
cat > "$CURL_PAYLOAD" <<'JSON'
{
  "data": {
    "initiatives": {
      "nodes": [
        {"name": "Retired goal", "description": "Retired.", "content": null, "status": "Canceled", "targetDate": null, "sortOrder": 0, "projects": {"nodes": []}},
        {"name": "Example goal - ship v1", "description": "Short line.", "content": "Win: ship v1.\n\nNot now: the side quest.", "status": "Active", "targetDate": "2030-01-01", "sortOrder": 1, "projects": {"nodes": [{"name": "Rush App"}]}}
      ]
    },
    "users": {
      "nodes": [
        {"displayName": "Muqsit", "email": "m@example.com", "active": true, "app": false, "guest": false},
        {"displayName": "claude", "email": "claude@linear.app", "active": true, "app": true, "guest": false},
        {"displayName": "codex", "email": "codex@linear.app", "active": true, "app": true, "guest": false}
      ]
    },
    "team": {
      "projects": {
        "nodes": [
          {
            "name": "Agents CLI",
            "state": "backlog",
            "progress": 0.84,
            "projectMilestones": {
              "nodes": [
                {"name": "Factory converts strategy to shipped outcomes", "targetDate": "2026-09-15", "progress": 10, "sortOrder": 1},
                {"name": "Factory reliability — self-heals", "targetDate": "2099-09-30", "progress": 0.0, "sortOrder": 2},
                {"name": "Fleet reliability — green CI", "targetDate": "2026-08-12", "progress": 100, "sortOrder": 3},
                {"name": "Nearly there milestone", "targetDate": "2099-01-01", "progress": 99.6, "sortOrder": 4}
              ]
            },
            "issues": {
              "nodes": [
                {"identifier": "RUSH-1", "title": "Urgent agents-cli bug", "priority": 1, "state": {"name": "Todo", "type": "unstarted"}, "assignee": {"displayName": "Muqsit"}},
                {"identifier": "RUSH-2", "title": "Medium agents-cli task", "priority": 3, "state": {"name": "Todo", "type": "unstarted"}, "assignee": null}
              ]
            }
          },
          {
            "name": "Rush App",
            "state": "started",
            "progress": 0.5,
            "projectMilestones": {
              "nodes": [
                {"name": "First paying users", "targetDate": "2026-08-15", "progress": 0.4, "sortOrder": 1}
              ]
            },
            "issues": {
              "nodes": [
                {"identifier": "RUSH-99", "title": "Rush onboarding polish", "priority": 2, "state": {"name": "Doing", "type": "started"}, "assignee": {"displayName": "Muqsit"}}
              ]
            }
          },
          {
            "name": "On Hold",
            "state": "planned",
            "status": {"name": "Paused", "type": "planned"},
            "progress": 0.9,
            "projectMilestones": {"nodes": []},
            "issues": {"nodes": []}
          },
          {
            "name": "Old Stuff",
            "state": "completed",
            "progress": 1.0,
            "projectMilestones": {"nodes": []},
            "issues": {"nodes": []}
          }
        ]
      },
      "myOpenIssues": {
        "nodes": [
          {
            "identifier": "RUSH-10",
            "title": "Claude is the delegate",
            "description": "Delegated to Claude natively.",
            "priority": 1,
            "state": {"name": "Todo", "type": "unstarted"},
            "assignee": {"name": "Muqsit"},
            "delegate": {"name": "Claude"},
            "labels": {"nodes": [{"name": "engineering"}]},
            "project": {"name": "Agents CLI"}
          }
        ],
        "pageInfo": {"hasNextPage": false}
      },
      "activeCycle": {
        "name": "Cycle 23",
        "startsAt": "2026-08-04T00:00:00.000Z",
        "endsAt": "2026-08-11T00:00:00.000Z",
        "issues": {
          "nodes": [
            {
              "identifier": "RUSH-10",
              "title": "Claude is the delegate",
              "description": "Delegated to Claude natively.",
              "priority": 1,
              "state": {"name": "Todo", "type": "unstarted"},
              "assignee": {"name": "Muqsit"},
              "delegate": {"name": "Claude"},
              "labels": {"nodes": [{"name": "engineering"}]},
              "project": {"name": "Agents CLI"}
            },
            {
              "identifier": "RUSH-11",
              "title": "Codex is the delegate",
              "description": "Delegated to Codex natively.",
              "priority": 2,
              "state": {"name": "Doing", "type": "started"},
              "assignee": {"name": "Muqsit"},
              "delegate": {"name": "Codex"},
              "labels": {"nodes": []},
              "project": {"name": "Agents CLI"}
            },
            {
              "identifier": "RUSH-12",
              "title": "Stale label, no delegate",
              "description": "Carries agent:claude but nobody is delegated.",
              "priority": 3,
              "state": {"name": "Todo", "type": "unstarted"},
              "assignee": {"name": "Muqsit"},
              "delegate": null,
              "labels": {"nodes": [{"name": "agent:claude"}]},
              "project": {"name": "Rush App"}
            }
          ]
        }
      }
    }
  }
}
JSON

# Pristine copy of the rich fixture. Several cases below write their own JSON
# over "$CURL_PAYLOAD" *in place* rather than repointing it, so restoring
# CURL_PAYLOAD to the original PATH does not restore its CONTENT. A later case
# that needs the rich payload points at this untouched copy instead.
cp "$CURL_PAYLOAD" "$SANDBOX/payload-rich.json"

cat > "$SANDBOX/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CURL_ARGS"
cat "$CURL_PAYLOAD"
STUB
chmod +x "$SANDBOX/bin/agents" "$SANDBOX/bin/secrets" "$SANDBOX/bin/curl"
export PATH="$SANDBOX/bin:$PATH"
export AGENTS_CALLS="$SANDBOX/agents-calls"
export CURL_ARGS="$SANDBOX/curl-args"

# Fixture Linear CLI config.
cat > "$SANDBOX/config.json" <<'JSON'
{"teamId": "team-uuid-1", "apiKey": "lin_api_fixture_key"}
JSON

# Fake a cwd that matches Agents CLI via git-less basename.
mkdir -p "$SANDBOX/work/agents-cli"
cd "$SANDBOX/work/agents-cli" || exit 1

# --- 1. credentials from config.json: projects + milestones render -------------
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" env -u LINEAR_API_KEY -u LINEAR_TEAM_ID \
  bash "$HOOK" 2>/dev/null)
check_contains "config.json creds: goals render"           "$out" "## Goals (1, ranked)"
check_contains "config.json creds: ticket renders"         "$out" "- **RUSH-10** (Urgent, Todo) Claude is the delegate"
check_contains "brief says where the rest is"              "$out" "--by-milestone"
check_contains "fixture apiKey reached Authorization"      "$(cat "$CURL_ARGS" 2>/dev/null)" "Authorization: lin_api_fixture_key"
check_absent   "no team roster"                            "$out" "m@example.com"
check_absent   "no milestones"                             "$out" "Factory converts strategy"
check_absent   "no ticket descriptions"                    "$out" "Delegated to Claude natively."
check_absent   "another agent's delegation is not listed"  "$out" "RUSH-11"

# --- 2. env vars win over config.json -----------------------------------------
rm -f "$CURL_ARGS"
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" LINEAR_API_KEY="lin_api_env_key" LINEAR_TEAM_ID="team-env" \
  bash "$HOOK" 2>/dev/null)
check_contains "env creds: brief renders"                  "$out" "## Goals (1, ranked)"
check_contains "env apiKey beats fixture on the wire"      "$(cat "$CURL_ARGS" 2>/dev/null)" "Authorization: lin_api_env_key"

# --- 3. no config, no env: one-line skip, exit 0 -------------------------------
rm -f "$CURL_ARGS"
out=$(LINEAR_CLI_CONFIG="$SANDBOX/missing.json" env -u LINEAR_API_KEY -u LINEAR_TEAM_ID HOME="$SANDBOX/nohome" \
  bash "$HOOK" 2>/dev/null); rc=$?
[ "$rc" = "0" ] && echo "ok   - missing creds exit 0" || { echo "FAIL - missing creds rc=$rc"; fail=1; }
check_contains "missing creds: skip line names the fix"    "$out" "linear setup"
check_absent   "missing creds: no curl attempted"          "$(cat "$CURL_ARGS" 2>/dev/null || echo none)" "linear.app/graphql"

# --- 4. malformed config.json: degrades to the same skip, exit 0 ---------------
echo "not json {{{" > "$SANDBOX/bad.json"
out=$(LINEAR_CLI_CONFIG="$SANDBOX/bad.json" env -u LINEAR_API_KEY -u LINEAR_TEAM_ID \
  bash "$HOOK" 2>/dev/null); rc=$?
[ "$rc" = "0" ] && echo "ok   - malformed config exit 0" || { echo "FAIL - malformed config rc=$rc"; fail=1; }
check_contains "malformed config: skip line"               "$out" "Linear context skipped"

# --- 5. tickets route by native delegate, per AGENT_SELF -----------------------
CLAUDE_PAYLOAD="$CURL_PAYLOAD"
# variant <file> <python>: the rich payload, edited through `d` and `issue()`.
variant() {
  export CURL_PAYLOAD="$SANDBOX/$1"
  python3 - "$CLAUDE_PAYLOAD" "$CURL_PAYLOAD" "$2" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
team = d["data"]["team"]
def issue(ident, project="Agents CLI", priority=1, **extra):
    return dict({"identifier": ident, "title": f"{ident} work", "priority": priority,
                 "state": {"name": "Todo"}, "assignee": None, "delegate": {"name": "Claude"},
                 "project": {"name": project}}, **extra)
def mine(rows, more=False):
    team["myOpenIssues"] = {"nodes": rows, "pageInfo": {"hasNextPage": more}}
exec(sys.argv[3])
json.dump(d, open(sys.argv[2], "w"))
PY
}
run() { # $1 agent name
  LINEAR_CLI_CONFIG="$SANDBOX/config.json" env -u LINEAR_API_KEY -u LINEAR_TEAM_ID AGENT_SELF="$1" bash "$HOOK" 2>/dev/null
}

rm -f "$CURL_ARGS"
out=$(run claude)
check_contains "header names project and delegate"          "$out" "### Top 1 of 1 open in Agents CLI (delegated to claude)"
check_contains "delegate filter is sent to Linear"         "$(cat "$CURL_ARGS")" 'eqIgnoreCase: \"claude\"'
run codex >/dev/null
check_contains "codex identity reaches the query"          "$(cat "$CURL_ARGS")" 'eqIgnoreCase: \"codex\"'

# A hostile name reaches neither the query nor the context.
rm -f "$CURL_ARGS"
out=$(run 'grok" } } evil: issues(first: 1) { nodes { id ')
check_absent   "injection stripped from the query"         "$(cat "$CURL_ARGS")" "evil:"
check_absent   "injection stripped from the brief"         "$out" "evil:"
check_contains "brief prints the sanitized name"           "$out" "delegated to grokevilissuesfirst1nodesid"

# Five shown, most urgent first; priority 0 means none set and ranks last.
variant overflow.json 'mine([issue("RUSH-800", priority=0)] + [issue(f"RUSH-80{i}", priority=3) for i in range(1, 6)] + [issue("RUSH-899", priority=1)], more=True)'
out=$(run claude)
check_contains "capped count is marked as truncated"       "$out" "### Top 5 of 7+ open in Agents CLI"
check_contains "only five are listed"                      "$(printf '%s\n' "$out" | grep -c '^- \*\*RUSH-')" "5"
check_contains "urgent leads"                              "$(printf '%s\n' "$out" | grep -m1 '^- \*\*RUSH-')" "RUSH-899"
check_absent   "unprioritized ranks last"                  "$out" "RUSH-800"

# The cwd's project scopes the list; the rest is one line.
variant crossproj.json 'mine([issue("RUSH-700"), issue("RUSH-701", "Rush App")])'
out=$(run claude)
check_contains "focus ticket listed"                       "$out" "RUSH-700"
check_absent   "other project's ticket not listed"         "$out" "RUSH-701"
check_contains "other projects counted"                    "$out" "+1 delegated to you in other projects"
mkdir -p "$SANDBOX/work/nomatch-dir"
out=$(cd "$SANDBOX/work/nomatch-dir" && run claude)
check_contains "unbound cwd lists every project, tagged"   "$out" "- **RUSH-701** (Urgent, Todo) {Rush App}"
check_contains "unbound cwd header is unscoped"            "$out" "### Top 2 of 2 open (delegated to claude)"

# A ticket assigned to another person is theirs.
variant assigned.json 'mine([issue("RUSH-710", assignee={"isMe": False}), issue("RUSH-711", assignee={"isMe": True})])'
out=$(run claude)
check_absent   "someone else's ticket hidden"              "$out" "RUSH-710"
check_contains "the key owner's ticket shown"              "$out" "RUSH-711"

# Nothing delegated: undelegated cycle work in this project, else a plain line.
variant fallback.json 'mine([]); team["activeCycle"]["issues"]["nodes"].append(issue("RUSH-720", delegate=None))'
out=$(run claude)
check_contains "falls back to undelegated cycle work"      "$out" "### Top 1 of 1 open in Agents CLI (in this cycle, not delegated)"
check_contains "fallback lists the free ticket"            "$out" "RUSH-720"
check_absent   "fallback skips delegated work"             "$out" "RUSH-11"
variant no-mine.json 'team.pop("myOpenIssues")'
out=$(run claude); rc=$?
check_contains "missing queue exits 0"                     "$rc" "0"
check_contains "missing queue says so"                     "$out" "No open tickets for you in Agents CLI this cycle."
export CURL_PAYLOAD="$CLAUDE_PAYLOAD"

# --- 5h. GraphQL errors degrade to one line, exit 0 ---------------------------
export CURL_PAYLOAD="$SANDBOX/payload-errors.json"
cat > "$CURL_PAYLOAD" <<'JSON'
{"data": null, "errors": [{"message": "Field 'delegate' doesn't exist on type 'IssueFilter'"}]}
JSON
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" env -u LINEAR_API_KEY -u LINEAR_TEAM_ID \
  bash "$HOOK" 2>/dev/null); rc=$?
[ "$rc" = "0" ] && echo "ok   - GraphQL error exit 0" || { echo "FAIL - GraphQL error rc=$rc"; fail=1; }
check_contains "GraphQL error: one-line message"           "$out" "Linear query failed"
export CURL_PAYLOAD="$CLAUDE_PAYLOAD"

# --- 6. empty-team payload still clean ----------------------------------------
cat > "$CURL_PAYLOAD" <<'JSON'
{"data":{"users":{"nodes":[{"displayName":"Muqsit","email":"m@example.com","active":true,"app":false,"guest":false}]},"team":{"projects":{"nodes":[]},"activeCycle":null}}}
JSON
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" env -u LINEAR_API_KEY -u LINEAR_TEAM_ID \
  bash "$HOOK" 2>/dev/null)
check_contains "empty team: goals header"                  "$out" "## Goals"
check_contains "empty team: no tickets"                    "$out" "No open tickets for you this cycle."
check_absent   "empty team: no failure"                    "$out" "Linear query failed"

# --- 6b. worst-case latency fits the registered hook timeout -------------------
# An overrun is not a degraded brief: the hook is killed and nothing prints. So the
# request's --max-time plus every `_to <secs>` must stay under the `timeout:`
# agents.yaml registers, with room for the interpreters a busy machine starts slowly.
brief_t=$(grep -o -- '--max-time [0-9][0-9]*' "$HOOK" | awk '{s += $2} END {print s+0}')
to_total=$(grep -o -- '_to [0-9][0-9]*' "$HOOK" | awk '{s += $2} END {print s+0}')
declared=$(awk '/^  linear-tasks:/{f=1} f&&/timeout:/{print $2; exit}' "$HERE/../../../agents.yaml" 2>/dev/null)
declared="${declared:-15}"
worst=$(( brief_t + to_total ))
RUNTIME_MARGIN=3
if [ "$brief_t" -gt 0 ] && [ $(( worst + RUNTIME_MARGIN )) -le "$declared" ]; then
  echo "ok   - worst-case ${worst}s + ${RUNTIME_MARGIN}s runtime fits the registered ${declared}s timeout"
else
  echo "FAIL - worst case ${worst}s + ${RUNTIME_MARGIN}s runtime margin exceeds the registered ${declared}s hook timeout"; fail=1
fi

# --- 7. no secrets-shaped invocation (no keychain / Touch ID path) ------------
# The narrow invariant: credentials come from the plaintext Linear CLI config,
# never from `secrets` or the standalone `secrets` CLI, so a SessionStart
# hook can never pop biometry or block on the broker. Both spellings are stubbed
# to record into $AGENTS_CALLS. Read-only `agents projects` calls are expected.
if [ -f "$AGENTS_CALLS" ]; then
  echo "FAIL - hook reached the secrets path: $(cat "$AGENTS_CALLS")"; fail=1
else
  echo "ok   - secrets never invoked"
fi

# --- 8. a project def scopes the brief, whatever the folder is called ----------
# The case above overwrote the shared fixture file, so use the pristine copy.
CLAUDE_PAYLOAD="$SANDBOX/payload-rich.json"
variant def.json 'mine([issue("RUSH-700"), issue("RUSH-701", "Rush App")])'
out=$(AGENTS_VIEW_JSON='{"name":"app","linear":{"name":"Rush App"}}' run claude)
check_contains "project def beats the folder name"    "$out" "open in Rush App (delegated to claude)"
# A def naming nothing live (the board renamed it) falls back to the folder name.
out=$(AGENTS_VIEW_JSON='{"name":"app","linear":{"name":"Nothing Named This"}}' run claude)
check_contains "stale def falls back to the folder"   "$out" "open in Agents CLI (delegated to claude)"

# --- Goals: Active initiatives first, ranked, with brief + projects -----------
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" CURL_PAYLOAD="$SANDBOX/payload-rich.json" \
  env -u LINEAR_API_KEY -u LINEAR_TEAM_ID bash "$HOOK" 2>/dev/null)
check_contains "goals section rendered"               "$out" "## Goals (1, ranked)"
check_contains "goal heading carries rank + target"   "$out" "### 1. Example goal - ship v1 · by 2030-01-01 ("
check_contains "goal brief prefers content"           "$out" "Not now: the side quest."
check_absent   "short description not duplicated"     "$out" "Short line."
check_absent   "canceled initiative hidden"           "$out" "Retired goal"
first_section=$(printf '%s\n' "$out" | grep -m1 '^## ')
check_contains "goals render before everything else"  "$first_section" "## Goals"
check_contains "closing line ranks by goal"           "$out" "Work that moves goal 1 comes first"

# initiatives.nodes null must not take the whole brief down with it.
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["data"]["initiatives"]={"nodes": None}; json.dump(d,open(sys.argv[2],"w"))' \
  "$SANDBOX/payload-rich.json" "$SANDBOX/payload-null-inits.json"
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" CURL_PAYLOAD="$SANDBOX/payload-null-inits.json" \
  env -u LINEAR_API_KEY -u LINEAR_TEAM_ID bash "$HOOK" 2>/dev/null)
check_absent   "null initiatives: no failure line"    "$out" "Linear query failed"
check_absent   "null initiatives: no ranked goals"    "$out" "## Goals ("
check_contains "null initiatives: tickets survive"    "$out" "RUSH-10"

# --- Goals: week and day goals under the company goal --------------------------
# The rich fixture has an unnamed cycle ("Cycle 23") and no goal issues: no
# company week line, no personal lines, and the one-line nudge for a day goal.
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" CURL_PAYLOAD="$SANDBOX/payload-rich.json" \
  env -u LINEAR_API_KEY -u LINEAR_TEAM_ID bash "$HOOK" 2>/dev/null)
check_absent   "unnamed cycle: no company week line"  "$out" "This week (company)"
check_absent   "no week goal: no personal week line"  "$out" "This week (Muqsit)"
check_contains "no day goal: one nudge line"          "$out" "No daily goal set for today — ask the owner or run \`linear goals set day\`"
check_contains "day-goal query is due today"          "$(cat "$CURL_ARGS" 2>/dev/null)" "dueDate: { eq: \\\"$(date +%F)\\\" }"

# A named cycle, a Weekly goal in it, and today's Daily goal with to-dos. The
# brief is long enough that it must be trimmed for the goal lines to land in the
# 2 KB Claude Code previews.
python3 - "$SANDBOX/payload-rich.json" "$SANDBOX/payload-goals.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["data"]["initiatives"]["nodes"][1]["content"] = "Win: ship v1. " + "Example brief sentence that runs long. " * 60
d["data"]["team"]["activeCycle"]["name"] = "Example week goal: demo ships"
d["data"]["viewer"] = {"name": "Muqsit", "displayName": "muqsit"}
d["data"]["myWeekGoals"] = {"nodes": [
    {"identifier": "RUSH-500", "title": "Last week's goal", "dueDate": "2000-01-01", "cycle": {"isActive": False}},
    {"identifier": "RUSH-501", "title": "Example weekly goal", "dueDate": "2026-08-11", "cycle": {"isActive": True}},
]}
d["data"]["myDayGoal"] = {"nodes": [{"identifier": "RUSH-510", "title": "Example daily goal", "children": {"nodes": [
    {"identifier": "RUSH-513", "title": "Third to-do", "state": {"type": "unstarted"}},
    {"identifier": "RUSH-512", "title": "Dropped to-do", "state": {"type": "canceled"}},
    {"identifier": "RUSH-511", "title": "First to-do", "state": {"type": "completed"}},
]}}]}
json.dump(d, open(sys.argv[2], "w"))
PY
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" CURL_PAYLOAD="$SANDBOX/payload-goals.json" \
  env -u LINEAR_API_KEY -u LINEAR_TEAM_ID bash "$HOOK" 2>/dev/null)
head2k=$(printf '%s' "$out" | head -c 2048)
check_contains "named cycle: company week line"       "$head2k" "**This week (company):** Example week goal: demo ships"
check_contains "week goal: active-cycle issue"        "$head2k" "**This week (muqsit):** Example weekly goal (RUSH-501) · **overdue**, was due 2026-08-11"
check_absent   "week goal: past issue skipped"        "$out"    "Last week's goal"
check_contains "day goal: title and tally"            "$head2k" "**Today (muqsit):** Example daily goal (RUSH-510) · 1/2 done"
check_contains "day goal: done to-do checked"         "$head2k" "- [x] RUSH-511 First to-do"
check_contains "day goal: open to-do unchecked"       "$head2k" "- [ ] RUSH-513 Third to-do"
check_absent   "day goal: canceled to-do hidden"      "$out"    "Dropped to-do"
check_absent   "day goal: no nudge line"              "$out"    "No daily goal set"
check_absent   "long brief is trimmed"                "$(printf '%s\n' "$out" | awk 'length > 320')" "Example brief"
first_todo=$(printf '%s' "$out" | grep -n "RUSH-511" | head -1 | cut -d: -f1)
last_todo=$(printf '%s' "$out" | grep -n "RUSH-513" | head -1 | cut -d: -f1)
if [ -n "$first_todo" ] && [ -n "$last_todo" ] && [ "$first_todo" -lt "$last_todo" ]; then
  echo "ok   - to-dos listed in creation order"
else
  echo "FAIL - to-dos out of creation order (511 at $first_todo, 513 at $last_todo)"; fail=1
fi
team_at=$(printf '%s' "$out" | grep -n "^### Top" | head -1 | cut -d: -f1)
if [ -n "$team_at" ] && [ "$last_todo" -lt "$team_at" ]; then
  echo "ok   - goal lines sit inside the Goals block"
else
  echo "FAIL - goal lines fall outside the Goals block"; fail=1
fi

# Five Active initiatives with long briefs share one budget, so the day line
# still lands inside the 2 KB preview.
python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
g = d["data"]["initiatives"]["nodes"][1]
d["data"]["initiatives"]["nodes"] = [dict(g, name=f"Example goal {i}", sortOrder=i) for i in range(5)]
json.dump(d, open(sys.argv[2], "w"))
' "$SANDBOX/payload-goals.json" "$SANDBOX/payload-many-goals.json"
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" CURL_PAYLOAD="$SANDBOX/payload-many-goals.json" \
  env -u LINEAR_API_KEY -u LINEAR_TEAM_ID bash "$HOOK" 2>/dev/null)
check_contains "five initiatives: all ranked"         "$out" "### 5. Example goal 4"
check_contains "five initiatives: day line in 2 KB"   "$(printf '%s' "$out" | head -c 2048)" "- [ ] RUSH-513 Third to-do"

# An update under 36 hours old is shown instead of the brief; an old one is not.
for age in 1 72; do
  python3 -c '
import datetime, json, sys
d = json.load(open(sys.argv[1]))
at = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=int(sys.argv[3]))
d["data"]["initiatives"]["nodes"][1]["lastUpdate"] = {"body": "Example pulse numbers", "createdAt": at.isoformat()}
json.dump(d, open(sys.argv[2], "w"))
' "$SANDBOX/payload-rich.json" "$SANDBOX/payload-pulse-$age.json" "$age"
done
out=$(CURL_PAYLOAD="$SANDBOX/payload-pulse-1.json" run claude)
check_contains "fresh pulse shown"                    "$out" "Example pulse numbers"
check_absent   "fresh pulse replaces the brief"       "$out" "Not now: the side quest."
out=$(CURL_PAYLOAD="$SANDBOX/payload-pulse-72.json" run claude)
check_absent   "old pulse hidden"                     "$out" "Example pulse numbers"
check_contains "old pulse leaves the brief"           "$out" "Not now: the side quest."

# No initiative still yields a Goals block, so the day-goal nudge is never lost.
out=$(LINEAR_CLI_CONFIG="$SANDBOX/config.json" CURL_PAYLOAD="$SANDBOX/payload-null-inits.json" \
  env -u LINEAR_API_KEY -u LINEAR_TEAM_ID bash "$HOOK" 2>/dev/null)
check_contains "no initiative: bare Goals header"     "$(printf '%s\n' "$out" | grep -m1 '^## ')" "## Goals"
check_contains "no initiative: day-goal nudge"        "$out" "No daily goal set for today"

exit $fail
