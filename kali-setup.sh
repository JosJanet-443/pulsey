#!/usr/bin/env bash
# PULSE-BOARD guided Kali installer. Configures existing Kali; never installs an OS or repartitions disks.
# Run: curl -fsSL https://raw.githubusercontent.com/JosJanet-443/pulsey/main/kali-setup.sh | bash
set -Eeuo pipefail
umask 077
REPO="https://github.com/JosJanet-443/pulsey.git"
DEST="$HOME/pulse-board"
KEY="$HOME/.ssh/pulse_board_ed25519"
SSH_CONFIG="$HOME/.ssh/config"
STEP="startup"
TMP=""
say(){ printf '\n[PULSE] %s\n' "$*"; }
warn(){ printf '\n[PULSE WARNING] %s\n' "$*" >&2; }
fail(){ printf '\n[PULSE ERROR] %s\n' "$*" >&2; exit 1; }
has(){ command -v "$1" >/dev/null 2>&1; }
trap '[[ -z "$TMP" ]] || rm -f "$TMP"' EXIT
diagnose(){
  rc=$?
  printf '\n[PULSE] Stopped during %s (exit %s).\n' "$STEP" "$rc" >&2
  has tailscale && { tailscale status 2>&1 | head -n 12 >&2 || true; tailscale ip -4 2>&1 || true; }
  has systemctl && { systemctl is-active tailscaled 2>&1 || true; systemctl is-active ssh 2>&1 || true; }
  printf 'Fix the issue above and rerun this installer.\n' >&2
  exit "$rc"
}
trap diagnose ERR
[[ -r /dev/tty ]] || { echo "Run from an interactive terminal." >&2; exit 2; }
exec </dev/tty
clear 2>/dev/null || true
printf '\nPULSE-BOARD | GUIDED KALI INSTALLER\nAutomatic checks, Tailscale, SSH pairing and diagnostics\n\n'

STEP="OS detection"
[[ -r /etc/os-release ]] || fail "Cannot identify operating system."
. /etc/os-release
[[ "$ID" == "kali" ]] || { warn "Kali Linux required; detected $PRETTY_NAME. Boot Kali and rerun."; exit 0; }

STEP="administrator and network checks"
has sudo || fail "sudo is missing."
[[ "$(id -u)" != 0 ]] || fail "Run as your normal Kali user, not root."
sudo -v || fail "Administrator authentication failed."
[[ -d /run/systemd/system ]] || fail "systemd is not running."
curl -fsSI --connect-timeout 10 https://github.com >/dev/null || fail "GitHub is unreachable. Connect to the internet and rerun."

STEP="dependencies"
say "Installing Git, Python, SSH, tests and diagnostics."
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y git python3 python3-pip python3-pytest openssh-client openssh-server curl ca-certificates iproute2 procps util-linux netcat-openbsd
for tool in git python3 ssh ssh-keygen ssh-copy-id curl; do has "$tool" || fail "Required command missing: $tool"; done

STEP="Tailscale"
say "Installing/checking Tailscale."
if ! has tailscale; then curl -fsSL https://tailscale.com/install.sh | sh; fi
sudo systemctl enable --now tailscaled
systemctl is-active --quiet tailscaled || fail "Tailscale service failed."
LOCAL_IP="$(tailscale ip -4 2>/dev/null | head -n 1 || true)"
if [[ -z "$LOCAL_IP" ]]; then
  say "Sign in to the SAME Tailscale account/tailnet used by Fedora."
  sudo tailscale up
  LOCAL_IP="$(tailscale ip -4 2>/dev/null | head -n 1 || true)"
fi
[[ -n "$LOCAL_IP" ]] || fail "Tailscale sign-in incomplete. Finish browser authentication and rerun."
say "Kali Tailscale IP: $LOCAL_IP"
tailscale status || warn "Tailscale reports a peer warning; continuing to SSH checks."

STEP="repository and tests"
say "Downloading/updating PULSE-BOARD."
if [[ -d "$DEST/.git" ]]; then
  git -C "$DEST" pull --ff-only || fail "Git update failed; check local changes and rerun."
elif [[ -e "$DEST" ]]; then
  fail "$DEST exists but is not a Git checkout. Rename it in your file manager and rerun."
else
  git clone "$REPO" "$DEST" || fail "Could not clone repository."
