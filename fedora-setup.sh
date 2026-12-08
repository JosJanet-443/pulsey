#!/usr/bin/env bash
# One-command Fedora bootstrap for PULSE-BOARD.
# Usage: bash fedora-setup.sh
set -Eeuo pipefail

REPO="https://github.com/JosJanet-443/pulsey.git"
DEST="$HOME/pulse-board"

say() { printf '\n[PULSE Fedora Bootstrap] %s\n' "$*"; }
fail() { printf '\n[PULSE Fedora Bootstrap] ERROR: %s\n' "$*" >&2; exit 1; }

[[ -r /etc/os-release ]] || fail "Cannot identify this Linux distribution."
. /etc/os-release
[[ "${ID:-}" == "fedora" ]] || fail "This bootstrap is for Fedora. Detected: ${PRETTY_NAME:-unknown}."

command -v sudo >/dev/null 2>&1 || fail "sudo is required."
say "Installing the small set of tools needed to download PULSE..."
sudo dnf install -y git curl

if [[ -d "$DEST/.git" ]]; then
    say "PULSE repository already exists; updating it."
    git -C "$DEST" pull --ff-only
elif [[ -e "$DEST" ]]; then
    fail "$DEST exists but is not a Git checkout. Rename it and rerun."
else
    say "Cloning PULSE-BOARD from GitHub..."
    git clone "$REPO" "$DEST"
fi

[[ -x "$DEST/setup.sh" ]] || chmod +x "$DEST/setup.sh"
say "Handing over to the main setup. It will install dependencies, configure Tailscale and SSH, and ask for the Kali peer details."
exec bash "$DEST/setup.sh"
