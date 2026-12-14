#!/bin/bash
# SessionStart hook: inject a short Linear brief at start —
#   goals (active initiatives) · this week · today · your top tickets.
#
# Credentials: ONLY the Linear CLI's plaintext config at
#   ~/.linear-cli/config.json  (apiKey + teamId, 0600, written by `linear setup`)
# or LINEAR_API_KEY + LINEAR_TEAM_ID already in the env.
#
# NEVER uses `secrets` or the standalone `secrets` CLI, the keychain,
# Touch ID, or any secrets bundle —
# a SessionStart hook must not pop biometry or hang (macOS/Linux/Windows). The
# LINEAR_CLI_CONFIG env var overrides the config path for tests.
#
# Every session pays for these bytes, so the brief carries only what decides what
# to work on next; `linear tasks` and `linear projects` hold the rest.
#   1. Goals — Active Linear initiatives, ranked, each with its newest update (or
#      its brief). There is no other goal store, so a stale goal is fixed in
#      Linear, not in a rule file. Below them: the company week goal (the active
#      cycle's name), and the API-key owner's "Weekly goal" and today's "Daily
#      goal" issues with their sub-issues as to-dos.
#   2. Top tickets — the work delegated to this agent in the cwd's project, by
#      priority. Claude Code previews only the first 2 KB of hook output.

# Which agent/harness is running this hook (for the "Your Tasks" bucket). The
# script's own path names the agent on every launch path; AGENT_SELF overrides.
self_path=$(realpath "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]}")
AGENT_SELF="${AGENT_SELF:-$(printf '%s' "$self_path" | sed -n 's#.*/versions/\([^/]*\)/.*#\1#p')}"
export AGENT_SELF="${AGENT_SELF:-claude}"
# The name is interpolated into a GraphQL string literal below AND printed into
# every session's injected context. It comes from a path segment or the
# environment, so strip anything that isn't a plain agent name — otherwise a
# hostile value injects either query syntax or arbitrary text (newlines included)
# into the prompt. Everything downstream reads the sanitized value.
AGENT_SELF_SAFE=$(printf '%s' "$AGENT_SELF" | tr -cd 'A-Za-z0-9_-')
export AGENT_SELF_SAFE="${AGENT_SELF_SAFE:-claude}"

# Portable timeout. macOS ships neither `timeout` nor `gtimeout`, and the old
# fallback here ran the command BARE — so on every Mac on this fleet nothing was
# bounded at all, and a hung call took the whole hook past its manifest timeout,
# which delivers zero bytes rather than a degraded brief. Emulate it instead:
# run the command in the background with a watchdog that kills it.
#
# The watchdog's own output is discarded so a command substitution around this
# closes when the command does, not when the watchdog does.
# Emulation runs through python3, which this hook already hard-depends on, not
# through bash job control. Two things the obvious bash version gets wrong:
# killing the child's pid leaves ITS children holding the pipe (a `$(...)` then
# still blocks for the full duration), and a backgrounded job silently loses
# stdin. `start_new_session` + `killpg` kills the whole subtree, and the
# std streams are inherited.
_to() {
  local secs="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout "$secs" "$@"; return $?; fi
  if command -v gtimeout >/dev/null 2>&1; then gtimeout "$secs" "$@"; return $?; fi
  command -v python3 >/dev/null 2>&1 || { "$@"; return $?; }
  python3 -c '
import os, signal, subprocess, sys
secs = float(sys.argv[1])
try:
    p = subprocess.Popen(sys.argv[2:], start_new_session=True)
except (FileNotFoundError, PermissionError):
    sys.exit(127)
try:
    sys.exit(p.wait(timeout=secs))
except subprocess.TimeoutExpired:
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(os.getpgid(p.pid), sig)
        except Exception:
            pass
        try:
            p.wait(timeout=1)
            break
        except Exception:
            continue
    sys.exit(124)
' "$secs" "$@"
}

# Which Linear project is this cwd? `agents projects` owns that mapping — a def
# under ~/.agents/projects/<name>.yaml binds a root, its repos[].path entries,
# and a `linear.projectId`/`linear.name`. Ask the CLI rather than re-deriving it:
# `projects view <dir>` does longest-match over every bound root and monorepo
# subpath, so a worktree, a subdir, and two projects sharing one monorepo root
# all resolve correctly — none of which a basename comparison can do.
#
# Bounded, and it fails open: no `agents` on PATH, no def for this cwd, or a slow
# call leaves the name empty and the basename fallback takes over.
CWD_PROJECT_NAME=""
resolve_cwd_project() {
  if command -v agents >/dev/null 2>&1; then
    # One call: `projects view . --json` longest-matches the cwd to a def and
    # returns {name, linear:{name, projectId}, root}. We want linear.name — the
    # board label, what the tickets below are scoped by. Several defs may
    # point at one Linear project, so the board name is the right key.
    CWD_PROJECT_NAME=$(_to 3 agents projects view . --json 2>/dev/null | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin) or {}
    print(((d.get("linear") or {}).get("name")) or "")
except Exception:
    pass
' 2>/dev/null || true)
  fi
  printf '%s' "$CWD_PROJECT_NAME"
}

