#!/usr/bin/env python3
"""PULSE-BOARD: temporary two-person shared terminal canvas."""
from __future__ import annotations

import argparse
import curses
import json
import socket
import threading
import time
from typing import Any

MAX_MESSAGE = 64 * 1024
MAX_TEXT = 12_000
HEART = [
    "   .::::.     .::::.   ",
    " .::::::::. .::::::::. ",
    ":::::::::::::::::::::::",
    " ':::::::::::::::::::' ",
    "   ':::::::::::::::'   ",
    "     ':::::::::::'     ",
    "       ':::::::'       ",
    "         ':::'         ",
]


def send_json(sock: socket.socket, payload: dict[str, Any]) -> None:
    data = (json.dumps(payload, ensure_ascii=False) + "\n").encode("utf-8")
    if len(data) > MAX_MESSAGE:
        raise ValueError("message too large")
    sock.sendall(data)


class Relay:
    """In-memory relay. It accepts at most two clients and never writes board data to disk."""
    def __init__(self, host: str, port: int):
        self.host, self.port = host, port
        self.clients: set[socket.socket] = set()
        self.lock = threading.Lock()
        self.text = ""
        self.stopping = threading.Event()

    def broadcast(self, payload: dict[str, Any], exclude=None) -> None:
        dead = []
        with self.lock:
            targets = list(self.clients)
        for client in targets:
            if client is exclude:
                continue
            try:
                send_json(client, payload)
            except OSError:
                dead.append(client)
        for client in dead:
            self.remove(client)

    def remove(self, client: socket.socket) -> None:
        with self.lock:
            self.clients.discard(client)
        try:
            client.close()
        except OSError:
            pass

    def handle(self, client: socket.socket) -> None:
        buffer = b""
        try:
            send_json(client, {"type": "snapshot", "text": self.text})
            while not self.stopping.is_set():
                chunk = client.recv(4096)
                if not chunk:
                    break
                buffer += chunk
                if len(buffer) > MAX_MESSAGE:
                    break
                while b"\n" in buffer:
                    raw, buffer = buffer.split(b"\n", 1)
                    if not raw:
                        continue
                    try:
                        msg = json.loads(raw.decode("utf-8"))
                    except (UnicodeDecodeError, json.JSONDecodeError):
                        continue
                    kind = msg.get("type")
                    if kind == "text" and isinstance(msg.get("text"), str):
                        value = msg["text"][:MAX_TEXT]
                        self.text = value
                        self.broadcast({"type": "snapshot", "text": self.text}, exclude=client)
                    elif kind == "wipe":
                        self.text = ""
                        self.broadcast({"type": "wipe"})
                    elif kind == "pulse":
                        self.broadcast({"type": "pulse"})
                    elif kind == "goodbye":
                        self.broadcast({"type": "goodbye"})
                        self.stopping.set()
                        return
        except (OSError, ValueError):
            pass
        finally:
            self.remove(client)

    def run(self) -> None:
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server.bind((self.host, self.port))
        server.listen(2)
        server.settimeout(0.5)
        try:
            while not self.stopping.is_set():
                try:
                    client, _ = server.accept()
                except socket.timeout:
                    continue
                with self.lock:
                    if len(self.clients) >= 2:
                        client.close()
                        continue
                    self.clients.add(client)
                threading.Thread(target=self.handle, args=(client,), daemon=True).start()
        finally:
            server.close()
            with self.lock:
                clients = list(self.clients)
            for client in clients:
                self.remove(client)
            self.text = ""


