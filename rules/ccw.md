---
trigger: always_on
---
# ccw Delegation Rule

- For tasks with large I/O or iteration volume, delegate to a `ccw` worker (default `haiku`, `effort=high`) following the `ccw` skill (`~/.gemini/config/skills/ccw/SKILL.md`). This covers both:
  - **Coding/editing/testing:** multi-file edits, substantial code generation or refactoring, iterative test-fix loops, and parallel independent tasks.
  - **Runtime debugging & investigation:** multi-step runtime debugging, system/log/binary investigation, and writing or iterating on diagnostic probe scripts.
- **Stop incremental creep early:** when an open-ended investigation exceeds **3–4 shell probes** or requires a **30+ line diagnostic/probe script** (or repeated trial-and-error cycles), do not keep pulling it into the main context—immediately hand off the investigation (with findings so far) to a `ccw` `haiku` worker.
- Handle small one-off edits already in context, quick 1–2 check lookups, and post-worker `git diff`/final verification directly without spinning up a new `ccw` session.
- Always follow the `ccw` skill's execution rules (background execution with `BypassSandbox: true` and `WaitMsBeforeAsync: 500`, tight file/path scoping, and direct verification after completion).
