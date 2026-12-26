# Hooks

Shell and Python scripts that run on agent lifecycle events. If agent behavior differs from
plain Claude or Codex, it usually starts here.

A script in this directory does nothing on its own. It runs only once it is **registered**
in the `hooks:` section of [`../agents.yaml`](../agents.yaml), which names the events it
fires on. Layered with `~/.agents/agents.yaml`: a same-named entry in your user layer wins.

**A hook must never pop Touch ID or hang a session.** Hooks use only documented
non-interactive surfaces: `--json`-style flags and the tool's own plaintext config
(e.g. `~/.linear-cli/config.json`). Never `secrets` (or bare `secrets`) from a hook, and never
internal env knobs. SessionStart hooks are the sharp edge — they fire on every
session, on every harness, and a biometric sheet behind one blocks the session
until a human touches the sensor.

## Multi-harness

Target harnesses: **claude, codex, kimi, grok, cursor, droid, antigravity**.

| Fact | Detail |
|---|---|
| `agents:` in `agents.yaml` | **Ignored** by agents-cli (`ManifestHook.agents` is deprecated). Every registered hook is written into every hooks-capable version home on sync. |
| Gemini CLI | Hard-deprecated (Google → Antigravity). Do not list as a target; use `antigravity`. |
| Stdin field names | Claude / Codex / Kimi / Cursor / Droid: snake_case (`tool_name`, `tool_input.command`, `session_id`). Grok: camelCase (`toolName`, `toolInput.command`, `sessionId`). Guards and inject scripts accept **both**. |
| Shell tool matcher | Manifest keeps `matcher: Bash`. Grok auto-aliases `Bash` → `run_terminal_command` (and keeps the original name). |
| SessionStart stdout | Claude / Codex / Kimi / Cursor inject stdout into context. **Grok ignores SessionStart stdout** (passive only) — Linear / topology / inflight text injects do not reach the Grok model. Side-effect SessionStart hooks (autosync, session-identity file writes) still run. |
| Antigravity events | agents-cli maps only `PreToolUse` → `before_tool_call`, `PostToolUse` → `after_model_call`, `Stop` → `on_loop_stop`. No SessionStart / UserPromptSubmit / Notification on agy today. |
| Block protocol | Exit `2` + reason on stderr for PreToolUse / Stop (Claude-compatible). Grok also accepts `{"decision":"deny"}` on stdout. |

When you add a PreToolUse guard that reads a shell command, always try
`tool_input.command` then `toolInput.command`. When you read tool or session ids,
accept snake_case and camelCase.

## Layout — `hooks/<event-name>/<hook-name>`

Scripts live under a **one-level event directory** (kebab-case of the harness event):

```
hooks/
  session-start/          SessionStart
    tests/                  its *_test.sh files
  pre-tool-use/           PreToolUse
    tests/                  its *_test.sh files
  post-tool-use/          PostToolUse
    tests/                  its *_test.sh files
  user-prompt-submit/     UserPromptSubmit
    tests/                  its *_test.sh files
  stop/                   Stop
    tests/                  its *_test.sh files
  notification/           Notification (+ multi-event hooks that start there)
  lib/                    shared helpers sourced by hooks (not event scripts):
                            json-field.sh (JSON extractor), git-facts.sh (git-fact
                            cache), git-parse.sh (git-command parser),
                            session_record.py (the pid record and the turn record),
                            model_call.py (one `claude -p` call from a hook),
                            test-sqlite.sh (stdlib sqlite3 for tests; not a hook)
    tests/                  its *_test.sh files
  promptcuts.yaml         data for promptcuts (internal hook: expand-promptcuts)
  registration_test.sh    integrity check (top-level)
  syntax_test.sh          parse check — every hook script, incl. under bash 3.2
  run_tests.sh
```

agents-cli discovers scripts one level under group dirs; the install name is the
**file basename** so version homes stay flat. `agents.yaml` `script:` is relative
to `hooks/` (e.g. `session-start/04-session-identity.sh`).

**Tests live in a `tests/` subdir of their own event dir**, one level deeper than
the hook script they cover — `hooks/<event-name>/tests/<name>_test.sh`, not
beside the script. This keeps `ls hooks/<event-name>/` limited to the scripts
that actually run on the harness event. See [`AGENTS.md`](./AGENTS.md) for the
path-reference rule a moved test must follow.