# The basename fuzz stays armed even when the def resolved. It is the fallback
# for two cases, and disabling it on a merely-PRESENT linear.name failed closed:
# a def whose recorded name no longer matches any live project (the CLI only
# started refreshing it in 1.22.40, so every older def carries a stale label)
# expanded NOTHING and claimed no def existed. Python prefers the exact match
# and only falls back when it finds no project by that name.
# Git repo name first (stable across subdirs), then the raw cwd basename; python
# normalizes both ("agents-cli" and "Agents CLI" -> "agentscli").
git_root=$(git rev-parse --show-toplevel 2>/dev/null)
export CWD_PROJECT_HINTS="$(basename "$git_root" 2>/dev/null),$(basename "$PWD" 2>/dev/null)"

# Resolve credentials: env first, then ~/.linear-cli/config.json. No secrets
# broker, no keychain — so this can never pop Touch ID or hang.
if [ -z "$LINEAR_API_KEY" ] || [ -z "$LINEAR_TEAM_ID" ]; then
  cfg="${LINEAR_CLI_CONFIG:-$HOME/.linear-cli/config.json}"
  if [ -f "$cfg" ]; then
    eval "$(python3 -c '
import json, os, shlex, sys
try:
    c = json.load(open(os.path.expanduser(sys.argv[1])))
except Exception:
    sys.exit(0)
if not os.environ.get("LINEAR_API_KEY") and c.get("apiKey"):
    print("LINEAR_API_KEY=" + shlex.quote(c["apiKey"]))
if not os.environ.get("LINEAR_TEAM_ID") and c.get("teamId"):
    print("LINEAR_TEAM_ID=" + shlex.quote(c["teamId"]))
' "$cfg" 2>/dev/null)"
  fi
  if [ -z "$LINEAR_API_KEY" ] || [ -z "$LINEAR_TEAM_ID" ]; then
    echo "Linear context skipped (no credentials): run 'linear setup' once (writes ~/.linear-cli/config.json), or export LINEAR_API_KEY + LINEAR_TEAM_ID."
    exit 0
  fi
fi
export LINEAR_API_KEY LINEAR_TEAM_ID

# One round trip: goals, the key owner's week and day goal issues, the team's
# project names, this agent's queue, and the active cycle. Build the JSON body
# in Python to sidestep GraphQL-in-bash quoting.
# The day goal is due on the LOCAL calendar day, the same day the python block
# below reads as TODAY.
export TODAY=$(date +%F)
QUERY='{
  initiatives(first: 5, filter: { status: { eq: "Active" } }) {
    nodes { name description content status targetDate sortOrder lastUpdate { body createdAt } }
  }
  viewer { name displayName }
  myDayGoal: issues(first: 1, filter: {
    assignee: { isMe: { eq: true } }
    labels: { name: { eqIgnoreCase: "Daily goal" } }
    dueDate: { eq: "'"$TODAY"'" }
    state: { type: { neq: "canceled" } }
  }) {
    nodes { identifier title children(first: 25) { nodes { identifier title state { type } } } }
  }
  myWeekGoals: issues(first: 25, filter: {
    assignee: { isMe: { eq: true } }
    labels: { name: { eqIgnoreCase: "Weekly goal" } }
    state: { type: { neq: "canceled" } }
    or: [{ cycle: { isActive: { eq: true } } }, { dueDate: { gte: "'"$TODAY"'" } }]
  }) {
    nodes { identifier title dueDate cycle { isActive } }
  }
  team(id: "'"$LINEAR_TEAM_ID"'") {
    projects(first: 50) { nodes { name status { type } } }
    myOpenIssues: issues(first: 100, filter: {
      state: { type: { nin: ["completed", "canceled"] } }
      cycle: { isActive: { eq: true } }
      delegate: { name: { eqIgnoreCase: "'"$AGENT_SELF_SAFE"'" } }
    }) {
      nodes { identifier title priority state { name } assignee { isMe } project { name } }
      pageInfo { hasNextPage }
    }
    activeCycle {
      name startsAt endsAt
      issues(first: 250, filter: { state: { type: { nin: ["completed", "canceled"] } } }) {
        nodes { identifier title priority state { name } assignee { isMe } delegate { name } project { name } }
        pageInfo { hasNextPage }
      }
    }
  }
}'
BODY=$(python3 -c 'import json,sys; print(json.dumps({"query": sys.argv[1]}))' "$QUERY")