fi
[[ -f "$DEST/pulse/board.py" && -f "$DEST/scripts/pulse.sh" && -f "$DEST/install.sh" ]] || fail "Repository files incomplete."
python3 -m py_compile "$DEST/pulse/board.py"
bash -n "$DEST/setup.sh" "$DEST/install.sh" "$DEST/scripts/"*.sh
(cd "$DEST" && python3 -m pytest -q) || fail "Project tests failed; installation stopped."
chmod +x "$DEST/setup.sh" "$DEST/install.sh" "$DEST/scripts/"*.sh

STEP="SSH server"
say "Enabling Kali SSH and reverse forwarding."
sudo install -d -m 755 /etc/ssh/sshd_config.d
sudo tee /etc/ssh/sshd_config.d/90-pulse-board.conf >/dev/null <<'SSHD'
AllowTcpForwarding yes
GatewayPorts no
PubkeyAuthentication yes
SSHD
sudo sshd -t || fail "OpenSSH configuration invalid; inspect /etc/ssh/sshd_config."
sudo systemctl enable --now ssh
sudo systemctl reload ssh || sudo systemctl restart ssh
systemctl is-active --quiet ssh || fail "Kali SSH server did not start."

STEP="SSH key and peer details"
say "Preparing dedicated PULSE SSH key."
install -d -m 700 "$HOME/.ssh"
if [[ ! -f "$KEY" ]]; then ssh-keygen -q -t ed25519 -a 64 -f "$KEY" -N "" -C "pulse-board-$(hostname)"
elif [[ ! -f "$KEY.pub" ]]; then ssh-keygen -y -f "$KEY" > "$KEY.pub"; fi
chmod 600 "$KEY"; chmod 644 "$KEY.pub"
touch "$SSH_CONFIG"; chmod 600 "$SSH_CONFIG"
printf '\nEnter the OTHER computer details (normally Fedora).\n'
read -r -p "Fedora Tailscale IP or MagicDNS name: " PEER_HOST
[[ -n "$PEER_HOST" ]] || fail "Fedora address cannot be empty."
read -r -p "Fedora Linux username: " PEER_USER
[[ -n "$PEER_USER" ]] || fail "Fedora username cannot be empty."
[[ "$PEER_HOST" =~ ^[A-Za-z0-9._:-]+$ ]] || fail "Enter an IP or MagicDNS hostname without spaces."
[[ "$PEER_USER" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || fail "Invalid Linux username."

STEP="SSH alias"
say "Adding pulse-peer while preserving unrelated SSH configuration."
TMP="$(mktemp)"
awk '$0=="# BEGIN PULSE-BOARD"{skip=1;next} $0=="# END PULSE-BOARD"{skip=0;next} !skip{print}' "$SSH_CONFIG" > "$TMP"
cat >> "$TMP" <<EOF

# BEGIN PULSE-BOARD
Host pulse-peer
    HostName $PEER_HOST
    User $PEER_USER
    IdentityFile $KEY
    IdentitiesOnly yes
    ForwardAgent no
    ConnectTimeout 10
    ServerAliveInterval 15
    ServerAliveCountMax 3
    ExitOnForwardFailure yes
    StrictHostKeyChecking ask
# END PULSE-BOARD
EOF
install -m 600 "$TMP" "$SSH_CONFIG"
rm -f "$TMP"; TMP=""

STEP="SSH pairing"
say "Checking Fedora SSH over Tailscale."
if timeout 5 nc -z "$PEER_HOST" 22 >/dev/null 2>&1; then
  say "Fedora SSH is reachable. Verify host fingerprint; enter Fedora account password if asked."
  if ssh-copy-id -i "$KEY.pub" pulse-peer; then
    ssh -o BatchMode=yes -o ConnectTimeout=10 pulse-peer 'printf "SSH_OK host=%s user=%s\n" "$(hostname)" "$(id -un)"' || warn "Passwordless SSH test failed; check Fedora authorized_keys."
    ssh -o BatchMode=yes pulse-peer 'test -f "$HOME/pulse-board/pulse/board.py" && test -f "$HOME/pulse-board/scripts/pop.sh"' || warn "Fedora PULSE files missing. Run fedora-setup.sh there, then rerun this Kali installer."
  else
    warn "SSH key exchange failed. Enable SSH on Fedora, run its setup, then rerun this installer."
  fi
else
  warn "Fedora SSH is not reachable yet; this is normal if Fedora has not run its installer."
  echo "Run fedora-setup.sh on Fedora first, then rerun this Kali installer to finish pairing."
fi

STEP="desktop popup helper"
say "Installing desktop-aware popup helper for this Kali machine."
cat > "$DEST/scripts/pop.sh" <<'POP'
#!/usr/bin/env bash
set -euo pipefail
DIR="$HOME/pulse-board"
PORT=54321
SESSION_PID=""
for process in xfce4-session gnome-session-binary gnome-session plasmashell; do
  SESSION_PID="$(pgrep -u "$(id -u)" -x "$process" | head -n 1 || true)"
  [[ -z "$SESSION_PID" ]] || break
done
if [[ -n "$SESSION_PID" && -r "/proc/$SESSION_PID/environ" ]]; then
  while IFS= read -r entry; do
    case "$entry" in
      DISPLAY=*|WAYLAND_DISPLAY=*|XAUTHORITY=*|DBUS_SESSION_BUS_ADDRESS=*|XDG_RUNTIME_DIR=*|XDG_SESSION_TYPE=*|XDG_CURRENT_DESKTOP=*|SESSION_MANAGER=*) export "$entry" ;;
    esac
  done < <(tr '\0' '\n' < "/proc/$SESSION_PID/environ")
fi
if [[ -z "$(printenv DISPLAY || true)$(printenv WAYLAND_DISPLAY || true)" ]]; then
  echo "No active graphical desktop. Log into Kali's desktop and retry." >&2
  exit 1
fi
COMMAND="python3 $DIR/pulse/board.py client --host 127.0.0.1 --port $PORT"
if command -v xfce4-terminal >/dev/null 2>&1; then
  exec xfce4-terminal --disable-server --title="PULSE — A little space for us" --command="$COMMAND"
elif command -v gnome-terminal >/dev/null 2>&1; then
  exec gnome-terminal --title="PULSE — A little space for us" -- python3 "$DIR/pulse/board.py" client --host 127.0.0.1 --port "$PORT"
elif command -v ptyxis >/dev/null 2>&1; then
  exec ptyxis --new-window --title="PULSE — A little space for us" -- python3 "$DIR/pulse/board.py" client --host 127.0.0.1 --port "$PORT"
elif command -v konsole >/dev/null 2>&1; then
  exec konsole --new-window -p tabtitle="PULSE — A little space for us" -e python3 "$DIR/pulse/board.py" client --host 127.0.0.1 --port "$PORT"
else
  echo "No supported terminal emulator. Install xfce4-terminal, gnome-terminal, ptyxis or konsole." >&2
  exit 1
fi
POP
chmod 700 "$DEST/scripts/pop.sh"

# If Fedora is already paired and has PULSE installed, install the same
# desktop-aware popup helper there so either computer can initiate a session.
if ssh -o BatchMode=yes -o ConnectTimeout=5 pulse-peer 'test -d "$HOME/pulse-board/scripts"'; then
  say "Installing the desktop-aware popup helper on Fedora too."
  scp -q "$DEST/scripts/pop.sh" pulse-peer:pulse-board/scripts/pop.sh
  ssh -o BatchMode=yes pulse-peer 'chmod 700 "$HOME/pulse-board/scripts/pop.sh"'
else
  warn "Fedora popup helper will be deployed after Fedora is paired. Rerun this installer once Fedora setup is complete."
fi

STEP="launcher and final checks"
say "Installing globally available pulse command."
bash "$DEST/install.sh"
PROFILE="$HOME/.bashrc"
touch "$PROFILE"
grep -Fqx 'export PATH="$HOME/.local/bin:$PATH"' "$PROFILE" || printf '\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$PROFILE"
grep -Fqx 'export PULSE_PEER=pulse-peer' "$PROFILE" || printf 'export PULSE_PEER=pulse-peer\n' >> "$PROFILE"
export PATH="$HOME/.local/bin:$PATH"
export PULSE_PEER=pulse-peer
[[ -x "$HOME/.local/bin/pulse" ]] || fail "pulse launcher was not installed."
bash -n "$DEST/scripts/pop.sh" "$DEST/scripts/pulse.sh"

say "Kali PULSE-BOARD setup completed."
printf 'Kali Tailscale IP: %s\nPeer alias: %s@%s\nSSH server: active\n' "$LOCAL_IP" "$PEER_USER" "$PEER_HOST"
printf '\nOpen a NEW Kali terminal and type: pulse\n'
printf 'For this terminal now: source ~/.bashrc && pulse\n'
printf 'Keep both computers connected to Tailscale and logged into their desktop sessions.\n'
printf 'If Fedora was not ready during pairing, run fedora-setup.sh there, then rerun this Kali installer.\n'