Rule-bundled guard implementations live with their subrule under
`rules/subrules/<rule>/`. A system-level registration may use a logic-free
entrypoint here when installed hook discovery must route to that canonical
implementation. See [§Subrule hooks](#subrule-hooks-rules-not-this-tree).

## What runs, and when

### `session-start/` — SessionStart

| Hook | What it does |
|---|---|
| [`04-session-identity.sh`](./session-start/04-session-identity.sh) | The single "who am I" hook — session id, transcript path, runtime. Enriches by-pid with `sessionId` while **preserving** launcher `terminalId` / `launchId` (Factory / `--active` join keys) |
| [`03-linear-inject-tasks-context.sh`](./session-start/03-linear-inject-tasks-context.sh) | Injects ranked goals (newest update or brief), the week and day goals, and the top 5 tickets delegated to this agent in the cwd's project. Milestones, descriptions and other projects are one `linear tasks` call away. Credentials from `~/.linear-cli/config.json` only (never `secrets` / Touch ID); skips with a one-line fix when absent |
| [`07-inject-device-topology.sh`](./session-start/07-inject-device-topology.sh) | Host and fleet topology, live load/memory, configured browser routing and viewer |
| [`08-inject-repo-inflight.sh`](./session-start/08-inject-repo-inflight.sh) | Open PRs, what just merged (release PRs left out), and agents working on this project. Each repository is asked once |
| [`05-session-start-autosync.sh`](./session-start/05-session-start-autosync.sh) | Runs `agents sync` in the background at most every 4 hours. A failure is logged to `~/.agents/.cache/state/last-autosync.log`, retried after 15 minutes, and named at session start until an automatic sync succeeds |
| [`10-inject-credentials-catalog.py`](./session-start/10-inject-credentials-catalog.py) | Value-free "Credentials you can reach": every secrets bundle by name and the signed-in browser profiles (service, account), so an agent self-serves with `secrets exec` instead of asking the human. Cached 10m, global; silent when there is nothing to list |

### `pre-tool-use/` — PreToolUse

| Hook | What it does |
|---|---|
| [`git-guard.sh`](./pre-tool-use/git-guard.sh) | Blocks destructive git: `reset --hard`, force-push, `checkout -- .`, `stash`, `clean`, history rewrites |
| [`main-branch-guard.sh`](./pre-tool-use/main-branch-guard.sh) | Registered entrypoint for the canonical rule guard that blocks file and shell destinations in primary checkouts, including remote scp/ssh writes |
| [`rm-guard.sh`](./pre-tool-use/rm-guard.sh) | Blocks destructive `rm` patterns |
| [`secrets-guard.sh`](./pre-tool-use/secrets-guard.sh) | Blocks the secret-materializing one-liners (plaintext export, bundle-key `get`, non-TTY reveal) — backstop for boxes on older agents-cli builds (RUSH-2774) |
| [`large-file-add-guard.sh`](./pre-tool-use/large-file-add-guard.sh) | Blocks `git add` of a file over 5 MiB; skips explicit plan-mode events |
| [`public-artifact-guard.sh`](./pre-tool-use/public-artifact-guard.sh) | Blocks staging confidential business strategy into the committed `.agents/artifacts/` dir (RUSH-3033) |
| [`01-git-require-clean-tree.sh`](./pre-tool-use/01-git-require-clean-tree.sh) | Blocks `git pull` / `rebase` / autostash while the tree is dirty; skips explicit plan-mode events |
| [`09-mailbox-inject.py`](./pre-tool-use/09-mailbox-inject.py) | Delivers queued messages into a running session |
| [`11-visual-readback-nudge.py`](./pre-tool-use/11-visual-readback-nudge.py) | Once per session, advises rendering and reading back a visual artifact before it leaves the session |
| [`12-repo-freshness.py`](./pre-tool-use/12-repo-freshness.py) | Before a tool touches a **primary** checkout (once per repo per 10 min): fetches, fast-forwards when clean and only behind, otherwise tells the agent how far behind and where to read current code. Skips linked worktrees; never forces, stashes, or blocks |
| [`linear-guard.py`](./pre-tool-use/linear-guard.py) | DENYs an agent creating a Linear project (`linear projects create`); NUDGEs (non-blocking) before an agent files an issue (`linear create`) to fix-now or dispatch instead of filing bloat |

### `post-tool-use/` — PostToolUse

| Hook | What it does |
|---|---|
| [`02-worktree-reclaim-nudge.py`](./post-tool-use/02-worktree-reclaim-nudge.py) | Advisory: after a **successful** `gh pr merge`, reminds the agent to remove the merged worktree with plain `git -C <repo> worktree remove <path>` — which git-guard already permits on a clean tree (PHNX-3503). Never removes anything itself; exit 0, fails open |
| [`01-github-ratelimit-nudge.py`](./post-tool-use/01-github-ratelimit-nudge.py) | Advisory: after a GitHub call comes back rate-limited, reminds once per session to act now (`browser` / `gh api`) instead of sitting idle for the reset or deferring to a background agent; exit 0, fails open |

### `user-prompt-submit/` — UserPromptSubmit

| Hook | What it does |
|---|---|
| [`02-expand-prompt-user-shortcuts.sh`](./user-prompt-submit/02-expand-prompt-user-shortcuts.sh) | **promptcuts** — expands shortcut tokens from `promptcuts.yaml` |
| [`02-expand-prompt-bang-commands.sh`](./user-prompt-submit/02-expand-prompt-bang-commands.sh) | **bangcuts** — runs inline `` `!cmd` `` blocks concurrently and injects their output. Nothing at or after the first agent message, notification, reminder, pasted block, command output or hook feedback in a prompt runs, so a command typed after pasted text stays literal |
| [`03-vacation-recap.py`](./user-prompt-submit/03-vacation-recap.py) | On a long gap since the session's last prompt, reminds the agent to open with a back-from-vacation recap |
| [`04-verify-work-state.py`](./user-prompt-submit/04-verify-work-state.py) | Records a hashed goal boundary plus transcript byte offset in `verify-work-complete`'s session-keyed hook database; never stores prompt text |
| [`06-investigate-first-reminder.sh`](./user-prompt-submit/06-investigate-first-reminder.sh) | Interactive Claude only: injects the investigate-first rule before the agent writes its first token (a Stop hook cannot take back text already shown) |
| [`07-auto-goal.py`](./user-prompt-submit/07-auto-goal.py) | Claude, Codex and Antigravity: when the owner gives a clear, checkable task without `/goal`, a detached child asks Haiku for the end state and types `/goal <condition>` into the session with `agents send --channel session`. Once per session; a typed `/goal` wins |

### `stop/` — Stop

| Hook | What it does |
|---|---|
| [`00-agent-verify-work-complete.sh`](./stop/00-agent-verify-work-complete.sh) | Blocks a stop only on facts: an owned PR still open with no watcher armed for the current goal, no plan mode, and no filed `--blocked` receipt (a receipt never covers conflicts or red checks); running teammates with nothing armed; unfinished checklist items; a delivery that has not closed its Linear/docs/release loop (once per goal). Final-message wording never blocks or clears a check. Each evaluated stop merges a `verdict` (`done` / `open` with its `gaps` / `unchecked`) into the session's turn record, `~/.agents/.cache/state/turns/<session_id>.json` |
| [`verify-work-state.py`](./stop/verify-work-state.py) | Goal-scoped positive-evidence classifier, session-owned entity ledger, and structured check telemetry used by `verify-work-complete` |
| [`verify-delivery-chain.py`](./stop/verify-delivery-chain.py) | Goal-scoped delivery-chain verifier invoked by the Stop check (not registered alone) |
| [`credential-ask-nudge.py`](./stop/credential-ask-nudge.py) | Blocks (exit 2) a final message that asks the human for a password/token/API key/login when a secrets bundle or signed-in browser profile on this machine matches the service, naming it. Once per session per service; skips one-time codes, an agent that already ran `secrets`/`profiles logins`, and `stop_hook_active`; fails open. Shares `lib/credential_catalog.py` with the catalog hook |
| [`08-stop-judge.py`](./stop/08-stop-judge.py) | **Pushes back once per owner request** when the agent stopped on a step inside the request: one `claude-sonnet-5-5` call (snapshot on stdin, never argv; rubric embedded) returns a verdict (`continue` with the step, or `stop_ok`) plus the handoffs, offers, waits, and blocker/done claims in the final message. On `continue`, with no background task, session cron, or `Monitor`/`ScheduleWakeup`/`CronCreate` call this turn and not a `!` prompt, it exits 2 with the step and the machine's bundle and browser-profile names on stderr; a marker under `~/.agents/.cache/state/hooks/system.stop-judge/pushed/` keeps it to one push per request. Every other path, errors and timeouts included, exits 0. Interactive Claude only; at most two judges run at once (a third passes `skipped-busy`). Records codes, item kinds, latency and tokens, plus a sha256 of the message, in `~/.agents/.history/hooks/system.stop-judge/state.db` (30-day retention, reason `pushed` for a push); the database never holds message text. Also merges, into the session's owner-only (0600) turn record, `turnVerdict` `{kind: asks\|waiting\|not_done\|done\|unjudged, quote, choices, at, sha256}` where agents-cli reads whose move it is (`not_done` with the step when pushed). An account at its usage limit (a `429`) or one Anthropic refuses (a `403`) hands the call to the `auth` bundle's next account, once. `tests/replay_stop_judge.py SAMPLE LABELS` replays the real call on labelled stops |

### `notification/` — Notification

| Hook | What it does |
|---|---|
| [`06-attention-sentinel.sh`](./notification/06-attention-sentinel.sh) | Per-session attention state (also fires on Stop + UserPromptSubmit) |

## Subrule hooks (rules, not this tree)

Guards that enforce a **standing rule** ship next to that rule:

```
rules/subrules/<rule-name>/
  rule.md
  hooks.yaml          # bare map: name → { script, events, matcher?, timeout? }
  <script>.sh
  <script>_test.sh
```

`collectSubruleHooks` rewrites `script` to an **absolute** path under the subrule
dir and namespaces the manifest key as `<rule>__<hook>`. Do not copy these into
`hooks/<event>/` — they would double-register and drift from the rule.

| Subrule | Hook(s) | Events |
|---|---|---|
| `gh-merge-guard` | `merge-guard` | PreToolUse (Bash; skips explicit plan-mode events) |
| `plan-presentation` | `plan-html-reminder`, `plan-html-stop-reminder` | PreToolUse (ExitPlanMode), Stop (cross-harness backstop); authoring contract lives in `skills/artifacts/SKILL.md` |
| `truly-agentic-git-workflow` | `pr-description-reminder` | PreToolUse (skips explicit plan-mode events) |

`main-branch-guard` lives in `rules/subrules/truly-agentic-git-workflow/` but is registered once, from `../agents.yaml`, through `pre-tool-use/main-branch-guard.sh`.

## Manifest schema (`hooks:` in `../agents.yaml`)

```yaml
hooks:
  my-hook:
    script: pre-tool-use/02-my-hook.sh   # path relative to hooks/
    events: [PreToolUse]
    timeout: 5
    matches:               # optional pre-filters; AND together
      prompt_contains: "#"
    enabled: true
```

- `script` — path relative to this directory (event dir + filename).
- `events` — lifecycle events to register on.
- `timeout` — seconds.
- `matches` — optional predicates.
- `enabled` — set `false` to disable a hook in a manifest. The user layer can
  disable any system-shipped hook.
- `override` — set `true` on a user-layer entry to silence the
  `User-layer hook '<name>' shadows/disables system-shipped hook` warning. It
  does **not** govern the shadowing itself: the user layer wins on a key collision
  either way, and `enabled: false` disables with or without it.
- `agents` — **deprecated**; ignored.

## Enabling and disabling hooks

Hooks change **runtime** behavior (unlike commands/skills/plugins, which are
tools agents open on demand). Promptcuts and bangcuts are both enabled by
default.

**Turn one off** — same name in the user layer, then `agents sync` so version
homes pick up the change:

```yaml
# ~/.agents/agents.yaml
hooks:
  expand-bang-commands:   # bangcuts
    enabled: false
    override: true
  expand-promptcuts:      # promptcuts
    enabled: false
    override: true
```

`enabled: false` alone is enough to disable it — a disabled hook is deleted from
the merged map before the registrar ever sees it. `override: true` only silences
the `User-layer hook '<name>' disables system-shipped hook` warning that a
user-layer entry shadowing a system one prints otherwise; leave it off if you
want the reminder.

The public feature names are **promptcuts** and **bangcuts**; the manifest keys
they map to are `expand-promptcuts` and `expand-bang-commands`. Those keys are
what `enabled:` takes, and they stay stable — existing user-layer YAML keeps
working.

The same YAML disables any other system-shipped hook:

```yaml
# ~/.agents/agents.yaml
hooks:
  linear-tasks:
    enabled: false
  verify-work-complete:
    enabled: false
```

An `agents hooks enable|disable <feature>` CLI that takes the public names is
planned but **not shipped** — `agents hooks` currently has only
`list|add|remove|view|profile`, so the YAML overlay above is the supported path.
Do not document the CLI form here until it exists: bangcuts runs shell commands
on by default, and an off-switch that errors is worse than no off-switch.

Data-loss guards (`git-guard`, `rm-guard`, `large-file-add-guard`) should stay
on unless you know why you're disabling them.

## Layering

System (`~/.agents/.system/agents.yaml`), extra repos, and user (`~/.agents/agents.yaml`)
merge with **user wins on key collision**. Same-named entry in the user repo replaces
the system entry wholesale; set `override: true` to silence the shadowing warning.

## Promptcuts and bangcuts

Type `#checkit`, `` `#checkit` ``, `!!checkit`, or `` `!!checkit` `` in a prompt
and it expands into the full verification discipline. The `!!` form leaves `#`
available for hashtags; backticks make either marker visually explicit. Existing
bare `#name` promptcuts remain compatible.
`promptcuts.yaml` stays at **`hooks/promptcuts.yaml`** (not under an event dir) —
agents-cli and the expand-promptcuts hook resolve that fixed path.

- `~/.agents/.system/hooks/promptcuts.yaml` — system defaults
- `~/.agents/hooks/promptcuts.yaml` — your shortcuts; user keys win

Bangcuts execute backticked commands such as `` `! git status --short` `` in
the local shell, concurrently when a prompt contains more than one, and inject
their output in source order. Only use bangcuts with prompt text you trust.

Run `python3 hooks/tests/benchmark_prompt_expansion.py` (or `py -3 ...` on
Windows) to measure cold-process no-marker latency, promptcut expansion, and
concurrent bang-command execution.