# The project lookup and this request need nothing from each other, so they run
# together and the brief waits for the slower one, not for the sum.
tmp=$(mktemp -d 2>/dev/null) || exit 0
trap 'rm -rf "$tmp"' EXIT
resolve_cwd_project > "$tmp/project" 2>/dev/null < /dev/null &

# Self-bounded: without --max-time the only limit is the harness's own hook timeout,
# so a reachable-but-slow Linear API would stall every SessionStart on every harness.
curl -s --connect-timeout 3 --max-time 8 -X POST https://api.linear.app/graphql \
  -H "Content-Type: application/json" \
  -H "Authorization: $LINEAR_API_KEY" \
  -d "$BODY" > "$tmp/brief" 2>/dev/null < /dev/null &

wait
export CWD_PROJECT_NAME="$(cat "$tmp/project" 2>/dev/null)"

python3 - "$tmp/brief" 2>&1 <<'PY'
import datetime, json, os, re, sys

SELF = os.environ.get('AGENT_SELF_SAFE') or 'claude'
HINTS = [h for h in os.environ.get('CWD_PROJECT_HINTS', '').split(',') if h.strip()]
CWD_PROJECT = (os.environ.get('CWD_PROJECT_NAME') or '').strip()
TODAY = os.environ.get('TODAY') or datetime.date.today().isoformat()
PRIORITY = {1: 'Urgent', 2: 'High', 3: 'Medium', 4: 'Low'}
TICKET_CAP = 5
TODO_CAP = 8
# One budget shared by every initiative, so the week and day lines below still
# land inside the 2 KB that Claude Code previews.
GOAL_TEXT = 1000


def norm(s):
    return re.sub(r'[^a-z0-9]', '', (s or '').lower())


def short(s, cap=100):
    s = ' '.join((s or '').split())
    return s if len(s) <= cap else s[:cap].rsplit(None, 1)[0] + '...'


def nodes(conn):
    return (conn or {}).get('nodes') or []


