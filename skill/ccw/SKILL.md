---
name: ccw
description: >-
  Delegate coding, refactoring, test-fix loops, multi-step runtime debugging, system/log/binary
  investigation, diagnostic probe scripts, or brainstorming/review work to Claude Code (Haiku,
  Sonnet, Opus) through the local `ccw` CLI bridge on the user's Claude subscription (no API
  billing). Use automatically for high-I/O coding/editing/test-fix tasks (multi-file edits,
  substantial code generation, iterative test-fix loops), multi-step debugging/investigation
  (>3-4 shell probes or >=30-line diagnostic scripts), or when the user explicitly asks to use
  `ccw` or Claude (`Opus`, `Sonnet`, `Haiku`). Skip for small one-off edits already in context,
  1-2 quick checks, or post-worker verification. Covers `ccw run/resume/status/result/stop`,
  Antigravity background execution (`BypassSandbox: true`, `WaitMsBeforeAsync: 500`), and the
  brainstorming and worker-contract workflows.
---

# ccw: Claude Code (Opus / Sonnet / Haiku) as delegated sessions

`ccw` (`~/.local/bin/ccw`) starts a headless `claude -p` session inside a bubblewrap (`bwrap`)
namespace on Linux PCs (or direct subprocess fallback on Termux / `--no-bwrap`) using the user's
local `claude.ai` OAuth subscription. Never run `ANTHROPIC_API_KEY`, `--bare`, or
`--dangerously-skip-permissions` / `bypassPermissions` with `ccw`.

| Model | Role | Defaults |
|---|---|---|
| `-m opus` | brainstorming / review partner | effort `high`, mode `chat`: read files, search, web search, read-only Bash (`ls`, `cat`, `grep`, `rg`, `find`, `git log/show/diff/status/...`); writes and other commands denied |
| `-m haiku` (default) | implementation worker | effort `high`, mode `work`: edits + shell (`acceptEdits`), with `git push`, `git reset --hard`, `git clean`, `git checkout --`, `rm -rf`, `sudo`, `gh pr merge`, `gh repo delete` denied |
| `-m sonnet` | heavier implementation worker | effort `medium`, mode `work` |

Override with `-e low|medium|high|xhigh|max` and `--mode chat|work`. Custom model IDs/aliases are also accepted.

## When to call `ccw`

Delegate to `ccw` either automatically for high-volume implementation, debugging, or investigation work, or when the user explicitly requests `ccw` or Claude (`Opus`/`Sonnet`/`Haiku`):

- **Delegate to `ccw` (default `haiku`, `effort=high`; use `-e xhigh` for harder coding tasks)** when the execution, debugging, or write-test-fix iteration volume clearly outweighs a fresh session's ~20k-token cold start and handoff overhead:
  - **Implementation & testing:** plan/contract implementation, multi-file edits, substantial code generation or refactoring, iterative test-fix loops, parallel independent tasks, or follow-up fixes on an existing warm `ccw` session via `ccw resume`.
  - **Codebase exploration & runtime debugging:** multi-file exploration (prefer `ccw run --mode chat -n explore` or anchored `work` delegation over reading many files in the main Antigravity context—and do **not** fall back to weak `flash_lite` subagents), multi-step runtime debugging, system/log/binary investigation, and writing or iterating on diagnostic probe scripts.
  - **Incremental-creep cutoff:** read at most 1–2 files in the main context to locate anchors. If exploration or investigation crosses **3–4 probes/reads** or needs a **30+ line diagnostic/probe script** (or repeated trial-and-error cycles), stop escalating in the main context and immediately branch to a `ccw` `haiku` worker with the facts already observed.
