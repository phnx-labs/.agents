# Isolated Work

- Edit tracked files only in a worktree under `<repo>/.agents/worktrees/<slug>/` off freshly fetched `origin/<default>`, and land it by PR. `main-branch-guard` and `git-guard` enforce this and say what to do instead.
- Commit explicit paths. A PR shows a real run (capture or quoted output) or says why none applies; link the ticket and plan; no generated-by footers.
- Own CI, review, merge and release yourself, and verify the installed result before calling it shipped. Then delete the merged branch and remove the clean worktree.
