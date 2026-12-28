# Environment and Tools

- Credentials stay in `secrets`, never in config or ambient env. Follow the repo's install and release process; never replace a working tool with a dev build.
- Don't start or kill the user's processes. Background work needs a bounded purpose and a verified finish. Reuse authorization already given; ask once before adding a permanent permission.
- Use the owning tool: `tickets`, `browser`, `computer`, `term`, `agents teams`, `sessions`. Shared config lives in `~/.agents/`, not in agent homes.
- Scratch goes in `.agents/scratch/` (`~/.agents/scratch/` outside a repo); durable output in `~/.agents/artifacts/yyyy-mm-dd/<slug>/` or the feature's worktree. No unsolicited documents or emojis. For a step only a human can take, prepare and verify the smallest handoff (a script, the clipboard).
