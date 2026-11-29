#!/usr/bin/env bash
# Remove the ccw bridge symlinks. Keeps ~/.local/state/ccw unless --purge.
# Never modifies ~/.claude or Claude Code authentication.
set -euo pipefail

for f in "$HOME/.local/bin/ccw" "$HOME/.gemini/config/skills/ccw/SKILL.md"; do
    [ -L "$f" ] && rm "$f"
done
rmdir "$HOME/.gemini/config/skills/ccw" 2>/dev/null || true

if [ "${1:-}" = "--purge" ]; then
    rm -rf "$HOME/.local/state/ccw"
    echo "removed symlinks and purged ~/.local/state/ccw"
else
    echo "removed symlinks. Kept: ~/.local/state/ccw (use --purge to delete)"
fi
