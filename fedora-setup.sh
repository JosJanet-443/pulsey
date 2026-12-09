#!/usr/bin/env bash
# PULSE-BOARD intelligent Fedora bootstrap.
# Run once: curl -fsSL https://raw.githubusercontent.com/JosJanet-443/pulsey/main/fedora-setup.sh | bash
set -Eeuo pipefail

# The script is commonly piped from curl; keep interactive answers on the terminal.
if [[ ! -t 0 ]]; then
  [[ -r /dev/tty ]] || { printf "PULSE setup needs an interactive terminal.\\n" >&2; exit 1; }
  exec </dev/tty
fi

REPO="https://github.com/JosJanet-443/pulsey.git"
DEST="$HOME/pulse-board"
KEY="$HOME/.ssh/pulse_board_ed25519"
SSH_CONFIG="$HOME/.ssh/config"
ALIAS="pulse-peer"
PORT="54321"
MARKER_BEGIN="# BEGIN PULSE-BOARD"
MARKER_END="# END PULSE-BOARD"

say()  { printf '\n\033[1;36m[PULSE]\033[0m %s\n' "$*"; }
warn() { printf '\n\033[1;33m[PULSE WARNING]\033[0m %s\n' "$*" >&2; }
fail() { printf '\n\033[1;31m[PULSE ERROR]\033[0m %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || fail "Required command missing: $1"; }

diagnose() {
  local code=$?
  printf '\n[PULSE] Setup stopped (exit %s). Quick diagnostics:\n' "$code" >&2
  command -v tailscale >/dev/null 2>&1 && tailscale status 2>&1 | head -n 12 >&2 || true
  systemctl is-active sshd 2>&1 >&2 || true
  printf '\nTry: sudo systemctl status sshd --no-pager\n' >&2
  printf 'Try: tailscale status\n' >&2
  printf 'Then rerun this same bootstrap; it is safe to rerun.\n' >&2
  exit "$code"
}
trap diagnose ERR

[[ -r /etc/os-release ]] || fail "Cannot identify this operating system."
. /etc/os-release
[[ "${ID:-}" == "fedora" ]] || fail "Fedora is required. Detected: ${PRETTY_NAME:-unknown}."
need sudo

say "Step 1/8 — Installing dependencies."
sudo dnf install -y git python3 python3-pip python3-pytest openssh-clients openssh-server curl procps-ng util-linux

say "Step 2/8 — Installing and connecting Tailscale."
if ! command -v tailscale >/dev/null 2>&1; then
  curl -fsSL https://tailscale.com/install.sh | sh
fi
sudo systemctl enable --now tailscaled
TS_IP_CHECK="$(tailscale ip -4 2>/dev/null || true)"
if [[ -z "$TS_IP_CHECK" ]]; then
  warn "This Fedora machine is not signed in to Tailscale yet."
  say "A Tailscale login link will appear. Open it, sign in to the SAME tailnet as Kali, then return here."
  sudo tailscale up
fi
tailscale status >/dev/null 2>&1 || fail "Tailscale is still not connected. Run 'sudo tailscale up' and rerun this script."
LOCAL_TS_IP="$(tailscale ip -4 | head -n 1)"
[[ -n "$LOCAL_TS_IP" ]] || fail "Tailscale did not provide an IPv4 address."
say "Fedora Tailscale address: $LOCAL_TS_IP"

say "Step 3/8 — Downloading PULSE-BOARD."
if [[ -d "$DEST/.git" ]]; then
  git -C "$DEST" pull --ff-only
elif [[ -e "$DEST" ]]; then
  fail "$DEST exists but is not a Git checkout. Rename it, then rerun."
else
  git clone "$REPO" "$DEST"
fi

say "Step 4/8 — Validating the project."
python3 -m py_compile "$DEST/pulse/board.py"
bash -n "$DEST/setup.sh" "$DEST/install.sh" "$DEST/scripts/"*.sh
(cd "$DEST" && python3 -m pytest -q)
chmod +x "$DEST/setup.sh" "$DEST/install.sh" "$DEST/scripts/"*.sh

say "Step 5/8 — Enabling SSH and reverse forwarding."
sudo install -d -m 755 /etc/ssh/sshd_config.d
sudo tee /etc/ssh/sshd_config.d/90-pulse-board.conf >/dev/null <<'EOF'
AllowTcpForwarding yes
GatewayPorts no
PubkeyAuthentication yes
EOF
sudo sshd -t
sudo systemctl enable --now sshd
sudo systemctl reload sshd || sudo systemctl restart sshd
systemctl is-active --quiet sshd || fail "sshd did not become active."

say "Step 6/8 — Creating a dedicated PULSE SSH key."
install -d -m 700 "$HOME/.ssh"
if [[ ! -f "$KEY" ]]; then
  ssh-keygen -t ed25519 -a 64 -f "$KEY" -N "" -C "pulse-board-$(hostname)"
else
  say "Existing dedicated PULSE key found; keeping it."
fi
chmod 600 "$KEY"
chmod 644 "$KEY.pub"
touch "$SSH_CONFIG"
chmod 600 "$SSH_CONFIG"

say "Step 7/8 — Pairing this Fedora machine with your Kali computer."
printf '\nEnter your EXISTING Kali computer details. On Kali, the Linux username is usually james in your current setup.\n'
read -r -p "Kali Tailscale IP or MagicDNS name: " PEER_HOST
[[ -n "$PEER_HOST" ]] || fail "Peer address cannot be empty."
read -r -p "Kali Linux username [james]: " PEER_USER
PEER_USER="${PEER_USER:-james}"

TMP_CONFIG="$(mktemp)"
awk -v b="$MARKER_BEGIN" -v e="$MARKER_END" '
  $0 == b {skip=1; next}
  $0 == e {skip=0; next}
  !skip {print}
' "$SSH_CONFIG" > "$TMP_CONFIG"
cat >> "$TMP_CONFIG" <<EOF

$MARKER_BEGIN
Host $ALIAS
    HostName $PEER_HOST
    User $PEER_USER
    IdentityFile $KEY
    IdentitiesOnly yes
    ForwardAgent no
    ServerAliveInterval 15
    ServerAliveCountMax 3
    ExitOnForwardFailure yes
    StrictHostKeyChecking accept-new
$MARKER_END
EOF
install -m 600 "$TMP_CONFIG" "$SSH_CONFIG"
rm -f "$TMP_CONFIG"

say "Installing the Fedora public key on Kali."
say "If asked, verify the SSH host fingerprint and enter the Kali account password once."
if ! ssh-copy-id -i "$KEY.pub" "$ALIAS"; then
  warn "Automatic key copy did not complete."
  printf 'You can rerun this bootstrap after checking Kali SSH reachability.\n' >&2
  fail "Could not install the SSH public key on Kali."
fi

say "Testing passwordless SSH and remote PULSE files."
ssh -o BatchMode=yes -o ConnectTimeout=10 "$ALIAS" \
  'test -x "$HOME/pulse-board/scripts/pop.sh" && test -f "$HOME/pulse-board/pulse/board.py" && printf "Kali PULSE files found on %s\n" "$(hostname)"' \
  || fail "SSH works incompletely or Kali is missing the PULSE files. On Kali, clone/update pulsey and ensure ~/pulse-board/scripts/pop.sh exists and is executable."

say "Step 8/8 — Installing the pulse command."
bash "$DEST/install.sh"
PROFILE="$HOME/.bashrc"
touch "$PROFILE"
grep -Fqx 'export PATH="$HOME/.local/bin:$PATH"' "$PROFILE" || printf '\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$PROFILE"
grep -Fqx 'export PULSE_PEER=pulse-peer' "$PROFILE" || printf 'export PULSE_PEER=pulse-peer\n' >> "$PROFILE"
export PATH="$HOME/.local/bin:$PATH"
export PULSE_PEER="$ALIAS"

printf '\n'
say "Fedora setup and Kali SSH pairing completed."
printf 'Fedora Tailscale IP: %s\n' "$LOCAL_TS_IP"
printf 'Kali SSH alias:      %s\n' "$ALIAS"
printf '\nNEXT TIME: open a terminal and run only: pulse\n'
printf 'For this terminal now, run: source ~/.bashrc && pulse\n'
printf '\nKeep Tailscale connected on both machines. Kali must be powered on and logged in to its desktop for its popup window.\n'
printf 'If the popup does not appear, check that Kali is logged into its graphical desktop and that its scripts/pop.sh can launch a terminal.\\n'
