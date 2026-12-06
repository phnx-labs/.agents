"""Two session records under ~/.agents/.cache/state/.

sessions/<pid>.json is the per-agent-pid record: session-start/04-session-identity.sh
creates it (session id, cwd, pid, ts). It dies with the process.

turns/<session_id>.json is the turn record: the Stop hooks' verdicts on the session's
last turn (stop/verify-work-state.py's `verdict`, stop/08-stop-judge.py's `turnVerdict`).
It is keyed on the harness session id, so a verdict outlives the process: a resume,
reload or crash starts a new pid, and the turn it ended on still stands until the owner
writes again (agents-cli `readSessionVerdicts`). Both publishers still merge the same
fields into the pid record for agents-cli releases that read them there.
"""
from __future__ import annotations

import fcntl
import json
import os
import re
import time

# A harness session id as a file name: no separators, no dot-segments.
SESSION_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")
TURN_RETENTION_S = 30 * 86400


def unwrap_hook_shell(pid: int) -> int:
    """Claude runs a hook as `/bin/sh -c <command>`. bash (macOS /bin/sh) execs
    the lone command, so $PPID is the agent; dash (Debian/Ubuntu /bin/sh) forks
    it, so $PPID is a wrapper that exits with the hook. Keying state on that
    wrapper left a restarted `claude` unbound from its terminal. A shell the
    launcher registered is the agent itself and stays the key."""
    if os.path.exists(os.path.expanduser("~/.agents/.cache/terminals/by-pid/%d.json" % pid)):
        return pid
    try:
        with open("/proc/%d/cmdline" % pid, "rb") as f:
            argv = f.read().split(b"\0")
        if (len(argv) > 2 and os.path.basename(argv[0]) in (b"sh", b"dash", b"bash", b"ash")
                and argv[1][:1] == b"-" and argv[1][-1:] == b"c" and argv[1][1:].isalpha()):
            with open("/proc/%d/stat" % pid) as f:
                parent = int(f.read().rsplit(")", 1)[1].split()[1])
            if parent > 1:
                return parent
    except Exception:
        pass
    return pid


def started_own_session(pid: int) -> bool:
    """True when the live process `pid` already reported its own SessionStart: its
    record names it and was written after it started (Linux /proc, like the walk
    that asks). Such a process is an agent, so a hook below it belongs to a
    session that agent started, never to the agent itself."""
    try:
        with open(record_path(pid)) as f:
            record = json.load(f)
        if not isinstance(record, dict) or record.get("pid") != pid or not record.get("session_id"):
            return False
        with open("/proc/%d/stat" % pid) as f:
            start_ticks = int(f.read().rsplit(")", 1)[1].split()[19])
        with open("/proc/stat") as f:
            boot = int(next(line.split()[1] for line in f if line.startswith("btime ")))
        return float(record.get("ts", 0)) >= int(boot + start_ticks / os.sysconf("SC_CLK_TCK"))
    except Exception:
        return False


def record_path(agent_pid: int) -> str:
    return os.path.join(os.path.expanduser("~"), ".agents", ".cache", "state", "sessions", "%d.json" % agent_pid)


def turn_record_path(session_id: str) -> str:
    return os.path.join(os.path.expanduser("~"), ".agents", ".cache", "state", "turns", session_id + ".json")


def read_turn(session_id: str) -> dict:
    """This session's turn record, or {} when it is missing, unreadable or names another session."""
    if not isinstance(session_id, str) or not SESSION_ID.match(session_id) or ".." in session_id:
        return {}
    try:
        with open(turn_record_path(session_id)) as f:
            record = json.load(f)
    except Exception:
        return {}
    return record if isinstance(record, dict) and record.get("session_id") == session_id else {}


def merge_turn(session_id: str, fields: dict) -> bool:
    """Merge `fields` into this session's turn record, creating it at the first stop.
    A record that is unreadable or names another session is replaced: it can only be a
    leftover of this same file name, and the verdict being written is the current one."""
    if not isinstance(session_id, str) or not SESSION_ID.match(session_id) or ".." in session_id:
        return False
    path = turn_record_path(session_id)
    try:
        os.makedirs(os.path.dirname(path), mode=0o700, exist_ok=True)
        lock = os.fdopen(os.open(path + ".lock", os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600), "a")
    except Exception:
        return False
    with lock:
        # Both Stop hooks merge into one turn record moments apart.
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            with open(path) as f:
                record = json.load(f)
        except Exception:
            record = None
        new = not isinstance(record, dict) or record.get("session_id") != session_id
        if new:
            record = {"session_id": session_id}
        record.update(fields)
        written = atomic_write_json(path, record)
    if new:
        prune_turn_records(os.path.dirname(path))
    return written


def prune_turn_records(directory: str) -> None:
    """Drop turn records and their locks untouched for TURN_RETENTION_S. Runs when a
    session's first record is written, so the cost follows new sessions, not stops."""
    cutoff = time.time() - TURN_RETENTION_S
    try:
        with os.scandir(directory) as entries:
            for entry in entries:
                try:
                    if entry.is_file() and entry.stat().st_mtime < cutoff:
                        os.unlink(entry.path)
                except Exception:
                    pass
    except Exception:
        pass


def atomic_write_json(path: str, obj: object) -> bool:
    """Best-effort atomic JSON write, owner-only (the turn verdict quotes the agent);
    a failure never breaks the session."""
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = path + ".tmp.%d" % os.getpid()
        with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
            json.dump(obj, f)
        os.replace(tmp, path)
        return True
    except Exception:
        return False


def merge_fields(agent_pid: int, session_id: str, fields: dict) -> bool:
    """Merge `fields` into this session's existing record, keeping every other
    field. Never creates a record: session-start owns creation and its
    process-view check. A record naming another session (a reused pid, or a
    sandbox sharing HOME) is not ours and is left alone."""
    path = record_path(agent_pid)
    try:
        lock = open(path + ".lock", "a")
    except Exception:
        return False
    with lock:
        # Two Stop hooks (the done-check, the turn judge) merge into one record moments apart.
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            with open(path) as f:
                record = json.load(f)
        except Exception:
            return False
        if not isinstance(record, dict) or not session_id or record.get("session_id") != session_id:
            return False
        record.update(fields)
        atomic_write_json(path, record)
        return True
