#!/data/data/com.termux/files/usr/bin/bash
# Install ccw-bridge on Android Termux (uses direct subprocess fallback without bwrap).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$REPO/install.sh" --termux "$@"
