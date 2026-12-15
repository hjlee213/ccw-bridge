#!/usr/bin/env bash
# Remove the ccw bridge symlinks / Termux wrapper. Keeps ~/.local/state/ccw unless --purge.
# Never modifies ~/.claude or Claude Code authentication.
set -euo pipefail

CCW_BIN="$HOME/.local/bin/ccw"
if [ -L "$CCW_BIN" ] || grep -q '^# ccw-bridge termux wrapper' "$CCW_BIN" 2>/dev/null; then
    rm -f "$CCW_BIN"
fi
if [ -L /usr/local/bin/ccw ] && [ "$(readlink /usr/local/bin/ccw 2>/dev/null || true)" = "$CCW_BIN" ]; then
    rm -f /usr/local/bin/ccw
fi

SKILL_LINK="$HOME/.gemini/config/skills/ccw/SKILL.md"
[ -L "$SKILL_LINK" ] && rm -f "$SKILL_LINK"
rmdir "$HOME/.gemini/config/skills/ccw" 2>/dev/null || true

RULE_LINK="$HOME/.gemini/config/rules/ccw.md"
[ -L "$RULE_LINK" ] && rm -f "$RULE_LINK"

if [ "${1:-}" = "--purge" ]; then
    rm -rf "$HOME/.local/state/ccw"
    echo "removed installed links and purged ~/.local/state/ccw"
else
    echo "removed installed links. Kept: ~/.local/state/ccw (use --purge to delete)"
fi