class Board:
    def __init__(self, host: str, port: int):
        self.host, self.port = host, port
        self.sock: socket.socket | None = None
        self.incoming: list[dict[str, Any]] = []
        self.in_lock = threading.Lock()
        self.text = ""
        self.status = "CONNECTING"
        self.beat_until = 0.0
        self.done = False

    def reader(self):
        assert self.sock is not None
        buf = b""
        try:
            while not self.done:
                chunk = self.sock.recv(4096)
                if not chunk:
                    break
                buf += chunk
                if len(buf) > MAX_MESSAGE:
                    break
                while b"\n" in buf:
                    raw, buf = buf.split(b"\n", 1)
                    try:
                        item = json.loads(raw.decode("utf-8"))
                    except (UnicodeDecodeError, json.JSONDecodeError):
                        continue
                    with self.in_lock:
                        self.incoming.append(item)
        except OSError:
            pass
        self.status = "DISCONNECTED"
        self.done = True

    def send(self, kind: str, **kwargs):
        if self.sock:
            try:
                send_json(self.sock, {"type": kind, **kwargs})
            except OSError:
                self.done = True

    def run_ui(self, screen):
        curses.curs_set(1)
        curses.start_color()
        curses.use_default_colors()
        curses.init_pair(1, curses.COLOR_RED, -1)
        curses.init_pair(2, curses.COLOR_CYAN, -1)
        curses.init_pair(3, curses.COLOR_WHITE, -1)
        curses.init_pair(4, curses.COLOR_MAGENTA, -1)
        screen.nodelay(True)
        screen.keypad(True)
        threading.Thread(target=self.reader, daemon=True).start()
        while not self.done:
            with self.in_lock:
                pending, self.incoming = self.incoming, []
            for item in pending:
                kind = item.get("type")
                if kind == "snapshot" and isinstance(item.get("text"), str):
                    self.text = item["text"][:MAX_TEXT]
                elif kind == "wipe":
                    self.text = ""
                elif kind == "pulse":
                    self.beat_until = time.monotonic() + 0.8
                elif kind == "goodbye":
                    self.done = True

            key = screen.getch()
            if key != -1:
                if key == 3:
                    self.send("goodbye")
                    self.done = True
                elif key == 23:
                    self.text = ""
                    self.send("wipe")
                elif key == 16:
                    self.beat_until = time.monotonic() + 0.8
                    self.send("pulse")
                elif key in (curses.KEY_BACKSPACE, 127, 8):
                    self.text = self.text[:-1]
                    self.send("text", text=self.text)
                elif key in (10, 13):
                    if len(self.text) < MAX_TEXT:
                        self.text += "\n"
                        self.send("text", text=self.text)
                elif 32 <= key <= 126 and len(self.text) < MAX_TEXT:
                    self.text += chr(key)
                    self.send("text", text=self.text)

            screen.erase()
            h, w = screen.getmaxyx()
            title = " P U L S E - B O A R D  /  A LITTLE SPACE FOR US "
            screen.addstr(0, 0, title[:max(0, w - 1)], curses.color_pair(2) | curses.A_BOLD)
            split = min(27, max(18, w // 3))
            for y in range(1, max(1, h - 2)):
                if split < w - 1:
                    screen.addch(y, split, "│", curses.color_pair(2))
            art = HEART if time.monotonic() < self.beat_until else [
                "    .::.       .::.    ",
                "  .::::::.   .::::::.  ",
                " ::::::::::::::::::::: ",
                " ':::::::::::::::::::' ",
                "   ':::::::::::::::'   ",
                "     ':::::::::::'     ",
                "       ':::::::'       ",
                "         ':::'         ",
            ]
            top = max(2, (h - len(art)) // 2)
            for i, line in enumerate(art):
                if top + i < h - 2 and len(line) < w:
                    screen.addstr(top + i, 1, line, curses.color_pair(1) | curses.A_BOLD)
            screen.addstr(min(h - 2, top + len(art) + 1), 2, "CONNECTED", curses.color_pair(4))
            right = split + 2
            available_h = max(0, h - 5)
            rows = self.text.splitlines()[-available_h:] if available_h else []
            for i, line in enumerate(rows):
                if 2 + i < h - 2 and right < w - 1:
                    screen.addstr(2 + i, right, line[:max(0, w - right - 1)], curses.color_pair(3))
            footer = " Ctrl+P pulse | Ctrl+W clear | Ctrl+C close "
            if h > 1:
                screen.addstr(h - 1, 0, footer[:max(0, w - 1)], curses.color_pair(2))
            screen.refresh()
            time.sleep(0.025)

    def run(self):
        self.sock = socket.create_connection((self.host, self.port), timeout=10)
        self.sock.settimeout(None)
        self.status = "CONNECTED"
        try:
            curses.wrapper(self.run_ui)
        finally:
            self.done = True
            try:
                self.sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            self.sock.close()
            self.text = ""


def main():
    parser = argparse.ArgumentParser(description="PULSE-BOARD temporary shared canvas")
    sub = parser.add_subparsers(dest="mode", required=True)
    srv = sub.add_parser("server")
    srv.add_argument("--host", default="127.0.0.1")
    srv.add_argument("--port", type=int, default=54321)
    cli = sub.add_parser("client")
    cli.add_argument("--host", default="127.0.0.1")
    cli.add_argument("--port", type=int, default=54321)
    args = parser.parse_args()
    if args.mode == "server":
        Relay(args.host, args.port).run()
    else:
        Board(args.host, args.port).run()


if __name__ == "__main__":
    main()
