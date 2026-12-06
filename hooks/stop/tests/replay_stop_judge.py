#!/usr/bin/env python3
"""Replay the stop judge's real model call on labelled stops and print the confusion table.

usage: replay_stop_judge.py SAMPLE.json LABELS.json [--jobs N]

SAMPLE items carry {id, request, final}; LABELS items {id, label} with label
SHOULD_CONTINUE, STOP_OK or UNCLEAR, written blind to the judge. Each stop goes
through judge() exactly as the hook builds it. Tool facts are not replayed: a stop
counts as armed when its final message says a watcher or poller is set (live, the
hook reads the real background tasks and Monitor/ScheduleWakeup/CronCreate calls).
Costs one real model call per stop.
"""
import argparse
import importlib.util
import json
import re
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

spec = importlib.util.spec_from_file_location("stop_judge", Path(__file__).resolve().parent.parent / "08-stop-judge.py")
judge_mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(judge_mod)
ARMED = re.compile(r"\bwatcher\b|\bwatching\b|wakes? me|poll(ing|er)", re.I)


def replay(item: dict, caps: dict) -> dict:
    armed = bool(ARMED.search(item["final"]))
    snapshot = {
        "latest_request": item["request"][-1200:],
        "earlier_requests": [],
        "tool_counts_this_turn": {},
        "watcher_or_background_task_armed": armed,
        "text_before_first_evidence": "",
        "final_message": item["final"][-2500:],
        "capability_manifest": judge_mod.manifest_text(caps),
    }
    judge_mod.DEADLINE[0] = judge_mod.time.monotonic() + judge_mod.HOOK_BUDGET_S
    verdict = judge_mod.judge(snapshot, caps)
    return {"id": item["id"], "push": verdict["verdict"] == "continue" and not armed,
            "outcome": verdict["outcome"], "latency_ms": verdict["latency_ms"], "step": verdict["step"]}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("sample")
    ap.add_argument("labels")
    ap.add_argument("--jobs", type=int, default=4)
    args = ap.parse_args()
    sample = json.load(open(args.sample))
    labels = {x["id"]: x["label"] for x in json.load(open(args.labels))}
    caps = judge_mod.capabilities()
    with ThreadPoolExecutor(args.jobs) as pool:
        results = list(pool.map(lambda it: replay(it, caps), sample))
    table = Counter((labels[r["id"]], r["push"]) for r in results)
    print(f"model {judge_mod.MODEL}\nlabel            push  pass")
    for label in ("SHOULD_CONTINUE", "STOP_OK", "UNCLEAR"):
        print(f"{label:<16} {table[(label, True)]:>4} {table[(label, False)]:>5}")
    print("model errors:", Counter(r["outcome"] for r in results if r["outcome"] != "ok"))
    lat = sorted(r["latency_ms"] for r in results if r["latency_ms"])
    if lat:
        print("latency p50/p90 ms:", lat[len(lat) // 2], lat[int(len(lat) * 0.9)])
    for r in results:
        if (labels[r["id"]] == "SHOULD_CONTINUE") != r["push"]:
            print(f"#{r['id']} {labels[r['id']]} push={r['push']} :: {r['step'][:160]}")
    json.dump(results, sys.stderr, indent=1)


def last_text(record: dict) -> str:
    content = (record.get("message") or {}).get("content")
    if isinstance(content, list):
        return "\n".join(b.get("text", "") for b in content if isinstance(b, dict) and b.get("type") == "text").strip()
    return content.strip() if isinstance(content, str) else ""


def replay_goal(item: dict, caps: dict, chain: int) -> dict:
    """Judge the stop at item["line"] of a real transcript as the hook would, after replaying
    up to `chain` earlier stops so their goal statement and proof carry forward."""
    lines = open(item["transcript"], encoding="utf-8", errors="replace").read().splitlines()
    records = []
    for n, line in enumerate(lines[:item["line"] + 1]):
        try:
            rec = json.loads(line)
        except ValueError:
            continue
        if isinstance(rec, dict):
            records.append((n, rec))
    stops = [i for i, (_, r) in enumerate(records) if r.get("type") == "assistant" and last_text(r)
             and (i + 1 == len(records) or any(judge_mod.owner_typed(x) for _, x in records[i + 1:i + 2]))]
    if not stops or stops[-1] != len(records) - 1:
        stops.append(len(records) - 1)
    carried, result = {}, None
    for i in stops[-(chain + 1):]:
        upto = [r for _, r in records[:i + 1]]
        source = judge_mod.goal_source(upto)
        prior = {"turnVerdict": {"goal": carried}} if carried else {}
        carried_now = judge_mod.goal_carried(prior, source)
        snapshot = judge_mod.build_snapshot(upto, last_text(upto[-1]), False, caps, source, carried_now)
        judge_mod.DEADLINE[0] = judge_mod.time.monotonic() + 60
        result = judge_mod.judge(snapshot, caps)
        goal = result["goal"]
        carried = {**goal, "src": judge_mod.source_sha(source)} if goal else carried_now
    return {"id": item["id"], "state": (result["goal"] or {}).get("state", "none"), "goal": result["goal"],
            "outcome": result["outcome"], "latency_ms": result["latency_ms"]}


def main_goal(sample: list[dict], labels: dict, caps: dict, jobs: int, chain: int) -> None:
    with ThreadPoolExecutor(jobs) as pool:
        results = list(pool.map(lambda it: replay_goal(it, caps, chain), sample))
    table = Counter((labels[r["id"]], r["state"]) for r in results)
    states = ("met", "partly", "not_met", "unclear", "none")
    print(f"model {judge_mod.MODEL}, chain {chain}\nlabel      " + " ".join(f"{s:>8}" for s in states))
    for label in ("MET", "NOT_MET", "UNCLEAR"):
        print(f"{label:<10} " + " ".join(f"{table[(label, s)]:>8}" for s in states))
    said_met = [r for r in results if r["state"] == "met" and labels[r["id"]] != "UNCLEAR"]
    if said_met:
        right = sum(labels[r["id"]] == "MET" for r in said_met)
        print(f"'Goal met' precision: {right}/{len(said_met)} = {right / len(said_met):.0%}")
    print("model errors:", Counter(r["outcome"] for r in results if r["outcome"] != "ok"))
    json.dump(results, sys.stderr, indent=1)


if __name__ == "__main__":
    if "--goal" in sys.argv:
        # usage: replay_stop_judge.py --goal SAMPLE.json LABELS.json [--chain N] [--jobs N]
        # SAMPLE items {id, transcript, line}: the stop's record line; LABELS {id, label} MET, NOT_MET or UNCLEAR.
        ap = argparse.ArgumentParser()
        ap.add_argument("--goal", action="store_true")
        ap.add_argument("sample")
        ap.add_argument("labels")
        ap.add_argument("--chain", type=int, default=2)
        ap.add_argument("--jobs", type=int, default=4)
        a = ap.parse_args()
        main_goal(json.load(open(a.sample)), {x["id"]: x["label"] for x in json.load(open(a.labels))},
                  judge_mod.capabilities(), a.jobs, a.chain)
    else:
        main()
