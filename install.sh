#!/usr/bin/env bash
# Install the ccw bridge for the current user (Linux).
# Files are symlinked from this repo, so `git pull` updates them in place.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
SKILL_DIR="$HOME/.gemini/config/skills/ccw"

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
die() { printf 'install: %s\n' "$*" >&2; exit 1; }

CLAUDE_BIN="$(command -v claude || true)"
if [ -z "$CLAUDE_BIN" ] && [ -x "$HOME/.local/bin/claude" ]; then
    CLAUDE_BIN="$HOME/.local/bin/claude"
fi
[ -n "$CLAUDE_BIN" ] || die "Claude Code CLI 'claude' not found on PATH or at ~/.local/bin/claude"
command -v bwrap >/dev/null || die "bubblewrap 'bwrap' not found (e.g. sudo apt install bubblewrap)"
command -v python3 >/dev/null || die "python3 not found"
python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' \
    || die "python3 3.8+ is required"
bwrap --dev-bind / / --unshare-pid --proc /proc -- true 2>/dev/null \
    || die "bwrap can't create a namespace here (unprivileged user namespaces disabled?)"

link() {  # link SRC DEST: replace DEST with a symlink to SRC, keeping a backup of a real file
    local src="$1" dest="$2"
    mkdir -p "$(dirname "$dest")"
    if [ -e "$dest" ] && [ ! -L "$dest" ]; then
        if cmp -s "$src" "$dest"; then
            rm "$dest"
        else
            mv "$dest" "$dest.bak.$(date +%s)"
            say "backed up existing $dest"
        fi
    fi
    ln -sfn "$src" "$dest"
}

say "linking files from $REPO"
chmod +x "$REPO/bin/ccw" "$REPO/install.sh" "$REPO/uninstall.sh"
link "$REPO/bin/ccw"            "$BIN_DIR/ccw"
link "$REPO/skill/ccw/SKILL.md" "$SKILL_DIR/SKILL.md"

case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) say "note: add $BIN_DIR to PATH so 'ccw' is found" ;;
esac

AUTH_OUT="$("$CLAUDE_BIN" auth status 2>/dev/null || true)"
if printf '%s' "$AUTH_OUT" | grep -q '"loggedIn":[[:space:]]*true'; then
    say "done. Try: ccw run -m haiku --mode chat \"reply with only pong\""
else
    say "installed, but Claude Code is not logged in via claude.ai."
    echo "Run: claude auth login"
fi
