#!/usr/bin/env bash
# PULSE-BOARD setup for Kali/Debian/Ubuntu and Fedora.
# Run this script once on EACH computer.
set -Eeuo pipefail

REPO="https://github.com/JosJanet-443/pulsey.git"
DEST="$HOME/pulse-board"
KEY="$HOME/.ssh/pulse_board_ed25519"
SSH_CONFIG="$HOME/.ssh/config"
ALIAS="pulse-peer"

say() { printf '\n[PULSE] %s\n' "$*"; }
fail() { printf '\n[PULSE] ERROR: %s\n' "$*" >&2; exit 1; }

command -v sudo >/dev/null 2>&1 || fail "sudo is required."
[[ -r /etc/os-release ]] || fail "Cannot identify this Linux distribution."
. /etc/os-release

case "${ID:-} ${ID_LIKE:-}" in
  *kali*|*debian*|*ubuntu*) PM="apt"; SSH_SERVICE="ssh" ;;
  *fedora*) PM="dnf"; SSH_SERVICE="sshd" ;;
  *) fail "Supported systems: Kali, Debian/Ubuntu, Fedora. Detected: ${ID:-unknown}" ;;
esac

say "Installing required packages..."
if [[ "$PM" == "apt" ]]; then
  sudo apt-get update
  sudo apt-get install -y git python3 python3-pytest openssh-client openssh-server curl
else
  sudo dnf install -y git python3 python3-pytest openssh-clients openssh-server curl
fi

if ! command -v tailscale >/dev/null 2>&1; then
  say "Installing Tailscale with its official Linux installer..."
  curl -fsSL https://tailscale.com/install.sh | sh
fi
command -v tailscale >/dev/null 2>&1 || fail "Tailscale installation failed."
if ! tailscale status >/dev/null 2>&1; then
  say "Tailscale needs to be authenticated. Complete the login flow."
  sudo tailscale up
fi
tailscale status >/dev/null 2>&1 || fail "Tailscale is not connected. Run: sudo tailscale up"

say "Downloading/updating PULSE-BOARD..."
if [[ -d "$DEST/.git" ]]; then
  git -C "$DEST" pull --ff-only
elif [[ -e "$DEST" ]]; then
  fail "$DEST exists but is not a Git checkout. Move it aside and rerun."
else
  git clone "$REPO" "$DEST"
fi

chmod +x "$DEST/install.sh" "$DEST/scripts/"*.sh
python3 -m py_compile "$DEST/pulse/board.py"
(cd "$DEST" && python3 -m pytest -q)
bash -n "$DEST/install.sh" "$DEST/scripts/"*.sh

say "Configuring SSH for reverse port forwarding..."
sudo mkdir -p /etc/ssh/sshd_config.d
printf '%s\n' \
  'AllowTcpForwarding remote' \
  'GatewayPorts no' \
  'PubkeyAuthentication yes' |
  sudo tee /etc/ssh/sshd_config.d/90-pulse-board.conf >/dev/null
sudo sshd -t
sudo systemctl enable --now "$SSH_SERVICE"
sudo systemctl reload "$SSH_SERVICE" 2>/dev/null || sudo systemctl restart "$SSH_SERVICE"

mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
if [[ ! -f "$KEY" ]]; then
  ssh-keygen -t ed25519 -a 64 -f "$KEY" -N "" -C "pulse-board-$(hostname)"
fi
touch "$SSH_CONFIG"
chmod 600 "$SSH_CONFIG"

say "This machine's Tailscale IPv4 address:"
tailscale ip -4 || true
printf '\nEnter the OTHER participant computer details.\n'
read -r -p "Peer Tailscale IP or device name: " PEER_HOST
[[ -n "$PEER_HOST" ]] || fail "Peer address is required."
read -r -p "Peer Linux username: " PEER_USER
[[ -n "$PEER_USER" ]] || fail "Peer username is required."

TMP="$(mktemp)"
awk '
  $0 == "# BEGIN PULSE-BOARD" {skip=1; next}
  $0 == "# END PULSE-BOARD" {skip=0; next}
  !skip {print}
' "$SSH_CONFIG" > "$TMP"

cat >> "$TMP" <<EOF
# BEGIN PULSE-BOARD
Host $ALIAS
    HostName $PEER_HOST
    User $PEER_USER
    IdentityFile $KEY
    IdentitiesOnly yes
    ForwardAgent no
    ServerAliveInterval 15
    ServerAliveCountMax 3
    StrictHostKeyChecking ask
# END PULSE-BOARD
EOF
mv "$TMP" "$SSH_CONFIG"
chmod 600 "$SSH_CONFIG"

say "Installing this machine's public key on the peer."
say "You may be asked for the peer's Linux account password once."
if ssh-copy-id -i "$KEY.pub" "$ALIAS"; then
  say "Testing SSH..."
  ssh -o BatchMode=yes "$ALIAS" 'printf "SSH connection OK on %s\\n" "$(hostname)"'
else
  say "Peer SSH is not ready yet. This is expected if the other computer has not run setup."
  say "Run this script on the other computer, then rerun it here to finish key exchange."
fi

say "Installing the pulse command..."
"$DEST/install.sh"

PROFILE="$HOME/.bashrc"
if ! grep -Fq 'export PULSE_PEER=pulse-peer' "$PROFILE" 2>/dev/null; then
  {
    printf '\n# PULSE-BOARD\n'
    printf '%s\n' 'export PATH="$HOME/.local/bin:$PATH"'
    printf '%s\n' 'export PULSE_PEER=pulse-peer'
  } >> "$PROFILE"
fi
export PATH="$HOME/.local/bin:$PATH"
export PULSE_PEER="$ALIAS"

if ! command -v ptyxis >/dev/null 2>&1 &&
   ! command -v gnome-terminal >/dev/null 2>&1 &&
   ! command -v konsole >/dev/null 2>&1 &&
   ! command -v xfce4-terminal >/dev/null 2>&1; then
  say "WARNING: no supported popup terminal found."
  say "Install ptyxis, gnome-terminal, konsole, or xfce4-terminal for your desktop."
fi

say "Setup completed on $(hostname)."
printf 'Run this same script on the OTHER computer, entering this machine'\\''s Tailscale IP and Linux username.\\n'
printf 'Run this script again here after the other computer is configured, to finish SSH key exchange.\\n'
printf 'After BOTH computers are configured, run: source ~/.bashrc && pulse\\n'
printf 'Both computers must stay connected to Tailscale and logged into their desktop sessions.\\n'
