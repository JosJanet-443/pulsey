#!/usr/bin/env bash
set -euo pipefail
rm -f "$HOME/.local/bin/pulse"
rm -rf "$HOME/pulse-board"
echo "Removed PULSE-BOARD files and launcher. SSH keys and Tailscale were left untouched."
