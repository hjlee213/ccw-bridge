#!/usr/bin/env bash
# Install the ccw bridge for the current user.
# Usage: ./install.sh [--pc | --termux]
# Use ./install-pc.sh (Linux PC with bwrap) or ./install-termux.sh (Termux without bwrap).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
SKILL_DIR="$HOME/.gemini/config/skills/ccw"
RULE_DIR="$HOME/.gemini/config/rules"
INSTALL_RULE=1

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
die() { printf 'install: %s\n' "$*" >&2; exit 1; }

TARGET="${CCW_INSTALL_TARGET:-}"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --pc)     TARGET="pc" ;;
        --termux) TARGET="termux" ;;
        --no-rule) INSTALL_RULE=0 ;;
        -h|--help)
            echo "Usage: $0 [--pc | --termux] [--no-rule]"
            exit 0
            ;;
        *) die "unknown option: $1 (expected --pc, --termux, or --no-rule)" ;;
    esac
    shift
done

is_termux_env() {
    [ -n "${TERMUX_VERSION:-}" ] \
        || [[ "${PREFIX:-}" == *"/com.termux/"* ]] \
        || [ -d /data/data/com.termux/files/usr ]
}

if [ -z "$TARGET" ]; then
    if is_termux_env; then
        TARGET="termux"
    else
        TARGET="pc"
    fi
fi

CLAUDE_BIN="$(command -v claude || true)"
if [ -z "$CLAUDE_BIN" ] && [ -x "$HOME/.local/bin/claude" ]; then
    CLAUDE_BIN="$HOME/.local/bin/claude"
fi
[ -n "$CLAUDE_BIN" ] || die "Claude Code CLI 'claude' not found on PATH or at ~/.local/bin/claude"

PYTHON_BIN="$(command -v python3 || true)"
[ -n "$PYTHON_BIN" ] || die "python3 not found"
"$PYTHON_BIN" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' \
    || die "python3 3.8+ is required"

case "$TARGET" in
    pc)
        command -v bwrap >/dev/null || die "bubblewrap 'bwrap' not found (e.g. sudo apt install bubblewrap)"
        bwrap --dev-bind / / --unshare-pid --proc /proc -- true 2>/dev/null \
            || die "bwrap can't create a namespace here (unprivileged user namespaces disabled?)"
        ;;
    termux)
        is_termux_env || die "--termux selected, but Termux environment was not detected"
        ;;
    *)
        die "invalid install target: $TARGET (expected pc or termux)"
        ;;
esac

backup_if_needed() {
    local dest="$1"
    if [ -e "$dest" ] && [ ! -L "$dest" ]; then
        mv "$dest" "$dest.bak.$(date +%s)"
        say "backed up existing $dest"
    fi
}

link() {  # link SRC DEST: replace DEST with a symlink to SRC, keeping a backup of a real file
    local src="$1" dest="$2"
    mkdir -p "$(dirname "$dest")"
    if [ -e "$dest" ] && [ ! -L "$dest" ]; then
        if cmp -s "$src" "$dest"; then
            rm "$dest"
        else
            backup_if_needed "$dest"
        fi
    fi
    ln -sfn "$src" "$dest"
}

write_termux_wrapper() {
    local dest="$1"
    local bash_bin python_abs repo_ccw tmp
    bash_bin="$(command -v bash)"
    python_abs="$(readlink -f "$PYTHON_BIN" 2>/dev/null || printf '%s' "$PYTHON_BIN")"
    repo_ccw="$REPO/bin/ccw"

    mkdir -p "$(dirname "$dest")"
    tmp="$(mktemp "${dest}.tmp.XXXXXX")"
    {
        printf '#!%s\n' "$bash_bin"
        printf '# ccw-bridge termux wrapper (tracks %s)\n' "$repo_ccw"
        printf 'exec %q %q "$@"\n' "$python_abs" "$repo_ccw"
    } >"$tmp"
    chmod +x "$tmp"

    if [ -L "$dest" ]; then
        rm "$dest"
    elif [ -e "$dest" ]; then
        if cmp -s "$tmp" "$dest"; then
            rm "$tmp"
            return 0
        fi
        if ! grep -q '^# ccw-bridge termux wrapper' "$dest" 2>/dev/null; then
            backup_if_needed "$dest"
        fi
    fi
    mv -f "$tmp" "$dest"
}

say "installing ccw ($TARGET) from $REPO"
chmod +x "$REPO/bin/ccw" "$REPO/install.sh" "$REPO/install-pc.sh" "$REPO/install-termux.sh" "$REPO/uninstall.sh"

if [ "$TARGET" = "termux" ]; then
    write_termux_wrapper "$BIN_DIR/ccw"
    say "note: Termux uses direct subprocess execution (bwrap/userns unavailable; ~/.ssh is not masked)"
else
    link "$REPO/bin/ccw" "$BIN_DIR/ccw"
fi
link "$REPO/skill/ccw/SKILL.md" "$SKILL_DIR/SKILL.md"
if [ "$INSTALL_RULE" -eq 1 ]; then
    link "$REPO/rules/ccw.md" "$RULE_DIR/ccw.md"
fi

if [ -d /usr/local/bin ] && [ -w /usr/local/bin ] && { [ ! -e /usr/local/bin/ccw ] || [ -L /usr/local/bin/ccw ]; }; then
    ln -sfn "$BIN_DIR/ccw" /usr/local/bin/ccw
fi

case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *)
        if [ -L /usr/local/bin/ccw ]; then
            say "linked /usr/local/bin/ccw -> $BIN_DIR/ccw"
        else
            say "note: add $BIN_DIR to PATH so 'ccw' is found"
        fi
        ;;
esac

AUTH_OUT="$("$CLAUDE_BIN" auth status 2>/dev/null || true)"
if printf '%s' "$AUTH_OUT" | grep -q '"loggedIn":[[:space:]]*true'; then
    say "done. Try: ccw run -m haiku --mode chat \"reply with only pong\""
else
    say "installed, but Claude Code is not logged in via claude.ai."
    echo "Run: claude auth login"
fi
