#!/usr/bin/env bash
# Install ccw-bridge on a Linux PC (requires bubblewrap / unprivileged user namespaces).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$REPO/install.sh" --pc "$@"
