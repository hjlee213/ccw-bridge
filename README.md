# ccw-bridge

Use Claude Code models (`opus`, `sonnet`, `haiku`) from inside Antigravity as delegated headless
sessions on your Claude subscription (`claude.ai` OAuth), with no API billing.

Antigravity stays the orchestrator. When you ask it to brainstorm/review with Claude Opus or
delegate an implementation contract to Sonnet/Haiku, Antigravity runs `ccw` in the background and
gets the final report back when the session exits.

```text
Antigravity session (orchestrator)
  └─ run_command (BypassSandbox: true, background): ccw run -n task "..."
       └─ bwrap namespace: ~/.ssh hidden, own PID namespace, scrubbed env
            └─ claude -p --output-format stream-json --verbose
                 --model <model> --effort <effort>
                 --permission-mode <mode> --permission-prompts none
                 --strict-mcp-config ...
```

## Subscription-only design

- **Uses your Claude subscription (`claude.ai` OAuth) only.** `ANTHROPIC_API_KEY`,
  `ANTHROPIC_AUTH_TOKEN`, and `ANTHROPIC_BASE_URL` are stripped from the worker environment.
- **Runs the unmodified `claude` binary as a subprocess.** `ccw` never reads, copies, or proxies
  `~/.claude/.credentials.json` or OAuth tokens.
- **Never uses `--bare`** (which skips OAuth/keychain and demands an API key) and **never uses
  `--dangerously-skip-permissions` / `bypassPermissions`**.
- **No MCP / Node.js dependency.** Single-file Python 3.8+ CLI using only the Python standard
  library.

## Isolation and safety

On Linux PCs, each `ccw` turn runs `claude -p` inside a bubblewrap (`bwrap`) namespace:

- `~/.ssh` is masked with an empty `tmpfs` (if `~/.ssh` exists).
- `--unshare-pid --proc /proc --die-with-parent`: the session cannot inspect host processes, and
  exiting or running `ccw stop <id>` tears down the PID namespace along with every background command
  the worker started.

On Termux (where `bwrap` / unprivileged user namespaces are unavailable) or when `--no-bwrap` /
`CCW_NO_BWRAP=1` is passed, `ccw` falls back to direct subprocess execution (`isolation=direct`):
process-group termination (`ccw stop <id>`) and `PR_SET_PDEATHSIG` still clean up child processes,
but PID namespace isolation and `~/.ssh` masking are not available. On non-Termux Linux, `bwrap`
remains required unless `--no-bwrap` / `CCW_NO_BWRAP=1` is explicitly set.

In both modes:

- Environment variables scrubbed: `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL`,
  `SSH_AUTH_SOCK`, `DBUS_SESSION_BUS_ADDRESS`, `ANTIGRAVITY_*`, `GEMINI_*`, `GOOGLE_*`.
- `--strict-mcp-config` is enabled by default (disable with `--no-strict-mcp`) so remote/user MCP
  tool schemas do not inflate token usage on your subscription windows.
- Concurrency is capped at `2` active sessions by default (configure via `CCW_MAX_CONCURRENT`) to
  protect 5-hour and 7-day subscription limits.

What it does not stop: `work` mode has normal read/write access to your workspace and files readable
by your user (except `~/.ssh`, `SSH_AUTH_SOCK`, and `DBUS_SESSION_BUS_ADDRESS`), so run `work` mode
in a repo or worktree you can inspect and reset.

## Models and modes

| `ccw run -m` | Role | Default effort | Default mode |
|---|---|---|---|
| `opus` | brainstorming / review partner | `high` | `chat` |
| `haiku` (default) | implementation worker | `high` | `work` |
| `sonnet` | heavier implementation worker | `medium` | `work` |

Override with `-e low|medium|high|xhigh|max` and `--mode chat|work`. Custom model names or aliases
are passed straight to `claude --model` (default effort `medium`, mode `work`).

- **chat**: `--permission-mode dontAsk --permission-prompts none` with read/search tools (`Read`,
  `Glob`, `Grep`, `WebSearch`, `WebFetch`), read-only Bash commands (`ls`, `cat`, `head`, `tail`,
  `wc`, `grep`, `rg`, `find`, `tree`, `file`, `stat`, `git log/show/diff/status/blame/grep/ls-files/branch/rev-parse`),
  and `Write`, `Edit`, `NotebookEdit` disabled. Shell redirections and unlisted commands are denied.
- **work**: `--permission-mode acceptEdits --permission-prompts none` with standard workspace tools
  and a default deny list (`git push`, `git reset --hard`, `git clean`, `git checkout --`, `rm -rf`,
  `sudo`, `gh pr merge`, `gh repo delete`).

