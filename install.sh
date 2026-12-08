#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DEST="${HOME}/pulse-board"
if [[ "$ROOT" != "$DEST" ]]; then
  mkdir -p "$DEST"
  cp -a "$ROOT/." "$DEST/"
fi
chmod +x "$DEST/install.sh" "$DEST/scripts/"*.sh
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/pulse" <<EOF
#!/usr/bin/env bash
exec "$DEST/scripts/pulse.sh" "${1:-${PULSE_PEER:-}}"
EOF
chmod +x "$HOME/.local/bin/pulse"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) echo 'Add this to your shell profile: export PATH="$HOME/.local/bin:$PATH"' ;;
esac
echo "Installed PULSE-BOARD at $DEST"
echo "Set PULSE_PEER to your SSH host alias, or run: pulse <ssh-host-alias>"
