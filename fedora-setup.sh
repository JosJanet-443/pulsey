#!/usr/bin/env bash
# PULSE-BOARD: single-file guided Fedora installer.
# Run: curl -fsSL https://raw.githubusercontent.com/JosJanet-443/pulsey/main/fedora-setup.sh | bash
# This configures an existing Fedora install. It never repartitions disks or replaces an OS.
set -Eeuo pipefail
umask 077

REPO="https://github.com/JosJanet-443/pulsey.git"
DEST="$HOME/pulse-board"
KEY="$HOME/.ssh/pulse_board_ed25519"
SSH_CONFIG="$HOME/.ssh/config"
ALIAS="pulse-peer"
BEGIN="# BEGIN PULSE-BOARD"
END="# END PULSE-BOARD"
STEP="startup"
TMP=""

say()  { printf '\n\033[1;36m[PULSE]\033[0m %s\n' "$*"; }
warn() { printf '\n\033[1;33m[PULSE WARNING]\033[0m %s\n' "$*" >&2; }
fail() { printf '\n\033[1;31m[PULSE ERROR]\033[0m %s\n' "$*" >&2; exit 1; }
has()  { command -v "$1" >/dev/null 2>&1; }
cleanup() { [[ -z "$TMP" ]] || rm -f "$TMP"; }
trap cleanup EXIT

diagnose() {
  rc=$?
  printf '\n[PULSE] Stopped during %s (exit %s).\n' "$STEP" "$rc" >&2
  printf 'Diagnostics:\n' >&2
  if has tailscale; then tailscale status 2>&1 | head -n 12 >&2 || true; tailscale ip -4 2>&1 || true; fi
  if has systemctl; then systemctl is-active tailscaled 2>&1 || true; systemctl is-active sshd 2>&1 || true; fi
  if has ssh; then ssh -G "$ALIAS" 2>/dev/null | grep -E '^(hostname|user|identityfile) ' | head -n 6 >&2 || true; fi
  printf 'Fix the reported issue and rerun this same installer. It is safe to rerun.\n' >&2
  exit "$rc"
}
trap diagnose ERR

if [[ ! -r /dev/tty ]]; then
  printf 'Open a terminal window and run the installer again.\n' >&2
  exit 2
fi
exec </dev/tty
clear 2>/dev/null || true
printf '\n  PULSE-BOARD | GUIDED ONE-FILE INSTALLER\n  Automatic checks • guided pairing • repair diagnostics\n\n'

STEP="operating-system detection"
if [[ ! -r /etc/os-release ]]; then
  warn "No supported Linux installation was detected."
  printf 'Install Fedora Workstation from official installation media first.\n'
  printf 'Official download: https://fedoraproject.org/workstation/download\n'
  has xdg-open && xdg-open https://fedoraproject.org/workstation/download >/dev/null 2>&1 || true
  exit 0
fi
. /etc/os-release
if [[ "$ID" != "fedora" ]]; then
  warn "Fedora is not the running operating system. Detected: $PRETTY_NAME"
  printf 'This installer will not erase disks or replace another OS.\n'
  printf 'Install Fedora Workstation, boot into it, then run this same installer.\n'
  printf 'Official download: https://fedoraproject.org/workstation/download\n'
  has xdg-open && xdg-open https://fedoraproject.org/workstation/download >/dev/null 2>&1 || true
  exit 0
fi
say "Detected $PRETTY_NAME."

STEP="administrator checks"
has sudo || fail "sudo is missing. Use Fedora Workstation with administrator access."
[[ "$(id -u)" != "0" ]] || fail "Run as your normal Fedora user, not root."
sudo -v || fail "Administrator authentication failed."
[[ -d /run/systemd/system ]] || fail "systemd is not running. Boot Fedora normally."

STEP="internet check"
curl -fsSI --connect-timeout 10 https://github.com >/dev/null || fail "No internet access to GitHub. Connect to Wi-Fi/Ethernet and rerun."

STEP="dependency installation"
say "Installing Git, Python, SSH, test tools and network diagnostics."
sudo dnf install -y git python3 python3-pip python3-pytest openssh-clients openssh-server curl ca-certificates iproute procps-ng util-linux
for tool in git python3 ssh ssh-keygen ssh-copy-id curl; do
  has "$tool" || fail "Required command missing after installation: $tool"
