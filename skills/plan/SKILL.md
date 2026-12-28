---
name: plan
description: Plan a change with a clear goal, expected outcome, success checks and an inspected visual artifact. Use for /plan, native plan mode or ordinary requests to plan before building.
argument-hint: "[feature or change to plan]"
user-invocable: true
---

# Plan

Invoke the `swarm:plan` skill for **$ARGUMENTS**. It owns the planning contract,
including goals, expected outcomes, success checks, visual rendering and review.

If the harness does not expose namespaced plugin skills, locate the resolved
`swarm` plugin with `agents inspect <agent> --plugin swarm` for the current harness and read its
`skills/plan/SKILL.md` directly. Do not invoke this bare `plan` alias again.
