#!/bin/sh
# plan-html-reminder — plan presentation check at plan-exit and Stop.
#
# Enforces the plan-presentation rule: a plan must be RENDERED as a self-contained
# HTML doc (artifacts skill) before it is presented, so the user reviews it in the
# browser — skinned in the product's brand, light/dark, and inspected headlessly.
#
# The source of truth is Markdown under the repo's dated artifact layout:
#   `.agents/artifacts/yyyy-mm-dd/<artifact-title>.md`
# (plans: `.../plan-<slug>.md`). `artifacts render ...` produces the
# HTML next to the source. The check detects a fresh rendered plan HTML under
# `.agents/artifacts/`.
#
# Mechanism: harnesses with a plan-exit tool are checked before that tool runs.
# Harnesses such as Codex, whose plan mode is collaboration state rather than a
# tool call, are checked at Stop after the script proves the current turn is a
# plan turn from the final message or transcript. Non-plan Stop events fail open.
#
# The check is on the RENDER (a file we can detect) and on the agent having opened it
# for the owner with `browser show` this turn (read from the transcript).
#
# Exits 0 (allow) or 2 (block, message on stderr). Only checks the AGENT's tool call;
# the user's own actions are unaffected.

set -eu

input=$(cat)

# Prove this is a plan presentation before checking. PreToolUse supplies a plan-exit
# tool name. Stop has no matcher, so inspect the final response and the latest
# collaboration mode recorded in the transcript. This keeps ordinary answers out
# of the check while covering Codex, which never emits ExitPlanMode.
tool=$(printf '%s' "$input" | jq -r '(.tool_name // .toolName) // empty' 2>/dev/null) || tool=""
event=$(printf '%s' "$input" | jq -r '(.hook_event_name // .hookEventName) // empty' 2>/dev/null) || event=""
tp=$(printf '%s' "$input" | jq -r '(.transcript_path // .transcriptPath) // empty' 2>/dev/null) || tp=""
last_message=$(printf '%s' "$input" | jq -r '(.last_assistant_message // .lastAssistantMessage) // empty' 2>/dev/null) || last_message=""

# One read of the transcript says whether this turn opened a page for the owner and
# whether it wrote one; both the plan check and the page check below use it.
here=$(CDPATH= cd "$(dirname "$0")" && pwd)
turn_state="unknown -"
if [ -n "$tp" ] && [ -r "$tp" ]; then
  turn_state=$(python3 "$here/turn-opened.py" "$tp" 2>/dev/null) || turn_state="unknown -"
fi

is_plan=0
case "$tool" in
  ExitPlanMode|exit_plan_mode|exitPlanMode) is_plan=1 ;;
esac

if [ "$is_plan" = 0 ] && { [ "$event" = "Stop" ] || [ "$event" = "stop" ]; }; then
  stop_active=$(printf '%s' "$input" | jq -r '(.stop_hook_active // .stopHookActive) // false' 2>/dev/null) || stop_active=false
  # Claude sends permission_mode on every Stop: an explicit non-plan mode is not a
  # plan turn, so skip the transcript scan. With no mode field (Codex, Grok) the
  # transcript-marker backstop below decides.
  mode=$(printf '%s' "$input" | jq -r '(.permission_mode // .permissionMode) // empty' 2>/dev/null) || mode=""
  plan_signal=""
  # A retry after a block re-checks the page below, but the plan check stays once.
  [ "$stop_active" != "true" ] && { [ -z "$mode" ] || [ "$mode" = "plan" ]; } && plan_signal=$(PLAN_LAST_MESSAGE="$last_message" python3 - "$tp" <<'PY' 2>/dev/null || true
import json, os, sys

message = os.environ.get("PLAN_LAST_MESSAGE", "")
if "<proposed_plan>" in message or "<!-- agents-plan -->" in message:
    print("plan")
    raise SystemExit

path = sys.argv[1] if len(sys.argv) > 1 else ""
latest_mode = ""
if path:
    try:
        with open(path, encoding="utf-8") as handle:
            for raw in handle:
                try:
                    record = json.loads(raw)
                except Exception:
                    continue
                stack = [record]
                while stack:
                    value = stack.pop()
                    if isinstance(value, dict):
                        mode = value.get("collaboration_mode")
                        if isinstance(mode, dict) and isinstance(mode.get("mode"), str):
                            latest_mode = mode["mode"]
                        stack.extend(value.values())
                    elif isinstance(value, list):
                        stack.extend(value)
    except Exception:
        pass
if latest_mode == "plan":
    print("plan")
PY
)
  [ "$plan_signal" = "plan" ] && is_plan=1
