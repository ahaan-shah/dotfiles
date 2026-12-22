#!/usr/bin/env python3
"""relay.py — the one wire out of the sandbox (2026-12-22).

  relay.py mcp     EVE's tools, for the CLI in the box: its stdin and stdout
                   joined to broker.py's socket outside
  relay.py gate    Claude's hook on every tool call: the question goes out,
                   the answer comes back

It holds no rules and no data; it runs next to the model, so it is not
trusted. Everything is decided on the other end of the socket.
"""
import os
import socket
import sys
import threading

SOCK = "/run/eve/broker.sock"


def main(mode):
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.connect(SOCK)
    s.sendall(mode.encode() + b"\n")
    if mode == "gate":
        s.sendall(sys.stdin.buffer.read())
        s.shutdown(socket.SHUT_WR)
        out = b""
        while chunk := s.recv(65536):
            out += chunk
        if not out:
            raise OSError("no answer")
        sys.stdout.buffer.write(out)
        return 0

    def up():
        while chunk := os.read(0, 65536):
            s.sendall(chunk)
        s.shutdown(socket.SHUT_WR)
    threading.Thread(target=up, daemon=True).start()
    while chunk := s.recv(65536):
        os.write(1, chunk)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1]))
    except OSError as e:
        # 2 is the only exit a Claude hook treats as "block"; any other
        # failure lets the call through.
        print(f"EVE's broker did not answer: {e}", file=sys.stderr)
        sys.exit(2)
