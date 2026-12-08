# PULSE-BOARD

**A little space for us, wherever we are.**

PULSE-BOARD is a small, consent-based two-person shared terminal canvas. It uses a temporary in-memory relay on the initiating computer and an SSH reverse tunnel over a private Tailscale network. Either person can initiate by running the launcher on their own machine.

## Current implementation status

This repository is an MVP foundation. It includes a shared text canvas, pulse and clear events, a loopback-only relay, SSH reverse-tunnel launcher, and desktop-terminal popup script.

**Important:** The initial MVP is not yet a production-hardened remote collaboration product. Test it with two machines you control before using it with another person. The SSH command currently assumes the remote checkout is at `~/pulse-board` and that the remote login can execute the popup script. Do not install a forced-command `authorized_keys` restriction until it has been designed and tested alongside the reverse-forwarding workflow.

## Requirements

- Python 3.10+
- OpenSSH client and server
- Tailscale installed and connected on both devices
- A terminal emulator on each desktop
- SSH key-based login between the two devices
- `ncurses` support in Python (normally included with standard Linux Python builds)

## Install

Clone this repository on both machines into `~/pulse-board`:

```bash
git clone https://github.com/JosJanet-443/pulsey.git ~/pulse-board
cd ~/pulse-board
./install.sh
```

Ensure `~/.local/bin` is on `PATH`.

## Configure SSH

On each machine, create a dedicated key if you do not already have one:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/id_pulse -C "pulse-board"
```

Exchange the public keys with the other participant using a trusted channel. Add the other person's public key to the appropriate account's `~/.ssh/authorized_keys`. Protect private keys with filesystem permissions and preferably a passphrase.

Add an SSH alias to `~/.ssh/config` on each initiating machine:

```sshconfig
Host pulse-peer
    HostName <PEER_TAILSCALE_IP>
    User <PEER_LINUX_USERNAME>
    IdentityFile ~/.ssh/id_pulse
    IdentitiesOnly yes
    StrictHostKeyChecking yes
    ServerAliveInterval 15
    ServerAliveCountMax 3
```

Set permissions:

```bash
chmod 700 ~/.ssh
chmod 600 ~/.ssh/config
chmod 600 ~/.ssh/id_pulse
```

Verify the peer is reachable:

```bash
tailscale status
ssh pulse-peer true
```

## Start a session

On either machine:

```bash
pulse pulse-peer
```

The initiating machine starts a loopback-only relay, creates an SSH reverse tunnel, opens its own board, and asks the peer to open a visible terminal window. The peer's desktop session must be logged in and available.

## Controls

- Type to add text to the shared canvas.
- `Ctrl+P`: send a pulse to the other participant.
- `Ctrl+W`: clear the shared canvas.
- `Ctrl+C`: end the session.

The MVP canvas appends typed characters; it is intentionally simple and does not yet provide independent cursors or conflict-free simultaneous editing.

## Network model

The relay binds only to `127.0.0.1`. The SSH reverse forward also binds to the remote loopback interface. Tailscale provides private network reachability; SSH provides host authentication and encrypted transport.

## Privacy and memory limitations

PULSE-BOARD does not intentionally write canvas content to files, databases, or logs. The relay and clients hold session content in process memory and clear their in-memory references on exit.

This is **not a forensic secure-erasure guarantee**. Python strings are immutable, memory allocators may retain freed pages, and operating-system swap, hibernation, crash dumps, terminal scrollback, or system-level diagnostics may retain data. Disable swap/hibernation or configure full-disk encryption according to your threat model. Avoid typing passwords, financial information, or other highly sensitive data.

## Desktop popup notes

The popup script relies on the remote user having an active graphical desktop session and a terminal emulator that can be launched by that session. Some Wayland desktop configurations block GUI launches from non-interactive SSH sessions. If so, use a user-session systemd service or a desktop-session activation mechanism rather than hardcoding `DISPLAY` or `WAYLAND_DISPLAY`.

## Security checklist before everyday use

- Use Tailscale ACLs/grants to permit only the two intended devices/users.
- Use dedicated Linux accounts or carefully scoped SSH access.
- Keep host-key checking enabled.
- Do not share private SSH keys or commit them to Git.
- Do not expose the relay on `0.0.0.0`.
- Do not add a forced-command restriction until its interaction with SSH remote forwarding has been verified.
- Keep both participants aware of session starts and provide a visible close control.

## Uninstall

```bash
~/pulse-board/uninstall.sh
```

This removes the local project and launcher. It does not remove Tailscale, SSH keys, or authorized keys.

## License

Choose a license before making the repository public. This repository is intended to remain private.