done

STEP="Tailscale installation"
say "Installing/checking Tailscale."
if ! has tailscale; then curl -fsSL https://tailscale.com/install.sh | sh; fi
has tailscale || fail "Tailscale command is still missing after installation."
sudo systemctl enable --now tailscaled
systemctl is-active --quiet tailscaled || fail "Tailscale service failed to start."

STEP="Tailscale sign-in"
LOCAL_IP="$(tailscale ip -4 2>/dev/null | head -n 1 || true)"
if [[ -z "$LOCAL_IP" ]]; then
  say "Sign in to the SAME Tailscale account/tailnet used by Kali."
  sudo tailscale up
  LOCAL_IP="$(tailscale ip -4 2>/dev/null | head -n 1 || true)"
fi
[[ -n "$LOCAL_IP" ]] || fail "Fedora has no Tailscale IP. Finish browser sign-in, then rerun."
say "Fedora Tailscale IP: $LOCAL_IP"
tailscale status || warn "Tailscale reports a peer warning; the SSH check will verify reachability."

STEP="repository setup"
say "Downloading/updating PULSE-BOARD."
if [[ -d "$DEST/.git" ]]; then
  git -C "$DEST" pull --ff-only || fail "Git update failed. Check connectivity and local changes."
elif [[ -e "$DEST" ]]; then
  fail "$DEST exists but is not a Git checkout. Rename it in your file manager, then rerun."
else
  git clone "$REPO" "$DEST" || fail "Could not download the repository."
fi
[[ -f "$DEST/pulse/board.py" && -f "$DEST/scripts/pulse.sh" && -f "$DEST/install.sh" ]] || fail "Repository is incomplete."

STEP="project validation"
say "Checking Python syntax, shell syntax and tests."
python3 -m py_compile "$DEST/pulse/board.py"
bash -n "$DEST/setup.sh" "$DEST/install.sh" "$DEST/scripts/"*.sh "$DEST/fedora-setup.sh"
(cd "$DEST" && python3 -m pytest -q) || fail "Project tests failed. Installer stopped rather than installing a broken build."
chmod +x "$DEST/setup.sh" "$DEST/install.sh" "$DEST/scripts/"*.sh "$DEST/fedora-setup.sh"

STEP="SSH key preparation"
say "Preparing a dedicated PULSE SSH key."
install -d -m 700 "$HOME/.ssh"
if [[ ! -f "$KEY" ]]; then
  ssh-keygen -q -t ed25519 -a 64 -f "$KEY" -N "" -C "pulse-board-$(hostname)"
elif [[ ! -f "$KEY.pub" ]]; then
  ssh-keygen -y -f "$KEY" > "$KEY.pub"
fi
chmod 600 "$KEY"
chmod 644 "$KEY.pub"
touch "$SSH_CONFIG"
chmod 600 "$SSH_CONFIG"