def print_goals(data):
    goals = [i for i in nodes(data.get('initiatives')) if (i.get('status') or '').lower() == 'active']
    goals.sort(key=lambda i: (i.get('sortOrder') if isinstance(i.get('sortOrder'), (int, float)) else 0,
                              i.get('targetDate') or '9999', i.get('name') or ''))
    # Always printed: even with no initiative, the day-goal line is the nudge to set one.
    print(f'## Goals ({len(goals)}, ranked)' if goals else '## Goals')
    if goals:
        print('_Linear initiatives. Work that moves goal 1 comes first, ahead of ticket priority. If yours moves none, say so before starting._')
    cap = min(300, GOAL_TEXT // max(len(goals), 1))
    for rank, g in enumerate(goals, 1):
        due = ''
        if g.get('targetDate'):
            due = f" · by {g['targetDate']}"
            try:
                left = (datetime.date.fromisoformat(g['targetDate']) - datetime.date.fromisoformat(TODAY)).days
                due += f" ({left} day{'' if left == 1 else 's'} left)" if left >= 0 else ' (**overdue**)'
            except ValueError:
                pass
        print(f"### {rank}. {g.get('name') or 'unnamed'}{due}")
        # An update under 36 hours old is the numbers the goal is judged by, so it
        # takes the place of the standing brief.
        upd = g.get('lastUpdate') or {}
        try:
            at = datetime.datetime.fromisoformat((upd.get('createdAt') or '').replace('Z', '+00:00'))
            fresh = datetime.datetime.now(datetime.timezone.utc) - at <= datetime.timedelta(hours=36)
        except ValueError:
            fresh = False
        lines = [l.strip() for l in (upd.get('body') or '').splitlines() if l.strip() and not l.startswith('**')]
        if fresh and lines:
            print(f"**Pulse ({at.date().isoformat()}):** {short(' '.join(lines), cap)}")
        else:
            brief = short(g.get('content') or g.get('description'), cap)
            if brief:
                print(brief)
    print()


def print_week_and_day(data, cycle):
    # An unnamed cycle reads 'Cycle N' in Linear: that means no week goal set.
    week_name = (cycle.get('name') or '').strip()
    if week_name and not re.fullmatch(r'Cycle \d+', week_name):
        print(f'**This week (company):** {short(week_name)}')

    viewer = data.get('viewer') or {}
    human = viewer.get('displayName') or viewer.get('name') or 'you'

    # The Weekly goal belongs to the active cycle: it sits in it or is due inside it.
    start, end = (cycle.get('startsAt') or '')[:10], (cycle.get('endsAt') or '')[:10]

    def in_cycle(i):
        if (i.get('cycle') or {}).get('isActive'):
            return True
        due = i.get('dueDate') or ''
        return bool(cycle and due and start <= due <= end)

    week = next((i for i in nodes(data.get('myWeekGoals')) if in_cycle(i)), None)
    if week:
        due = week.get('dueDate') or ''
        late = f' · **overdue**, was due {due}' if due and due < TODAY else ''
        print(f"**This week ({human}):** {short(week.get('title'))} ({week.get('identifier')}){late}")

    day = next(iter(nodes(data.get('myDayGoal'))), None)
    if not day:
        print('No daily goal set for today — ask the owner or run `linear goals set day`')
        print()
        return
    # Linear lists children newest first; show them in the order they were added.
    todos = sorted((t for t in nodes(day.get('children')) if (t.get('state') or {}).get('type') != 'canceled'),
                   key=lambda t: int(re.sub(r'\D', '', t.get('identifier') or '') or 0))
    done = sum(1 for t in todos if (t.get('state') or {}).get('type') == 'completed')
    tally = f' · {done}/{len(todos)} done' if todos else ''
    print(f"**Today ({human}):** {short(day.get('title'))} ({day.get('identifier')}){tally}")
    for t in todos[:TODO_CAP]:
        box = 'x' if (t.get('state') or {}).get('type') == 'completed' else ' '
        print(f"- [{box}] {t.get('identifier')} {short(t.get('title'), 80)}")
    if len(todos) > TODO_CAP:
        print(f'- _+{len(todos) - TODO_CAP} more to-dos_')
    print()


def focus_project(team):
    """The live project this directory belongs to, or ''. The recorded `agents projects`
    link wins when it names a live project; a renamed board degrades to the name guess."""
    live = [p.get('name') or '' for p in nodes(team.get('projects'))
            if ((p.get('status') or {}).get('type') or '') not in ('completed', 'canceled')]
    linked = [n for n in live if CWD_PROJECT and norm(n) == norm(CWD_PROJECT)]
    if linked:
        return linked[0]
    hints = [norm(h) for h in HINTS if norm(h)]
    exact = [n for n in live if norm(n) in hints]
    near = [n for n in live for h in hints if norm(n) and len(h) >= 4 and (h in norm(n) or norm(n) in h)]
    return next(iter(exact + near), '')


def print_tickets(team, cycle):
    focus = focus_project(team)

    def here(n):
        return not focus or norm((n.get('project') or {}).get('name')) == norm(focus)

    def free(n):
        # A ticket assigned to another person is theirs, whoever it is delegated to.
        return (n.get('assignee') or {}).get('isMe') is not False

    mine = [n for n in nodes(team.get('myOpenIssues')) if free(n)]
    more_pages = ((team.get('myOpenIssues') or {}).get('pageInfo') or {}).get('hasNextPage')
    shown, label = [n for n in mine if here(n)], f'delegated to {SELF}'
    elsewhere = len(mine) - len(shown)
    if not shown:
        conn = cycle.get('issues') or {}
        shown = [n for n in nodes(conn) if here(n) and free(n) and not n.get('delegate')]
        more_pages = (conn.get('pageInfo') or {}).get('hasNextPage')
        label = 'in this cycle, not delegated'
    where = f' in {focus}' if focus else ''
    if not shown:
        print(f'No open tickets for you{where} this cycle.')
    else:
        # Linear priority: 1=Urgent .. 4=Low, and 0 means none set, which ranks last.
        shown.sort(key=lambda n: n.get('priority') or 5)
        total = f"{len(shown)}{'+' if more_pages else ''}"
        print(f'### Top {min(TICKET_CAP, len(shown))} of {total} open{where} ({label})')
        for n in shown[:TICKET_CAP]:
            state = (n.get('state') or {}).get('name') or ''
            pri = PRIORITY.get(n.get('priority'), 'No priority')
            project = (n.get('project') or {}).get('name')
            tag = f' {{{project}}}' if project and not focus else ''
            print(f"- **{n.get('identifier') or '?'}** ({pri}, {state}){tag} {short(n.get('title'), 110)}")
    if elsewhere:
        print(f'- _+{elsewhere} delegated to you in other projects: `linear tasks --all --agent {SELF}`_')
    print('More: `linear tasks` (queue), `linear tasks <ID>` (description), `linear tasks --project <name> --by-milestone` (milestones).')


try:
    payload = json.load(open(sys.argv[1]))
    data = payload.get('data')
    if not data:
        err = payload.get('errors')
        print(f"Linear query failed: {err[0].get('message', err) if err else 'empty response'}")
        sys.exit(0)
    team = data.get('team') or {}
    cycle = team.get('activeCycle') or {}
    print_goals(data)
    print_week_and_day(data, cycle)
    print_tickets(team, cycle)
except Exception as e:
    print(f'Linear query failed: {e}')
PY