- **Skip spinning up a new `ccw` session (leave to Antigravity's normal execution flow)** when handing off context and verifying a new worker would cost more than handling the step directly in the normal flow (e.g., quick edits already in context, or 1–2 quick read-only checks).
- **`-m opus`**: use only when the user explicitly asks to brainstorm, debate, or review with Opus.

## Commands

```bash
ccw run -m opus -n idea -f /path/to/brief.md                   # new session; prompt from arg, -f FILE, or - (stdin)
ccw run -n task --verify "pytest -q" "Implement plans/PLAN.md" # default model=haiku, effort=high, mode=work; runs verify after worker finishes
ccw run --mode chat -n explore "Find where X happens (file:line)" # read-only Haiku exploration
ccw resume <id> "follow-up message"                            # same session, context + stored --verify kept (pass --no-verify to skip)
ccw resume <id> --allow 'Bash(npm install:*)' "..."            # re-run after policy denial with an extra allow rule
ccw status                                                     # list sessions (status, turns, 5h quota, ref cost)
ccw status <id>                                                # recent tool calls + latest text
ccw result <id>                                                # print the full last final report
ccw stop <id>                                                  # interrupt; continue later with ccw resume
```

## Antigravity Execution Rules

- **Always run `ccw` with `BypassSandbox: true`.** Antigravity's default terminal sandbox blocks
  network access and `~/.claude` / `~/.local/share/claude`.
- **Run `ccw run` and `ccw resume` in the background (`WaitMsBeforeAsync: 500`), then stop calling tools
  and wait for the completion notification.** Do not poll `ccw status` in a loop; call `ccw status <id>`
  only when the user asks for progress or a run appears stuck.
- **Keep commands prefix-matchable.** Invoke `ccw run ...` / `ccw resume ...` directly without shell
  wrappers (`env`, `$(...)`, `&`, or chained `&&`) so the user can auto-approve the `ccw` prefix.
- **Never invoke nested `agy -p` inside or alongside `ccw` tests.**
- **Scope files tightly to protect the 5h / 7d subscription limits.** Name the exact files Claude should
  read rather than letting it scan the whole repo. Keep concurrent sessions to the default max of 2.
- Claude sessions cannot ask interactive questions mid-run (`--permission-prompts none`). Put all
  requirements into the prompt or brief file.
- `--allow` / `--deny` accept Claude syntax (`Bash(npm install:*)`, `Edit(path)`, `Write(path)`) and
  automatically convert agy/gem syntax (`command(npm install)`, `write_file(path)`).
- Claude reads `CLAUDE.md` and `AGENTS.md`, not `GEMINI.md`. When a project only has `GEMINI.md`, `ccw`
  automatically prepends a note pointing Claude to `GEMINI.md`.

## Brainstorming with Opus

1. Write a focused brief file (problem, constraints, exact files to read, expected output format).
   For an independent round, omit your own conclusions to avoid anchoring.
2. Launch `ccw run -m opus -n <topic> -f brief.md` in the background (`BypassSandbox: true`, `WaitMsBeforeAsync: 500`).
3. Use the `[ccw] report file:` path directly when relaying or posting Opus's reply without retyping it.
4. Send follow-up rounds with `ccw resume <id> -f round2.md`. Start a fresh session for a new topic.

## Worker Flow with Haiku / Sonnet

1. **Avoid pre-reading files just to write a brief.** Give a compact contract with:
   - **Goal** (one sentence + why if it affects design),
   - **Anchors** (1–3 starting directories, file paths, symbols, or grep strings—let Haiku read them),
   - **Scope fence & non-goals** (what to touch, what not to touch, exploration budget ~10 reads/greps before first edit),
   - **Acceptance criteria** (observable check or exact test command; pass it via `--verify "<cmd>"` whenever a deterministic check exists).
   For unfamiliar areas where even anchors are unknown, run a fast read-only `ccw run --mode chat -n explore` first instead of reading many files in Antigravity.
2. Launch `ccw run -n <task> --verify "<test cmd>" "..."` in the background (`BypassSandbox: true`, `WaitMsBeforeAsync: 500`) — defaults to `haiku`, `effort=high` (pass `-e xhigh` or `-m sonnet` when needed).
3. **Trust deterministic verification to save orchestrator turns:**
   - In `work` mode, `ccw` automatically snapshots the git baseline, prints `[ccw] diff:` (files touched *this turn* + untracked files), runs `--verify` independently, and prints `[ccw] verdict: ACCEPT | REVIEW | RESUME`.
   - When `verify: PASS` and `verdict: ACCEPT` and the `[ccw] diff:` file list matches the intended scope, **do not burn extra Antigravity turns re-running tests or reading the full diff**—accept and report directly.
   - Inspect `result.md`, `verify.log`, or `git diff` only when `verdict` is `REVIEW`/`RESUME`, stdout was truncated and details are needed, or no `--verify` command was run.
4. Send fixes to the same session with `ccw resume <id> "verify failed: ...; fix it"` (the stored `--verify` command re-runs automatically unless `--no-verify` is passed).

## Troubleshooting

- Exit code `1`, `status=stopped` or `error`: inspect output or `ccw status <id>`; resume with `ccw resume <id> "..."`.
- Exit code `2`, `status=auth`: Claude subscription session expired or missing. Tell the user to run
  `claude auth login` in their terminal, then run `ccw resume <id> "..."`.
- Exit code `3`, `status=quota`: 5-hour or 7-day subscription limit reached. Report the reset time printed
  by `ccw` and stop launching new sessions until reset; resume later with `ccw resume <id> "..."`.
- `concurrency limit reached`: wait for an active session to finish or run `ccw stop <id>` (override
  with `CCW_MAX_CONCURRENT` if explicitly needed).
- Per-session metadata, raw stream-json events, and reports live in `~/.local/state/ccw/<id>/`.