fi

# A failed open needs a different command, not the same one again.
open_fallback_note() {
  echo ""
  echo "An open was tried this turn, but its result never confirmed the owner can see the"
  echo "page or was told about it: it needs \"visible\": true or a sent notification"
  echo "(\"via\": \"none\", a bare {\"profile\": …} from browser-cli before 0.2.16, and"
  echo "\"visible\": false with \"notification\": \"none\" all fail). If the output has no visible field, run"
  echo "\`browser doctor\` and update browser-cli. Then try again and check the result:"
  echo "  browser show <page.html> --json"
  echo "  browser show <page.html> --os-browser --json   (macOS: notifies when the page is not in front)"
  echo "Tell the owner where the page is, in the words show prints, never just \"it's open\"."
}

# ---- Page check: every turn, not only plans ----------------------------------
# A turn that wrote a page into an artifact home ends with that page shared and
# opened for the owner. A stop passes only when the page's open is confirmed and the
# page was published with `artifacts share` (or a publish was tried and failed, so a
# local open is the documented fallback), or the agent filed a
# blocked ask to the owner (`agents feed post … --blocked`) this turn. After
# PAGE_BLOCK_LIMIT blocks the message says to file that ask; at PAGE_BLOCK_CEILING
# the hook files it itself and lets the stop through, so nothing loops and the owner
# always hears. No transcript or no owner prompt allows.
PAGE_BLOCK_LIMIT=${PAGE_BLOCK_LIMIT:-3}
PAGE_BLOCK_CEILING=${PAGE_BLOCK_CEILING:-10}
if [ "$is_plan" != 1 ]; then
  case "$event" in Stop|stop) ;; *) exit 0 ;; esac
  set -- $turn_state
  page_opened=${1:-unknown}
  page_written=${2:--}
  prompt_at=${3:--}
  handed_off=${4:-no}
  page_shared=${5:-yes}
  missing=""
  { [ "$page_opened" = "no" ] || [ "$page_opened" = "failed" ]; } && missing=open
  [ -z "$missing" ] && [ "$page_opened" = "yes" ] && [ "$page_shared" = "no" ] && missing=share
  if [ "$handed_off" != "yes" ] && [ -n "$missing" ] && [ -n "$page_written" ] && [ "$page_written" != "-" ]; then
    session=$(printf '%s' "$input" | jq -r '(.session_id // .sessionId) // empty' 2>/dev/null) || session=""
    [ -n "$session" ] || session=$(basename "${tp%.jsonl}")
    state_dir="${AGENTS_CACHE_DIR:-$HOME/.agents/.cache}/state/hooks/plan-presentation"
    mkdir -p "$state_dir" 2>/dev/null || true
    state="$state_dir/$session.blocks"
    blocks=0
    [ -r "$state" ] && read -r seen_prompt seen_blocks < "$state" 2>/dev/null && [ "$seen_prompt" = "$prompt_at" ] && blocks=${seen_blocks:-0}
    if [ "$blocks" -ge "$PAGE_BLOCK_CEILING" ]; then
      if [ "$blocks" -eq "$PAGE_BLOCK_CEILING" ]; then
        printf '%s %s\n' "$prompt_at" $((blocks + 1)) > "$state" 2>/dev/null || true
        # PAGE_ALERT_CMD lets the test suite record the ask instead of posting it.
        alert=${PAGE_ALERT_CMD:-agents}
        command -v "$alert" >/dev/null 2>&1 && ("$alert" feed post "Open $page_written: session ${session%%-*} could not open it for you and stopped after $PAGE_BLOCK_CEILING blocks." --title "Page never opened" --session "$session" --blocked >/dev/null 2>&1 &)
      fi
      exit 0
    fi
    printf '%s %s\n' "$prompt_at" $((blocks + 1)) > "$state" 2>/dev/null || true
    {
      if [ "$missing" = share ]; then
        echo "This turn opened $page_written as a local file but never shared it."
        echo "The file is the source; the owner gets the link. Publish it owner-only and open that:"
        echo "  artifacts share <page.html> --visibility me --json"
        echo "  browser show <url from the result> --json"
        echo "Record the URL in the sidecar's share_url and on the ticket and PR it covers."
        echo "If the publish fails, say why in the reply; a failed publish lets this stop through."
      else
        echo "This turn wrote or pointed the owner at $page_written but never opened it."
        echo "Share it owner-only and open the link on the owner's machine before you stop:"
        echo "  artifacts share <page.html> --visibility me --json"
        echo "  browser show <url from the result> --json"
        echo "Do this unasked, every time. The owner runs hundreds of sessions and"
        echo "cannot chase paths or ask each agent to open its page."
        [ "$page_opened" = "failed" ] && open_fallback_note
      fi
      if [ "$blocks" -ge "$PAGE_BLOCK_LIMIT" ]; then
        echo ""
        echo "If no open can work from here, hand it to the owner instead of stopping silently:"
        echo "  agents feed post \"Open $page_written: <why it could not be opened>\" --title \"Page to open\" --blocked"
      fi
    } >&2
    exit 2
  fi
  exit 0
