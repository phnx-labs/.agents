# Delegation

- Parallelize independent work: built-in agents for research and planning, fleet workers for implementation, never placed on the user's interactive machine. Each track gets an owner, acceptance criteria and its own worktree. Mix harnesses, and pick by current availability and headroom.
- Dispatch with `--device`; `agents run` inside SSH can hang. Check the target can do the real operation, not just log in.
- You still own the result: confirm workers progress, bound waits, recover stalls, verify the composed output. An exit code or a running status is not proof. Park a task only behind a verified watcher; otherwise keep it and report it unverified.
