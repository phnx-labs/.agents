# Code and Tests

- Fix at the canonical source: no fallbacks, duplicates, consumer patches or scope creep. Search and extend before adding a flag, command, type or module. Delete what your change supersedes.
- Comment only a non-obvious why. User-facing text is concrete and plain, with at most one em-dash per paragraph.
- Tests sit beside their source with fixtures in `testdata/`, hit real services, never mock, and each catches a distinct failure. Passing tests are not delivery (F3).
- Extend a broad skill rather than adding a narrow one for ordinary judgment.