fi

# This check has TWO parts, both checked before we allow the plan to be presented:
#   (A) a fresh plan HTML was rendered (browser-reviewable), and
#   (B) for a MULTI-STEP plan, a task checklist was created (the acceptance rubric
#       that then shows in `sessions` and drives the watchdog/feed).
# Either missing -> block ONCE with a message naming what's missing. Both self-
# terminating: the agent renders the HTML / creates the checklist and re-calls
# ExitPlanMode, which now passes.

# ---- (A) HTML render check ----------------------------------------------------
# A fresh plan HTML rendered in the last 90 min satisfies this. The canonical
# location is `<repo>/.agents/artifacts/yyyy-mm-dd/` (per plan-presentation /
# artifacts). Scan the whole `.agents/artifacts/` tree so dated day dirs and
# any transitional layout still clear the check. Scan root is overridable for
# tests via PLAN_HTML_SCAN_ROOT.
# -L: follow symlinks. On macOS /tmp is a symlink to /private/tmp, and BSD find
# will NOT descend a symlinked start path without -L — so the check could never
# detect a rendered plan on a Mac and blocked ExitPlanMode indefinitely.
scan_roots=""
if [ -n "${PLAN_HTML_SCAN_ROOT:-}" ]; then
  scan_roots="$PLAN_HTML_SCAN_ROOT"
else
  # The durable home is the canonical location: artifacts live OUTSIDE any
  # checkout, because a repo directory is both tracked (so stray files collide
  # on merge) and a primary working tree (so main-branch-guard denies the
  # write). It is scanned first and always.
  scan_roots="${HOME}/.agents/artifacts"
  repo_root=$(git rev-parse --show-toplevel 2>/dev/null || true)
  if [ -n "$repo_root" ]; then
    # Also accept an in-repo artifact: a plan deliberately committed WITH its
    # feature still belongs under the repo, arrived at through a worktree + PR.
    # Both roots count so neither workflow blocks ExitPlanMode.
    scan_roots="$scan_roots
$repo_root/.agents/artifacts"
  else
    scan_roots="$scan_roots
/tmp"
  fi
fi

