#!/usr/bin/env python3
"""Starts a /goal for the owner when they give a clear, checkable task without one.

A hook cannot run a slash command, so this one types it: the hook returns at once,
and a detached child asks Haiku whether the prompt is a task with a checkable end
state. If it is, the child types `/goal <condition>` into the same live session with
`agents send --channel session --to <session_id>`, the way the owner would. Claude
Code, Codex and Antigravity all have /goal and all run this hook.

At most one auto-goal per session: a prompt that is not a task leaves the session open
for the next one, and a goal started here or typed by the owner closes it. Skipped:
slash commands, headless Claude runs, the classifier's own call, and short prompts.
A headless Codex or Antigravity run has no terminal for `agents send` to type into, so
it costs one Haiku call and records `failed`. A failed send releases the claim. The
goal text is model output, so only printable characters on one line are typed.

State (hooks/AGENTS.md "Hook-owned session state"):
  claim:  ~/.agents/.cache/state/hooks/system.auto-goal/<sha of session id>
          written when a goal is typed or about to be sent (O_EXCL, so two prompts in
          one session never both start one)
  result: `autoGoal` in ~/.agents/.cache/state/turns/<session_id>.json
          {state: started|declined|failed, condition, detail, at}
No prompt text is stored.
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib"))

CHILD_SENTINEL = "AUTO_GOAL_CHILD"
MODEL = "claude-haiku-5-5"
CHILD_BUDGET_S = 40.0
SEND_TIMEOUT_S = 20.0
MIN_PROMPT_CHARS = 25
MAX_PROMPT_CHARS = 4000
MAX_CONDITION_CHARS = 240
CLAIM_RETENTION_S = 30 * 86400
GOAL_CONTROLS = ("clear", "off", "pause", "resume", "edit")

RUBRIC = """You decide whether a message a developer typed to a coding agent should get a goal.

A goal keeps the agent working, turn after turn, until a condition is true. Say yes only
when the message asks the agent to DO work whose finish can be checked from the outside:
build, fix, implement, ship, migrate, write and run, set up, land a PR. Say no for a
question, an explanation, a review or opinion, brainstorming, a status check, chat, or
anything too vague to tell when it is done. Asking to see, show or review a plan, design,
draft or proposal first is always no: the developer wants to look before work starts.

The condition states the end state an observer could verify, in the developer's terms,
in one line under 200 characters. No "the agent should", no steps, no quotes.

