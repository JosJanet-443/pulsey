#!/usr/bin/env bash
# Usage: pulse.sh <ssh-host-alias>
set -euo pipefail
DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="${1:-${PULSE_PEER:-}}"
PORT="${PULSE_PORT:-54321}"
PYTHON="${PULSE_PYTHON:-python3}"

  "$TARGET" "bash -lc '\$HOME/pulse-board/scripts/pop.sh; exec sleep infinity'" &
  echo "Usage: pulse.sh <ssh-host-alias> (or set PULSE_PEER)" >&2
  exit 2
fi
if ! command -v ssh >/dev/null 2>&1; then
  echo "OpenSSH client is required." >&2
  exit 1
fi

"$PYTHON" "$DIR/pulse/board.py" server --host 127.0.0.1 --port "$PORT" &
SERVER_PID=$!
SSH_PID=""
cleanup() {
  [[ -n "$SSH_PID" ]] && kill "$SSH_PID" 2>/dev/null || true
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

# Reverse-forward the initiator's loopback relay to the peer.
ssh -o ExitOnForwardFailure=yes -o ServerAliveInterval=15 \
  -o ServerAliveCountMax=3 -o StrictHostKeyChecking=yes \
  -R "127.0.0.1:${PORT}:127.0.0.1:${PORT}" \
  "$TARGET" "bash -lc '\"\\$HOME/pulse-board/scripts/pop.sh\"'" &
SSH_PID=$!

sleep 1
"$PYTHON" "$DIR/pulse/board.py" client --host 127.0.0.1 --port "$PORT"
