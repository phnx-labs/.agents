# Verified Merge

- Authorization to implement covers the rebase-merge once required checks pass and a non-author verdict (the automated reviewer, else an independent subagent) is on the current head. Docs and config PRs merge without review unless they touch CI, hooks or permissions.
- Resolve findings, failures and conflicts yourself; escalate only a decision outside the authorization. Never approve your own work, merge red, or bypass protections; `merge-guard` blocks admin and raw API merges.
