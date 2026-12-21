---
trigger: always_on
---
# ccw Delegation Rule

- For tasks with large I/O or iteration volume, delegate to a `ccw` worker (default `haiku`, `effort=high`) following the `ccw` skill (`~/.gemini/config/skills/ccw/SKILL.md`). This covers:
  - **Coding/editing/testing:** multi-file edits, substantial code generation or refactoring, iterative test-fix loops, and parallel independent tasks.
  - **Codebase exploration & runtime debugging:** multi-file exploration (delegate to `ccw` `haiku` instead of reading many files in the main context or using weak `flash_lite` subagents), multi-step runtime debugging, system/log/binary investigation, and writing or iterating on diagnostic probe scripts.
- **Avoid pre-read bloat & stop incremental creep early:** read at most 1–2 files in the main context to name anchors (paths/symbols/grep strings) and let `ccw` `haiku` explore within a clear scope fence. When an open-ended exploration or investigation exceeds **3–4 reads/probes** or requires a **30+ line diagnostic/probe script** (or repeated trial-and-error cycles), immediately hand off to `ccw` `haiku` with findings so far.
- **Offload verification to `ccw --verify`:** whenever a deterministic test/build/lint check exists, pass `--verify "<cmd>"` to `ccw run` so `ccw` prints `diff`, `verify`, and `verdict` automatically. When `verify: PASS` and `verdict: ACCEPT` (and `diff` matches scope), accept directly without spending extra main-context turns re-running tests or reading the full diff.
- Handle small one-off edits already in context and quick 1–2 check lookups directly without spinning up a new `ccw` session.
- Always follow the `ccw` skill's execution rules (background execution with `BypassSandbox: true` and `WaitMsBeforeAsync: 500`, tight scope fence, and deterministic `--verify` when available).