Add per-session rules with `--allow` / `--deny` in Claude syntax (`Bash(npm install:*)`,
`Edit(path)`, `Write(path)`). `gem`-style rules (`command(npm install)`, `write_file(path)`) are
converted automatically.

Claude reads `CLAUDE.md` and `AGENTS.md`, not `GEMINI.md`. If a project has only `GEMINI.md`, `ccw`
prepends a note instructing Claude to read it first.

## Install

### Linux PC (x86_64 / aarch64)

Requirements: Claude Code CLI (`claude` logged in with `claude auth login`), `bubblewrap` (`bwrap`)
with unprivileged user namespaces, and Python 3.8+.

```bash
git clone <this repo> ~/projects/ccw-bridge && cd ~/projects/ccw-bridge
./install-pc.sh   # or ./install.sh
```

### Termux (Android)

Requirements: Claude Code CLI (`claude` logged in with `claude auth login`) and Python 3.8+.
`bwrap` is not required; `ccw` automatically uses direct subprocess fallback.

```bash
git clone <this repo> ~/Project/ccw-bridge && cd ~/Project/ccw-bridge
./install-termux.sh   # or bash install.sh
```

`install-pc.sh` symlinks `bin/ccw` to `~/.local/bin/ccw`; `install-termux.sh` writes a thin Termux
shebang wrapper in `~/.local/bin/ccw` pointing at `bin/ccw`. Both symlink `skill/ccw/SKILL.md` to
`~/.gemini/config/skills/ccw/SKILL.md` and `rules/ccw.md` to `~/.gemini/config/rules/ccw.md` (pass
`--no-rule` to skip the always-on delegation rule), so `git pull` updates everything in place.
`./uninstall.sh` removes the installed links/wrapper (`--purge` also deletes `~/.local/state/ccw`;
`~/.claude` is never touched).

## Use

```bash
ccw run -m opus -n design -f brief.md                         # new session (prompt: arg, -f FILE, or - for stdin)
ccw resume design-1a2b "Here's my counterpoint: ..."          # follow-up, same context
ccw run --verify "pytest -q" "Implement plans/PLAN.md"        # runs deterministic verify + git diff summary on completion
ccw resume hai-3c4d --allow 'Bash(npm install:*)' "continue"  # re-runs stored --verify (pass --no-verify to skip)
ccw status            # list sessions with status, 5h quota, and reference cost
ccw status hai-3c4d   # recent tool calls and latest text
ccw result hai-3c4d   # print the full final report again
ccw stop hai-3c4d     # interrupt; continue later with resume
```

Completion header and stdout capping:

- In `work` mode, `ccw` snapshots the git working tree before the run (tracking pre-existing dirty files and new untracked files) and prints `[ccw] diff:` (before running `--verify`), `[ccw] verify:` (`PASS` / `FAIL` / `TIMEOUT`, saving full output to `verify.log` and printing the ANSI-stripped tail on failure), and `[ccw] verdict:` (`ACCEPT` / `REVIEW` / `RESUME`).
- Full worker reports are always written to `~/.local/state/ccw/<id>/result.md`. Stdout output is capped at `4000` chars by default (section-aware truncation for structured worker reports, head+tail fallback otherwise) to prevent orchestrator context bloat; override with `--full` or `CCW_STDOUT_MAX=0` (or read `result.md` / run `ccw result <id>`).

Exit codes:

- `0`: worker completed (`status=done`; `--verify` result is reported in the header so background orchestration flows still complete cleanly). Header reports 5h/7d subscription window utilization, `overage`
  flag, reference cost, token breakdown, any `permission_denials`, `diff`, `verify`, `verdict`, and report file path.
- `1`: stopped (`status=stopped`), error (`status=error`), or concurrency limit reached.
- `2`: authentication failure (`status=auth`) — run `claude auth login`, then `ccw resume <id>`.
- `3`: subscription usage limit (`status=quota`) — prints reset time, then `ccw resume <id>` later.

## Layout

```text
bin/ccw               CLI (Python, stdlib only): sessions, bwrap/direct launch, stream-json parser
skill/ccw/SKILL.md    Antigravity skill: when/how the orchestrator delegates via ccw
rules/ccw.md          Antigravity always-on rule: auto-delegate high-I/O coding/test/debugging loops to ccw
install.sh            Shared installer (auto-detects Linux PC vs Termux; supports --pc / --termux / --no-rule)
install-pc.sh         Linux PC installer (requires working bwrap namespaces)
install-termux.sh     Termux installer (direct fallback, Termux shebang wrapper)
uninstall.sh          Removes installed links/wrapper (--purge also clears ~/.local/state/ccw)
```