STEP="Kali peer details"
printf '\nEnter your existing Kali machine details.\n'
printf 'Your current remote Kali username is jimmy.\n'
read -r -p "Kali Tailscale IP or MagicDNS name: " PEER_HOST
[[ -n "$PEER_HOST" ]] || fail "Kali address cannot be empty."
read -r -p "Kali Linux username [jimmy]: " PEER_USER
if [[ -z "$PEER_USER" ]]; then PEER_USER="jimmy"; fi
[[ "$PEER_HOST" =~ ^[A-Za-z0-9._:-]+$ ]] || fail "Enter only a Tailscale IP or MagicDNS hostname."
[[ "$PEER_USER" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || fail "Invalid Linux username."

STEP="SSH alias configuration"
say "Adding pulse-peer without changing unrelated SSH settings."
TMP="$(mktemp)"
awk -v b="$BEGIN" -v e="$END" '
  $0 == b {skip=1; next}
  $0 == e {skip=0; next}
  !skip {print}
' "$SSH_CONFIG" > "$TMP"
cat >> "$TMP" <<EOF

$BEGIN
Host $ALIAS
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
$END
EOF
install -m 600 "$TMP" "$SSH_CONFIG"
rm -f "$TMP"
TMP=""

STEP="Kali SSH reachability"
say "Checking Kali's SSH port over Tailscale."
if has nc && ! timeout 5 nc -z "$PEER_HOST" 22 >/dev/null 2>&1; then
  fail "Kali port 22 is unreachable. On Kali, connect Tailscale, enable its SSH server and check its firewall, then rerun."
fi

STEP="SSH key exchange"
say "Copying Fedora's public key to Kali. Verify the host fingerprint and enter the jimmy account password if asked."
ssh-copy-id -i "$KEY.pub" "$ALIAS" || fail "Key exchange failed. Check Kali IP, username, SSH service, firewall and password."
ssh -o BatchMode=yes -o ConnectTimeout=10 "$ALIAS" 'printf "SSH_OK host=%s user=%s\n" "$(hostname)" "$(id -un)"' || fail "Passwordless SSH test failed. Check Kali authorized_keys and SSH permissions."

STEP="remote PULSE file check"
say "Checking the PULSE project on Kali."
ssh -o BatchMode=yes "$ALIAS" 'test -f "$HOME/pulse-board/pulse/board.py" && test -f "$HOME/pulse-board/scripts/pop.sh"' || fail "Kali is missing PULSE files. Install/update the repository on Kali first, then rerun."

STEP="Kali desktop popup helper"
say "Configuring Kali's XFCE popup to inherit the active desktop session."
ssh -o BatchMode=yes "$ALIAS" 'bash -s' <<'REMOTE'
set -eu
cat > "$HOME/pulse-board/scripts/pop.sh" <<'POP'
#!/usr/bin/env bash
set -euo pipefail
DIR="$HOME/pulse-board"
SESSION_PID="$(pgrep -u "$(id -u)" -x xfce4-session | head -n 1 || true)"
if [[ -n "$SESSION_PID" && -r "/proc/$SESSION_PID/environ" ]]; then
  while IFS= read -r entry; do
    case "$entry" in
      DISPLAY=*|XAUTHORITY=*|DBUS_SESSION_BUS_ADDRESS=*|XDG_RUNTIME_DIR=*|XDG_SESSION_TYPE=*|SESSION_MANAGER=*) export "$entry" ;;
    esac
  done < <(tr '\0' '\n' < "/proc/$SESSION_PID/environ")
fi
DISPLAY_VALUE="$(printenv DISPLAY || true)"
if [[ -z "$DISPLAY_VALUE" ]]; then
  echo "No active XFCE desktop. Log into Kali's graphical desktop and retry." >&2
  exit 1
fi
if ! command -v xfce4-terminal >/dev/null 2>&1; then
  echo "xfce4-terminal is missing on Kali. Install it using Kali's software manager." >&2
  exit 1
fi
exec xfce4-terminal --disable-server --title="PULSE — A little space for us" --command="python3 $DIR/pulse/board.py client --host 127.0.0.1 --port 54321"
POP
chmod 700 "$HOME/pulse-board/scripts/pop.sh"
REMOTE

STEP="local launcher installation"
say "Installing the pulse command."
bash "$DEST/install.sh"
PROFILE="$HOME/.bashrc"
touch "$PROFILE"
grep -Fqx 'export PATH="$HOME/.local/bin:$PATH"' "$PROFILE" || printf '\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$PROFILE"
grep -Fqx 'export PULSE_PEER=pulse-peer' "$PROFILE" || printf 'export PULSE_PEER=pulse-peer\n' >> "$PROFILE"
export PATH="$HOME/.local/bin:$PATH"
export PULSE_PEER="$ALIAS"

STEP="final verification"
ssh -o BatchMode=yes "$ALIAS" 'test -x "$HOME/pulse-board/scripts/pop.sh"' || fail "Kali popup helper did not install correctly."
[[ -x "$HOME/.local/bin/pulse" ]] || fail "Local pulse launcher was not installed."

printf '\n'
say "PULSE-BOARD setup and SSH pairing completed."
printf 'Fedora Tailscale IP: %s\n' "$LOCAL_IP"
printf 'Kali peer:           %s@%s\n' "$PEER_USER" "$PEER_HOST"
printf 'SSH alias:           %s\n' "$ALIAS"
printf '\nOpen a NEW Fedora terminal and type: pulse\n'
printf 'Kali must be powered on, connected to Tailscale, and logged into its XFCE desktop.\n'
printf 'If setup reports a problem, fix the named issue and rerun this same installer.\n'