# A fresh plan HTML is not enough. Its paired Markdown source must declare the
# surface. Internal plans need a drawn SVG; user-visible plans need a semantic
# current/proposed behavior figure, with each state identified as capture or
# mockup. An unrelated architecture SVG cannot satisfy a CLI/UI plan.
html_ok=0
html_seen=0
escalated_internal=0
# A rendered figure is not enough either: a plan is presented only after a
# non-author artifact critic reviewed the page and wrote `review:` with
# `verdict: pass` into the source frontmatter. The author cannot write that
# block honestly; the critic's session id is in it.
review_ok=1
for scan_root in $scan_roots; do
  [ -d "$scan_root" ] || continue
  while IFS= read -r candidate; do
    [ -n "$candidate" ] || continue
    source=${candidate%.html}.md
    [ -r "$source" ] || continue
    # Lowercase the declared surface — the artifacts-cli validator lowercases
    # before comparing, so "surface: CLI" passed the validator while silently
    # falling through this case unmatched.
    surface=$(awk '
      NR == 1 && $0 == "---" { frontmatter=1; next }
      frontmatter && $0 == "---" { exit }
      frontmatter && $0 ~ /^surface:[[:space:]]*/ {
        sub(/^surface:[[:space:]]*/, ""); gsub(/["'\''[:space:]]/, ""); print; exit
      }
    ' "$source" 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)
    # Surface is self-declared, and "internal" is the path of least resistance
    # when the user-visible check blocks. Don't trust it blindly: a plan whose
    # own source ENUMERATES UI component files is a user-visible plan no matter
    # what its frontmatter says. Scope the probe to list items and table rows —
    # where files-changed enumerations live — so a prose aside ("App.tsx does
    # not change") in an architecture section doesn't trip it.
    if [ "$surface" = "internal" ] \
      && grep -Eq '^[[:space:]]*[-*+|][^<]*\.(tsx|jsx|vue|svelte)\b' "$source" 2>/dev/null; then
      surface="web"
      escalated_internal=1
    fi
    review_candidate=0
    frontmatter=$(awk '
      NR == 1 && $0 == "---" { frontmatter=1; next }
      frontmatter && $0 == "---" { exit }
      frontmatter { print }
    ' "$source" 2>/dev/null || true)
    # A pass counts only when the critic left its fingerprints: a non-empty
    # session id and an agent name. A hand-written `verdict: pass` with no
    # session behind it is the same offence as approving your own PR.
    # Only the lines nested under `review:` count: a verdict, session, or agent
    # parked under some other key must not satisfy the gate.
    review_block=$(printf '%s\n' "$frontmatter" | awk '
      /^review:[[:space:]]*$/ { inside=1; next }
      inside && /^[^[:space:]]/ { inside=0 }
      inside { print }
    ')
    if [ -n "$review_block" ] \
      && printf '%s\n' "$review_block" | grep -Eq '^[[:space:]]+verdict:[[:space:]]*["'\'']?pass["'\'']?[[:space:]]*$' \
      && printf '%s\n' "$review_block" | grep -Eq '^[[:space:]]+session:[[:space:]]*["'\'']?[A-Za-z0-9][A-Za-z0-9_.:-]{5,}["'\'']?[[:space:]]*$' \
      && printf '%s\n' "$review_block" | grep -Eq '^[[:space:]]+agent:[[:space:]]*["'\'']?[A-Za-z0-9][A-Za-z0-9_.:/-]*["'\'']?[[:space:]]*$'; then
      review_candidate=1
    fi
    case "$surface" in
      internal)
        if grep -Eqi '<svg\b' "$candidate" 2>/dev/null \
          && grep -Eqi '<(rect|path|circle|ellipse|line|polyline|polygon|text|g)\b' "$candidate" 2>/dev/null; then
          html_ok=1
        fi
        ;;
      cli|web|native|api|workflow)
        if grep -Eqi 'class=["'\''][^"'\'']*\bartifact-behavior\b' "$candidate" 2>/dev/null \
          && grep -Eqi 'data-state=["'\'']current["'\''][^>]*data-evidence=["'\''](capture|mockup)["'\'']|data-evidence=["'\''](capture|mockup)["'\''][^>]*data-state=["'\'']current["'\'']' "$candidate" 2>/dev/null \
          && grep -Eqi 'data-state=["'\'']proposed["'\''][^>]*data-evidence=["'\''](capture|mockup)["'\'']|data-evidence=["'\''](capture|mockup)["'\''][^>]*data-state=["'\'']proposed["'\'']' "$candidate" 2>/dev/null; then
          html_ok=1
        fi
        ;;
    esac
    # Prefer a render whose source also carries the critic's verdict; a figure
    # without one only decides the outcome when no reviewed render exists.
    if [ "$html_ok" = 1 ]; then
      if [ "$review_candidate" = 1 ]; then
        review_ok=1
        break
      fi
      review_ok=0
      html_ok=0
      html_seen=1
    fi
  done <<EOF
$(find -L "$scan_root" -maxdepth 6 \( -name 'plan-*.html' -o -name '*-plan.html' -o -name 'plan.html' \) -mmin -90 -print 2>/dev/null)
EOF
  [ "$html_ok" = 1 ] && break
done
# A figure-bearing render existed but none carried the verdict: report the
# missing review, not a missing render.
if [ "$html_ok" != 1 ] && [ "${html_seen:-0}" = 1 ]; then
  html_ok=1
  review_ok=0
fi

# ---- (B) Checklist check (FAILS OPEN) -----------------------------------------
# Only enforced for a genuinely multi-step plan, and only when we can read the
# session transcript. If the harness gives no transcript_path, or the plan is
# trivial, or we cannot locate the human turn, checklist_ok stays 1 (allow) — a
# reminder must never block a legitimate simple plan. A false-pass just skips one
# nudge; a false-block frustrates the user. We bias to open.
checklist_ok=1
plan=$(printf '%s' "$input" | jq -r '(.tool_input.plan // .toolInput.plan // .last_assistant_message // .lastAssistantMessage) // empty' 2>/dev/null) || plan=""
if [ -n "$tp" ] && [ -r "$tp" ]; then
  # "Multi-step" = >=3 step-like lines in the ExitPlanMode plan text
  # (numbered, bulleted, checkbox, "### " heading, or "Phase ").
  steps=$(printf '%s\n' "$plan" | grep -Ec '^[[:space:]]*([0-9]+[.)]|[-*][[:space:]]|#{2,3}[[:space:]]|[Pp]hase[[:space:]]|-[[:space:]]\[[ xX]\])' || true)
  if [ "${steps:-0}" -ge 3 ]; then
    checklist_ok=0
    # Last GENUINE human turn = a "type":"user" line WITHOUT a tool_result
    # (Claude records tool_results as type:user too — those are not human turns).
    last_human=$(grep -n '"type":"user"' "$tp" 2>/dev/null | grep -v 'tool_result' | tail -1 | cut -d: -f1 || true)
    if [ -z "$last_human" ]; then
      checklist_ok=1                       # can't locate a human turn -> fail open
    elif tail -n +"$last_human" "$tp" 2>/dev/null \
         | grep -Eq '"name":"(TaskCreate|TodoWrite|todo_write|update_plan)"'; then
      checklist_ok=1                       # a checklist tool fired for this plan
    fi
  fi
fi

# ---- (C) Opened check (FAILS OPEN) --------------------------------------------
# The owner runs hundreds of sessions and cannot chase links: a plan is presented
# only after the agent opened it on their machine with `browser show` in this
# turn. Read from the transcript after the last genuine human prompt; with no
# readable transcript or no locatable prompt, allow.
opened_ok=1
if [ -n "$tp" ] && [ -r "$tp" ]; then
  opened=${turn_state%% *}
  { [ "$opened" = "no" ] || [ "$opened" = "failed" ]; } && opened_ok=0
fi

# ---- decide -------------------------------------------------------------------
if [ "$html_ok" = 1 ] && [ "$checklist_ok" = 1 ] && [ "$review_ok" = 1 ] && [ "$opened_ok" = 1 ]; then
  exit 0
fi

# Something's missing — name it, block once.
{
  echo "Before presenting this plan (plan-presentation rule), finish these:"
  echo
  if [ "$html_ok" != 1 ]; then
    echo "* Render and inspect a FIGURE-RICH browser-ready HTML plan headlessly."
    echo "  Load the artifacts skill. Author Markdown under the dated artifact layout:"
    echo "    ~/.agents/artifacts/yyyy-mm-dd/<slug>/plan.md"
    echo "  then:"
    echo "    DATE=\$(date +%F)"
    echo "    artifacts render .agents/artifacts/\$DATE/plan-<slug>.md"
    echo "  HARD REQUIREMENTS (this check inspects the Markdown + HTML):"
    echo "    - frontmatter surface: internal|cli|web|native|api|workflow"
    echo "    - internal: ≥1 live drawn SVG (compiler floor — live captures and"
    echo "      extra evidence sections are still expected when the topic has a"
    echo "      product, competitor, or real architecture; see /plan quality bar)"
    if [ "$escalated_internal" = 1 ]; then
      echo "    - NOTE: this plan declares 'surface: internal' but its own lists/tables"
      echo "      name UI component files (.tsx/.jsx/.vue/.svelte), so it is being held"
      echo "      to the user-visible bar below. Either declare the real surface"
      echo "      (cli|web|native|...) and add the current/proposed behavior figure, or"
      echo "      remove the UI file references if the plan is genuinely backend-only."
    fi
    echo "    - user-visible: .artifact-behavior with current + proposed states"
    echo "      and data-evidence=\"capture\" or \"mockup\" on each state"
    echo "    - fenced code blocks for commands/APIs (not only inline \`code\` pills)"
    echo "    - an artifact-callout; no tables unless the artifact critic accepted one;"
    echo "      every file:line a link or an excerpt card (artifacts check warns on both)"
    echo "  artifacts check/render now ERROR if a plan has no drawn SVG figure."
    echo "  Inspect without stealing focus:"
    echo "    browser start --url file://\$PWD/.agents/artifacts/\$DATE/plan-<slug>.html"
    echo "    browser screenshot -o /tmp/plan-<slug>.png"
    echo "    view_image /tmp/plan-<slug>.png"
    echo "  Same layout for any related artifact (visuals, reports): .agents/artifacts/yyyy-mm-dd/<title>.md"
  fi
  if [ "$html_ok" = 1 ] && [ "$review_ok" != 1 ]; then
    echo "* Get a non-author verdict on the presentation before presenting."
    echo "  Spawn the artifact-critic subagent (subagents/artifact-critic/AGENT.md) on the"
    echo "  rendered HTML; on a harness without named subagents, hand that definition to an"
    echo "  independent 'agents run' on another harness. Resolve BLOCKING findings, re-render,"
    echo "  and let the critic write into the plan's frontmatter:"
    echo "    review:"
    echo "      agent: artifact-critic"
    echo "      session: <critic session id>"
    echo "      verdict: pass"
    echo "  A plan without that block is not presentable; a hand-written pass with no"
    echo "  critic session behind it is the same offence as approving your own PR."
  fi
  if [ "$opened_ok" != 1 ]; then
    echo "* Open the rendered plan on the owner's machine before presenting it:"
    echo "    browser show <plan.html> --json"
    echo "  Do this unasked, every time. The owner runs hundreds of sessions and"
    echo "  cannot chase links or ask each agent to open its plan."
    [ "$opened" = "failed" ] && open_fallback_note
  fi
  if [ "$checklist_ok" != 1 ]; then
    echo "* Create a task checklist for this plan — it has multiple steps."
    echo "  Call TaskCreate for each step (subject + description); the checklist becomes the"
    echo "  acceptance rubric and shows up in \`sessions\`. Planning items are local:"
    echo "  link existing tickets, but do not create or claim tracker work just to plan."
    echo "  Refresh discovery and claim/create only when execution starts (see conventions)."
  fi
  echo
  echo "Then present/stop again — this passes once the render exists, the critic"
  echo "recorded verdict: pass, the plan was opened for the owner, and (for a"
  echo "multi-step plan) a checklist was created."
} >&2
exit 2
