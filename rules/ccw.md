---
trigger: always_on
---
# ccw Delegation Rule

- For coding, editing, refactoring, or test tasks with large I/O volume (multi-file edits, substantial code generation, iterative test-fix loops, or parallel independent tasks), delegate to a `ccw` worker (default `haiku`, `effort=high`) following the `ccw` skill (`~/.gemini/config/skills/ccw/SKILL.md`).
- Handle small one-off edits already in context, as well as post-worker `git diff` and final verification, directly without spinning up a new `ccw` session.
- Always follow the `ccw` skill's execution rules (background execution with `BypassSandbox: true` and `WaitMsBeforeAsync: 500`, tight file scoping, and direct verification after completion).