Reply with JSON only: {"goal": true, "condition": "..."} or {"goal": false}."""


def state_dir() -> Path:
    return Path.home() / ".agents" / ".cache" / "state" / "hooks" / "system.auto-goal"


def marker(session_id: str) -> Path:
    return state_dir() / hashlib.sha256(session_id.encode()).hexdigest()[:32]


def claim(session_id: str, value: str) -> bool:
    """Mark this session as having a goal; False when it already had one."""
    path = state_dir()
    try:
        path.mkdir(parents=True, exist_ok=True, mode=0o700)
        fd = os.open(marker(session_id), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except OSError:
        return False
    with os.fdopen(fd, "w") as handle:
        handle.write(value)
    prune(path)
    return True


def prune(path: Path) -> None:
    cutoff = time.time() - CLAIM_RETENTION_S
    try:
        for entry in path.iterdir():
            if entry.stat().st_mtime < cutoff:
                entry.unlink()
    except OSError:
        pass


def record(session_id: str, fields: dict) -> None:
    try:
        import session_record
    except ImportError:
        return
    session_record.merge_turn(session_id, {"autoGoal": dict(fields, at=int(time.time() * 1000))})


def typeable(text: str) -> str:
    """Model text made safe to type into a terminal: printable characters, one line, capped."""
    printable = "".join(c if c.isprintable() else " " for c in text)
    return " ".join(printable.split())[:MAX_CONDITION_CHARS]


def classify(prompt: str, cwd: str) -> tuple[str, str]:
    """("goal", condition), ("no", reason) or ("error", detail). A reason never quotes text:
    not-a-task (the model said no), short-condition, or unparsed (no JSON verdict)."""
    import model_call

    deadline = time.monotonic() + CHILD_BUDGET_S - SEND_TIMEOUT_S
    reply = model_call.ask(RUBRIC, prompt[:MAX_PROMPT_CHARS], model=MODEL,
                           cwd=Path(cwd) if os.path.isdir(cwd) else Path.home(),
                           auth=model_call.auth_backend(model_call.list_bundles()),
                           remaining=lambda: deadline - time.monotonic(),
                           env={CHILD_SENTINEL: "1"})
    if reply["outcome"] != "ok":
        return "error", reply["outcome"] + (":" + reply["detail"] if reply["detail"] else "")
    obj = model_call.first_json_object(reply["text"])
    if obj is None or not isinstance(obj.get("goal"), bool):
        return "no", "unparsed"
    if obj["goal"] is False:
        return "no", "not-a-task"
    condition = typeable(str(obj.get("condition") or ""))
    if len(condition.split()) < 4:
        return "no", "short-condition"
    return "goal", condition


def send_goal(session_id: str, condition: str) -> tuple[bool, str]:
    agents = shutil.which("agents") or str(Path.home() / ".local/bin/agents")
    try:
        out = subprocess.run([agents, "send", "--channel", "session", "--to", session_id,
                              "--text", "/goal " + condition, "--json"],
                             capture_output=True, text=True, timeout=SEND_TIMEOUT_S,
                             stdin=subprocess.DEVNULL, env=dict(os.environ, **{CHILD_SENTINEL: "1"}))
        result = json.loads(out.stdout or "{}")
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        return False, type(exc).__name__
    if result.get("ok"):
        return True, str(result.get("backend") or "")
    return False, str(result.get("error") or f"exit-{out.returncode}")[:200]


def child(session_id: str, prompt: str, cwd: str) -> None:
    verdict, detail = classify(prompt, cwd)
    if verdict != "goal":
        record(session_id, {"state": "declined" if verdict == "no" else "failed", "detail": detail})
        return
    if not claim(session_id, "auto"):
        return
    sent, how = send_goal(session_id, detail)
    if not sent:
        marker(session_id).unlink(missing_ok=True)
    record(session_id, {"state": "started" if sent else "failed", "condition": detail, "detail": how})


def detach(session_id: str, prompt: str, cwd: str) -> None:
    """Run child() in a grandchild that outlives this hook, with no stdio tied to the harness."""
    pid = os.fork()
    if pid != 0:
        os.waitpid(pid, 0)
        return
    os.setsid()
    if os.fork() != 0:
        os._exit(0)
    devnull = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(devnull, fd)
    try:
        child(session_id, prompt, cwd)
    finally:
        os._exit(0)


def main() -> int:
    if os.environ.get(CHILD_SENTINEL) or os.environ.get("CLAUDE_CODE_ENTRYPOINT", "cli") != "cli":
        return 0
    payload = json.load(sys.stdin)
    if not isinstance(payload, dict):
        return 0
    session_id = str(payload.get("session_id") or payload.get("sessionId") or "")
    prompt = str(payload.get("prompt") or "").strip()
    if not session_id or not prompt:
        return 0
    if prompt.startswith("/"):
        words = prompt.split()
        if words[0] == "/goal" and len(words) > 1 and words[1].lower() not in GOAL_CONTROLS:
            claim(session_id, "owner")
        return 0
    if len(prompt) < MIN_PROMPT_CHARS or marker(session_id).exists():
        return 0
    detach(session_id, prompt, str(payload.get("cwd") or os.getcwd()))
    return 0


if __name__ == "__main__":
    code = 0
    try:
        code = main()
    except BaseException:  # noqa: BLE001 — fail open: this hook never blocks or alters a prompt
        code = 0
    sys.exit(code)
