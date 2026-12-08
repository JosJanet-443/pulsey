#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PYTHON="${PULSE_PYTHON:-python3}"
PORT="${PULSE_PORT:-54321}"

if command -v ptyxis >/dev/null 2>&1; then
  ptyxis --new-window --title="PULSE — A little space for us" -- "$PYTHON" "$DIR/pulse/board.py" client --host 127.0.0.1 --port "$PORT"
elif command -v gnome-terminal >/dev/null 2>&1; then
  gnome-terminal --title="PULSE — A little space for us" -- "$PYTHON" "$DIR/pulse/board.py" client --host 127.0.0.1 --port "$PORT"
elif command -v konsole >/dev/null 2>&1; then
  konsole --new-window -p tabtitle="PULSE — A little space for us" -e "$PYTHON" "$DIR/pulse/board.py" client --host 127.0.0.1 --port "$PORT"
elif command -v xfce4-terminal >/dev/null 2>&1; then
  xfce4-terminal --title="PULSE — A little space for us" --command="$PYTHON $DIR/pulse/board.py client --host 127.0.0.1 --port $PORT"
else
  echo "No supported terminal emulator found." >&2
  exit 1
fi
